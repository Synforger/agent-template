#!/usr/bin/env python3
"""終わった道具 1 回の秒と、 頭のタブがこの turn で自分で打った読む・探す・試験の数を、 呼んだエージェントの文脈に 1 行ずつ返す hook の入口。

`templates/claude-parent.json` の PostToolUse と PostToolUseFailure (= 0 以外で終わった Bash も数える) から呼ぶ。
- 秒: payload の `duration_ms` と道具の名前を `lib/tool_time.py` に渡し、 行が返れば出す (= 短い呼び出しは何も出さない)
- 手の数: 子でないタブ (= `AGENT_CHILD` が 1 でない) だけ、 呼びの種類を `lib/parent_hands.py` で見分け、 session の今の turn
  (= payload の `prompt_id`) の数を `lib/turn_hands_store.py` に足す。 会話の最初の turn は記録 (`transcript_path`) の最初の user の行で決める。 `HAND_LIMIT` に届いた最初の 1 回だけ `[hands] 12 (読む 10・試験 2)` を出す。
  止めない
読めない入力・所要の無い payload は黙って通す (= fail-open)。 試験は tests/test-tool-time-line.sh と tests/test-parent-hands.sh。
外す時は `templates/claude-parent.json` のこの 2 行を消す。
"""
import json
import os
import sys
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from tool_time import time_line  # noqa: E402

CHILD_MARK = "1"


def hands_line(payload: dict[str, Any]) -> str | None:
    """頭のタブの turn の数を足し、 `HAND_LIMIT` に届いた最初の 1 回だけ行を返す。"""
    if os.environ.get("AGENT_CHILD") == CHILD_MARK:
        return None
    # 子のタブの呼びに、 数えの部品の読み込み (= 実測 13 ms) を掛けない
    from parent_hands import advanced, hand_kind
    from parent_hands_store import first_prompt_of
    from turn_hands_store import TurnHandsStore

    session = payload.get("session_id")
    prompt = payload.get("prompt_id")
    kind = hand_kind(payload.get("tool_name") or "", payload.get("tool_input"))
    if not kind or not isinstance(session, str) or not session or not isinstance(prompt, str) or not prompt:
        return None
    store = TurnHandsStore()
    state = store.load(session)
    transcript = payload.get("transcript_path")
    # 最初の turn は記録の頭で決める (= 入力の `prompt_id` は process の最初の発話まで無く、 状態を作った turn が最初とは限らない)
    first = first_prompt_of(Path(transcript)) if state is None and isinstance(transcript, str) and transcript else None
    state, line = advanced(state, prompt, kind, first_prompt=first)
    store.save(session, state)
    return line


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        lines = [time_line(payload.get("tool_name") or "", payload.get("duration_ms"))]
        try:
            lines.append(hands_line(payload))
        except Exception:  # noqa: BLE001  数えが壊れても秒の行は出す
            pass
        lines = [line for line in lines if line]
        if lines:
            event = payload.get("hook_event_name") or "PostToolUse"
            print(json.dumps({"hookSpecificOutput": {"hookEventName": event, "additionalContext": "\n".join(lines)}}, ensure_ascii=False))
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
