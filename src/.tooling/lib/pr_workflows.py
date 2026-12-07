#!/usr/bin/env python3
"""workflow の本文から、 PR の先頭の commit に検査を作るかを読む判定 (= 本文の文字列だけを見る。 下の入口だけが file を読む)。

呼ぶのは `work/pr-land.sh` (= 検査を作る workflow が 1 本も無い PR の、 来ない検査を待たないため)。 検査を作るのは次の 2 つ。
- `on:` に `pull_request` か `pull_request_target` が在り、 その `branches` / `branches-ignore` が PR の base を通す
- `on:` に `push` が在り、 その `branches` / `branches-ignore` が PR の head の branch を通す (= `tags` だけを絞った push は
  branch への push では走らない)
`on:` は文字列・並び・map の 3 つの書き方を読み、 pattern は GitHub の書き方 (`*`・`**`・`?`・`+`・`[]`・先頭の `!`) で当てる。
`paths` と `types` の絞りは見ず、 走ると数える。
YAML の全部は読まず、 依存を足さない自前の読み手で `on:` の値だけを読む。 読めない形 (= アンカー・別名・タグ・複数の文書・
`|` `>` の文の塊・JSON の形の文書・読めない pattern) は「走る」 と数える。 空待ちは遅いだけだが、 走る検査を待たずに merge すると
赤のまま入るためだ。 試験は tests/test-pr-land.sh。

  python3 .tooling/lib/pr_workflows.py --base <base の branch> --head <head の branch> <workflow の file>...
      (= 検査を作る本数を 1 行。 読めない file も作ると数える)

判定の file に入口を同居させるのは、 呼ぶのが shell 1 本で、 入口は渡された file を読んで数えるだけのため。
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

PULL_REQUEST_EVENTS = ("pull_request", "pull_request_target")
BRANCH_FILTERS = ("branches", "branches-ignore")
TAG_FILTERS = ("tags", "tags-ignore")
ON_LINE = re.compile(r"""^(?:on|"on"|'on')\s*:(?:\s+(?P<rest>.*))?$""")
PAIR = re.compile(r"""^(?P<key>"[^"]*"|'[^']*'|[^\s#'"{\[\]},&*!|>%@`?-][^:]*?|-[^\s:][^:]*?)\s*:(?:\s+(?P<rest>.*))?$""")
UNREADABLE_STARTS = tuple("&*!|>%@`")   # アンカー・別名・タグ・文の塊・予約の印
NULLS = ("", "~", "null", "Null", "NULL")
QUOTE_OPENERS = " \t:[{,-"


class Unreadable(ValueError):
    """この読み手が読めない形。 呼ぶ側は「走る」 と数える。"""


def makes_pr_checks(text: str, *, base: str, head: str) -> bool:
    """workflow の本文が、 base への pull request か head の branch への push で走るか (= 読めない形は走ると答える)。"""
    try:
        events = _events(_load_on(text))
        by_pull_request = any(
            event in events and _passes_branch(events[event], base) for event in PULL_REQUEST_EVENTS
        )
        return by_pull_request or ("push" in events and _push_passes_branch(events["push"], head))
    except Unreadable:
        return True


def count_making_checks(texts: list[str | None], *, base: str, head: str) -> int:
    """本文の並びのうち、 PR の先頭に検査を作る本数 (= 読めなかった file の `None` も作ると数える)。"""
    return sum(1 for text in texts if text is None or makes_pr_checks(text, base=base, head=head))


def _events(on: object) -> dict[str, object]:
    """`on:` の値を、 event の名前 → その設定の map にする (= 文字列・並び・map の 3 つの書き方)。"""
    if on is None:
        return {}
    if isinstance(on, str):
        return {on: None}
    if isinstance(on, list) and all(isinstance(event, str) for event in on):
        return dict.fromkeys(on)
    if isinstance(on, dict):
        return on
    raise Unreadable("on")


def _push_passes_branch(config: object, head: str) -> bool:
    """push の設定が head の branch への push を通すか (= tags だけを絞った push は branch では走らない)。"""
    if isinstance(config, dict) and not any(key in config for key in BRANCH_FILTERS):
        if any(key in config for key in TAG_FILTERS):
            return False
    if not head and isinstance(config, dict) and any(key in config for key in BRANCH_FILTERS):
        raise Unreadable("no head branch")
    return _passes_branch(config, head)


def _passes_branch(config: object, branch: str) -> bool:
    """event の設定の `branches` / `branches-ignore` が branch を通すか。"""
    if config is None:
        return True
    if not isinstance(config, dict):
        raise Unreadable("event config")
    branches, ignored = config.get("branches"), config.get("branches-ignore")
    if branches is not None and ignored is not None:
        raise Unreadable("branches and branches-ignore")
    if branches is not None:
        # 後に書いた pattern が勝つ (= `!` は前の一致を打ち消す)
        passes = False
        for pattern in _patterns(branches):
            if pattern.startswith("!"):
                passes = passes and not _matches(pattern[1:], branch)
            else:
                passes = passes or _matches(pattern, branch)
        return passes
    if ignored is not None:
        patterns = _patterns(ignored)
        if any(pattern.startswith("!") for pattern in patterns):
            raise Unreadable("! in branches-ignore")
        return not any(_matches(pattern, branch) for pattern in patterns)
    return True


def _patterns(value: object) -> list[str]:
    """branches の値を pattern の並びにする。"""
    if isinstance(value, str):
        return [value]
    if isinstance(value, list) and all(isinstance(pattern, str) for pattern in value):
        return value
    raise Unreadable("branch patterns")


def _matches(pattern: str, name: str) -> bool:
    """GitHub の branch の pattern が name に当たるか (= `*` は `/` を越えず、 `**` は越える)。"""
    regex = ""
    index = 0
    while index < len(pattern):
        char = pattern[index]
        if pattern.startswith("**", index):
            regex += ".*"
            index += 2
            continue
        if char == "*":
            regex += "[^/]*"
        elif char in "?+":
            if not regex:
                raise Unreadable("pattern")
            regex += char
        elif char == "[":
            end = pattern.find("]", index + 1)
            if end < 0:
                raise Unreadable("pattern")
            regex += pattern[index:end + 1]
            index = end
        elif char == "\\" and index + 1 < len(pattern):
            index += 1
            regex += re.escape(pattern[index])
        else:
            regex += re.escape(char)
        index += 1
    try:
        return re.fullmatch(regex, name) is not None
    except re.error as error:
        raise Unreadable("pattern") from error


def _load_on(text: str) -> object:
    """本文の一番上の `on:` の値 (= `on:` が無ければ None)。"""
    lines = [_without_comment(line).rstrip() for line in text.lstrip("\ufeff").splitlines()]
    has_content = False
    for line in lines:
        if line == "---" or line.startswith("--- ") or line == "...":
            if has_content:
                raise Unreadable("several documents")
            continue
        if not line.strip():
            continue
        if not has_content and (line[0] in " \t[{" or line.startswith("%")):
            raise Unreadable("document shape")
        has_content = True
    found = [index for index, line in enumerate(lines) if ON_LINE.match(line)]
    if not found:
        return None
    if len(found) > 1:
        raise Unreadable("several on")
    start = found[0]
    rest = (ON_LINE.match(lines[start]).group("rest") or "").strip()
    items: list[tuple[int, str]] = []
    flush_sequence = False   # `on:` の下の並びは 0 桁目から書いてもよい (= `on:` の次の行が `- push`)
    for line in lines[start + 1:]:
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip(" "))
        if indent == 0:
            is_item = line == "-" or line.startswith("- ")
            if rest or not is_item or (items and not flush_sequence):
                break
            flush_sequence = True
        if line[indent] == "\t":
            raise Unreadable("tab indent")
        items.append((indent, line[indent:]))
    if rest:
        value, used = _inline(rest, items, 0)
        if used != len(items):
            raise Unreadable("lines after on value")
        return value
    if not items:
        return None
    value, used = _node(items, 0, items[0][0])
    if used != len(items):
        raise Unreadable("block shape")
    return value


def _node(items: list[tuple[int, str]], position: int, indent: int) -> tuple[object, int]:
    """indent の段に始まる塊 (= 並び・map・1 行の値) と、 読み終えた次の位置。"""
    content = items[position][1]
    if content == "-" or content.startswith("- "):
        return _sequence(items, position, indent)
    if PAIR.match(content):
        return _mapping(items, position, indent)
    value, position = _inline(content, items, position + 1)
    if position < len(items) and items[position][0] > indent:
        raise Unreadable("multi-line scalar")
    return value, position


def _sequence(items: list[tuple[int, str]], position: int, indent: int) -> tuple[list[object], int]:
    """`- ` で並ぶ塊。 `- key: value` は、 key の桁に始まる map として読む。"""
    values: list[object] = []
    while position < len(items) and items[position][0] == indent:
        content = items[position][1]
        if not (content == "-" or content.startswith("- ")):
            break
        rest = content[1:].lstrip(" ")
        if rest:
            column = indent + len(content) - len(rest)
            items[position] = (column, rest)
            value, position = _node(items, position, column)
        else:
            position += 1
            value = None
            if position < len(items) and items[position][0] > indent:
                value, position = _node(items, position, items[position][0])
        values.append(value)
    return values, position


def _mapping(items: list[tuple[int, str]], position: int, indent: int) -> tuple[dict[str, object], int]:
    """`key: value` で並ぶ塊。"""
    values: dict[str, object] = {}
    while position < len(items) and items[position][0] == indent:
        match = PAIR.match(items[position][1])
        if not match:
            break
        key = _scalar(match.group("key"))
        if not isinstance(key, str) or key in values:
            raise Unreadable("key")
        rest = (match.group("rest") or "").strip()
        position += 1
        if rest:
            value, position = _inline(rest, items, position, deeper_than=indent)
        elif position < len(items) and items[position][0] > indent:
            value, position = _node(items, position, items[position][0])
        elif position < len(items) and items[position][0] == indent and items[position][1].startswith("- "):
            value, position = _sequence(items, position, indent)
        else:
            value = None
        values[key] = value
    return values, position


def _inline(text: str, items: list[tuple[int, str]], position: int, *, deeper_than: int = -1) -> tuple[object, int]:
    """1 行に書かれた値 (= `[`・`{` の書き方は閉じるまで次の行を足す) と、 読み終えた次の位置。"""
    if text[0] not in "[{":
        return _scalar(text), position
    while not _balanced(text):
        if position >= len(items) or items[position][0] <= deeper_than:
            raise Unreadable("open flow")
        text += " " + items[position][1]
        position += 1
    return _FlowReader(text).read(), position


def _balanced(text: str) -> bool:
    """`[` `{` が全部閉じているか (= 引用の中は数えない)。"""
    depth = 0
    quote = ""
    for char in text:
        if quote:
            quote = "" if char == quote else quote
        elif char in "\"'":
            quote = char
        elif char in "[{":
            depth += 1
        elif char in "]}":
            depth -= 1
    return depth <= 0


def _scalar(text: str) -> object:
    """1 つの値 (= 引用は外し、 空と null は None。 アンカー・別名・タグ・文の塊は読めない)。"""
    text = text.strip()
    if text.startswith('"'):
        if len(text) < 2 or not text.endswith('"'):
            raise Unreadable("quote")
        try:
            return json.loads(text)
        except ValueError as error:
            raise Unreadable("quote") from error
    if text.startswith("'"):
        if len(text) < 2 or not text.endswith("'"):
            raise Unreadable("quote")
        return text[1:-1].replace("''", "'")
    if text.startswith(UNREADABLE_STARTS):
        raise Unreadable("scalar")
    return None if text in NULLS else text


def _without_comment(line: str) -> str:
    """行から `#` の注釈を除く (= 引用の中と、 語の途中の `#` は残す)。"""
    quote = ""
    for index, char in enumerate(line):
        if quote:
            if char == quote:
                quote = ""
        elif char in "\"'" and (index == 0 or line[index - 1] in QUOTE_OPENERS):
            quote = char
        elif char == "#" and (index == 0 or line[index - 1] in " \t"):
            return line[:index]
    return line


class _FlowReader:
    """`[a, b]`・`{a: b}` の書き方を読む。"""

    def __init__(self, text: str) -> None:
        self.text = text
        self.position = 0

    def read(self) -> object:
        """全体を 1 つの値として読む (= 後ろに残りが在れば読めない)。"""
        value = self._value()
        self._skip_spaces()
        if self.position != len(self.text):
            raise Unreadable("after flow")
        return value

    def _value(self) -> object:
        self._skip_spaces()
        char = self._peek()
        if char == "[":
            return self._list()
        if char == "{":
            return self._map()
        return self._scalar(stops=",]}")

    def _list(self) -> list[object]:
        self.position += 1
        values: list[object] = []
        while True:
            self._skip_spaces()
            if self._peek() == "]":
                self.position += 1
                return values
            values.append(self._value())
            self._after_entry("]")

    def _map(self) -> dict[str, object]:
        self.position += 1
        values: dict[str, object] = {}
        while True:
            self._skip_spaces()
            if self._peek() == "}":
                self.position += 1
                return values
            key = self._scalar(stops=":,}")
            if not isinstance(key, str) or key in values:
                raise Unreadable("flow key")
            self._skip_spaces()
            value = None
            if self._peek() == ":":
                self.position += 1
                value = self._value()
            values[key] = value
            self._after_entry("}")

    def _after_entry(self, closer: str) -> None:
        self._skip_spaces()
        char = self._peek()
        if char == ",":
            self.position += 1
        elif char != closer:
            raise Unreadable("flow separator")

    def _scalar(self, *, stops: str) -> object:
        self._skip_spaces()
        start = self.position
        char = self._peek()
        if char in "\"'":
            end = self.text.find(char, start + 1)
            while char == "'" and end >= 0 and self.text.startswith("''", end):
                end = self.text.find(char, end + 2)
            if end < 0:
                raise Unreadable("flow quote")
            self.position = end + 1
            return _scalar(self.text[start:end + 1])
        while self.position < len(self.text) and self.text[self.position] not in stops:
            self.position += 1
        if self.position == start and char not in stops:
            raise Unreadable("flow scalar")
        return _scalar(self.text[start:self.position])

    def _skip_spaces(self) -> None:
        while self.position < len(self.text) and self.text[self.position] in " \t":
            self.position += 1

    def _peek(self) -> str:
        if self.position >= len(self.text):
            raise Unreadable("flow end")
        return self.text[self.position]


def _read(path: str) -> str | None:
    """file の本文 (= 読めなければ None)。"""
    try:
        return Path(path).read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        return None


def main(argv: list[str]) -> int:
    """渡された workflow の file のうち、 PR の先頭に検査を作る本数を 1 行出す。"""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--base", required=True, help="the branch the pull request goes to")
    parser.add_argument("--head", default="", help="the branch the pull request comes from")
    parser.add_argument("files", nargs="*", help="workflow files read from the base")
    arguments = parser.parse_args(argv)
    texts = [_read(path) for path in arguments.files]
    print(count_making_checks(texts, base=arguments.base, head=arguments.head))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
