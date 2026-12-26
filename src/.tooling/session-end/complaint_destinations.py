#!/usr/bin/env python3
"""苦言の語を含む発話の行が、 行き先に意見の行・直した所・苦言でない理由のどれかを持つかを判定する部品 (= file にも状態にも触らない)。

呼ぶのは `check_complaint_destinations.py`。 行の形は `check_log_words.py` と同じ `- <番号>. <HH:MM> 「原文」 → <行き先>` で、
原文は最後の矢印の手前、 行き先はその後ろ。

- 苦言の語 (`complaint-words.txt` の 1 行 1 語) が原文に 1 つでも入る行が、 見る行。 語「なんで」は、 理由を訊かない形
  (「なんですか」「なんでしょう」「なんでかと言うと」「なんでも」) と、 「〜なので」の意味の形を数えない
- 見る行の行き先が `意見 <帳面>#<番号>`・`直した <file:行 か commit>`・`苦言でない: <理由>` のどれかを持てば行き先あり。 どれも無い行が赤
"""

from __future__ import annotations

import re
import sys
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from check_log_words import ARROW, WORD_LINE  # noqa: E402

OPINION_DESTINATION = re.compile(r"意見\s+[^\s#]+#\d+")
FIX_DESTINATION = re.compile(r"直した\s+\S")
NOT_COMPLAINT_DESTINATION = re.compile(r"苦言でない\s*[:：]\s*[^\s)）]")
COMMENT_MARK = "#"

WHY_WORD = "なんで"
# 「なんで」の後ろに続くと、 理由を訊く語でなくなる形。 「なんですぐ」「なんでしょっちゅう」「なんでもう」「なんでもっと」は理由を訊くので除く
NOT_ASKING_TAIL = re.compile(r"すか|しょ(?!っ)|か(?:と言う|という)と|も(?!う|っと)")
# 「なんで」が「〜なので」になる直前の形: 漢字・片仮名・英数字の名詞、 「な」、 平仮名で終わる名詞の類
NOUN_BEFORE = re.compile(r"(?:[一-鿿々ァ-ヺーA-Za-z0-9０-９Ａ-Ｚａ-ｚ]|な|そう|よう|みたい|だけ|はず|つもり|ところ|まだ|まま|休み|好き|同じ)$")
COMMAS = ("、", ",", "，")
SENTENCE_END = re.compile(r"[。！!」]")
# 読点の無い続きが問いの形なら「なので」と読まない (= 「画面なんで直らないの」)
QUESTION_TAIL = re.compile(r"(?:[?？]|の|のか|んだ|ですか)」?$")


@dataclass(frozen=True)
class UnrecordedRow:
    """行き先を持たない苦言の行。 `words` は当たった語。"""

    number: int
    quote: str
    words: tuple[str, ...]


def parse_words(text: str) -> list[str]:
    """語の一覧の file の本文から語を取る。 空行と `#` 始まりの行は読まない。"""
    words = []
    for line in text.splitlines():
        word = line.strip()
        if word and not word.startswith(COMMENT_MARK):
            words.append(word)
    return words


def has_destination(target: str) -> bool:
    """行き先が、 意見の行・直した所・苦言でない理由のどれかを持つか。"""
    return any(pattern.search(target) for pattern in (OPINION_DESTINATION, FIX_DESTINATION, NOT_COMPLAINT_DESTINATION))


def _means_because(before: str, after: str) -> bool:
    """「なんで」の前後から、 「〜なので」の意味と読めるか。"""
    if not NOUN_BEFORE.search(before):
        return False
    if after.startswith(COMMAS):
        return True
    rest = SENTENCE_END.split(after, maxsplit=1)[0]
    return bool(rest) and not rest.startswith(("?", "？")) and not QUESTION_TAIL.search(rest)


def _asks_why(quote: str) -> bool:
    """原文の「なんで」に、 理由を訊く (= 責める) 形が 1 つでも在るか。"""
    text = quote.strip().removeprefix("「").removesuffix("」")
    for found in re.finditer(WHY_WORD, text):
        after = text[found.end():]
        if not NOT_ASKING_TAIL.match(after) and not _means_because(text[:found.start()], after):
            return True
    return False


def matched_words(quote: str, words: Sequence[str]) -> tuple[str, ...]:
    """原文が苦言の語として持つ語を、 語の一覧の順で返す (= 無ければ空)。"""
    return tuple(word for word in words if word in quote and (word != WHY_WORD or _asks_why(quote)))


def judge_rows(lines: Sequence[str], words: Sequence[str]) -> tuple[int, list[UnrecordedRow]]:
    """`### 言われた事` の節の行から、 (苦言の語を含む行の数, 行き先を持たない行) を返す。"""
    complaint_count = 0
    unrecorded: list[UnrecordedRow] = []
    for line in lines:
        matched = WORD_LINE.fullmatch(line)
        if not matched or ARROW not in matched["rest"]:
            continue
        quote, target = matched["rest"].rsplit(ARROW, 1)
        hits = matched_words(quote, words)
        if not hits:
            continue
        complaint_count += 1
        if not has_destination(target):
            unrecorded.append(UnrecordedRow(int(matched["number"]), quote.strip(), hits))
    return complaint_count, unrecorded
