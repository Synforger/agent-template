"""このタブの段が持つ Deck の行を、 起動の検査の 2 行にする (= 判定だけ。 命令にも file にも触らない)。

`deck:` は持つ行 (= 済でも取りやめでもない行) の数と状態ごとの内訳。 `deck_to_settle:` は今日片付けるべき行で、
期限を過ぎた行 (= client の印 `overdue` と `due_passed`) と、 待ちのまま動いていない行 (= 印 `wait_stale`)。
日数の線は client の印が持ち、 ここでは持たない。 呼ぶのは startup/deck_lines.py。 試験は tests/test-deck-lines.sh。
"""

from datetime import date, datetime

HELD_HEAD = "deck:"
LINE_HEAD = "deck_to_settle:"
OVERDUE_MARK = "overdue"
DUE_PASSED_MARK = "due_passed"
STALE_MARK = "wait_stale"
SETTLE_MARKS = (OVERDUE_MARK, DUE_PASSED_MARK, STALE_MARK)
CLOSED_STATES = frozenset({"done", "cancelled"})
STATE_ORDER = ("doing", "waiting", "todo", "provisional", "someday")


def row_id(row: dict) -> str:
    """`帳面#番号` (= 画面と `tabs deck` の出力が行を呼ぶ形)。"""
    return f"{row.get('book')}#{row.get('id')}"


def held_line(rows: list[dict]) -> str:
    """持つ行の数と状態ごとの内訳の 1 行。 持つ行が無ければ件数 0 だけ。"""
    held = [row for row in rows if row.get("state") not in CLOSED_STATES]
    if not held:
        return f"{HELD_HEAD} 0"
    counts: dict[str, int] = {}
    for row in held:
        counts[str(row.get("state"))] = counts.get(str(row.get("state")), 0) + 1
    states = sorted(counts, key=lambda state: (STATE_ORDER.index(state) if state in STATE_ORDER else len(STATE_ORDER), state))
    return f"{HELD_HEAD} {len(held)} ({', '.join(f'{state} {counts[state]}' for state in states)})"


def rows_to_settle(rows: list[dict]) -> list[dict]:
    """片付けるべき行を、 期限切れ・期限の過ぎた行・待ちの行の順に、 日付の古い順に並べて返す。 無ければ空の並び。"""
    chosen = [row for row in rows if row.get("state") not in CLOSED_STATES and _reason(row) is not None]
    return sorted(chosen, key=_order)


def settle_line(rows: list[dict], today: date) -> str:
    """起動の検査に出す 1 行。 片付けるべき行が無ければ件数 0 だけ。"""
    chosen = rows_to_settle(rows)
    if not chosen:
        return f"{LINE_HEAD} 0"
    return f"{LINE_HEAD} {len(chosen)} ({', '.join(_describe(row, today) for row in chosen)})"


def _reason(row: dict) -> str | None:
    marks = row.get("marks") or []
    return next((mark for mark in SETTLE_MARKS if mark in marks), None)


def _order(row: dict) -> tuple[int, str, str]:
    reason = _reason(row)
    day = (row.get("deadline") or row.get("due") or "") if reason != STALE_MARK else ""
    return (SETTLE_MARKS.index(reason) if reason else len(SETTLE_MARKS), day, row.get("updated_at") or "")


def _describe(row: dict, today: date) -> str:
    reason = _reason(row)
    if reason == OVERDUE_MARK:
        return f"{row_id(row)} overdue since {row.get('deadline')}"
    if reason == DUE_PASSED_MARK:
        return f"{row_id(row)} due passed {row.get('due')}"
    days = _days_since(row.get("updated_at"), today)
    if days is None:
        return f"{row_id(row)} waits and is quiet"
    return f"{row_id(row)} waits, {days} days unmoved"


def _days_since(stamp: str | None, today: date) -> int | None:
    if not stamp:
        return None
    try:
        return (today - datetime.fromisoformat(stamp).date()).days
    except ValueError:
        return None
