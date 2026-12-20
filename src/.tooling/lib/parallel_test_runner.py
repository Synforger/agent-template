#!/usr/bin/env python3
"""試験の script を並列で流し、 赤の script の名前と赤の数を返す (= commit の門と型の取り込みの、 試験の段の本体)。

呼ぶのは `commit/run_gate_tests.py` (= commit の門と取り込みが、 変えた path から選んだ試験を流す所)。 命令としても打てる。
script 1 本ずつの流し方は、 取り込みが昔 shell の繰り返しで流していた形のまま:
  - `GIT_*` と、 タブの変数 (`AGENT_CHILD` `AGENT_TIER` `PWA_SID` `PWA_NOTE` `PWA_PORT` `PWA_FAVORITES`) を外す
    (= 受け継ぐと、 作り物の repo でなく本物の repo に書き、 子のタブの振る舞いで赤になる)
  - stdin は /dev/null、 出力は捨てる (= 赤の理由は、 名指された script を自分で流して読む)
並列の数は CPU の数 (`--jobs` で下げられる)。 機械の負荷の線 (`load_line_store.current_machine_state`) が narrow か stop の
間は 1 本ずつ流す (= 線の上の機械に、 試験を重ねない)。
時間の枠 (`--budget <秒>`) を渡すと、 枠を越えても終わらない script は止め (= process の組ごと)、 まだ始めていない script は
始めずに「持ち越し」にする。 持ち越しは赤ではない (= 流し切れなかっただけ。 呼び手が別の場で流す)。
出力は、 赤の script ごとに `  FAIL <root からの path> (run it to see why)` の 1 行、 持ち越しの script ごとに
`  DEFERRED <root からの path> (not finished within the budget)` の 1 行と、 最後に本数・並列の数・秒・線の state の 1 行。
終了コードは赤の数 (= 255 を超えたら 255)。 0 なら全部緑 (持ち越しは数えない)。
入口と流す本体を 1 file にしたのは、 呼び手が 1 つの短い口で、 命令としても打てる形を 1 本に保つため。
試験 = tests/test-parallel-test-runner.sh
"""

from __future__ import annotations

import argparse
import os
import re
import signal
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
#: 止める合図 (SIGTERM) の後、 落とす (SIGKILL) までの猶予の秒
STOP_GRACE_SECONDS = 2.0


@dataclass(frozen=True)
class ParallelRunResult:
    """流した結果。 failed は赤の script (= 渡した順)、 deferred は枠の中で終わらず持ち越した script、 workers は同時に流した数、 machine_state は流す前の線の state。"""

    script_count: int
    failed: tuple[Path, ...]
    workers: int
    seconds: int
    machine_state: str
    deferred: tuple[Path, ...] = ()


class ParallelTestRunner:
    """試験の script を、 負荷の線を見た数だけ同時に流す。"""

    def __init__(self, root: Path, *, jobs: int | None = None, machine_state: str = STATE_UNDER) -> None:
        self.root = root
        self.jobs = jobs or os.cpu_count() or 1
        self.machine_state = machine_state

    def run(self, scripts: Sequence[Path], *, budget_seconds: float | None = None) -> ParallelRunResult:
        """全部の script を流し切る。 1 本が赤でも残りは流す。 `budget_seconds` を渡すと、 その秒の後に残った script は持ち越す。"""
        workers = self._worker_count(len(scripts))
        environment = self._environment()
        started = time.monotonic()
        deadline = None if budget_seconds is None else started + budget_seconds
        with ThreadPoolExecutor(max_workers=workers) as pool:
            exit_codes = list(pool.map(lambda script: self._run_script(script, environment, deadline), scripts))
        failed = tuple(script for script, code in zip(scripts, exit_codes, strict=True) if code is not None and code != 0)
        deferred = tuple(script for script, code in zip(scripts, exit_codes, strict=True) if code is None)
        return ParallelRunResult(len(scripts), failed, workers, round(time.monotonic() - started), self.machine_state, deferred)

    def failure_line(self, script: Path) -> str:
        """赤の script の 1 行 (= root からの path。 root の外の script は渡した path のまま)。"""
        return f"  FAIL {self.shown_path(script)} (run it to see why)"

    def deferred_line(self, script: Path) -> str:
        """持ち越した script の 1 行 (= `failure_line` と同じ path の見せ方)。"""
        return f"  DEFERRED {self.shown_path(script)} (not finished within the budget)"

    def shown_path(self, script: Path) -> Path:
        """root からの path。 root の外の script は渡した path のまま。"""
        try:
            return script.resolve().relative_to(self.root.resolve())
        except ValueError:
            return script

    def _worker_count(self, script_count: int) -> int:
        if self.machine_state != STATE_UNDER:
            return SERIAL_WORKERS
        return max(SERIAL_WORKERS, min(self.jobs, script_count))

    @staticmethod
    def _environment() -> dict[str, str]:
        return {name: value for name, value in os.environ.items()
                if name not in HIDDEN_VARIABLES and not GIT_VARIABLE.match(name)}

    @staticmethod
    def _run_script(script: Path, environment: dict[str, str], deadline: float | None) -> int | None:
        """script の終了コード。 枠が尽きていた・枠の中で終わらなかった script は `None` (= 持ち越し)。"""
        if deadline is not None and time.monotonic() >= deadline:
            return None
        process = subprocess.Popen(["bash", str(script)], env=environment, stdin=subprocess.DEVNULL,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        remaining = None if deadline is None else max(deadline - time.monotonic(), 0.0)
        try:
            return process.wait(timeout=remaining)
        except subprocess.TimeoutExpired:
            ParallelTestRunner._stop_group(process)
            return None

    @staticmethod
    def _stop_group(process: subprocess.Popen) -> None:
        """止めるのは自分が立てた process の組だけ (= `start_new_session` で組の先頭が自分の pid)。 終わる猶予の後に落とす。"""
        for signal_number in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.killpg(process.pid, signal_number)
                process.wait(timeout=STOP_GRACE_SECONDS)
                return
            except subprocess.TimeoutExpired:
                continue
            except (ProcessLookupError, PermissionError):
                return


def main(arguments: Sequence[str] | None = None) -> int:
    """命令の入口。 赤の数を返す (= 上限 255)。"""
    parser = argparse.ArgumentParser(description="Run test scripts in parallel and name the red ones.")
    parser.add_argument("--root", type=Path, required=True, help="the agent's root; red scripts are named relative to it")
    parser.add_argument("--jobs", type=int, help="most scripts to run at once (default: the CPU count)")
    parser.add_argument("--budget", type=float, help="seconds the run may take; scripts not finished by then are stopped and deferred")
    parser.add_argument("scripts", nargs="+", type=Path, help="the test scripts, run with bash")
    options = parser.parse_args(arguments)
    runner = ParallelTestRunner(options.root, jobs=options.jobs, machine_state=current_machine_state())
    result = runner.run(options.scripts, budget_seconds=options.budget)
    for script in result.failed:
        print(runner.failure_line(script))
    for script in result.deferred:
        print(runner.deferred_line(script))
    print(f"  ran {result.script_count} scripts, {result.workers} at a time, in {result.seconds}s"
          f" (load line: {result.machine_state})")
    return min(len(result.failed), EXIT_CODE_MAX)


if __name__ == "__main__":
    sys.exit(main())
