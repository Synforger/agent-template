#!/usr/bin/env python3
"""頭のタブ (= 子でないタブ) が自分で打った読む・探す・試験の呼びを見分け、 週の 1 行と turn の 1 行にする判定の部品 (= file にも状態にも触らない)。

呼ぶのは `startup/parent_hands_line.py` (= 起動の検査の週の行。 記録の読みは `parent_hands_store.py`) と
`hooks/tool_time_line.py` (= 1 つの turn の中で `HAND_LIMIT` 回目に届いた呼びに返す 1 行。 状態の読み書きは `turn_hands_store.py`)。
見分けの表はこの 1 か所で、 週の行と turn の行が同じ物を数える。

- 読む = Read と、 Bash の最初の命令 (= `cd` の後) が cat・sed (`-i` の無い物)・head・tail・wc・ls・awk・jq・git log/diff/show/status/blame など
- 探す = Grep・Glob と、 Bash の最初の命令が grep・rg・find・fd・git grep
- 試験 = Bash のどこかの段が試験か build (= `test_time.TEST_HEADS`・`BUILD_HEADS`・`bash tests/…`)
- 子に渡した単位 = Bash のどこかの段の頭が `tabs new`

turn は会話の記録の user の行の `promptId` (= hook の入力の `prompt_id` と同じ値) で割る。 会話の最初の turn と、
`<session-rollover phase="start">` で始まる turn は起動 (= 決まりで頭が読む turn) なので、 届いた turn に数えず、 1 行も出さない。
`HAND_LIMIT` は器の頭の会話の起動を除いた turn の分布で、 届く turn が 2.0〜2.8%・その turn が呼び全体の 24〜29% を持つ値
(= 2 回測った。 27 会話の 746 turn と、 直近 7 日の 1,679 turn。 起動の turn は 31 本のうち 19 本が届く)。
試験は tests/test-parent-hands.sh。
"""

from __future__ import annotations

import os
from collections.abc import Iterable
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any

from shell_segments import segments, without_text
from test_time import TEST_HEADS, command_words

#: 1 つの turn で頭が自分で打った読む・探す・試験の呼びがこの数に届いた呼びに、 1 回だけ 1 行を返す
HAND_LIMIT = 12
WINDOW_DAYS = 7
KIND_READ, KIND_SEARCH, KIND_TEST = "read", "search", "test"
KINDS = (KIND_READ, KIND_SEARCH, KIND_TEST)
KIND_LABELS = {KIND_READ: "読む", KIND_SEARCH: "探す", KIND_TEST: "試験"}
ROLLOVER_START = '<session-rollover phase="start"'

READ_TOOLS = frozenset(("Read", "NotebookRead"))
SEARCH_TOOLS = frozenset(("Grep", "Glob"))
READ_HEADS = frozenset(("cat", "sed", "head", "tail", "wc", "ls", "tree", "stat", "awk", "jq", "nl", "less", "diff", "file"))
SEARCH_HEADS = frozenset(("grep", "rg", "find", "fd", "ag"))
GIT_READS = frozenset(("log", "diff", "show", "status", "blame", "ls-files"))
GIT_SEARCHES = frozenset(("grep",))
GIT_OPTIONS_WITH_VALUE = frozenset(("-C", "-c", "--git-dir", "--work-tree"))
#: 前に立って、 読む・探すの見分けを後ろの段に譲る段の頭
LEADING_HEADS = frozenset(("cd", "pushd", "export", "set", "source", "."))
SED_WRITE_FLAGS = ("-i", "--in-place")
#: 試験の外で、 build を流す段の頭の字句の並び
BUILD_HEADS = (
    ("make",), ("cargo", "build"), ("go", "build"), ("swift", "build"), ("swift", "test"), ("xcodebuild",),
    ("npm", "run", "build"), ("pnpm", "build"), ("pnpm", "run", "build"), ("yarn", "build"), ("task", "build"),
    ("uv", "build"), ("tsc",), ("vite", "build"),
)
SHELL_RUNNERS = frozenset(("bash", "sh", "zsh"))
TEST_SCRIPT_MARKS = ("tests/", "test-", "test_")
CHILD_OPEN = ("tabs", "new")


@dataclass
class TurnHands:
    """turn 1 つの中の、 頭の呼びの数。 `is_startup` は会話の最初の turn と入れ替えの起動の turn。"""

    counts: dict[str, int] = field(default_factory=dict)
    calls: int = 0
    child_units: int = 0
    is_startup: bool = False

    @property
    def hands(self) -> int:
        """読む・探す・試験の呼びの計。"""
        return sum(self.counts.values())


@dataclass
class TurnState:
    """hook が session ごとに持つ、 今の turn の数。 `first_prompt` は会話の最初の turn (= 数えない turn)。"""

    first_prompt: str
    prompt: str
    counts: dict[str, int] = field(default_factory=dict)
    is_shown: bool = False


def hand_kind(tool_name: str, tool_input: Any) -> str | None:
    """道具の呼び 1 回の種類 (= `KIND_READ`・`KIND_SEARCH`・`KIND_TEST`)。 どれでもなければ None。"""
    if tool_name in READ_TOOLS:
        return KIND_READ
    if tool_name in SEARCH_TOOLS:
        return KIND_SEARCH
    if tool_name != "Bash" or not isinstance(tool_input, dict):
        return None
    steps = _steps(str(tool_input.get("command") or ""))
    if any(_is_test(words) for words in steps):
        return KIND_TEST
    for words in steps:
        if os.path.basename(words[0]) in LEADING_HEADS:
            continue
        return _read_kind(words)
    return None


def opens_child(tool_name: str, tool_input: Any) -> bool:
    """子のタブを立てた呼びか (= Bash のどこかの段の頭が `tabs new`)。"""
    if tool_name != "Bash" or not isinstance(tool_input, dict):
        return False
    return any(_head(words)[: len(CHILD_OPEN)] == CHILD_OPEN for words in _steps(str(tool_input.get("command") or "")))


def split_turns(rows: Iterable[dict[str, Any]], since: datetime) -> list[TurnHands]:
    """会話の記録の行を turn に割り、 turn ごとに `since` から後の頭の呼びを数える (= 呼びの無い turn も 1 つに数える)。

    turn の境目は user の行の `promptId` が変わった所。 `promptId` の無い記録では、 道具の結果でも meta でもない user の行。"""
    turns: list[TurnHands] = []
    prompt: str | None = None
    for row in rows:
        if row.get("isSidechain"):
            continue
        if row.get("type") == "user":
            row_prompt = row.get("promptId")
            starts = row_prompt != prompt if row_prompt else _is_prompt_row(row)
            if starts:
                prompt = row_prompt
                turns.append(TurnHands(is_startup=not turns or _first_text(row).lstrip().startswith(ROLLOVER_START)))
        elif row.get("type") == "assistant" and turns and _is_since(row.get("timestamp"), since):
            for block in (row.get("message") or {}).get("content") or []:
                if isinstance(block, dict) and block.get("type") == "tool_use":
                    _count(turns[-1], str(block.get("name") or ""), block.get("input"))
    return turns


def week_line(tier: str, turns: list[TurnHands], *, limit: int = HAND_LIMIT) -> str:
    """起動の検査の 1 行。 呼びの割合と子に渡した単位の数と、 起動の外で `limit` に届いた turn の数とその呼びの数。"""
    calls = sum(turn.calls for turn in turns)
    totals = {kind: sum(turn.counts.get(kind, 0) for turn in turns) for kind in KINDS}
    hands = sum(totals.values())
    share = f"{round(hands * 100 / calls)}%" if calls else "none"
    kinds = " ".join(f"{kind} {totals[kind]}" for kind in KINDS)
    over = [turn for turn in turns if not turn.is_startup and turn.hands >= limit]
    return (f"parent_hands: {tier} {WINDOW_DAYS}d head read/search/test {hands} of {calls} calls ({share}; {kinds})"
            f" / child units {sum(turn.child_units for turn in turns)}"
            f" / turns at {limit}+ {len(over)} ({sum(turn.hands for turn in over)} calls)")


def advanced(state: TurnState | None, prompt: str, kind: str, *, first_prompt: str | None = None,
             limit: int = HAND_LIMIT) -> tuple[TurnState, str | None]:
    """hook の状態に呼び 1 回を足した状態と、 返す 1 行 (= この呼びで `limit` に届いた最初の 1 回だけ。 起動の turn では出さない)。

    `first_prompt` は会話の記録の最初の turn (= 状態の無い時だけ使う)。 分からない時は、 状態を作った turn を最初の turn とする。"""
    if state is None:
        state = TurnState(first_prompt=first_prompt or prompt, prompt=prompt)
    elif state.prompt != prompt:
        state = TurnState(first_prompt=state.first_prompt, prompt=prompt)
    state.counts[kind] = state.counts.get(kind, 0) + 1
    if state.is_shown or prompt == state.first_prompt or sum(state.counts.values()) < limit:
        return state, None
    state.is_shown = True
    return state, notice(state.counts)


def notice(counts: dict[str, int]) -> str:
    """turn の 1 行 (= `[hands] 12 (読む 10・試験 2)`)。 0 の種類は書かない。"""
    parts = "・".join(f"{KIND_LABELS[kind]} {counts[kind]}" for kind in KINDS if counts.get(kind))
    return f"[hands] {sum(counts.values())} ({parts})"


def _steps(command: str) -> list[list[str]]:
    found = (command_words(words) for words in segments(without_text(command)))
    return [words for words in found if words]


def _head(words: list[str]) -> tuple[str, ...]:
    """段の頭の字句 (= 命令の名前は basename、 `-` で始まる旗は飛ばす)。"""
    return (os.path.basename(words[0]), *(word for word in words[1:] if not word.startswith("-")))


def _is_test(words: list[str]) -> bool:
    head = _head(words)
    # 旗を飛ばした並びと、 旗を残した並び (= `python3 -m pytest`) の両方で当てる
    whole = (head[0], *words[1:])
    if any(found[: len(prefix)] == prefix for prefix in (*TEST_HEADS, *BUILD_HEADS) for found in (head, whole)):
        return True
    return head[0] in SHELL_RUNNERS and len(head) > 1 and any(mark in head[1] for mark in TEST_SCRIPT_MARKS)


def _read_kind(words: list[str]) -> str | None:
    name = os.path.basename(words[0])
    if name in SEARCH_HEADS:
        return KIND_SEARCH
    if name == "sed" and any(word.startswith(SED_WRITE_FLAGS) for word in words[1:]):
        return None
    if name in READ_HEADS:
        return KIND_READ
    if name == "git":
        sub = _git_subcommand(words[1:])
        if sub in GIT_READS:
            return KIND_READ
        if sub in GIT_SEARCHES:
            return KIND_SEARCH
    return None


def _git_subcommand(words: list[str]) -> str | None:
    rest = list(words)
    while rest:
        word = rest.pop(0)
        if word in GIT_OPTIONS_WITH_VALUE:
            rest = rest[1:]
        elif not word.startswith("-"):
            return word
    return None


def _count(turn: TurnHands, name: str, tool_input: Any) -> None:
    turn.calls += 1
    kind = hand_kind(name, tool_input)
    if kind:
        turn.counts[kind] = turn.counts.get(kind, 0) + 1
    if opens_child(name, tool_input):
        turn.child_units += 1


def _is_prompt_row(row: dict[str, Any]) -> bool:
    """`promptId` の無い記録で、 turn を始める user の行か (= 道具の結果でも meta でもない)。"""
    if row.get("isMeta"):
        return False
    content = (row.get("message") or {}).get("content")
    return not (isinstance(content, list) and any(isinstance(block, dict) and block.get("type") == "tool_result" for block in content))


def _first_text(row: dict[str, Any]) -> str:
    content = (row.get("message") or {}).get("content")
    if isinstance(content, str):
        return content
    for block in content or []:
        if isinstance(block, dict) and block.get("type") == "text":
            return str(block.get("text") or "")
    return ""


def _is_since(timestamp: Any, since: datetime) -> bool:
    try:
        return datetime.fromisoformat(str(timestamp).replace("Z", "+00:00")) >= since
    except ValueError:
        return False
