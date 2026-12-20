#!/usr/bin/env python3
"""自分の締めを予告する文と、 締めに入った跡を、 会話の記録の行から見分ける判定の部品。 file にも状態にも触らない。

`hooks/close_announce_gate.py` が呼ぶ。 試験は tests/test-close-announce-gate.sh。
- 予告の文: 自分が今より後に締めると言い切る形。 条件の形 (たら・れば・時は)・疑問・過去と済・否定・ほかのタブが主語の文・「」と code の中は数えない。 迷う物は当てない側に倒す
- 跡: skill `session-end` の呼び出し・その SKILL.md の Read・`tabs rollover` と `.tooling/session-end/` の script を打つ Bash・journal か `log.md` への書き込み
"""
from __future__ import annotations

import re

# 予告の形。 「締めます」「締めましょう」「締めて引き継ぎます」「締めて入れ替わります」「締めに入ります」「締める」(文末)
_TAIL = r"(?:ます|ましょう)(?!か|、?と|って)"
_LINE_END = r"(?=(?:よ|ね)?[。.!！\s]*$)"
ANNOUNCE = [
    re.compile(r"締め" + _TAIL),
    re.compile(r"締めて(?:から)?(?:、)?(?:すぐ)?(?:に)?(?:引き継ぎ|引継ぎ|入れ替わり|入れ替え|交代し)" + _TAIL),
    re.compile(r"締めて(?:から)?(?:、)?(?:すぐ)?(?:に)?(?:引き継ぐ|引継ぐ|入れ替わる)" + _LINE_END),
    re.compile(r"締め(?:の(?:手順|作業|処理))?に入(?:ります(?!か)|る" + _LINE_END + ")"),
    re.compile(r"締める" + _LINE_END),
]
# 予告の手前に在ると、 今より後の自分の締めの言い切りでなくなる語 (= 条件の形)
CONDITION = re.compile(r"たら|れば|なら|時は|時に|時、|とき|場合|もし|際に|際は")
# 主語が自分でない形 (= 「このタブ」「私のタブ」は自分)
OTHER_SUBJECT = re.compile(
    r"(?<!この)(?<!私の)(?<!自分の)(?:タブ|子|親|段|階層|まとめ|向こう|相手|ほか|他|彼女?|操作者|会社|チーム|エージェント|セッション|session|Claude)(?:が|は|も)"
)
FENCE = re.compile(r"```.*?```", re.S)
INLINE_CODE = re.compile(r"`[^`\n]*`")
QUOTE = re.compile(r"「[^」]*」|『[^』]*』")
SENTENCE_BREAK = re.compile(r"(?<=[。！!？?])|\n+")
QUESTION_END = re.compile(r"(?:か|かな|？|\?)[\s。.]*$")

# 跡
SESSION_END_SKILL = "session-end"
SESSION_END_READ = re.compile(r"session-end/SKILL\.md$")
CLOSING_BASH = re.compile(r"\btabs\s+rollover\b|\.tooling/session-end/")
WRITING_BASH = re.compile(r">>?|\btee\b|\bsed\s+-i|\bcp\b|\bmv\b")
JOURNAL_PATH = re.compile(r"(?:^|/)journal/|(?:^|/)log\.md$")
JOURNAL_IN_COMMAND = re.compile(r"journal/|log\.md")
WRITE_TOOLS = ("Write", "Edit", "MultiEdit", "NotebookEdit")


def announcement(text: str) -> str | None:
    """文章の中の、 自分の締めを今より後に予告する文 1 つ。 無ければ None。"""
    text = QUOTE.sub("", INLINE_CODE.sub("", FENCE.sub("", text)))
    for raw in SENTENCE_BREAK.split(text):
        sentence = raw.strip().lstrip("-*・ ").strip()
        if not sentence or sentence.startswith(">") or QUESTION_END.search(sentence):
            continue
        for pattern in ANNOUNCE:
            match = pattern.search(sentence)
            if not match:
                continue
            before = sentence[: match.start()]
            if not CONDITION.search(before) and not OTHER_SUBJECT.search(before):
                return sentence
    return None


def content_blocks(row: dict) -> list:
    content = (row.get("message") or {}).get("content")
    return content if isinstance(content, list) else []


def is_turn_start(row: dict) -> bool:
    """操作者の発話・client が送った発話・割り込みで届いた発話。 道具の結果と道具が差し込んだ文は含めない。"""
    if row.get("type") == "attachment":
        return (row.get("attachment") or {}).get("type") == "queued_command"
    if row.get("type") != "user" or row.get("isMeta") or row.get("isSidechain"):
        return False
    content = (row.get("message") or {}).get("content")
    if isinstance(content, str):
        return not content.startswith("Stop hook feedback")
    return any(isinstance(block, dict) and block.get("type") == "text" for block in content or [])


def is_closing_call(block: dict) -> bool:
    """締めに入った跡の道具の呼び出し。"""
    name, call = block.get("name"), block.get("input") or {}
    path = str(call.get("file_path") or call.get("notebook_path") or "")
    if name == "Skill":
        return str(call.get("skill") or "").split(":")[-1] == SESSION_END_SKILL
    if name == "Read":
        return bool(SESSION_END_READ.search(path))
    if name in WRITE_TOOLS:
        return bool(JOURNAL_PATH.search(path))
    if name == "Bash":
        command = str(call.get("command") or "")
        if CLOSING_BASH.search(command):
            return True
        return bool(JOURNAL_IN_COMMAND.search(command) and WRITING_BASH.search(command))
    return False


def last_text(rows: list[dict]) -> str:
    """今の turn の最後の assistant の文章。 無ければ空。"""
    for row in reversed(rows):
        if row.get("type") != "assistant":
            continue
        for block in reversed(content_blocks(row)):
            if isinstance(block, dict) and block.get("type") == "text" and (block.get("text") or "").strip():
                return block["text"]
    return ""


def unkept_announcement(rows: list[dict], last_message: str = "") -> str | None:
    """今の turn の行 (= 古い順) で、 締めると予告して締めに入っていない時の、 予告の文。 そうでなければ None。"""
    said = announcement(last_message.strip() and last_message or last_text(rows))
    if not said:
        return None
    for row in rows:
        if row.get("type") == "assistant" and any(
            isinstance(block, dict) and block.get("type") == "tool_use" and is_closing_call(block)
            for block in content_blocks(row)
        ):
            return None
    return said
