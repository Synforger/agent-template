#!/usr/bin/env python3
"""試験の時間の状態の置き場の場所と、 commit の門が枠を越えた記録 (`commit-gate-over.jsonl`) の書き込み (= この機械だけの物。 git には載せない)。

呼ぶのは `commit/run_gate_tests.py` (= 門の記録) と `test_time_store.py` (= 置き場の場所)。 置き場の場所をここに置くのは、 門が全部の派生で動き、
基準や鳴っている物を持つ `test_time_store.py` は機械全体の hook を持つ派生にだけ降りるため。
置き場は `$AGENT_PLATFORM_ROOT/state/test-times/` (無ければ `~/.local/state/agent-test-times/`)。
書けない時は何も無かった事にして通す (= fail-open。 記録が書けない事で commit を止めない)。
試験 = tests/test-derived-pre-commit.sh
"""

from __future__ import annotations

import json
import os
from pathlib import Path

GATE_OVER_FILE = "commit-gate-over.jsonl"


def state_directory() -> Path:
    """状態の置き場。 `AGENT_PLATFORM_ROOT` が在ればその下の `state/test-times/`、 無ければ `~/.local/state/agent-test-times/`。"""
    root = os.environ.get("AGENT_PLATFORM_ROOT")
    if root:
        return Path(root) / "state" / "test-times"
    return Path.home() / ".local" / "state" / "agent-test-times"


def append_gate_over(row: dict, directory: Path | None = None) -> Path | None:
    """`commit-gate-over.jsonl` に 1 行足し、 その file の path を返す。 書けなければ None。"""
    path = (directory if directory is not None else state_directory()) / GATE_OVER_FILE
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(json.dumps(row, ensure_ascii=False) + "\n")
    except OSError:
        return None
    return path
