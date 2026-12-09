#!/usr/bin/env python3
"""操作者が問うた発話と手を止めろと言った発話に印を置き、 その turn の終わりで外す hook の入口 (= 止めるのは `answer_only_gate.py`)。

`templates/claude-parent.json` の UserPromptSubmit と Stop から呼ぶ。 UserPromptSubmit では payload の `prompt` を `lib/answer_only.py` で判定し、
答えだけを求める発話ならその session に印 (= 発話の語) を置き、 操作者の別の発話は印を外す。 別のタブの連絡と client の封筒は操作者の発話でないので、
印に触らない。 turn の終わりの Stop では印を外す。 印は答えだけを求めた turn のための物で、 答えを返して turn が閉じれば役目を終え、
その後に別のタブの連絡や裏の命令の知らせで開いた turn まで止めないため。
読めない入力は黙って通す (= fail-open)。 試験は tests/test-answer-only-gate.sh。 外す時は `templates/claude-parent.json` のこの 2 行を消す。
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
        if not session:
            return 0
        store = AnswerOnlyStore()
        if payload.get("hook_event_name") == "Stop":
            store.clear(session)
            return 0
        prompt = payload.get("prompt") or ""
        if not operator_text(prompt):
            return 0
        words = answer_only_words(prompt)
        if words:
            store.mark(session, words)
        else:
            store.clear(session)
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
