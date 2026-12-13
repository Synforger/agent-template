#!/usr/bin/env python3
"""試験の script を並列で流し、 赤の script の名前と赤の数を返す (= 型の取り込みの試験の段の本体)。

呼ぶのは `distribute/sync-from-base.sh` (= 取り込みの最後に、 派生の `.tooling/tests/test-*.sh` を全部流す所)。
script 1 本ずつの流し方は、 取り込みが昔 shell の繰り返しで流していた形のまま:
  - `GIT_*` と、 タブの変数 (`AGENT_CHILD` `AGENT_TIER` `PWA_SID` `PWA_NOTE` `PWA_PORT` `PWA_FAVORITES`) を外す
    (= 受け継ぐと、 作り物の repo でなく本物の repo に書き、 子のタブの振る舞いで赤になる)
  - stdin は /dev/null、 出力は捨てる (= 赤の理由は、 名指された script を自分で流して読む)
並列の数は CPU の数 (`--jobs` で下げられる)。 機械の負荷の線 (`load_line_store.current_machine_state`) が narrow か stop の
間は 1 本ずつ流す (= 線の上の機械に、 試験を重ねない)。
出力は、 赤の script ごとに `  FAIL <root からの path> (run it to see why)` の 1 行と、 最後に本数・並列の数・秒・線の state の 1 行。
終了コードは赤の数 (= 255 を超えたら 255)。 0 なら全部緑。
入口と流す本体を 1 file にしたのは、 取り込みが shell から path 1 本で呼ぶ唯一の口で、 降ろす file を 1 本に保つため。
試験 = tests/test-parallel-test-runner.sh
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import time
from collections.abc import Sequence
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

from load_line import STATE_UNDER
from load_line_store import current_machine_state

#: 試験に渡さない環境変数の名前 (= `GIT_*` は `GIT_VARIABLE` で別に外す)
HIDDEN_VARIABLES = ("AGENT_CHILD", "AGENT_TIER", "PWA_SID", "PWA_NOTE", "PWA_PORT", "PWA_FAVORITES")
GIT_VARIABLE = re.compile(r"^GIT_[A-Z_]*$")
#: 終了コードに載せられる赤の数の上限 (= 256 で 0 に戻らない)
EXIT_CODE_MAX = 255
#: 線の上 (narrow・stop) の機械で流す並列の数
SERIAL_WORKERS = 1


@dataclass(frozen=True)
class ParallelRunResult:
    """流した結果。 failed は赤の script (= 渡した順)、 workers は同時に流した数、 machine_state は流す前の線の state。"""

    script_count: int
    failed: tuple[Path, ...]
    workers: int
    seconds: int
    machine_state: str


class ParallelTestRunner:
    """試験の script を、 負荷の線を見た数だけ同時に流す。"""

    def __init__(self, root: Path, *, jobs: int | None = None, machine_state: str = STATE_UNDER) -> None:
        self.root = root
        self.jobs = jobs or os.cpu_count() or 1
        self.machine_state = machine_state

    def run(self, scripts: Sequence[Path]) -> ParallelRunResult:
        """全部の script を流し切る。 1 本が赤でも残りは流す。"""
        workers = self._worker_count(len(scripts))
        environment = self._environment()
        started = time.monotonic()
        with ThreadPoolExecutor(max_workers=workers) as pool:
            exit_codes = list(pool.map(lambda script: self._run_script(script, environment), scripts))
        failed = tuple(script for script, code in zip(scripts, exit_codes, strict=True) if code != 0)
        return ParallelRunResult(len(scripts), failed, workers, round(time.monotonic() - started), self.machine_state)

    def failure_line(self, script: Path) -> str:
        """赤の script の 1 行 (= root からの path。 root の外の script は渡した path のまま)。"""
        try:
            shown = script.resolve().relative_to(self.root.resolve())
        except ValueError:
            shown = script
        return f"  FAIL {shown} (run it to see why)"

    def _worker_count(self, script_count: int) -> int:
        if self.machine_state != STATE_UNDER:
            return SERIAL_WORKERS
        return max(SERIAL_WORKERS, min(self.jobs, script_count))

    @staticmethod
    def _environment() -> dict[str, str]:
        return {name: value for name, value in os.environ.items()
                if name not in HIDDEN_VARIABLES and not GIT_VARIABLE.match(name)}

    @staticmethod
    def _run_script(script: Path, environment: dict[str, str]) -> int:
        return subprocess.run(["bash", str(script)], env=environment, stdin=subprocess.DEVNULL,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False).returncode


def main(arguments: Sequence[str] | None = None) -> int:
    """命令の入口。 赤の数を返す (= 上限 255)。"""
    parser = argparse.ArgumentParser(description="Run test scripts in parallel and name the red ones.")
    parser.add_argument("--root", type=Path, required=True, help="the agent's root; red scripts are named relative to it")
    parser.add_argument("--jobs", type=int, help="most scripts to run at once (default: the CPU count)")
    parser.add_argument("scripts", nargs="+", type=Path, help="the test scripts, run with bash")
    options = parser.parse_args(arguments)
    runner = ParallelTestRunner(options.root, jobs=options.jobs, machine_state=current_machine_state())
    result = runner.run(options.scripts)
    for script in result.failed:
        print(runner.failure_line(script))
    print(f"  ran {result.script_count} scripts, {result.workers} at a time, in {result.seconds}s"
          f" (load line: {result.machine_state})")
    return min(len(result.failed), EXIT_CODE_MAX)


if __name__ == "__main__":
    sys.exit(main())
