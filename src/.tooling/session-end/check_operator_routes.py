#!/usr/bin/env python3
"""締めで、この session の操作者の発話の 1 本ずつに行き先が付いているかを見る (呼ぶのは `close-checks.sh`)。

    python3 .tooling/session-end/check_operator_routes.py <journal-dir> --nn <NN> [--root DIR]

今日の日付の folder の 2 本を読む。
- `session-<NN>-operator-words.jsonl`: `extract-operator-words.py` が拾った発話。番号は行の順 (1 から)
- `session-<NN>-operator-routes.txt`: エージェントが書く行き先。1 行 = `<n> <行き先>`

行き先は `done` / `ticket:<票の id>` / `ledger` / `rule:<書いた file の path>` の 4 つ。path は、エージェントの根からの
相対か、絶対か、`~` 始まり。1 つの発話に行き先が 2 つある時は、同じ番号の行を 2 本書く。

次の時に、理由を 1 行ずつ出して 1 で終わる。
- 行き先の無い番号がある
- 行の形が上の 4 つでない・発話に無い番号がある
- `ledger` の行があるのに、その階層の `operator-words.md` が、その発話の後に変わっていない
- `rule:` の file が無い

発話が 0 本 (jsonl が無い) なら 0 で終わる。引数の誤りは 2。

`numbered_lines` は、拾う側 (`extract-operator-words.py`) が番号つきの一覧を出す時にも使う。読む番号と検査する番号を
1 つにするためここに置く。判定と読み書きと入口が 1 file にあるのは、1 つの命令の分で小さいため (規則の
「役割ごとに file」から外れる理由)。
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

from file_last_change import last_change  # noqa: E402
from operator_words import parse_rows  # noqa: E402

LEDGER_NAME = "operator-words.md"
HEAD_LENGTH = 60
ROUTE_LINE = re.compile(r"(?P<number>[1-9]\d*)\s+(?P<destination>done|ledger|ticket:[\w.-]+|rule:\S.*)")
NUMBER_PATTERN = re.compile(r"0?[1-9]|[1-9]\d")
SHAPES = "done / ticket:<票の id> / ledger / rule:<path>"


def numbered_line(number: int, row: dict) -> str:
    """発話 1 本を `<n> <ts> <本文の頭>` の 1 行にする。"""
    head = " ".join(str(row.get("text", "")).split())[:HEAD_LENGTH]
    return f"{number} {row.get('ts', '')} {head}"


def numbered_lines(rows: Sequence[dict]) -> list[str]:
    """発話の全部を、行き先を付ける番号つきで。"""
    return [numbered_line(number, row) for number, row in enumerate(rows, start=1)]


def parse_routes(text: str, count: int) -> tuple[list[tuple[int, str]], list[str]]:
    """行き先の file の本文を (番号, 行き先) の並びにする。形の合わない行は 2 つ目の並びに理由で返す。"""
    routes: list[tuple[int, str]] = []
    problems: list[str] = []
    for line_number, line in enumerate(text.splitlines(), start=1):
        if not line.strip():
            continue
        found = ROUTE_LINE.fullmatch(line.strip())
        if not found:
            problems.append(f"形の誤り ({line_number} 行目): {line.strip()}  (<n> {SHAPES})")
        elif int(found["number"]) > count:
            problems.append(f"発話に無い番号 ({line_number} 行目): {found['number']}  (発話は {count} 本)")
        else:
            routes.append((int(found["number"]), found["destination"]))
    return routes, problems


def unrouted(rows: Sequence[dict], routes: Sequence[tuple[int, str]]) -> list[str]:
    """行き先の無い発話の理由の行。"""
    routed = {number for number, _ in routes}
    return [f"行き先が無い: {line}" for number, line in enumerate(numbered_lines(rows), start=1) if number not in routed]


def epoch_of(timestamp: str) -> float:
    """記録の時刻 (ISO 8601) を epoch 秒に。読めなければ 0。"""
    try:
        return datetime.fromisoformat(timestamp.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0.0


def ledger_problems(rows: Sequence[dict], routes: Sequence[tuple[int, str]], ledger: Path) -> list[str]:
    """`ledger` の行があるのに、台帳がその発話の後に変わっていない時の理由。"""
    numbers = [number for number, destination in routes if destination == "ledger"]
    if not numbers:
        return []
    # 秒より細かい時刻を持たない commit の時刻と比べるので、発話の側も秒に切り捨てる
    said = int(min(epoch_of(str(rows[number - 1].get("ts", ""))) for number in numbers))
    if ledger.is_file() and last_change(ledger) >= said:
        return []
    listed = " ".join(str(number) for number in numbers)
    return [f"台帳が変わっていない: {ledger} (ledger の番号 {listed})"]


def rule_problems(routes: Sequence[tuple[int, str]], root: Path) -> list[str]:
    """`rule:` の file が無い時の理由。"""
    problems = []
    for number, destination in routes:
        if destination.startswith("rule:"):
            path = Path(destination.removeprefix("rule:")).expanduser()
            if not (root / path).is_file():
                problems.append(f"rule の file が無い: {path} (番号 {number})")
    return problems


def summary(count: int, routes: Sequence[tuple[int, str]]) -> str:
    """緑の時の 1 行。"""
    kinds = Counter(destination.split(":", 1)[0] for _, destination in routes)
    listed = ", ".join(f"{kind} {kinds[kind]}" for kind in ("done", "ticket", "ledger", "rule") if kinds[kind])
    return f"operator-routes: {count} utterances, all routed ({listed})"


def main(argv: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(description="操作者の発話の行き先の抜けと誤りを見る")
    parser.add_argument("journal_dir")
    parser.add_argument("--nn", required=True)
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT)
    arguments = parser.parse_args(argv)
    if not NUMBER_PATTERN.fullmatch(arguments.nn):
        parser.error(f"--nn takes the session number of this journal (1 to 99), got: {arguments.nn}")

    root = arguments.root.resolve()
    journal_dir = root / arguments.journal_dir
    stem = journal_dir / datetime.now().strftime("%Y-%m-%d") / f"session-{int(arguments.nn):02d}-operator"
    words_path = Path(f"{stem}-words.jsonl")
    routes_path = Path(f"{stem}-routes.txt")
    rows: list[dict] = []
    if words_path.is_file():
        with words_path.open(encoding="utf-8") as handle:
            rows = list(parse_rows(handle))
    if not rows:
        print("operator-routes: 0 utterances")
        return 0

    text = routes_path.read_text(encoding="utf-8") if routes_path.is_file() else ""
    routes, problems = parse_routes(text, len(rows))
    problems += unrouted(rows, routes)
    problems += ledger_problems(rows, routes, journal_dir.parent / LEDGER_NAME)
    problems += rule_problems(routes, root)
    if not problems:
        print(summary(len(rows), routes))
        return 0
    for problem in problems:
        print(problem)
    print(f"operator-routes: {len(problems)} problem(s); write {routes_path}")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
