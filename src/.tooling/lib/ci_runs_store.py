"""merge の記録 (= 器の `state/ci-runs/` の 2 本の jsonl と、 全部の流しの log) の読み書き。 この機械だけの物で、 git には載せない。

呼ぶのは `work/merge_full_run.py` (= pr-land.sh が merge の後に呼ぶ)・`startup/tool_actions.py`・`startup/ci_speed.py`。
置き場は `${AGENT_PLATFORM_ROOT:-~/agent-platform}/state/ci-runs/`:
  pr-land.jsonl     merge 1 本に 1 行 (ts・repo・pr・checks_wait_sec・push_to_merge_sec・merge_commit)
  merge-runs.jsonl  private の repo の全部の流し 1 本に 1 行 (ts・repo・commit・result・seconds・prs_since_green、 在れば tree・reason・source)
  logs/             全部の流しの出力 (= 新しい物から LOG_KEEP_COUNT 本だけ残す)
読む側は、 file が無い・読めない・壊れた行を、 その行が無かった事にして読み飛ばす。 判定は `ci_runs.py`。
"""

from __future__ import annotations

import json
import os
import re
from pathlib import Path
from typing import Any

LAND_RECORDS = "pr-land.jsonl"
MERGE_RUN_RECORDS = "merge-runs.jsonl"
LOG_FOLDER = "logs"
LOG_KEEP_COUNT = 50
UNSAFE_NAME = re.compile(r"[^A-Za-z0-9_.-]")
SHORT_SHA_LENGTH = 7


def records_directory() -> Path:
    """記録の置き場 (`<器の根>/state/ci-runs/`)。 器の根は `AGENT_PLATFORM_ROOT`、 無ければ `~/agent-platform`。"""
    root = os.environ.get("AGENT_PLATFORM_ROOT") or str(Path.home() / "agent-platform")
    return Path(root) / "state" / "ci-runs"


def append_record(name: str, record: dict[str, Any]) -> Path:
    """記録の file `name` の末尾に 1 行足し、 その file の path を返す。 書けない時は OSError (= 呼び手が merge を止めずに言う)。"""
    path = records_directory() / name
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8") as stream:
        stream.write(json.dumps(record, ensure_ascii=False, sort_keys=True) + "\n")
    return path


def load_records(name: str) -> list[dict[str, Any]]:
    """記録の file `name` の全部の行 (= 書いた順)。 file が無い・読めない時は空、 JSON の object でない行は飛ばす。"""
    try:
        lines = (records_directory() / name).read_text(encoding="utf-8").splitlines()
    except OSError:
        return []
    records = []
    for line in lines:
        try:
            record = json.loads(line)
        except json.JSONDecodeError:
            continue
        if isinstance(record, dict):
            records.append(record)
    return records


def new_log_path(repo: str, commit: str) -> Path:
    """全部の流し 1 本の log の path (= `logs/<owner>-<name>-<commit 7 桁>.log`)。 folder を作り、 古い log を消してから返す。"""
    folder = records_directory() / LOG_FOLDER
    folder.mkdir(parents=True, exist_ok=True)
    logs = sorted(folder.glob("*.log"), key=lambda path: path.stat().st_mtime, reverse=True)
    for old in logs[LOG_KEEP_COUNT - 1:]:
        old.unlink(missing_ok=True)
    return folder / f"{UNSAFE_NAME.sub('-', repo)}-{commit[:SHORT_SHA_LENGTH]}.log"
