#!/usr/bin/env python3
"""名前で process を当てる Bash の命令を、 打つ前に止める hook の入口。

入口だけ。 payload を受けて `lib/process_name.py` (判定) を呼び、 止める形なら理由を出す (= deny。 出し方は `long_run_gate.py` と同じ)。
`pkill`・`killall` は全部、 `pgrep` と `ps` で名前から拾った pid は出力が `kill` に流れる形だけ止める。 止める形と通す形の線は `lib/process_name.py` の先頭にある。
読めない・壊れた入力は何も出さずに通す (= fail-open)。
`templates/claude-parent.json` の PreToolUse (matcher Bash) から呼ぶ。 外す時はその 1 行を消す。 試験 = tests/test-process-name-gate.sh
"""
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "lib"))

from process_name import BY_NAME, judge  # noqa: E402

GATED_TOOL = "Bash"
PRE = "PreToolUse"
STOP_REASON = (
    "名前で process を当てる命令 ({form}) を止めました。\n"
    "名前で当てると、 同じ機械のほかのタブや子の実行にも当たるためです。\n"
    "代わりの止め方: (a) harness の background で起こした物は、 その道具の止める口。"
    " (b) 自分で起こした実行は、 起こす時に pid を file に書き `kill \"$(cat <file>)\"`。\n"
    "(c) 常駐の口は `kill $(lsof -iTCP:<port> -sTCP:LISTEN -t)` で pid を引く。 (d) 道具が持つ止める命令 (`docker stop` など)。"
)


def emit(form: str) -> None:
    """止める理由を hook の出力にする。"""
    named = f"`{form}`" if form in BY_NAME else form
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": PRE,
        "permissionDecision": "deny",
        "permissionDecisionReason": STOP_REASON.format(form=named),
    }}, ensure_ascii=False))


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        tool_input = payload.get("tool_input")
        if payload.get("hook_event_name") != PRE or payload.get("tool_name") != GATED_TOOL or not isinstance(tool_input, dict):
            return 0
        form = judge(tool_input.get("command") or "")
        if form:
            emit(form)
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
