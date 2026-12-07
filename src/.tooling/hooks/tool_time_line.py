#!/usr/bin/env python3
"""終わった道具 1 回の秒を、 呼んだエージェントの文脈に 1 行で返す hook の入口。

`templates/claude-parent.json` の PostToolUse (matcher `*`) から呼ぶ。 payload の `duration_ms` と道具の名前を `lib/tool_time.py` に渡し、
行が返れば `additionalContext` に出す (= 短い呼び出しは何も出さない)。 読めない入力・所要の無い payload は黙って通す (= fail-open)。
試験は tests/test-tool-time-line.sh。 外す時は `templates/claude-parent.json` のこの 1 行を消す。
"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from tool_time import time_line  # noqa: E402


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        line = time_line(payload.get("tool_name") or "", payload.get("duration_ms"))
        if line:
            print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": line}}, ensure_ascii=False))
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
