"""会話の記録の行から、 この session で触った Deck の行の一覧を作る判定の部品 (= file にも状態にも触らない)。

呼ぶのは `session-end/extract-touched-tasks.py`。 触った行とは次の 2 つで、 道具の返りの中の番号 (= `tabs deck mine` の一覧の印字) は数えない。
- `tabs deck <命令> <番号>` を打った行。 書く命令 (`WRITE_VERBS`) は「書いた」、 読む命令と置き場を作るだけの `work` (`READ_VERBS`) は「読んだ」
- アシスタントの文と操作者の発話に `<帳面>#<番号>` の形で出た行 (= 「読んだ」)

「書いた」行は、 経緯 (`tabs deck log <番号>`) を足したかまで見る。 足したとは、 `tabs deck log` を打った時と、
`tabs deck done` の返りが「置き場の log.md に「済」の 1 件を足しました」の時。 帳面が違っても番号が同じ行は 1 つに数える。
"""

from __future__ import annotations

import re
import sys
from collections.abc import Callable, Iterable, Iterator
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from shell_segments import segments, without_text  # noqa: E402

JAPAN_TIME = timezone(timedelta(hours=9), "JST")
# 行の番号を第 1 引数に取り、 行を書き換える命令
WRITE_VERBS = frozenset({"set", "start", "done", "wait", "todo", "someday", "cancel", "withdraw", "decide", "answer", "actual",
                         "label", "unlabel", "log", "link", "unlink"})
# 経緯の 1 件を求めない命令。 読む命令と、 置き場を作るだけの `work` (= 作っても経緯は `log` が足す)
READ_VERBS = frozenset({"show", "record", "totals", "work"})
# 番号を 2 つ取る命令 (= 結ぶ 2 つの行)
TWO_ROW_VERBS = frozenset({"link", "unlink"})
LOG_VERB = "log"
DONE_VERB = "done"
DONE_LOGGED = "置き場の log.md に「済」の 1 件を足しました"
KIND_WROTE = "書いた"
KIND_READ = "読んだ"
# 命令の前に付いて、 命令の語を変えない包み (= `nice -n N` は別に外す)
WRAPPERS = frozenset({"env", "command", "time"})
# 行の番号ではない `<語>#<数>` (= GitHub の PR と issue の呼び方)
NOT_BOOKS = frozenset({"pr", "prs", "pull", "issue", "issues", "gh", "fix", "fixes", "closes", "merge", "ticket"})

ROW_WORD = re.compile(r"^(?:(?P<book>[A-Za-z][\w-]*)#)?(?P<number>\d+)$")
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


def _command_words(words: list[str]) -> list[str]:
    """段の語から、 前の `名前=値` と `nice -n N`・`env`・`command` の包みを除いた、 命令の語。"""
    rest = list(words)
    while rest:
        if "=" in rest[0] and not rest[0].startswith("-"):
            rest = rest[1:]
        elif rest[0] == "nice" and rest[1:2] == ["-n"]:
            rest = rest[3:]
        elif rest[0] in WRAPPERS:
            rest = rest[1:]
        else:
            break
    return rest


def _arguments(words: list[str]) -> list[str]:
    """命令の引数のうち、 `--<名前> <値>` の組を除いた物 (= 行の番号と、 `link` の種類の語)。"""
    plain: list[str] = []
    skipping = False
    for word in words:
        if word.startswith("--"):
            skipping = "=" not in word
        elif skipping:
            skipping = False
        else:
            plain.append(word)
    return plain


def deck_commands(command: str) -> Iterator[tuple[str, list[int], list[str]]]:
    """Bash の命令の文字から、 `tabs deck` の命令ごとに (命令, 行の番号, 帳面) を出す。 命令は `shell_segments` が引用符と heredoc を
    読んで割った段の頭の語だけで、 引用符の中の台本と文章の中の語は命令に数えない。 番号は最初の引数 (`link` は 3 つ目も) だけを読む。
    番号を取らない命令と、 番号の無い呼びは出さない。"""
    for words in segments(without_text(command)):
        head = _command_words(words)
        if head[:2] != ["tabs", "deck"] or len(head) < 3:
            continue
        verb = head[2]
        if verb not in WRITE_VERBS and verb not in READ_VERBS:
            continue
        plain = _arguments(head[3:])
        positions = (0, 2) if verb in TWO_ROW_VERBS else (0,)
        books = [word.split("=", 1)[1] for word in head[3:] if word.startswith("--book=")]
        books += [head[3:][index + 1] for index, word in enumerate(head[3:]) if word == "--book" and index + 1 < len(head[3:])]
        numbers: list[int] = []
        for position in positions:
            matched = ROW_WORD.fullmatch(plain[position]) if position < len(plain) else None
            if matched is None:
                break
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
