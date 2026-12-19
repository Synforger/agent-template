"""Deck の行に操作者が答えた言葉を、 `tabs deck show` から読む (= 締めの `extract-operator-words.py` が呼ぶ)。

client の「答えが入った」知らせ (`<deck-notice kind="answered">`) は答えの本文を運ばず、 帳面と行の番号だけを運ぶ。 本文は
`tabs deck show <行の番号> --book <帳面> --json` の `item.answer` に在る。 `tabs` が無い・答えない・行が無い・答えが空の時は None。
呼ぶ命令は環境変数 `DECK_ANSWER_TABS` で差し替えられる (既定は lib/client_tabs.py が選ぶ client の `tabs`。 試験が作り物を渡すため)。
試験は tests/test-extract-operator-words.sh。
"""

from __future__ import annotations

import json
import subprocess

from client_tabs import client_tabs

TIMEOUT_SECONDS = 15


def deck_answer(book: str, item: str) -> str | None:
    """帳面 `book` の行 `item` の答え。 読めなければ None。"""
    tabs = client_tabs("DECK_ANSWER_TABS")
    if tabs is None:
        return None
    try:
        done = subprocess.run([tabs, "deck", "show", item, "--book", book, "--json"], stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, timeout=TIMEOUT_SECONDS, check=False)
        answer = json.loads(done.stdout)["item"]["answer"]
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
        return None
    return answer if isinstance(answer, str) and answer.strip() else None
