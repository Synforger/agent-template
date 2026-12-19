"""続く未解決の数えの記録 (= 起動ごとの鍵と、 鍵を結んだ Deck の行) を読み書きし、 行の状態を `tabs` に訊く所。

入口は `startup/unresolved.py`、 判定は `unresolved_streaks.py`。 置き場は
`$AGENT_PLATFORM_ROOT/state/startup-unresolved/<agent の名前>/<機械の名前>/` (= 器が無ければ `~/.local/state/` の下) で、
階層ごとに起動の記録 `<階層>.jsonl` と結んだ行 `<階層>.routes.json` を持つ。 agent の名前を挟むのは、 同じ器の
別のエージェントも `normal` の階層を持つため。 試験は `UNRESOLVED_NOW` (今の時刻) と `UNRESOLVED_MACHINE` (機械の名前)
で差し替える。 試験は tests/test-unresolved.sh。
"""
from __future__ import annotations

import json
import os
import socket
import subprocess
from datetime import datetime
from pathlib import Path

from client_tabs import client_tabs

ROW_TIMEOUT_SECONDS = 5


def now() -> datetime:
    """今の時刻 (= 試験は `UNRESOLVED_NOW` で差し替える)。"""
    override = os.environ.get("UNRESOLVED_NOW")
    return datetime.fromisoformat(override) if override else datetime.now()


def machine_name() -> str:
    """機械の名前 (= 試験は `UNRESOLVED_MACHINE` で差し替える)。"""
    return os.environ.get("UNRESOLVED_MACHINE") or socket.gethostname().split(".")[0] or "unknown"


def record_folder(root: Path) -> Path:
    """この agent とこの機械の記録の folder。"""
    platform = os.environ.get("AGENT_PLATFORM_ROOT")
    base = Path(platform) / "state" if platform else Path.home() / ".local" / "state"
    return base / "startup-unresolved" / root.name / machine_name()


def load_starts(path: Path) -> list[dict]:
    """起動の記録 (= 古い順)。 読めない行は捨てる。 file が無ければ空。"""
    if not path.is_file():
        return []
    starts: list[dict] = []
    for line in path.read_text(encoding="utf-8").splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if isinstance(row, dict) and isinstance(row.get("keys"), list):
            starts.append(row)
    return starts


def save_starts(path: Path, starts: list[dict]) -> None:
    """起動の記録を書き直す。"""
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    temporary.write_text("".join(json.dumps(start, ensure_ascii=False) + "\n" for start in starts), encoding="utf-8")
    os.replace(temporary, path)


def load_routes(path: Path) -> dict[str, str]:
    """結んだ行 (= 鍵 → Deck の行の id。 `<番号>` か `<帳面>#<番号>`)。 無い・読めない時は空。"""
    try:
        routes = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return {str(key): str(row) for key, row in routes.items()} if isinstance(routes, dict) else {}


def save_routes(path: Path, routes: dict[str, str]) -> None:
    """結んだ行を書き直す。"""
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(routes, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    os.replace(temporary, path)


def show_row(row: str) -> str | None:
    """`tabs deck show <番号> [--book <帳面>] --json` の出力。 命令が無い・答えない・失敗した時は None。"""
    book, separator, number = row.rpartition("#")
    book_words = ["--book", book] if separator and book else []
    tabs = client_tabs()
    if tabs is None:
        return None
    try:
        done = subprocess.run([tabs, "deck", "show", number, *book_words, "--json"], capture_output=True, text=True,
                              timeout=ROW_TIMEOUT_SECONDS, check=False)
    except (OSError, subprocess.SubprocessError):
        return None
    return done.stdout if done.returncode == 0 else None
