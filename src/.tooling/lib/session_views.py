"""会話の記録 1 本を読み、重さの見方を 3 つ返す: 内訳・失敗と未解決・時系列。

呼ぶのは work/plan_run.py (`session`)。値は記録にある数だけを使い、平滑化も基準取りもしない。取れない値は 0 で埋めず None で返す。
読むのは会話の記録 (`~/.claude*/projects/<agent の folder>/<session id>.jsonl`) の 1 本で、使う欄は次の 4 つ。
- tool の結果: assistant の tool_use (id・name・input) と、user の tool_result (tool_use_id・content) の対
- 失敗の印: tool_result の `is_error`
- 時刻: 各行の `timestamp`
- token の内訳: assistant の `message.usage` の input・output・cache の読み (cache_read)・cache への書き (cache_creation)
応答は 1 つの `message.id` が内容の塊ごとに何行にも分かれて入り、usage は同じ値で繰り返されるので、message id で 1 回だけ数える。
記録は token ごとの内訳を持たないので、tool 結果と文の token は「呼びごとの文脈の増え (実 token)」を、その間に入った塊の文字数の比で分けた値になる。
"""

import json
import os
import re
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

import session_scope
import session_transcript

#: Bash の先頭の語がこれなら、中身を読む命令の結果 (読み物) に数える。Read の tool と並べて「読み物」
READING_COMMANDS = frozenset({"cat", "head", "tail", "less", "more", "bat", "nl"})
READING_TOOLS = frozenset({"Read"})
#: 呼びごとの文脈の増えの中央値 (token)。実測: 階層の持ち物の会話 5 本・254 歩で中央値 1,512 (95 番目の百分位 8,156・最大 12,576)
JUMP_MEDIAN_TOKENS = 1_500
#: 跳ねの倍率。中央値の 10 倍 (1.5 万) は実測の最大を超え、tool 結果 1 本の普通の増えでなく大きな読み込みだけを拾う
JUMP_FACTOR = 10
JUMP_TOKENS = JUMP_MEDIAN_TOKENS * JUMP_FACTOR
#: 失敗の行に出すエラーの頭の長さ (字)
ERROR_HEAD_CHARS = 120
#: 跳ねの場面に出す tool 呼びの対象 (path や命令) の長さ (字)
TARGET_CHARS = 60

CWD_PATTERN = re.compile(rb'"cwd":\s*"([^"]*)"')

LABEL_READING = "読み物 (Read・cat の類の結果)"
LABEL_TOOL = "ほかの tool 結果"
LABEL_TALK = "会話 (発話・差し込み・前の呼びの出力が次の入力になった分)"
LABEL_REREAD = "読み直し (cache の読み)"
LABEL_BASE = "土台 (最初の呼びの入力)"
LABEL_OUTPUT = "出力 (assistant が書いた分)"
LABEL_REWRITE = "作り直し (cache の書き直し。文脈の増えで説明できない分)"


@dataclass
class ToolCall:
    """tool 呼び 1 回。`result_chars` と `is_error` は結果が記録に無い間 None。"""

    call_id: str
    name: str
    target: str
    at: str
    is_reading: bool
    result_chars: int | None = None
    is_error: bool | None = None
    error_head: str = ""


@dataclass
class Call:
    """API の呼び 1 回 (message id 1 つ)。`entered_*_chars` は、この呼びの前に文脈へ入った塊の文字数。"""

    message_id: str
    at: str
    fresh_tokens: int
    read_tokens: int
    output_tokens: int
    tool_ids: list[str] = field(default_factory=list)
    entered_reading_chars: int = 0
    entered_tool_chars: int = 0
    entered_talk_chars: int = 0

    @property
    def input_tokens(self) -> int:
        """文脈の大きさ: input と cache の書き・読みの和。"""
        return self.fresh_tokens + self.read_tokens


@dataclass
class Session:
    path: str
    calls: list[Call]
    tools: dict[str, ToolCall]


@dataclass(frozen=True)
class Failure:
    """失敗した tool 呼び 1 回。"""

    name: str
    at: str
    error_head: str


@dataclass(frozen=True)
class Jump:
    """文脈が直前の呼びより `JUMP_TOKENS` を超えて増えた呼びと、その直前の呼びが出した tool 呼び (= 増えの元)。"""

    at: str
    before_tokens: int
    after_tokens: int
    tools: list[ToolCall]


def find_record(agent_root: str, wanted: str | None) -> str | None:
    """`wanted` (記録の path か session id) の記録の path。無指定なら agent の folder の一番新しい物。当たらなければ None。
    在処の引き方は `lib/session_transcript.py` が持つ。"""
    if wanted and os.path.isfile(wanted):
        return wanted
    path, found_id = session_transcript.find_transcript(Path(agent_root), Path.home(), wanted)
    return str(path) if path is not None and (not wanted or found_id == wanted) else None


def is_owned_by(path: str, agent_root: str, tier: str) -> bool:
    """記録が `tier` の持ち物か (読んでよい境界の中の会話か)。作業 folder (cwd) の列で `lib/session_scope.py` が決める。"""
    return session_scope.belongs_to(record_cwds(Path(path).read_bytes()), Path(agent_root), tier)


def record_cwds(data: bytes) -> set[str]:
    """記録の中身 (bytes) に出てくる作業 folder の集まり。"""
    return {found.decode("utf-8", errors="replace") for found in CWD_PATTERN.findall(data)}


def read_session(path: str) -> Session:
    """記録 1 本を、呼びごとの量と tool 呼びの対に読む。読めない行は飛ばす。"""
    calls: list[Call] = []
    tools: dict[str, ToolCall] = {}
    by_message: dict[str, Call] = {}
    entered = {"reading": 0, "tool": 0, "talk": 0}
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            try:
                row = json.loads(line)
            except ValueError:
                continue
            kind = row.get("type")
            message = row.get("message") or {}
            if kind == "assistant":
                call = by_message.get(message.get("id"))
                if call is None:
                    call = _new_call(message, row.get("timestamp") or "", entered)
                    by_message[message.get("id")] = call
                    calls.append(call)
                    entered = {"reading": 0, "tool": 0, "talk": 0}
                _add_tool_calls(call, message, row.get("timestamp") or "", tools)
            elif kind == "user":
                _add_entered(message.get("content"), tools, entered)
            elif kind == "attachment":
                attachment = row.get("attachment") or {}
                entered["talk"] += sum(len(attachment.get(key) or "") for key in ("content", "stdout") if isinstance(attachment.get(key), str))
    return Session(path, calls, tools)


def breakdown(session: Session) -> list[tuple[str, float]]:
    """会話全体の token (呼びごとの 入力・cache の書き・cache の読み・出力 の和) を `LABEL_*` の 7 つに分ける。7 つの和は全体と同じ。

    増えの分け方: 呼び n の文脈 (input + cache の書き・読み) が直前の呼びより増えた量が、その間に入った物の token になる。
    増えのうち、前の呼びの出力 token は会話に入れ、残りを tool 結果 (読み物・ほか) と発話・差し込みに文字数の比で分ける。
    cache の書きが増えより多い分は作り直しに入れる。"""
    totals = dict.fromkeys((LABEL_READING, LABEL_TOOL, LABEL_TALK, LABEL_REREAD, LABEL_BASE, LABEL_OUTPUT, LABEL_REWRITE), 0.0)
    previous: Call | None = None
    for call in session.calls:
        totals[LABEL_REREAD] += call.read_tokens
        totals[LABEL_OUTPUT] += call.output_tokens
        if previous is None:
            totals[LABEL_BASE] += call.fresh_tokens
        else:
            grown = min(max(call.input_tokens - previous.input_tokens, 0), call.fresh_tokens)
            totals[LABEL_REWRITE] += call.fresh_tokens - grown
            from_output = min(previous.output_tokens, grown)
            totals[LABEL_TALK] += from_output
            _share(grown - from_output, call, totals)
        previous = call
    return list(totals.items())


def failures(session: Session) -> tuple[list[Failure], list[ToolCall]]:
    """失敗した tool 呼び (`is_error` の結果) と、結果が記録に無い tool 呼び。どちらも記録の順。"""
    failed = [Failure(tool.name, tool.at, tool.error_head) for tool in session.tools.values() if tool.is_error]
    unresolved = [tool for tool in session.tools.values() if tool.result_chars is None]
    return failed, unresolved


def jumps(session: Session) -> list[Jump]:
    """文脈が直前の呼びより `JUMP_TOKENS` を超えて増えた呼びを、時刻順に。増えの元は直前の呼びの tool 呼び。"""
    found: list[Jump] = []
    for before, after in zip(session.calls, session.calls[1:]):
        if after.input_tokens - before.input_tokens > JUMP_TOKENS:
            found.append(Jump(after.at, before.input_tokens, after.input_tokens, [session.tools[call_id] for call_id in before.tool_ids]))
    return found


def local_clock(stamp: str) -> str:
    """記録の時刻 (UTC の ISO) をこの機械の `月-日 時:分:秒` に。読めなければ元の文字。"""
    try:
        return datetime.fromisoformat(stamp.replace("Z", "+00:00")).astimezone().strftime("%m-%d %H:%M:%S")
    except ValueError:
        return stamp


def _new_call(message: dict, stamp: str, entered: dict[str, int]) -> Call:
    usage = message.get("usage") or {}
    return Call(
        message_id=message.get("id") or "",
        at=stamp,
        fresh_tokens=(usage.get("input_tokens") or 0) + (usage.get("cache_creation_input_tokens") or 0),
        read_tokens=usage.get("cache_read_input_tokens") or 0,
        output_tokens=usage.get("output_tokens") or 0,
        entered_reading_chars=entered["reading"],
        entered_tool_chars=entered["tool"],
        entered_talk_chars=entered["talk"],
    )


def _add_tool_calls(call: Call, message: dict, stamp: str, tools: dict[str, ToolCall]) -> None:
    for block in message.get("content") or []:
        if block.get("type") != "tool_use" or block.get("id") in tools:
            continue
        name = block.get("name") or ""
        arguments = block.get("input") or {}
        command = arguments.get("command") if isinstance(arguments.get("command"), str) else ""
        target = (arguments.get("file_path") or arguments.get("path") or arguments.get("skill") or command or arguments.get("pattern") or "")
        tools[block["id"]] = ToolCall(block["id"], name, str(target).replace("\n", " ")[:TARGET_CHARS], stamp,
                                      name in READING_TOOLS or (name == "Bash" and _first_word(command) in READING_COMMANDS))
        call.tool_ids.append(block["id"])


def _add_entered(content: object, tools: dict[str, ToolCall], entered: dict[str, int]) -> None:
    """user の行に入った塊 (tool の結果・発話) の文字数を、次の呼びの前に入った物として足し、結果は tool 呼びに結ぶ。"""
    if isinstance(content, str):
        entered["talk"] += len(content)
        return
    for block in content or []:
        if block.get("type") == "tool_result":
            text = _text_of(block.get("content"))
            tool = tools.get(block.get("tool_use_id"))
            if tool is not None:
                tool.result_chars = len(text)
                tool.is_error = bool(block.get("is_error"))
                tool.error_head = _head_line(text) if tool.is_error else ""
            entered["reading" if tool is not None and tool.is_reading else "tool"] += len(text)
        elif block.get("type") == "text":
            entered["talk"] += len(block.get("text") or "")


def _share(tokens: float, call: Call, totals: dict[str, float]) -> None:
    """`tokens` を、この呼びの前に入った 3 種の塊の文字数の比で分ける。文字が 1 つも無ければ会話に入れる。"""
    chars = {LABEL_READING: call.entered_reading_chars, LABEL_TOOL: call.entered_tool_chars, LABEL_TALK: call.entered_talk_chars}
    whole = sum(chars.values())
    if not whole:
        totals[LABEL_TALK] += tokens
        return
    for label, count in chars.items():
        totals[label] += tokens * count / whole


def _text_of(content: object) -> str:
    if isinstance(content, str):
        return content
    return "".join(block.get("text") or "" for block in content or [] if isinstance(block, dict))


def _head_line(text: str) -> str:
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    return (lines[0] if lines else "")[:ERROR_HEAD_CHARS]


def _first_word(command: str) -> str:
    """命令の最初の語。`cd x && cat y` のような頭の cd は飛ばす。"""
    for part in re.split(r"&&|;", command):
        words = part.split()
        if words and words[0] != "cd":
            return os.path.basename(words[0])
    return ""
