#!/usr/bin/env python3
"""commit の門 (`.githooks/pre-commit`) と型の取り込み (`distribute/sync-from-base.sh` の試験の段) の、 試験の段。
呼ぶのは pre-commit (= `.tooling` を stage した commit の時に 1 回) と取り込み (= `--paths-file` で写した path を渡す)。

流れ (= 全体を `GATE_BUDGET_SECONDS` 秒に収める。 流す物は、 変えた path に当たる試験だけで、 全部の試験は流さない):
1. 変えた `.tooling` が全部、 前の取り込みで写した型の版そのものなら (= 型の CI が通した版。 `synced_copy.py`。 commit の門だけ) 流さず、 その 1 行を出す。
2. そうでなければ `select_tests.py` が約束の表から選んだ試験を、 並列で流す (`lib/parallel_test_runner.py`。 機械が負荷の線の上なら 1 本ずつ)。
   始まってからの秒が枠に届いた時に終わっていない試験は止めて「持ち越し」にする。 持ち越しは赤ではない (= 通る)。
   持ち越した試験は、 名前を出し、 型の CI が流す。 赤は commit か取り込みを止める。
   約束の表に当たらない code (= 試験を選べない物) を変えた時も全部は流さず、 その path を名指して、 表に行を足すよう言う。
3. 枠を越えた時 (= 持ち越しが在る時と、 他の段が長かった時) は、 1 行を出し、 状態の置き場の `commit-gate-over.jsonl` に
   時刻・秒・流した試験・持ち越した試験・選びの理由の 1 行を足す。
終了コードは、 赤の試験が在れば 1、 無ければ 0。
入口 (引数を読んで下を呼ぶ) の file で、 流し方は `lib/parallel_test_runner.py`、 記録の行は `lib/test_time.py`、 書き込みは `lib/test_time_log.py` が持つ。
試験 = tests/test-derived-pre-commit.sh
"""

from __future__ import annotations

import argparse
import os
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from load_line_store import current_machine_state  # noqa: E402
from parallel_test_runner import ParallelTestRunner  # noqa: E402
from select_tests import (  # noqa: E402
    TEST_FOLDER, TEST_PATTERN, TOOLING, Change, load_targets, load_tests, select_with_reasons, staged_changes)
from synced_copy import synced_version  # noqa: E402
from test_time import gate_over_row  # noqa: E402
from test_time_log import append_gate_over  # noqa: E402

#: 全体の秒の枠 (= 操作者が 1 分と決めた線)
GATE_BUDGET_SECONDS = 60.0
#: 試験に渡す秒から引く、 枠の割合 (= 終わらない試験を止める猶予と、 流した後の出力と記録の分。 枠の 60 秒の中に収める)
STOP_MARGIN_RATIO = 0.05
SHORT_VERSION_LENGTH = 7
SOURCE_COMMIT = "commit gate"


def listed_changes(root: Path, paths_file: Path) -> list[Change]:
    """`--paths-file` に 1 行ずつ書かれた path (= repo の根から) を、 変更として読む。 実行の印は今の file から読む。"""
    paths = [line for line in paths_file.read_text(encoding="utf-8").splitlines() if line]
    return [Change(path, os.access(root / path, os.X_OK)) for path in paths]


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2], help="エージェントの repo の根")
    parser.add_argument("--gate-started", type=float, help="門が始まった時刻 (epoch の秒)。 無ければこの命令が始まった時から数える")
    parser.add_argument("--budget", type=float, default=GATE_BUDGET_SECONDS, help="全体の秒の枠")
    parser.add_argument("--paths-file", type=Path, help="stage の代わりに、 この file の path (= 1 行 1 本) を変えた物として選ぶ (= 取り込みが呼ぶ)")
    parser.add_argument("--source", default=SOURCE_COMMIT, help="記録の行に書く、 呼んだ所の名前")
    options = parser.parse_args(argv)
    root = options.root.resolve()
    started = options.gate_started if options.gate_started is not None else time.time()

    if options.paths_file is None:
        changes = staged_changes(root)
        version = synced_version(root, changes)
        if version is not None:
            print(f"tooling tests: skipped, the staged files are the template's {version[:SHORT_VERSION_LENGTH]} that its CI tested")
            return 0
    else:
        changes = listed_changes(root, options.paths_file)

    tooling = root / TOOLING
    selection = select_with_reasons(changes, load_targets(tooling), load_tests(tooling))
    if selection.unmapped:
        print(f"tooling tests: no test is selected for {', '.join(selection.unmapped)}"
              " (no contract row names them; add a row to .tooling/contracts.txt, and the template's CI runs every test)")
    every_test = sorted((tooling / TEST_FOLDER).glob(TEST_PATTERN))
    # 消した試験と、 この派生が持たない試験は流せない
    scripts = [tooling / test for test in sorted(selection.reasons) if (tooling / test).is_file()]
    selected_by = {TOOLING + test: sorted(paths) for test, paths in selection.reasons.items()}
    if not scripts:
        return 0

    runner = ParallelTestRunner(root, machine_state=current_machine_state())
    tests_budget = options.budget * (1 - STOP_MARGIN_RATIO) - (time.time() - started)
    result = runner.run(scripts, budget_seconds=max(tests_budget, 0.0))
    for script in result.failed:
        print(f"tooling test failed: {runner.shown_path(script)} (run it to see why)", file=sys.stderr)

    deferred = [str(runner.shown_path(script)) for script in result.deferred]
    passed = result.script_count - len(result.failed) - len(result.deferred)
    summary = f"tooling tests: {passed} of {len(every_test)} passed in {result.seconds}s"
    if deferred:
        summary += f"; {len(deferred)} deferred past the {options.budget:g}s budget: {', '.join(deferred)}"
    print(summary)

    elapsed = time.time() - started
    if deferred or elapsed > options.budget:
        row = gate_over_row(
            datetime.fromtimestamp(time.time(), timezone.utc), elapsed, options.budget,
            [str(runner.shown_path(script)) for script in scripts if script not in result.deferred], deferred,
            selected_by, result.machine_state, source=options.source)
        recorded = append_gate_over(row)
        print(f"{options.source}: {elapsed:.0f}s (budget {options.budget:g}s): {row['reason']};"
              f" {'recorded in ' + str(recorded) if recorded else 'could not write the record'}")
    return 1 if result.failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
