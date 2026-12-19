#!/usr/bin/env python3
"""締めで、 段の `log.md` のこの session の 1 件の `### 言われた事` が、 この session の操作者の発話を 1 本も飛ばさずに持つかを見る (呼ぶのは `close-checks.sh`)。

    python3 .tooling/session-end/check_log_words.py <journal-dir> --nn <NN> [--root DIR]

`<journal-dir>` は機械の出力 (発話の jsonl) の folder で、 段の `log.md` はその 1 つ上 (`<journal-dir>/../log.md`)。
- `<journal-dir>/<今日>/session-<NN>-operator-words.jsonl`: `extract-operator-words.py` が拾った発話。 番号は行の順 (1 から)
- 段の `log.md`: 見出しが今日の日付 (`## YYYY-MM-DD HH:MM`) で `- 回: <NN>` の行を持つ 1 件の、 `### 言われた事` の節の `- <番号>. <HH:MM> 「原文」 → <行き先>` の行

次の時に、理由を 1 行ずつ出して 1 で終わる (言語 model は呼ばず、番号の集合だけを比べる)。
- この session の 1 件が無い、または `### 言われた事` の節が無い
- 発話の番号が節の行に無い (足りない番号)
- 節の行の番号が発話に無い・同じ番号の行が 2 本ある (余る番号)
- 節の `- ` の行が `- <番号>.` で始まらない

矢印の後が `済んだ` で始まる行だけが済んだ物で、`まだ` で始まる行は次の 1 手が残る物、それ以外は行き先 (file の path か Deck の行の id)。
発話が 0 本 (jsonl が無い) なら 0 で終わる。引数の誤りは 2。
"""

from __future__ import annotations

import argparse
import re
import sys
from collections import Counter
from collections.abc import Sequence
from datetime import datetime
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(DEFAULT_ROOT / ".tooling" / "lib"))

from operator_words import parse_rows  # noqa: E402

ENTRY_HEADING = re.compile(r"##\s+(?P<date>\d{4}-\d{2}-\d{2})\s+\d{2}:\d{2}\s*")
SESSION_LINE = re.compile(r"-\s*回:\s*0*(?P<number>\d+)\s*")
HEADING = re.compile(r"###\s+言われた事(?![^\s(（])")
SECTION_END = re.compile(r"#{1,3}\s")
LOG_NAME = "log.md"
WORD_LINE = re.compile(r"-\s*(?P<number>[1-9]\d*)\.\s+(?P<rest>.*)")
LIST_MARK = re.compile(r"-\s")
ARROW = "→"
DONE_MARK = "済んだ"
PENDING_MARK = "まだ"
NUMBER_PATTERN = re.compile(r"0?[1-9]|[1-9]\d")


def session_entry(text: str, day: str, number: int) -> list[str] | None:
    """`log.md` の本文から、 `day` の日付で `- 回: <number>` を持つ 1 件の行。 無ければ None。"""
    entries: list[tuple[str, list[str]]] = []
    for line in text.splitlines():
        heading = ENTRY_HEADING.fullmatch(line)
        if heading:
            entries.append((heading["date"], []))
        elif entries:
            entries[-1][1].append(line)
    for date, lines in entries:
        if date == day and any((found := SESSION_LINE.fullmatch(line)) and int(found["number"]) == number for line in lines):
            return lines
    return None


def section_lines(entry: list[str]) -> list[str] | None:
    """1 件の行の `### 言われた事` の節の行。 節が無ければ None。"""
    for index, line in enumerate(entry):
        if HEADING.match(line):
            body: list[str] = []
            for following in entry[index + 1:]:
                if SECTION_END.match(following):
                    break
                body.append(following)
            return body
    return None


def parse_words_section(lines: Sequence[str]) -> tuple[list[tuple[int, str]], list[str]]:
    """節の行を (番号, 矢印の後) の並びにする。`- <番号>.` で始まらない `- ` の行は 2 つ目の並びに理由で返す。"""
    found: list[tuple[int, str]] = []
    problems: list[str] = []
    for line in lines:
        matched = WORD_LINE.fullmatch(line)
        if matched:
            rest = matched["rest"]
            found.append((int(matched["number"]), rest.rsplit(ARROW, 1)[1].strip() if ARROW in rest else ""))
        elif LIST_MARK.match(line):
            problems.append(f"形の誤り: {line.strip()}  (- <番号>. <HH:MM> 「原文」 {ARROW} <行き先>)")
    return found, problems


def number_problems(count: int, found: Sequence[tuple[int, str]]) -> list[str]:
    """発話の番号 (1 から count) と節の行の番号の食い違いの理由の行。"""
    seen = Counter(number for number, _ in found)
    problems = []
    missing = [number for number in range(1, count + 1) if number not in seen]
    if missing:
        problems.append("足りない番号: " + " ".join(str(number) for number in missing))
    extra = sorted(number for number in seen if number > count)
    if extra:
        problems.append(f"余る番号 (発話は {count} 本): " + " ".join(str(number) for number in extra))
    repeated = sorted(number for number, times in seen.items() if times > 1)
    if repeated:
        problems.append("同じ番号の行が 2 本ある: " + " ".join(str(number) for number in repeated))
    return problems


def summary(count: int, found: Sequence[tuple[int, str]]) -> str:
    """緑の時の 1 行。"""
    done = sum(1 for _, target in found if target.startswith(DONE_MARK))
    pending = sum(1 for _, target in found if target.startswith(PENDING_MARK))
    return f"log-words: {count} utterances, all in 言われた事 ({DONE_MARK} {done}, {PENDING_MARK} {pending}, 行き先 {len(found) - done - pending})"


def main(argv: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(description="段の log.md のこの session の 1 件の `### 言われた事` が操作者の発話を全部持つかを見る")
    parser.add_argument("journal_dir")
    parser.add_argument("--nn", required=True)
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT)
    arguments = parser.parse_args(argv)
    if not NUMBER_PATTERN.fullmatch(arguments.nn):
        parser.error(f"--nn takes the number of this session (1 to 99), got: {arguments.nn}")

    today = datetime.now().strftime("%Y-%m-%d")
    machine_dir = arguments.root.resolve() / arguments.journal_dir
    words_path = machine_dir / today / f"session-{int(arguments.nn):02d}-operator-words.jsonl"
    log_path = machine_dir.parent / LOG_NAME
    count = 0
    if words_path.is_file():
        with words_path.open(encoding="utf-8") as handle:
            count = sum(1 for _ in parse_rows(handle))
    if count == 0:
        print("log-words: 0 utterances")
        return 0

    entry = session_entry(log_path.read_text(encoding="utf-8"), today, int(arguments.nn)) if log_path.is_file() else None
    lines = section_lines(entry) if entry is not None else None
    if lines is None:
        print(f"log-words: {log_path} に今日の `- 回: {int(arguments.nn)}` の 1 件と `### 言われた事` の節が無い (発話 {count} 本)")
        return 1
    found, problems = parse_words_section(lines)
    problems += number_problems(count, found)
    if not problems:
        print(summary(count, found))
        return 0
    for problem in problems:
        print(problem)
    print(f"log-words: {len(problems)} problem(s); fix {log_path}")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
