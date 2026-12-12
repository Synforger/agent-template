"""道具の repo の `task audit` の結果 (= 器の `state/dep-audit/` の道具ごとの json 1 本) の読み書き。 この機械だけの物で、 git には載せない。

呼ぶのは `startup/dep_audit_run.py` (= 書く) と `startup/dep_audit_status.py` (= 読む)。
置き場は `${AGENT_PLATFORM_ROOT:-~/agent-platform}/state/dep-audit/<道具の名前>.json`。 結果の中身は `dep_audit.py` の頭書き。
書く時は temp の file に書いてから置き換え、 読む側が書きかけを読まないようにする。
読む側は、 folder が無い・読めない・壊れた file を、 その道具の結果が無かった事にして読み飛ばす。
"""

from __future__ import annotations

import json
import os
import re
import tempfile
from pathlib import Path
from typing import Any

UNSAFE_NAME = re.compile(r"[^A-Za-z0-9_.-]")


def results_directory() -> Path:
    """結果の置き場 (`<器の根>/state/dep-audit/`)。 器の根は `AGENT_PLATFORM_ROOT`、 無ければ `~/agent-platform`。"""
    root = os.environ.get("AGENT_PLATFORM_ROOT") or str(Path.home() / "agent-platform")
    return Path(root) / "state" / "dep-audit"


def save_result(result: dict[str, Any]) -> Path:
    """結果 1 件を `<名前>.json` に置き、 その path を返す。 書けない時は OSError (= 呼び手が理由を言う)。"""
    folder = results_directory()
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{UNSAFE_NAME.sub('-', str(result['name']))}.json"
    handle, temporary = tempfile.mkstemp(dir=folder, suffix=".tmp")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as stream:
            json.dump(result, stream, ensure_ascii=False, sort_keys=True, indent=2)
        os.replace(temporary, path)
    except OSError:
        Path(temporary).unlink(missing_ok=True)
        raise
    return path


def load_results() -> list[dict[str, Any]]:
    """置き場の結果の全部 (= 名前の順)。 folder が無い時は空、 JSON の object でない file は飛ばす。"""
    results = []
    for path in sorted(results_directory().glob("*.json")):
        try:
            result = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        if isinstance(result, dict):
            results.append(result)
    return results
