#!/usr/bin/env python3
"""苦言の語を含む発話の行が、 行き先に意見の行か直した所を持つかを判定する部品 (= file にも状態にも触らない)。

呼ぶのは `check_complaint_destinations.py`。 行の形は `check_log_words.py` と同じ `- <番号>. <HH:MM> 「原文」 → <行き先>` で、
原文は最後の矢印の手前、 行き先はその後ろ。

- 苦言の語 (`complaint-words.txt` の 1 行 1 語) が原文に 1 つでも入る行が、 見る行
- 見る行の行き先が `意見 <帳面>#<番号>` か `直した <file:行 か commit>` を持てば行き先あり。 どちらも無い行が赤
"""

from __future__ import annotations

import re
import sys
from collections.abc import Sequence
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from check_log_words import ARROW, WORD_LINE  # noqa: E402

OPINION_DESTINATION = re.compile(r"意見\s+[^\s#]+#\d+")
FIX_DESTINATION = re.compile(r"直した\s+\S")
COMMENT_MARK = "#"


def parse_words(text: str) -> list[str]:
    """語の一覧の file の本文から語を取る。 空行と `#` 始まりの行は読まない。"""
    words = []
    for line in text.splitlines():
        word = line.strip()
        if word and not word.startswith(COMMENT_MARK):
            words.append(word)
    return words


def has_destination(target: str) -> bool:
    """行き先が、 意見の行か直した所を持つか。"""
    return bool(OPINION_DESTINATION.search(target) or FIX_DESTINATION.search(target))


def judge_rows(lines: Sequence[str], words: Sequence[str]) -> tuple[int, list[tuple[int, str]]]:
    """`### 言われた事` の節の行から、 (苦言の語を含む行の数, 行き先を持たない行の (番号, 原文)) を返す。"""
    complaint_count = 0
    unrecorded: list[tuple[int, str]] = []
    for line in lines:
        matched = WORD_LINE.fullmatch(line)
        if not matched or ARROW not in matched["rest"]:
            continue
        quote, target = matched["rest"].rsplit(ARROW, 1)
        if not any(word in quote for word in words):
            continue
        complaint_count += 1
        if not has_destination(target):
            unrecorded.append((int(matched["number"]), quote.strip()))
    return complaint_count, unrecorded
