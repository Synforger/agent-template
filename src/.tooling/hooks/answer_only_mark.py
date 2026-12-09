#!/usr/bin/env python3
"""操作者が問うた発話と手を止めろと言った発話に印を置き、 次の操作者の発話で外す hook の入口 (= 止めるのは `answer_only_gate.py`)。

`templates/claude-parent.json` の UserPromptSubmit から呼ぶ。 payload の `prompt` を `lib/answer_only.py` で判定し、 答えだけを求める発話ならその session に印
(= 発話の語) を置く。 操作者の別の発話は印を外す。 別のタブの連絡と client の封筒は操作者の発話でないので、 印をそのまま残す。
読めない入力は黙って通す (= fail-open)。 試験は tests/test-answer-only-gate.sh。 外す時は `templates/claude-parent.json` のこの 1 行を消す。
"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from answer_only import answer_only_words, operator_text  # noqa: E402
from answer_only_store import AnswerOnlyStore  # noqa: E402


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        session = payload.get("session_id") or ""
        prompt = payload.get("prompt") or ""
        if not session or not operator_text(prompt):
            return 0
        words = answer_only_words(prompt)
        store = AnswerOnlyStore()
        if words:
            store.mark(session, words)
        else:
            store.clear(session)
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
