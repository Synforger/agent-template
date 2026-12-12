"""道具の repo の `task audit` の結果 (= 器の `state/dep-audit/` の道具ごとの json 1 本) の読み書き。 この機械だけの物で、 git には載せない。

呼ぶのは `startup/dep_audit_run.py` (= 書く) と `startup/dep_audit_status.py` (= 読む)。
置き場は `${AGENT_PLATFORM_ROOT:-~/agent-platform}/state/dep-audit/<道具の名前>.json`。 結果の中身は `dep_audit.py` の頭書き。
書く時は temp の file に書いてから置き換え、 読む側が書きかけを読まないようにする。
流しは同じ folder の `run.lock` の排他の lock (`fcntl.flock`) を持つ間だけ走り、 中に始めた時刻を書く (= 同時に 2 本走らせず、
起動の検査は流している最中かと始めた時刻を読める)。 lock は file を閉じると外れ、 切り離した子が引き継いだ fd が在る間は残る。
読む側は、 folder が無い・読めない・壊れた file を、 その道具の結果が無かった事にして読み飛ばす。
"""

from __future__ import annotations

import fcntl
import json
import os
import re
import tempfile
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import IO, Any

UNSAFE_NAME = re.compile(r"[^A-Za-z0-9_.-]")
LOCK_NAME = "run.lock"
STARTED_FORMAT = "%Y-%m-%dT%H:%M:%SZ"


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


@contextmanager
def run_lock() -> Iterator[IO[str] | None]:
    """流しの枠 (= `run.lock` の排他の lock)。 取れた時はその file (= 始めた時刻を書いてある)、 誰かが持っている時は None を渡す。

    抜ける時は file を閉じるだけで、 `LOCK_UN` はしない (= 切り離した子へ fd を渡した後も、 子が持つ間は lock が残る)。"""
    folder = results_directory()
    folder.mkdir(parents=True, exist_ok=True)
    handle = open(folder / LOCK_NAME, "a+", encoding="utf-8")
    try:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            yield None
            return
        handle.seek(0)
        handle.truncate()
        handle.write(datetime.now(timezone.utc).strftime(STARTED_FORMAT))
        handle.flush()
        yield handle
    finally:
        handle.close()


def running_since() -> str | None:
    """流しが走っている最中なら、 その始めた時刻の字。 走っていない (= lock が取れる)・lock の file が無い時は None。"""
    try:
        handle = open(results_directory() / LOCK_NAME, "r", encoding="utf-8")
    except OSError:
        return None
    with handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return handle.read().strip() or "at an unknown time"
        return None
