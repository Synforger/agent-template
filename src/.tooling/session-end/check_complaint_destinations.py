#!/usr/bin/env python3
"""締めで、 苦言の語を含む発話の行が、 意見の行・直した所・苦言でない理由のどれかを行き先に持つかを見る (呼ぶのは `close-checks.sh`)。

    python3 .tooling/session-end/check_complaint_destinations.py <journal-dir> --nn <NN> [--day YYYY-MM-DD] [--root DIR] [--words FILE]

`<journal-dir>` は機械の出力の folder で、 段の `log.md` はその 1 つ上 (`check_log_words.py` と同じ)。 見るのは `log.md` の `--day` (無ければ今日)
の日付で `- 回: <NN>` を持つ 1 件の `### 言われた事` の行だけで、 発話の抜けは `check_log_words.py` が見る。
苦言の語は `--words` の file (無ければこの script の隣の `complaint-words.txt`) の 1 行 1 語。 判定は `complaint_destinations.py`。

- 苦言の語を含む行が全部、 行き先に `意見 <帳面>#<番号>`・`直した <file:行 か commit>`・`苦言でない: <理由>` のどれかを持つ: 0
- 持たない行が在る: 行ごとの当たった語と直し方を出して 1
- 語の一覧の file が無い・今日の 1 件か節が無い: 見ずに 0 (1 件と節は `check_log_words.py` が赤にする)
- 引数の誤り: 2
"""

from __future__ import annotations

import argparse
import re
import sys
from collections.abc import Sequence
from datetime import datetime
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))

from check_log_words import LOG_NAME, NUMBER_PATTERN, section_lines, session_entry  # noqa: E402
from complaint_destinations import judge_rows, parse_words  # noqa: E402

DEFAULT_WORDS_PATH = Path(__file__).resolve().parent / "complaint-words.txt"
BOX_THEME_PATH = ".tooling/session-end/opinion-box.txt"
QUOTE_PREVIEW_CHARS = 60
DAY_PATTERN = re.compile(r"\d{4}-\d{2}-\d{2}")


def fix_guide(log_path: Path) -> list[str]:
    """赤の行ごとの後ろに付ける、 直し方の行。"""
    return [
        "苦言の語を含む発話の行き先は、 「済んだ (謝った・答えた)」だけで閉じられない。 次のどれかに直す:",
        f"  - 意見の行を作り、 行き先を `意見 <帳面>#<番号>` にする: `tabs deck add task <題> --parent <箱のテーマ> --label 苦言 --due <次の振り分けの日>` (箱のテーマは `{BOX_THEME_PATH}` の 1 行)",
        "  - 直した物があれば、 行き先を `直した <file:行 か commit>` にする (決まりは締めの中で書かない)",
        "  - 苦言でない行 (= 語が当たっただけ) は、 行き先を `苦言でない: <理由>` にする (理由が空なら赤のまま)",
        f"直す file: {log_path}",
    ]


def main(argv: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(description="苦言の語を含む発話の行が、 意見の行・直した所・苦言でない理由のどれかを行き先に持つかを見る")
    parser.add_argument("journal_dir")
    parser.add_argument("--nn", required=True)
    parser.add_argument("--day", default=datetime.now().strftime("%Y-%m-%d"))
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT)
    parser.add_argument("--words", type=Path, default=DEFAULT_WORDS_PATH)
    arguments = parser.parse_args(argv)
    if not NUMBER_PATTERN.fullmatch(arguments.nn):
        parser.error(f"--nn takes the number of this session (1 to 99), got: {arguments.nn}")
    if not DAY_PATTERN.fullmatch(arguments.day):
        parser.error(f"--day takes YYYY-MM-DD, got: {arguments.day}")

    if not arguments.words.is_file():
        print(f"complaint-destinations: 語の一覧 ({arguments.words.name}) が無いので見ていない")
        return 0
    words = parse_words(arguments.words.read_text(encoding="utf-8"))

    log_path = (arguments.root.resolve() / arguments.journal_dir).parent / LOG_NAME
    entry = session_entry(log_path.read_text(encoding="utf-8"), arguments.day, int(arguments.nn)) if log_path.is_file() else None
    lines = section_lines(entry) if entry is not None else None
    if lines is None:
        print(f"complaint-destinations: {arguments.day} の `- 回: {int(arguments.nn)}` の 1 件か `### 言われた事` の節が無いので見ていない (log-words が見る)")
        return 0

    complaint_count, unrecorded = judge_rows(lines, words)
    if not unrecorded:
        print(f"complaint-destinations: {complaint_count} complaint rows, all with a destination")
        return 0
    for row in unrecorded:
        print(f"行き先が無い苦言: {row.number}. {row.quote[:QUOTE_PREVIEW_CHARS]} (語: {'・'.join(row.words)})")
    for line in fix_guide(log_path):
        print(line)
    print(f"complaint-destinations: {len(unrecorded)} of {complaint_count} complaint rows have no destination")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
