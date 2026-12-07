#!/usr/bin/env python3
"""頭のタブの今の turn の読む・探す・試験の呼びの数の読み書き (= この機械だけの物。 git には載せない)。

呼ぶのは `hooks/tool_time_line.py`。 数え方と 1 行を返すかの判定は `parent_hands.advanced`。
置き場は `$TURN_HANDS_STATE_DIR`、 無ければ `$AGENT_PLATFORM_ROOT/state/turn-hands/`、 それも無ければ `~/.local/state/agent-turn-hands/`。
1 session 1 file (`<session>.json`)。 新しい session の file を作る時に、 `STALE_SECONDS` より古い file を消す (= 終わった session の分)。
読めない・書けない時は、 数が無かった事にして通す (= fail-open)。 試験は tests/test-parent-hands.sh。
"""

from __future__ import annotations

import json
import os
import re
import time
from dataclasses import asdict
from pathlib import Path

from parent_hands import KINDS, TurnState

STALE_SECONDS = 2 * 24 * 3600
UNSAFE_NAME = re.compile(r"[^A-Za-z0-9_.-]")


def default_directory() -> Path:
    """数の置き場 (= 試験は `TURN_HANDS_STATE_DIR` で差し替える)。"""
    override = os.environ.get("TURN_HANDS_STATE_DIR")
    if override:
        return Path(override)
    root = os.environ.get("AGENT_PLATFORM_ROOT")
    if root:
        return Path(root) / "state" / "turn-hands"
    return Path.home() / ".local" / "state" / "agent-turn-hands"


class TurnHandsStore:
    """session ごとの、 今の turn の数。"""

    def __init__(self, directory: Path | None = None) -> None:
        self.directory = directory or default_directory()

    def load(self, session: str) -> TurnState | None:
        """この session の数 (= 無い・読めない・形の違う時は None)。"""
        try:
            found = json.loads(self._file(session).read_text(encoding="utf-8"))
            counts = found["counts"]
            return TurnState(first_prompt=str(found["first_prompt"]), prompt=str(found["prompt"]),
                             counts={kind: int(counts[kind]) for kind in KINDS if kind in counts},
                             is_shown=bool(found["is_shown"]))
        except (OSError, ValueError, KeyError, TypeError):
            return None

    def save(self, session: str, state: TurnState) -> None:
        """この session の数を書く。 新しい session の時は古い file を消す。 書けない時は何もしない。"""
        path = self._file(session)
        try:
            is_new = not path.exists()
            self.directory.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(asdict(state), ensure_ascii=False), encoding="utf-8")
        except OSError:
            return
        if is_new:
            self._prune()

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
