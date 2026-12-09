#!/usr/bin/env python3
"""「答えだけの turn」の印の読み書き (= この機械だけの物。 git には載せない)。

呼ぶのは `hooks/answer_only_mark.py` (印を置く・外す) と `hooks/answer_only_gate.py` (印を読む)。
置き場は `$ANSWER_ONLY_STATE_DIR`、 無ければ `$AGENT_PLATFORM_ROOT/state/answer-only/`、 それも無ければ
`~/.local/state/agent-answer-only/`。 1 session 1 file (`<session>.json`、 中身は発話の語と時刻)。
turn の終わりと操作者の次の発話が印を外し、 操作者の問いの発話が置き直す。 `STALE_SECONDS` より古い印は、 置く時に消す (= 終わった session の分)。
読めない・書けない時は、 印が無かった事にして通す (= fail-open)。 試験は tests/test-answer-only-gate.sh。
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path

STALE_SECONDS = 2 * 24 * 3600
UNSAFE_NAME = re.compile(r"[^A-Za-z0-9_.-]")


def default_directory() -> Path:
    """印の置き場 (= 試験は `ANSWER_ONLY_STATE_DIR` で差し替える)。"""
    override = os.environ.get("ANSWER_ONLY_STATE_DIR")
    if override:
        return Path(override)
    root = os.environ.get("AGENT_PLATFORM_ROOT")
    if root:
        return Path(root) / "state" / "answer-only"
    return Path.home() / ".local" / "state" / "agent-answer-only"


class AnswerOnlyStore:
    """session ごとの印。 持つのは、 操作者の発話に在った語。"""

    def __init__(self, directory: Path | None = None) -> None:
        self.directory = directory or default_directory()

    def mark(self, session: str, words: list[str]) -> None:
        """この session に印を置き、 古い印を消す。"""
        self.directory.mkdir(parents=True, exist_ok=True)
        self._file(session).write_text(json.dumps({"words": words, "at": time.time()}, ensure_ascii=False), encoding="utf-8")
        self._prune()

    def clear(self, session: str) -> None:
        """この session の印を外す (= 無ければ何もしない)。"""
        self._file(session).unlink(missing_ok=True)

    def words(self, session: str) -> list[str]:
        """この session の印の語 (= 印が無い・読めない時は空)。"""
        try:
            found = json.loads(self._file(session).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return []
        words = found.get("words") if isinstance(found, dict) else None
        return [word for word in words if isinstance(word, str)] if isinstance(words, list) else []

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
