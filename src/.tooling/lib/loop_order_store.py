#!/usr/bin/env python3
"""Read and write the mark that the operator started a `/loop` in a conversation (this machine only, not in git).

Called by `hooks/schedule_wakeup_gate.py`. The place is `$LOOP_ORDER_STATE_DIR`, else
`$AGENT_PLATFORM_ROOT/state/loop-order/`, else `~/.local/state/agent-loop-order/`. One file per session
(`<session>.json`). The operator's `/loop` writes it, a passing ScheduleWakeup call refreshes it, and a `stop: true` call
removes it. Marks untouched for `STALE_SECONDS` are removed when another is written (sessions that ended).
A mark that cannot be read counts as absent. Test: tests/test-schedule-wakeup-gate.sh
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path

STALE_SECONDS = 7 * 24 * 3600
UNSAFE_NAME = re.compile(r"[^A-Za-z0-9_.-]")


def default_directory() -> Path:
    """Where the marks live (tests set `LOOP_ORDER_STATE_DIR`)."""
    override = os.environ.get("LOOP_ORDER_STATE_DIR")
    if override:
        return Path(override)
    root = os.environ.get("AGENT_PLATFORM_ROOT")
    if root:
        return Path(root) / "state" / "loop-order"
    return Path.home() / ".local" / "state" / "agent-loop-order"


class LoopOrderStore:
    """One mark per session: the operator started a `/loop` there."""

    def __init__(self, directory: Path | None = None) -> None:
        self.directory = directory or default_directory()

    def mark(self, session: str) -> None:
        """Write or refresh the mark of this session, and remove stale marks."""
        self.directory.mkdir(parents=True, exist_ok=True)
        self._file(session).write_text(json.dumps({"at": time.time()}), encoding="utf-8")
        self._prune()

    def clear(self, session: str) -> None:
        """Remove the mark of this session (nothing when there is none)."""
        self._file(session).unlink(missing_ok=True)

    def has(self, session: str) -> bool:
        """Whether this session holds a mark."""
        return self._file(session).is_file()

    def _file(self, session: str) -> Path:
        return self.directory / f"{UNSAFE_NAME.sub('_', session) or 'unknown'}.json"

    def _prune(self) -> None:
        limit = time.time() - STALE_SECONDS
        for old in self.directory.glob("*.json"):
            try:
                if old.stat().st_mtime < limit:
                    old.unlink()
            except OSError:
                continue
