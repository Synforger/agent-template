#!/usr/bin/env python3
"""Names the child tabs that reported done more than an hour ago and are still open, one line each.

Called by steps.sh (step_children) when `tabs children --summary` counts a child that is done. The close turns red on
these lines (action-policy.txt); the start only names them.

    python3 .tooling/startup/children_done.py --root <agent folder>

The ids and titles come from `tabs children`. It prints no time, so the time of the report is read as the time the
child's memo was last written: `tabs report done` writes the state there, and a later write only makes the report look
younger, so no child turns red early. A memo that cannot be read is said to be UNKNOWN, which is not red.
Tests: tests/test-startup-entries.sh
"""
from __future__ import annotations

import os
import subprocess
import sys
import time
from collections.abc import Callable
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from client_tabs import client_tabs  # noqa: E402

DONE_STATE = "完了"  # the state `tabs report done` writes, as `tabs children` prints it
FIELD_BREAK = "  "  # between the id, the state, what its claude does and the title
OPEN_LIMIT_SEC = 3600
MINUTE_SEC = 60
HOUR_SEC = 60 * MINUTE_SEC
DAY_SEC = 24 * HOUR_SEC
LIST_TIMEOUT_SEC = 15
NORMAL_TIER = "normal"


def done_children(listing: str) -> list[tuple[str, str]]:
    """(id, title) of every child `tabs children` lists as done."""
    found: list[tuple[str, str]] = []
    for line in listing.splitlines():
        fields = line.split(FIELD_BREAK, 3)
        if len(fields) >= 3 and fields[1] == DONE_STATE:
            found.append((fields[0], fields[3] if len(fields) > 3 else ""))
    return found


def age_text(seconds: int) -> str:
    if seconds < DAY_SEC:
        return f"{seconds // HOUR_SEC}h{seconds % HOUR_SEC // MINUTE_SEC:02d}m"
    return f"{seconds // DAY_SEC}d{seconds % DAY_SEC // HOUR_SEC:02d}h"


def overdue_lines(children: list[tuple[str, str]], reported_at: Callable[[str], float | None], now: float) -> list[str]:
    """One line for each child done for longer than the limit, and one for each whose time cannot be read."""
    lines: list[str] = []
    for child, title in children:
        at = reported_at(child)
        if at is None:
            lines.append(f"children_done: {child} UNKNOWN (no time for its report), still open: {title}")
        elif now - at > OPEN_LIMIT_SEC:
            lines.append(f"children_done: {child} reported done {age_text(int(now - at))} ago, still open: {title}")
    return lines


def memo_written_at(folder: Path, child: str) -> float | None:
    """When the memo of the child was last written; None when there is no memo."""
    try:
        return (folder / "pages" / child / "memo.md").stat().st_mtime
    except OSError:
        return None


def listed_children() -> str | None:
    """What `tabs children` prints; None when it cannot be asked."""
    tabs = client_tabs()
    if tabs is None:
        return None
    try:
        done = subprocess.run([tabs, "children"], stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8",
                              errors="replace", timeout=LIST_TIMEOUT_SEC)
    except (OSError, subprocess.SubprocessError):
        return None
    return done.stdout if done.returncode == 0 else None


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    tier = os.environ.get("AGENT_TIER") or NORMAL_TIER
    folder = root if tier == NORMAL_TIER else root / tier
    listing = listed_children()
    if listing is None:
        print("children_done: UNKNOWN (tabs children could not be read)")
        return 0
    for line in overdue_lines(done_children(listing), lambda child: memo_written_at(folder, child), time.time()):
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
