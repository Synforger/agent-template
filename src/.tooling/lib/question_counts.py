#!/usr/bin/env python3
"""操作者の発話の「？」を数える判定の部品 (= file にも状態にも触らない)。

呼ぶのは `startup/question_marks.py`。 数えるのは発話 1 本ごとに、 次の 3 つ。
- `with_mark`: 「？」を 1 つでも含む発話 (= 全角の `？` と、 語に続かない半角の `?`。 URL の `?a=b` は数えない)
- `double`: 「？？」のように印が 2 つ続く発話
- `starts_with`: 先頭が印の発話
3 つとも発話の数で、 印の数ではない (= 印が多い発話も 1 本)。 試験は tests/test-question-marks.sh。
"""

from __future__ import annotations

import re
from collections.abc import Iterable
from datetime import date, timedelta

MARK = r"[？?](?![A-Za-z0-9_=&/%.#-])"
ANY_MARK = re.compile(MARK)
DOUBLE_MARK = re.compile(r"[？?]{2}")
COUNT_KEYS = ("utterances", "with_mark", "double", "starts_with")


def count_utterances(texts: Iterable[str]) -> dict[str, int]:
    """発話の文の並びから、 `COUNT_KEYS` の 4 つの数 (= 発話の数・印を含む・印が続く・先頭が印)。"""
    counts = dict.fromkeys(COUNT_KEYS, 0)
    for text in texts:
        stripped = text.strip()
        if not stripped:
            continue
        counts["utterances"] += 1
        if ANY_MARK.search(stripped):
            counts["with_mark"] += 1
        if DOUBLE_MARK.search(stripped):
            counts["double"] += 1
        if stripped[0] in "？?":
            counts["starts_with"] += 1
    return counts


def last_full_week(today: date) -> tuple[date, date]:
    """今日の前の、 月曜から日曜までの 1 週間 (= 始まりの月曜, 終わりの日曜)。"""
    this_monday = today - timedelta(days=today.weekday())
    return this_monday - timedelta(days=7), this_monday - timedelta(days=1)


def week_label(monday: date) -> str:
    """週の名前 (= `2026-W49`。 ISO 週)。"""
    year, week, _ = monday.isocalendar()
    return f"{year}-W{week:02d}"


def percent(part: int, whole: int) -> str:
    """`part` の `whole` に対する割合 (= 整数の %。 `whole` が 0 なら `-`)。"""
    return f"{round(100 * part / whole)}%" if whole else "-"


def summary(label: str, counts: dict[str, int]) -> str:
    """1 週の数の言い方 (= `2026-W49 120 utterances: ? 58% / ?? 33% / starts with ? 16%`)。"""
    whole = counts["utterances"]
    return (f"{label} {whole} utterances: ? {percent(counts['with_mark'], whole)}"
            f" / ?? {percent(counts['double'], whole)} / starts with ? {percent(counts['starts_with'], whole)}")
