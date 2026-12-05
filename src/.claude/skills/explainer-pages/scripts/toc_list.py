"""階層の `pages/` の一覧 `pages/_toc.json` (= 横の目次の左の木の出どころ) を組み、書き、今の中身と比べる部品。
呼ぶのは install_toc.py (書く) と check-tab-links.py (比べる)。

中身は `{"title": 階層のトップの題, "tabs": [{"folder", "title", "top", "pages": [{"path", "title"}]}]}`。
- `path` と `top` は `pages/` からの相対。`top` はタブのトップ `index.html` で、無いタブは null
- タブの `title` はトップの `<title>` (無ければ folder 名)、ページの `title` は `<title>` (無ければ file 名)
- 数える相手は起動の検査 pages_orphans.py と同じ線 (`_` で始まる folder・`data/`・`src/`・名前に template を含む file は除く)
- そのページを 1 本も持たない folder (= メモだけの folder) は載せない。メモは git に載らず、機械ごとに一覧が変わるため
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[4] / ".tooling" / "startup"))
from pages_orphans import TOP_PAGE, explainer_pages, page_title, tab_folders  # noqa: E402

LIST_NAME = "_toc.json"


def _title_of(page: Path) -> str:
    """ページの `<title>` (無ければ空の文字列)。"""
    return page_title(page.read_text(encoding="utf-8", errors="replace"))


def build_list(pages: Path, fallback_title: str) -> dict:
    """`pages/` の今の中身から一覧を組む。fallback_title は階層のトップに題が無い時の名前。"""
    by_tab: dict[str, list[Path]] = {}
    for page in explainer_pages(pages):
        parts = page.relative_to(pages).parts
        if len(parts) > 1:
            by_tab.setdefault(parts[0], []).append(page)
    tabs = []
    for folder in tab_folders(pages):
        found = by_tab.get(folder.name)
        if not found:
            continue
        top = folder / TOP_PAGE
        has_top = top in found
        tabs.append({
            "folder": folder.name,
            "title": (_title_of(top) if has_top else "") or folder.name,
            "top": top.relative_to(pages).as_posix() if has_top else None,
            "pages": [{"path": page.relative_to(pages).as_posix(), "title": _title_of(page) or page.name}
                      for page in found if page != top],
        })
    tier_top = pages / TOP_PAGE
    tier_title = _title_of(tier_top) if tier_top.is_file() else ""
    return {"title": tier_title or fallback_title, "tabs": tabs}


def _is_current(path: Path, built: dict) -> bool:
    """置いてある一覧が built と同じか。一覧が無い階層は、載せるタブも無ければ同じとする。"""
    if not path.is_file():
        return not built["tabs"]
    try:
        return json.loads(path.read_text(encoding="utf-8")) == built
    except ValueError:
        return False


def is_stale(pages: Path, fallback_title: str) -> bool:
    """`pages/_toc.json` が `pages/` の今の中身 (ページの増減・題) と食い違うか。"""
    return not _is_current(pages / LIST_NAME, build_list(pages, fallback_title))


def save_list(pages: Path, fallback_title: str) -> bool:
    """食い違う時だけ `pages/_toc.json` を書き直し、書いたら True を返す。"""
    path = pages / LIST_NAME
    built = build_list(pages, fallback_title)
    if _is_current(path, built):
        return False
    path.write_text(json.dumps(built, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    return True
