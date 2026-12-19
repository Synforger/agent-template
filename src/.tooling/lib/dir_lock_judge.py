"""Decide what a caller does with a lock folder that someone else made (computation only: no file, no process).

Called by `dir_lock.py`. A lock folder holds a `pid` file written before the folder got its name (see `dir_lock.py`), so a
folder without a readable pid comes from a taker that does not follow that order (a bare `mkdir`, or one killed there).
Tests: tests/test-dir-lock.sh.
"""

from __future__ import annotations

from enum import Enum

#: How long a folder without a pid is waited for before it counts as a leftover. A bare `mkdir` holder keeps its folder for
#: the length of one `git commit` (a few seconds on a loaded machine), so this is about ten times that
STALE_SECONDS = 30


class LockVerdict(Enum):
    """What to do with the folder that is in the way."""

    WAIT = "wait"
    REMOVE = "remove"


def parse_pid(text: str) -> int | None:
    """Read the pid file's text; `None` when it holds no whole number above 0."""
    stripped = text.strip()
    if not stripped.isdecimal():
        return None
    pid = int(stripped)
    return pid if pid > 0 else None


def judge_lock(holder_pid: int | None, holder_is_alive: bool, age_seconds: float) -> LockVerdict:
    """Say whether the folder's holder is still to be waited for.

    A folder with a pid waits while that pid lives. A folder without one waits until it is `STALE_SECONDS` old.
    """
    if holder_pid is not None:
        return LockVerdict.WAIT if holder_is_alive else LockVerdict.REMOVE
    return LockVerdict.WAIT if age_seconds < STALE_SECONDS else LockVerdict.REMOVE
