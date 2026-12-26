#!/usr/bin/env python3
"""turn を閉じる所で 2 つを見る Stop hook の入口: 締めの予告だけで閉じる形と、 操作者の居ない turn が問いで閉じる形。

`templates/claude-parent.json` の Stop から呼ぶ。 今の turn (= 最後の操作者の発話か、 client が送った発話の後) の最後の assistant の文に
「この後で締めます」「次で締めて引き継ぎます」の類の予告が在り、 同じ turn に締めに入った跡が無ければ、 `{"decision": "block", "reason": ...}` で止める。
予告と跡の見分けは `lib/close_announce.py`。 この file は payload と会話の記録と Deck を読み、 止める形に包む。

置き去りの問いは、 今の turn が操作者の発話で始まらず (= 別のタブの連絡か知らせ)、 途中で操作者が打ってもおらず、 最後の文章が問いで終わり、
このタブが出した操作者待ちの Deck の行が 1 つも無い時だけ止め、 `tabs deck ask` で出すと 1 回知らせる (= 判定は `lib/stranded_question.py`)。
重さは、 問いで終わらない turn は文字の判定だけ。 `tabs` は他の条件が全部そろった時に 1 回だけ呼ぶ。 読めない時は止めない。
- 通す物: `stop_hook_active` が真 (止めの繰り返しを防ぐ)・子のタブ (`AGENT_CHILD=1`)・読めない入力と記録 (= fail-open)
- 記録は末尾から読み、 今の turn より前は読まない
外す時は `templates/claude-parent.json` のこの 1 行を消す。 試験は tests/test-close-announce-gate.sh で、 1 回の所要を ms で出す (= hook は通る時に何も出さない)。
"""
from __future__ import annotations

import json
import os
import sys
from collections.abc import Callable
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from close_announce import is_turn_start, last_text, unkept_announcement  # noqa: E402
from stranded_question import ends_with_question, operator_took_part, waits_on_operator  # noqa: E402

READ_FIRST_BYTES = 256 * 1024  # 末尾からまず読む量。 turn が長ければ倍にして読み足す
READ_LIMIT_BYTES = 16 * 1024 * 1024  # これを超えても今の turn の頭が見えなければ通す
CHILD_MARK = "1"
SAID_CHARS = 60
DECK_READ_SECONDS = 5
TABS_ENV = "STRANDED_QUESTION_TABS"  # 試験が作り物の `tabs` を渡す口
CONFIG_ENV = "STRANDED_QUESTION_CLIENT_CONFIG"  # 試験が作り物の client の設定を渡す口
REASON = (
    "締めると書いたので、この turn で skill session-end を呼んで Step 0 から入る (「{said}」)。"
    "締めないなら、予告の文を書き直して、何をするかを書く。"
)
QUESTION_REASON = (
    "この turn は操作者の発話で始まっていないのに、 操作者への問いで終わっていて、 このタブの操作者待ちの Deck の行がありません。"
    "操作者はこの会話を見ていないので、 決めは tabs deck ask で出す (操作者の手でやる事は「やる」の行。 skill tab-messages)。"
    "操作者への問いでなければ、 そのまま閉じる。"
)


def is_opener(row: dict) -> bool:
    """turn を開いた発話の行 (= 作業中に取り込まれた行と、 会話の要約の行は含めない)。"""
    return row.get("type") == "user" and not row.get("isCompactSummary") and is_turn_start(row)


def current_turn(path: str, starts: Callable[[dict], bool] = is_turn_start) -> list[dict] | None:
    """記録の末尾から、 `starts` が当たる行より後の行 (= その行も含む、 古い順)。 頭が見えない時は None。"""
    size = os.path.getsize(path)
    window = READ_FIRST_BYTES
    while True:
        start = max(0, size - window)
        with open(path, "rb") as handle:
            handle.seek(start)
            lines = handle.read().split(b"\n")
        if start > 0:
            lines = lines[1:]  # 頭の行は途中から始まるので捨てる
        rows: list[dict] = []
        for line in reversed(lines):
            try:
                row = json.loads(line)
            except ValueError:
                continue
            if not isinstance(row, dict):
                continue
            if not row.get("isSidechain"):
                rows.append(row)
            if starts(row):
                rows.reverse()
                return rows
        if start == 0:
            rows.reverse()
            return rows  # 記録の頭までが今の turn
        if window >= READ_LIMIT_BYTES:
            return None
        window *= 2


def announced_only(path: str, last_message: str) -> str | None:
    """締めると予告して締めに入らずに閉じる時の理由。"""
    rows = current_turn(path)
    if rows is None:
        return None
    said = unkept_announcement(rows, last_message)
    return REASON.format(said=said[:SAID_CHARS]) if said else None


def open_rows() -> list[dict] | None:
    """Deck の開いた行。 読めない時は None。"""
    # 子の process を呼ぶ部品は、 呼ぶ turn でだけ読み込む (= 当てはまらない turn の重さを増やさない)
    import subprocess  # noqa: PLC0415

    from client_tabs import client_tabs  # noqa: PLC0415
    tabs = client_tabs(TABS_ENV)
    if tabs is None:
        return None
    try:
        done = subprocess.run([tabs, "deck", "list", "--state", "open", "--json"], stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, timeout=DECK_READ_SECONDS)
        body = json.loads(done.stdout)
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
    items = body.get("items") if isinstance(body, dict) and not body.get("unreachable_books") else None
    return items if isinstance(items, list) else None


def stranded_question(path: str, last_message: str) -> str | None:
    """操作者の居ない turn が、 Deck の行の無い問いで閉じる時の理由。 安い条件から順に当てる。"""
    tab = os.environ.get("PWA_SID")
    if not tab or (last_message and not ends_with_question(last_message)):
        return None
    rows = current_turn(path, is_opener)
    if not rows or not is_opener(rows[0]):
        return None
    if not last_message and not ends_with_question(last_text(rows)):
        return None
    from client_openings import all_openings  # noqa: PLC0415
    if operator_took_part(rows, all_openings()):
        return None
    items = open_rows()
    if items is None:
        return None
    from client_config import client_machine, load_client_config  # noqa: PLC0415
    if waits_on_operator(items, tab, client_machine(load_client_config(CONFIG_ENV))):
        return None
    return QUESTION_REASON


def reason_to_block(payload: dict) -> str | None:
    """止める時の理由。 通す時は None。"""
    if payload.get("stop_hook_active") or os.environ.get("AGENT_CHILD") == CHILD_MARK:
        return None
    path = payload.get("transcript_path")
    if not isinstance(path, str) or not os.path.isfile(path):
        return None
    last_message = payload.get("last_assistant_message")
    last_message = last_message.strip() if isinstance(last_message, str) else ""
    return announced_only(path, last_message) or stranded_question(path, last_message)


def main() -> int:
    try:
        reason = reason_to_block(json.load(sys.stdin))
        if reason:
            print(json.dumps({"decision": "block", "reason": reason}, ensure_ascii=False))
    except Exception:  # noqa: BLE001  hook は何があっても turn を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
