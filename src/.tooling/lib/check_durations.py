#!/usr/bin/env python3
"""一番長くかかった検査を、 名前と秒の 1 行にする。 pr-land.sh が、 検査を待った秒が長かった時に呼ぶ。

標準入力に `gh pr checks --json name,startedAt,completedAt` の JSON を受け、 startedAt から completedAt までの秒が長い順に
3 本を `<名前> <秒>s, <名前> <秒>s, <名前> <秒>s` の形で 1 行出す。 時刻を読めない検査 (= 走らずに終わった検査の時刻は空か
0001 年) は数えない。 数えられる検査が 1 本も無い時は何も出さず、 終了コード 1 で返る。
"""
import json
import sys
from datetime import datetime

LONGEST_COUNT = 3
UNSET_YEAR = 1   # gh は走らなかった検査の時刻を 0001-01-01 で返す


def _read_time(value: object) -> datetime | None:
    """gh の時刻の文字列を読む。 空・読めない・走らなかった検査の時刻は None。"""
    if not isinstance(value, str) or not value:
        return None
    try:
        moment = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return None if moment.year <= UNSET_YEAR else moment


def read_durations(checks: object) -> list[tuple[str, int]]:
    """検査の一覧から、 (名前, 秒) を長い順に返す。 読めない検査は外し、 一覧でなければ空。"""
    if not isinstance(checks, list):
        return []
    durations: list[tuple[str, int]] = []
    for check in checks:
        if not isinstance(check, dict):
            continue
        started = _read_time(check.get("startedAt"))
        completed = _read_time(check.get("completedAt"))
        if started is None or completed is None or completed < started:
            continue
        durations.append((str(check.get("name", "?")), round((completed - started).total_seconds())))
    return sorted(durations, key=lambda each: (-each[1], each[0]))


def format_longest(durations: list[tuple[str, int]]) -> str:
    """長い順の (名前, 秒) の先頭 3 本を 1 行にする。"""
    return ", ".join(f"{name} {seconds}s" for name, seconds in durations[:LONGEST_COUNT])


def main() -> int:
    try:
        checks = json.load(sys.stdin)
    except ValueError:
        return 1
    durations = read_durations(checks)
    if not durations:
        return 1
    print(format_longest(durations))
    return 0


if __name__ == "__main__":
    sys.exit(main())
