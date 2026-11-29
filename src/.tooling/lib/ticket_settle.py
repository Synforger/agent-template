"""このタブが持つ票のうち、 今日片付けるべき物を選んで起動の検査の 1 行にする (= 判定だけ。 命令にも file にも触らない)。

片付けるべき物は 2 種類: 期限を過ぎた票 (= client の印 `overdue`) と、 操作者の答えを待ったまま動いていない票
(= 状態 `waiting-operator` で印 `waiting_stale`)。 日数の線は client の印が持ち、 ここでは持たない。
呼ぶのは startup/tickets_to_settle.py。
"""

from datetime import date, datetime

LINE_HEAD = "tickets_to_settle:"
OVERDUE_MARK = "overdue"
STALE_MARK = "waiting_stale"
OPERATOR_WAIT = "waiting-operator"


def tickets_to_settle(tickets: list[dict]) -> list[dict]:
    """片付けるべき票を、 期限切れを先に、 古い順に並べて返す。 無ければ空の並び。"""
    chosen = [ticket for ticket in tickets if _reason(ticket) is not None]
    return sorted(chosen, key=_order)


def settle_line(tickets: list[dict], today: date) -> str:
    """起動の検査に出す 1 行。 片付けるべき票が無ければ件数 0 だけ。"""
    chosen = tickets_to_settle(tickets)
    if not chosen:
        return f"{LINE_HEAD} 0"
    return f"{LINE_HEAD} {len(chosen)} ({', '.join(_describe(ticket, today) for ticket in chosen)})"


def _order(ticket: dict) -> tuple[bool, str, str]:
    return (_reason(ticket) != OVERDUE_MARK, ticket.get("due") or "", ticket.get("last_at") or "")


def _reason(ticket: dict) -> str | None:
    marks = ticket.get("marks") or []
    if OVERDUE_MARK in marks:
        return OVERDUE_MARK
    if ticket.get("status") == OPERATOR_WAIT and STALE_MARK in marks:
        return STALE_MARK
    return None


def _describe(ticket: dict, today: date) -> str:
    if _reason(ticket) == OVERDUE_MARK:
        return f"{ticket.get('id')} overdue since {ticket.get('due')}"
    days = _days_since(ticket.get("last_at"), today)
    if days is None:
        return f"{ticket.get('id')} waits for the operator"
    return f"{ticket.get('id')} waits for the operator, {days} days unmoved"


def _days_since(stamp: str | None, today: date) -> int | None:
    if not stamp:
        return None
    try:
        return (today - datetime.fromisoformat(stamp).date()).days
    except ValueError:
        return None
