"""タブのトップページ (= `<タブの folder>/index.html`) が、そのタブの説明の全部への入口になっているかを確かめる (= 説明のページを置いた後と、渡す前に人かエージェントが呼ぶ)。

使い方: `python3 -I check-tab-links.py <タブの folder>`。抜けが 1 つでもあれば一覧を出して 1 で終わる。
階層の `pages/` そのものを渡された時は、タブの folder でないと名指して 2 で終わる (階層のトップから
辿れるかは、説明のページを持つタブだけを数える起動の検査の `pages_orphans` が見る。この検査で階層の `pages/` を読むと、
雛形のままのタブのトップまで抜けに数える)。設計図の置き場 `pages/design/` を渡された時も、タブの folder ではないと
名指して 2 で終わる。

確かめる事:
1. タブの folder の中の `*.html` (= 説明のページ。枝の folder の中も。`_archive/`・`data/` の下と、組み立ての元
   (`install_toc.py` と同じ判定で、`src/` の下と名前に template を含む物) は除く) が、全部トップページから
   リンクされている。横の目次の前と次のページと新しく足したページはトップページのリンクから作るので、
   枝の中のページもトップから直に辿る。トップに `data-toc-pages` の付いた要素が在れば、部品はその中のリンクだけを
   読むので、その中のリンクだけを数える
2. トップページのリンクの先が、全部実在する (= `#` だけのリンクと `http` のリンクは除く)
3. メモ (= `memo.md`) に書いた file の path が、全部トップページからもリンクされている (= メモだけに入口を作らない)。
   A `.md` path is not asked for (the page server does not serve it). 同じ階層の `pages/design/` の下は、横の目次が入口を持つので数えない
4. 1 のページが、全部エージェントの根の `pages/_common/toc-sidebar.js` を、ページから見た正しい相対 path で読んでいる
   (根の階層のタブのページなら `../_common/toc-sidebar.js`、プロジェクトの階層のタブのページなら
   `../../../../pages/_common/toc-sidebar.js`)。git の作業木の中のページは、merge の後に置かれる場所から数える
   (`install_toc.py` と同じ)。根の部品が無い時もここで名指す
5. 階層の `pages/_common/toc-sidebar.js` (写し) が残っていれば、消すよう名指す (部品の真値は根の 1 本で、
   ページは根を直に読む)
6. 枝の folder を 1 つでも持つタブ (直下に `data/`・`src/` と、`_` か `.` で始まる物を除いた folder が在る) は、
   直下にトップページ以外のページを置かない。置いた物は「枝の外のページ」として 1 本ずつ名指す
7. git に入って NEW_PAGE_DAYS 日以内のページ (まだ commit に無く git が無視しない物も数える) は、トップページの
   リンクに `data-added="YYYY-MM-DD"` が在る。横の目次は日付の在るリンクだけを「新しく足したページ」に数えるので、
   付け忘れた新しいページは出ない。git の外のタブと、git が無視する階層のページは見ない
8. トップページの面の元 `top.json` が在り、決まった形で書いてある (欄と判定は tab_top.py)
9. タブの直下に置く file は、トップページ・`top.json`・メモ (`memo` で始まる `.md`) だけにする。ほかの file は枝の folder
   (図の元は `data/`・`src/`) に置く。git が無視する file と `.` で始まる file は見ない
10. タブの中の全部のページのリンクが、押して開ける物を指す。ページの配信口は `pages/` の folder の下だけを出し、`.md` は出さないので、
    file が在っても、`pages/` の外・`.md`・folder を指すリンクは開けない
11. メモの外の文書 (`.md`) をタブの folder に置かない (配信口が出さず、どこからも開けない)
12. 直下の枝の folder は BRANCHES_MAX 個までで、どの枝にもトップページからリンクされた物が 1 つは在る (確かめの絵だけの folder を
    直下に並べない。検証の枝の下へまとめる)

小さな検査なので、読み書きと判定を 1 file に入れている (= 規則の「役割ごとに file」から外れる理由)。
"""

import os
import re
import subprocess
import sys
import time
from html import unescape
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote

# `python3 -I` では隣の file が import の道に乗らないので、自分の folder を足す
sys.path.insert(0, str(Path(__file__).resolve().parent))
from install_toc import COMPONENT_NAME, SCRIPT_TAG, SOURCE, component_path_from, is_build_source, pages_in  # noqa: E402
# install_toc puts .tooling/startup on the import path (through toc_list)
from pages_orphans import DESIGN_FOLDER  # noqa: E402
import tab_top  # noqa: E402

HREF_PATTERN = re.compile(r'href="([^"]+)"')
# HTML のコメントの中 (雛形の書き方の例など) はリンクにも読み込みにも数えない
HTML_COMMENT = re.compile(r"<!--.*?-->", re.DOTALL)
# a `.md` is not among them: the page server does not serve it, so the top page could not link it
MEMO_PATH_PATTERN = re.compile(r"`(~/[^`]+?\.(?:html|pdf|pptx|docx|xlsx|png|svg))`")
SKIPPED_PREFIXES = ("#", "http://", "https://", "mailto:", "data:", "javascript:")
# 枝の folder に数えない、タブの直下の folder (図の元のデータと、作り直す script)
NOT_BRANCHES = ("data", "src")
# タブの直下に置いてよい file (メモは MEMO_FILE の形の名前)
TOP_FILES = ("index.html", tab_top.FILE_NAME)
MEMO_FILE = re.compile(r"^memo(\..+)?\.md$")
DOCUMENT_SUFFIX = ".md"
# 直下の枝の folder の上限 (左の一覧を送らずに 1 画面で読める数)
BRANCHES_MAX = 8
# リンクを数えない所 (script が組む文字列の中の href と、コメントの中の例)
NOT_LINK_BLOCKS = re.compile(r"<!--.*?-->|<script\b.*?</script\s*>", re.DOTALL | re.IGNORECASE)
# 横の目次 (toc-sidebar.js の PAGES_MARK) と同じ印
PAGES_MARK = "data-toc-pages"
# 階層の `pages/` の folder の名前 (タブの folder はその下の `<タブの id>/`)
TIER_PAGES_NAME = "pages"
# a page that entered git within this many days is a new page, whose link needs a date
NEW_PAGE_DAYS = 14
SECONDS_PER_DAY = 86400
# the attribute and format the contents sidebar (toc-sidebar.js ADDED_PATTERN) reads as the day a page was added
ADDED_ATTRIBUTE = "data-added"
ADDED_PATTERN = re.compile(r"^\d{4}-\d{2}-\d{2}")
GIT_TIMEOUT_SECONDS = 30


class _MarkedLinks(HTMLParser):
    """Collects the hrefs of the links inside the `data-toc-pages` element, and those of the links that carry a date.

    Follows the inside by the opening and closing of tags named like the marked element."""

    def __init__(self) -> None:
        super().__init__()
        self.is_marked = False
        self.hrefs: list[str] = []
        self.dated_hrefs: list[str] = []
        self.dated_marked_hrefs: list[str] = []
        self._tag = ""
        self._depth = 0

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        names = dict(attrs)
        if tag == "a" and names.get("href") and ADDED_PATTERN.match(names.get(ADDED_ATTRIBUTE) or ""):
            self.dated_hrefs.append(names["href"] or "")
            if self._depth:
                self.dated_marked_hrefs.append(names["href"] or "")
        if self._depth:
            if tag == self._tag:
                self._depth += 1
            if tag == "a" and names.get("href"):
                self.hrefs.append(names["href"] or "")
        elif PAGES_MARK in names:
            self.is_marked = True
            self._tag = tag
            self._depth = 1

    def handle_endtag(self, tag: str) -> None:
        if self._depth and tag == self._tag:
            self._depth -= 1


def linked_targets(index_path: Path) -> tuple[set[Path], set[Path], list[str]]:
    """トップページの全部のリンクの先 (実在する物)、そのうち横の目次の左の一覧に出るリンクの先、実在しないリンクを返す。"""
    html = HTML_COMMENT.sub("", index_path.read_text(encoding="utf-8"))
    marked = _MarkedLinks()
    marked.feed(html)
    all_targets: set[Path] = set()
    missing: list[str] = []
    for href in HREF_PATTERN.findall(html):
        target = _target_of(index_path, href)
        if target is None:
            continue
        if target.exists():
            all_targets.add(target)
        else:
            missing.append(href)
    if not marked.is_marked:
        return all_targets, all_targets, missing
    listed = {t for t in (_target_of(index_path, href) for href in marked.hrefs) if t is not None and t.exists()}
    return all_targets, listed, missing


def dated_targets(index_path: Path) -> set[Path]:
    """Targets of the links of the top page that carry `data-added`; like the sidebar, only inside the marked element when there is one."""
    marked = _MarkedLinks()
    marked.feed(HTML_COMMENT.sub("", index_path.read_text(encoding="utf-8")))
    hrefs = marked.dated_marked_hrefs if marked.is_marked else marked.dated_hrefs
    return {t for t in (_target_of(index_path, href) for href in hrefs) if t is not None}


def _git_lines(tab_dir: Path, *args: str) -> list[str] | None:
    """Lines git prints when run in tab_dir; None when git is missing, tab_dir is outside a repository, or it times out."""
    try:
        done = subprocess.run(["git", "-C", str(tab_dir), "-c", "core.quotepath=false", *args],
                              capture_output=True, text=True, timeout=GIT_TIMEOUT_SECONDS, check=False)
    except (OSError, subprocess.SubprocessError):
        return None
    return done.stdout.splitlines() if done.returncode == 0 else None


def recently_added(tab_dir: Path, now: float) -> dict[Path, int]:
    """Files of the tab that entered git within NEW_PAGE_DAYS days, with the days since; files not committed yet and not ignored count as 0.

    Files outside git and files git ignores are not counted."""
    since = now - NEW_PAGE_DAYS * SECONDS_PER_DAY
    log = _git_lines(tab_dir, "log", f"--since={int(since)}", "--diff-filter=A", "--name-only", "--relative",
                     "--format=@%at", "--", ".")
    if log is None:
        return {}
    added: dict[Path, int] = {}
    stamp = 0.0
    for line in log:
        if line.startswith("@"):
            stamp = float(line[1:])
        elif line and (tab_dir / line).resolve() not in added and stamp >= since:
            added[(tab_dir / line).resolve()] = int((now - stamp) // SECONDS_PER_DAY)
    # the log is newest first, so the first day met is the last time the file was added
    uncommitted = (_git_lines(tab_dir, "ls-files", "--others", "--exclude-standard", "--", ".") or []) + \
                  (_git_lines(tab_dir, "diff", "--cached", "--name-only", "--diff-filter=A", "--relative", "--", ".") or [])
    for line in uncommitted:
        added.setdefault((tab_dir / line).resolve(), 0)
    return added


def undated_new_pages(tab_dir: Path, index_path: Path, pages: list[Path], now: float) -> list[str]:
    """One problem line for each new page whose link on the top page has no date."""
    added = recently_added(tab_dir, now)
    if not added:
        return []
    dated = dated_targets(index_path)
    problems = []
    for page in pages:
        resolved = page.resolve()
        if resolved == index_path.resolve() or resolved not in added or resolved in dated:
            continue
        problems.append(f"新しく足したページのリンクに {ADDED_ATTRIBUTE} が無い: {page.relative_to(tab_dir)} "
                        f"(git に入って {added[resolved]} 日。トップページのリンクに {ADDED_ATTRIBUTE}=\"YYYY-MM-DD\" を付ける。"
                        f"付けないと左の一覧の「新しく足したページ」に出ない)")
    return problems


def _target_of(index_path: Path, href: str) -> Path | None:
    """リンクの先の file の path。ページの外へのリンクと `#` だけのリンクは None。"""
    if href.startswith(SKIPPED_PREFIXES):
        return None
    return (index_path.parent / unquote(href.split("#", 1)[0])).resolve()


def is_explainer_source(tab_dir: Path, page: Path) -> bool:
    """説明のページでなく、図の元のデータか組み立ての元か (`data/` の下、`src/` の下、名前に template を含む物)。"""
    return "data" in page.relative_to(tab_dir).parts[:-1] or is_build_source(page)


def branches_of(tab_dir: Path) -> list[str]:
    """タブの直下の枝の folder の名前 (`data/`・`src/` と、`_` か `.` で始まる物を除く)。"""
    return sorted(d.name for d in tab_dir.iterdir()
                  if d.is_dir() and d.name not in NOT_BRANCHES and not d.name.startswith(("_", ".")))


def loose_files(tab_dir: Path) -> list[str]:
    """タブの直下に置いてはいけない file の名前 (説明のページは「枝の外のページ」が、文書は「開けない文書」が名指すので除く)。"""
    names = [each.name for each in sorted(tab_dir.iterdir())
             if each.is_file() and not each.name.startswith(".") and each.suffix != ".html"
             and each.name not in TOP_FILES and each.suffix != DOCUMENT_SUFFIX]
    ignored = set(_git_lines(tab_dir, "ls-files", "--others", "--ignored", "--exclude-standard", "--", *names) or []) if names else set()
    return [name for name in names if name not in ignored]


def unserved_documents(tab_dir: Path) -> list[str]:
    """タブの folder の中の、メモでも図の元でもない文書。"""
    return [str(each.relative_to(tab_dir)) for each in sorted(tab_dir.rglob(f"*{DOCUMENT_SUFFIX}"))
            if not {"_archive", *NOT_BRANCHES} & set(each.relative_to(tab_dir).parts)
            and not (each.parent == tab_dir and MEMO_FILE.match(each.name))]


def branch_problems(tab_dir: Path, targets: set[Path]) -> list[str]:
    """直下の枝の多すぎと、トップページから何も辿れない枝。"""
    branches = branches_of(tab_dir)
    empty = [name for name in branches if not any(each.is_relative_to((tab_dir / name).resolve()) for each in targets)]
    problems = [f"直下の枝が {len(branches)} 個 ({BRANCHES_MAX} 個まで。中身の種類でまとめる)"] if len(branches) > BRANCHES_MAX else []
    if empty:
        problems.append(f"トップページから何も辿れない枝 {len(empty)} 個: {'・'.join(empty)}")
    return problems


def _why_not_opened(target: Path) -> str | None:
    """押しても開けないリンクの先の理由。開ける物は None。"""
    if not target.exists():
        return "先が無い"
    if target.is_dir():
        return "folder を指す (中の index.html まで書く)"
    if TIER_PAGES_NAME not in target.parts:
        return "pages/ の外で、配信口が出さない"
    return "配信口が .md を出さない" if target.suffix == DOCUMENT_SUFFIX else None


def dead_links(tab_dir: Path, index_path: Path, pages: list[Path]) -> list[str]:
    """タブの中のページの、押しても開けないリンク。トップページの「先が無い」は linked_targets が名指すので除く。"""
    problems = []
    for page in pages:
        text = NOT_LINK_BLOCKS.sub("", page.read_text(encoding="utf-8", errors="replace"))
        for href in dict.fromkeys(unescape(each) for each in HREF_PATTERN.findall(text)):
            target = _target_of(page, href.split("?", 1)[0]) if "{" not in href else None
            why = _why_not_opened(target) if target is not None else None
            if why and not (page == index_path and not target.exists()):
                problems.append(f"開けないリンク: {page.relative_to(tab_dir)} の {href} ({why})")
    return problems


def check(tab_dir: Path) -> list[str]:
    """抜けを 1 行ずつの文で返す (= 無ければ空の並び)。"""
    # `.` で渡されても階層の `_common/` を 1 つ上に辿れるように、絶対の path にしてから見る
    tab_dir = tab_dir.resolve()
    index_path = tab_dir / "index.html"
    if not index_path.is_file():
        return [f"トップページが無い: {index_path}"]
    targets, listed, missing = linked_targets(index_path)
    problems = [f"リンクの先が無い: {href}" for href in missing]
    pages = [page for page in pages_in(tab_dir) if not is_explainer_source(tab_dir, page)]
    for page in pages:
        if page.resolve() != index_path.resolve() and page.resolve() not in listed:
            where = f"`{PAGES_MARK}` の範囲" if listed is not targets else "トップページ"
            problems.append(f"{where}から辿れないページ: {page.relative_to(tab_dir)}")
    memo_path = tab_dir / "memo.md"
    if memo_path.is_file():
        for written in MEMO_PATH_PATTERN.findall(memo_path.read_text(encoding="utf-8")):
            target = Path(written).expanduser().resolve()
            # the contents sidebar is the way into the design page, so the top page need not link it
            if target == index_path.resolve() or target.is_relative_to(tab_dir.parent / DESIGN_FOLDER):
                continue
            if target not in targets:
                problems.append(f"メモにだけ書かれ、トップページから辿れない: {written}")
    if branches_of(tab_dir):
        for page in sorted(tab_dir.glob("*.html")):
            if page.name != index_path.name:
                problems.append(f"枝の外のページ: {page.name} (枝の folder を持つタブは、ページを全部枝の中に置く)")
    problems.extend(tab_top.problems_of(tab_dir))
    problems.extend(f"直下に置かない file: {name} (枝の folder へ移してトップからリンクする)" for name in loose_files(tab_dir))
    problems.extend(f"開けない文書: {name} (調べは research/ か work/ へ移し、見せる物は html のページにする)" for name in unserved_documents(tab_dir))
    problems.extend(branch_problems(tab_dir, targets))
    problems.extend(dead_links(tab_dir, index_path, pages))
    problems.extend(undated_new_pages(tab_dir, index_path, pages, time.time()))
    for page in pages:
        expected_src = component_path_from(page)
        found = SCRIPT_TAG.search(HTML_COMMENT.sub("", page.read_text(encoding="utf-8")))
        if not found:
            problems.append(f"横の目次を読む行が無い: {page.relative_to(tab_dir)} (install_toc.py で入れる)")
        elif found.group(1) != expected_src:
            problems.append(f"横の目次を読む path が違う: {page.relative_to(tab_dir)} は {found.group(1)}、"
                            f"正しくは {expected_src} (install_toc.py で直す)")
    for page in sorted(tab_dir.rglob("*.html")):
        if "_archive" not in page.relative_to(tab_dir).parts or is_explainer_source(tab_dir, page):
            continue
        found = SCRIPT_TAG.search(HTML_COMMENT.sub("", page.read_text(encoding="utf-8")))
        expected_src = component_path_from(page)
        if found and found.group(1) != expected_src:
            problems.append(f"`_archive/` のページが横の目次を違う path で読む: {page.relative_to(tab_dir)} は "
                            f"{found.group(1)}、正しくは {expected_src} (install_toc.py で直す。写しを消す前に)")
    if not SOURCE.is_file():
        problems.append(f"横の目次の部品が無い: {SOURCE}")
    copy = tab_dir.parent / "_common" / COMPONENT_NAME
    if copy.is_file() and copy.resolve() != SOURCE:
        problems.append(f"階層に横の目次の部品の写しが残っている: {copy} (消す。ページは根の部品を直に読む)")
    return problems


def main() -> int:
    """引数のタブの folder を確かめ、抜けを出す。"""
    if len(sys.argv) != 2:
        print("使い方: python3 -I check-tab-links.py <タブの folder>", file=sys.stderr)
        return 2
    tab_dir = Path(sys.argv[1]).expanduser()
    if tab_dir.resolve().name == TIER_PAGES_NAME:
        print(f"タブの folder ではなく階層の pages/: {tab_dir}。タブの folder ({tab_dir}/<タブの id>) を 1 つずつ渡す。"
              "階層のトップから辿れるかは、起動の検査の pages_orphans の行で見る", file=sys.stderr)
        return 2
    if tab_dir.resolve().name == DESIGN_FOLDER and tab_dir.resolve().parent.name == TIER_PAGES_NAME:
        print(f"タブの folder ではなく設計図の置き場: {tab_dir}。この検査はタブの folder だけを見る", file=sys.stderr)
        return 2
    problems = check(tab_dir)
    for problem in problems:
        print(problem)
    if problems:
        return 1
    print(f"ok: {tab_dir} のトップページから全部辿れる")
    return 0


if __name__ == "__main__":
    sys.exit(main())
