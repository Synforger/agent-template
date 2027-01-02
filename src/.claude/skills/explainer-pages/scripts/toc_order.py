"""タブのトップ `index.html` の `data-toc-pages` に並んだリンクの順で、左の木のページを並べ直す判定 (呼ぶのは toc_list.py)。

file にも状態にも触るのは、トップを 1 本読む `linked_pages` だけで、並べ直す `in_link_order` は計算だけ。
読み方は横の目次の部品 (`pages/_common/toc-sidebar.js` の `readLinks`) に揃える: `data-toc-pages` の付いた要素の中の
`.html` へのリンクだけを、書いた順で、同じ行き先は先の 1 つだけ。要素が無いトップは、リンクの順を持たない物として扱う。
Each link comes with the h3 that stands over it, which `folder_captions` turns into the name of a folder.
"""

from __future__ import annotations

import re
import sys
from html.parser import HTMLParser
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[4] / ".tooling" / "startup"))
from pages_orphans import link_target  # noqa: E402

PAGES_MARK = "data-toc-pages"
HEADING_TAGS = ("h2", "h3")
CAPTION_TAG = "h3"
PAGE_HREF = re.compile(r"\.html?(#|$|\?)")
SCHEME_HREF = re.compile(r"^[a-z]+:", re.IGNORECASE)


class _MarkedLinks(HTMLParser):
    """`data-toc-pages` の付いた要素の中の `a[href]` を、書いた順に集める。

    Each href is kept with the text of the nearest h2 or h3 before it, which is empty when that heading is an h2."""

    def __init__(self) -> None:
        super().__init__()
        self.links: list[tuple[str, str]] = []
        self._mark_tag = ""
        self._nesting = 0
        self._heading = ""
        self._open_heading = ""
        self._words: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        names = dict(attrs)
        if not self._mark_tag and PAGES_MARK in names:
            self._mark_tag = tag
            self._nesting = 1
        elif self._mark_tag and tag == self._mark_tag:
            self._nesting += 1
        if self._mark_tag and tag in HEADING_TAGS:
            self._open_heading = tag
            self._words = []
        if self._mark_tag and tag == "a" and names.get("href"):
            self.links.append((names["href"] or "", self._heading))

    def handle_data(self, data: str) -> None:
        if self._open_heading:
            self._words.append(data)

    def handle_endtag(self, tag: str) -> None:
        if self._open_heading == tag:
            self._heading = " ".join("".join(self._words).split()) if tag == CAPTION_TAG else ""
            self._open_heading = ""
        if self._mark_tag and tag == self._mark_tag:
            self._nesting -= 1
            if self._nesting == 0:
                self._mark_tag = ""


def linked_pages(top: Path) -> list[tuple[Path, str]]:
    """トップの `data-toc-pages` の中のリンクの行き先 (絶対の path) を、書いた順で返す。要素が無い・トップが無ければ空。

    Each target comes with the h3 over its first link ("" when it stands under none)."""
    if not top.is_file():
        return []
    reader = _MarkedLinks()
    reader.feed(top.read_text(encoding="utf-8", errors="replace"))
    reader.close()
    found: dict[Path, str] = {}
    for href, heading in reader.links:
        if SCHEME_HREF.match(href) or not PAGE_HREF.search(href):
            continue
        target = link_target(top, href)
        if target is not None:
            found.setdefault(target, heading)
    return list(found.items())


def folder_captions(tab: Path, linked: list[tuple[Path, str]]) -> dict[str, str]:
    """The name of each folder of the tab: the h3 over the first link into it. A folder under no h3 has none."""
    first: dict[str, str] = {}
    root = tab.resolve()
    for target, heading in linked:
        if target.resolve().is_relative_to(root):
            parts = target.resolve().relative_to(root).parts
            if len(parts) > 1:
                first.setdefault(parts[0], heading)
    return {folder: heading for folder, heading in first.items() if heading}


def in_link_order(pages: list[Path], linked: list[Path]) -> list[Path]:
    """pages を linked の順に並べ、linked に無いページは元の並びのまま後ろに付ける (消える物は出ない)。"""
    position = {page.resolve(): index for index, page in enumerate(linked)}
    unlisted = len(linked)
    return sorted(pages, key=lambda page: position.get(page.resolve(), unlisted))
