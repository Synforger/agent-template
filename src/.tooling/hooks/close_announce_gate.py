#!/usr/bin/env python3
"""自分の締めを予告する文だけで turn を閉じるのを止める Stop hook の入口。

`templates/claude-parent.json` の Stop から呼ぶ。 今の turn (= 最後の操作者の発話か、 client が送った発話の後) の最後の assistant の文に
「この後で締めます」「次で締めて引き継ぎます」の類の予告が在り、 同じ turn に締めに入った跡が無ければ、 `{"decision": "block", "reason": ...}` で止める。
予告と跡の見分けは `lib/close_announce.py`。 この file は payload と会話の記録を読み、 止める形に包む。
- 通す物: `stop_hook_active` が真 (止めの繰り返しを防ぐ)・子のタブ (`AGENT_CHILD=1`)・読めない入力と記録 (= fail-open)
- 記録は末尾から読み、 今の turn より前は読まない
外す時は `templates/claude-parent.json` のこの 1 行を消す。 試験は tests/test-close-announce-gate.sh で、 1 回の所要を ms で出す (= hook は通る時に何も出さない)。
"""
from __future__ import annotations

import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from close_announce import is_turn_start, unkept_announcement  # noqa: E402

READ_FIRST_BYTES = 256 * 1024  # 末尾からまず読む量。 turn が長ければ倍にして読み足す
READ_LIMIT_BYTES = 16 * 1024 * 1024  # これを超えても今の turn の頭が見えなければ通す
CHILD_MARK = "1"
SAID_CHARS = 60
REASON = (
    "締めると書いたので、この turn で skill session-end を呼んで Step 0 から入る (「{said}」)。"
    "締めないなら、予告の文を書き直して、何をするかを書く。"
)


def current_turn(path: str) -> list[dict] | None:
    """記録の末尾から、 今の turn の行 (= 発話の行を含まない、 古い順)。 頭が見えない時は None。"""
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
            if is_turn_start(row):
                rows.reverse()
                return rows
            if not row.get("isSidechain"):
                rows.append(row)
        if start == 0:
            rows.reverse()
            return rows  # 記録の頭までが今の turn
        if window >= READ_LIMIT_BYTES:
            return None
        window *= 2


def reason_to_block(payload: dict) -> str | None:
    """止める時の理由。 通す時は None。"""
    if payload.get("stop_hook_active") or os.environ.get("AGENT_CHILD") == CHILD_MARK:
        return None
    path = payload.get("transcript_path")
    if not isinstance(path, str) or not os.path.isfile(path):
        return None
    rows = current_turn(path)
    if rows is None:
        return None
    last_message = payload.get("last_assistant_message")
    said = unkept_announcement(rows, last_message if isinstance(last_message, str) else "")
    return REASON.format(said=said[:SAID_CHARS]) if said else None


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
