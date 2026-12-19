"""会話の記録の行から、 この session で触った Deck の行の一覧を作る判定の部品 (= file にも状態にも触らない)。

呼ぶのは `session-end/extract-touched-tasks.py`。 触った行とは次の 2 つで、 道具の返りの中の番号 (= `tabs deck mine` の一覧の印字) は数えない。
- `tabs deck <命令> <番号>` を打った行。 書く命令 (`WRITE_VERBS`) は「書いた」、 読む命令 (`READ_VERBS`) は「読んだ」
- アシスタントの文と操作者の発話に `<帳面>#<番号>` の形で出た行 (= 「読んだ」)

「書いた」行は、 経緯 (`tabs deck log <番号>`) を足したかまで見る。 足したとは、 `tabs deck log` を打った時と、
`tabs deck done` の返りが「置き場の log.md に「済」の 1 件を足しました」の時。 帳面が違っても番号が同じ行は 1 つに数える。
"""

from __future__ import annotations

import re
from collections.abc import Callable, Iterable, Iterator
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone

JAPAN_TIME = timezone(timedelta(hours=9), "JST")
# 行の番号を第 1 引数に取り、 行を書き換える命令
WRITE_VERBS = frozenset({"set", "start", "done", "wait", "todo", "someday", "cancel", "withdraw", "decide", "answer", "actual",
                         "label", "unlabel", "work", "log", "link", "unlink"})
READ_VERBS = frozenset({"show", "record", "totals"})
# 番号を 2 つ取る命令 (= 結ぶ 2 つの行)
TWO_ROW_VERBS = frozenset({"link", "unlink"})
LOG_VERB = "log"
DONE_VERB = "done"
DONE_LOGGED = "置き場の log.md に「済」の 1 件を足しました"
KIND_WROTE = "書いた"
KIND_READ = "読んだ"
# 行の番号ではない `<語>#<数>` (= GitHub の PR と issue の呼び方)
NOT_BOOKS = frozenset({"pr", "prs", "pull", "issue", "issues", "gh", "fix", "fixes", "closes", "merge", "ticket"})

COMMAND = re.compile(r"\btabs\s+deck\s+(?P<verb>[a-z-]+)(?P<rest>[^;&|\n]*)")
ROW_WORD = re.compile(r"^(?:(?P<book>[A-Za-z][\w-]*)#)?(?P<number>\d+)$")
BOOK_OPTION = re.compile(r"--book[ =](?P<book>\S+)")
MENTION = re.compile(r"(?<![\w#/.-])(?P<book>[A-Za-z][\w-]*)#(?P<number>\d+)\b")


@dataclass
class TouchedRow:
    """触った 1 つの行。 `at` は最後に触った時刻 (= 記録の時刻)、 `verbs` は打った命令、 `books` は名前の出た帳面。"""

    number: int
    kinds: set[str] = field(default_factory=set)
    verbs: list[str] = field(default_factory=list)
    books: list[str] = field(default_factory=list)
    mentions: int = 0
    is_logged: bool = False
    at: datetime | None = None

    @property
    def kind(self) -> str:
        """書いた行は「書いた」、 そうでなければ「読んだ」。"""
        return KIND_WROTE if KIND_WROTE in self.kinds else KIND_READ

    @property
    def label(self) -> str:
        """`<帳面>#<番号>` (= 帳面が出ていなければ `#<番号>`)。"""
        return f"{self.books[0] if self.books else ''}#{self.number}"


def row_time(row: dict) -> datetime | None:
    """記録の行の時刻 (= 日本時間)。 読めなければ None。"""
    stamp = row.get("timestamp")
    try:
        return datetime.fromisoformat(stamp.replace("Z", "+00:00")).astimezone(JAPAN_TIME) if isinstance(stamp, str) else None
    except ValueError:
        return None


def _blocks(row: dict) -> list[dict]:
    content = (row.get("message") or {}).get("content")
    return [block for block in content if isinstance(block, dict)] if isinstance(content, list) else []


def deck_commands(command: str) -> Iterator[tuple[str, list[int], list[str]]]:
    """Bash の命令の文字から、 `tabs deck` の命令ごとに (命令, 行の番号, 帳面) を出す。 番号を取らない命令と、 番号の無い呼びは出さない。"""
    for found in COMMAND.finditer(command):
        verb = found["verb"]
        if verb not in WRITE_VERBS and verb not in READ_VERBS:
            continue
        words = [word for word in found["rest"].split() if not word.startswith("-")]
        words = [word for word in words if ROW_WORD.fullmatch(word)][: 2 if verb in TWO_ROW_VERBS else 1]
        books = [m["book"] for m in BOOK_OPTION.finditer(found["rest"])]
        numbers: list[int] = []
        for word in words:
            matched = ROW_WORD.fullmatch(word)
            numbers.append(int(matched["number"]))
            if matched["book"]:
                books.append(matched["book"])
        if numbers:
            yield verb, numbers, books


def mentions(text: str) -> Iterator[tuple[str, int]]:
    """文に出た `<帳面>#<番号>` を (帳面, 番号) で出す。 PR と issue の呼び方は除く。"""
    for found in MENTION.finditer(text):
        if found["book"].lower() not in NOT_BOOKS:
            yield found["book"], int(found["number"])


def _touch(rows: dict[int, TouchedRow], number: int, books: Iterable[str], at: datetime | None) -> TouchedRow:
    row = rows.setdefault(number, TouchedRow(number))
    row.books += [book for book in books if book not in row.books]
    if at is not None and (row.at is None or at > row.at):
        row.at = at
    return row


def _result_text(block: dict) -> str:
    content = block.get("content")
    if isinstance(content, list):
        return "\n".join(part.get("text", "") for part in content if isinstance(part, dict))
    return content if isinstance(content, str) else ""


def touched_rows(records: Iterable[dict], utterance: Callable[[dict], str | None]) -> list[TouchedRow]:
    """会話の記録の行から触った行を出す。 最後に触った順。 `utterance` は行が操作者の発話ならその文字を返す関数。"""
    rows: dict[int, TouchedRow] = {}
    pending: dict[str, list[int]] = {}
    for record in records:
        at = row_time(record)
        said = utterance(record)
        if said is not None:
            for book, number in mentions(said):
                _touch(rows, number, [book], at).mentions += 1
        if record.get("type") == "user":
            for block in _blocks(record):
                if block.get("type") == "tool_result" and DONE_LOGGED in _result_text(block):
                    for number in pending.get(block.get("tool_use_id", ""), []):
                        rows[number].is_logged = True
        if record.get("type") != "assistant":
            continue
        for block in _blocks(record):
            if block.get("type") == "text":
                for book, number in mentions(block.get("text", "")):
                    _touch(rows, number, [book], at).mentions += 1
            elif block.get("type") == "tool_use" and isinstance((command := (block.get("input") or {}).get("command")), str):
                for verb, numbers, books in deck_commands(command):
                    for number in numbers:
                        row = _touch(rows, number, books, at)
                        row.verbs.append(verb)
                        row.kinds.add(KIND_WROTE if verb in WRITE_VERBS else KIND_READ)
                        row.is_logged = row.is_logged or verb == LOG_VERB
                        if verb == DONE_VERB:
                            pending.setdefault(block.get("id", ""), []).append(number)
    return sorted(rows.values(), key=lambda row: (row.at is None, row.at))


def unlogged(rows: Iterable[TouchedRow], excepted: Iterable[int] = ()) -> list[TouchedRow]:
    """経緯を足していない「書いた」行 (= 締めが赤にする物)。 `excepted` の番号は除く。"""
    skipped = set(excepted)
    return [row for row in rows if row.kind == KIND_WROTE and not row.is_logged and row.number not in skipped]
