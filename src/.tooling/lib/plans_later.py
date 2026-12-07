"""先の事 (今はやらない仕事) の読み方。計画の頭書きと、階層の `plans/later.md` の行から、着手の日を取り出す部品。

呼ぶのは `startup/plans_stale.py` (先の物を長く変わらない計画に数えない) と `startup/plans_due.py` (日が来た物を出す)。
決めの真値はエージェントの `plans/_README.md § 先の事`。

- 計画: 頭書き (`---` で挟んだ欄) に `status: not-started` と `start: YYYY-MM-DD` が揃った物が先の事。
  `status: not-started` だけで `start` の無い物と、`status` が違う物は先の事ではない
- `plans/later.md`: `- 日付 | 何を | 何のため | 何を待つか` の行 (箇条の印のあとに ` | ` で区切った欄を持つ行だけ)
- 日付が読めない行・欄は、`start` が `None` の先の事として返す (= 黙って落とさず、呼び手が知らせる)
"""

from __future__ import annotations

import re
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date

LATER_FILE = "later.md"
FRONTMATTER_MARK = "---"
FIELD_LINE = re.compile(r"([A-Za-z_]+):(.*)")
STATUS_FIELD = "status"
START_FIELD = "start"
NOT_STARTED = "not-started"
ISO_DATE = re.compile(r"\d{4}-\d{2}-\d{2}")
LATER_ROW = re.compile(r"-\s+(?P<cells>.+)")
CELL_SEPARATOR = " | "
WHAT_CELL = 1


@dataclass(frozen=True)
class LaterItem:
    """先の事 1 件。`start` が `None` の時は日付が読めない。`line` は `later.md` の行番号 (計画では 0)。"""

    source: str
    line: int
    start: date | None
    what: str

    def is_due(self, today: date) -> bool:
        """日が来たか (今日 >= start)。日付が読めない物は、直す要があるので来た物として扱う。"""
        return self.start is None or today >= self.start


def parse_date(text: str) -> date | None:
    """`YYYY-MM-DD` の日付。形が違う・暦に無い日は `None`。"""
    cleaned = text.strip().strip("\"'")
    if not ISO_DATE.fullmatch(cleaned):
        return None
    try:
        return date.fromisoformat(cleaned)
    except ValueError:
        return None


def frontmatter_fields(text: str) -> dict[str, str]:
    """file の頭の `---` に挟まれた `欄: 値` の行。閉じていなければ空。"""
    lines = text.splitlines()
    if not lines or lines[0].strip() != FRONTMATTER_MARK:
        return {}
    fields: dict[str, str] = {}
    for line in lines[1:]:
        if line.strip() == FRONTMATTER_MARK:
            return fields
        found = FIELD_LINE.fullmatch(line.rstrip())
        if found:
            fields[found.group(1)] = found.group(2).strip().strip("\"'")
    return {}


def plan_later_item(source: str, text: str) -> LaterItem | None:
    """計画の本文が先の事なら、その 1 件。先の事でなければ `None`。"""
    fields = frontmatter_fields(text)
    if fields.get(STATUS_FIELD) != NOT_STARTED or START_FIELD not in fields:
        return None
    return LaterItem(source=source, line=0, start=parse_date(fields[START_FIELD]), what="")


def body_start(lines: Sequence[str]) -> int:
    """頭書き (先頭の `---` から次の `---` まで) を飛ばした、本文の最初の行の添字。頭書きが無い・閉じていなければ 0。"""
    if not lines or lines[0].strip() != FRONTMATTER_MARK:
        return 0
    for index, line in enumerate(lines[1:], start=1):
        if line.strip() == FRONTMATTER_MARK:
            return index + 1
    return 0


def later_file_items(source: str, text: str) -> list[LaterItem]:
    """`later.md` の本文の、先の事の行。頭書きと見出しと、箇条でない行・欄の区切りの無い箇条は読まない。"""
    items: list[LaterItem] = []
    lines = text.splitlines()
    for number, line in enumerate(lines[body_start(lines):], start=body_start(lines) + 1):
        row = LATER_ROW.fullmatch(line.strip())
        if not row or CELL_SEPARATOR not in row["cells"]:
            continue
        cells = [cell.strip() for cell in row["cells"].split(CELL_SEPARATOR)]
        what = cells[WHAT_CELL] if len(cells) > WHAT_CELL else ""
        items.append(LaterItem(source=source, line=number, start=parse_date(cells[0]), what=what))
    return items
