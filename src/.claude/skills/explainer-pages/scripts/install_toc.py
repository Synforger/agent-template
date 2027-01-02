"""説明のページに横の目次の部品を読む 1 行を入れる (説明のページを置いた後と、階層の pages/ を作った後に、人かエージェントが呼ぶ)。

使い方: `python3 -I install_toc.py <ページの file か folder>...`、一覧だけを書き直す時は
`python3 -I install_toc.py --tier-only <階層の folder>...`、全部の階層なら `python3 -I install_toc.py --all-tiers`。folder なら中の `*.html` を全部。`_archive/` の下のページは、行を新しくは足さず、在る行だけを根の部品へ直す (写しを消した後に目次が切れないように)。

する事:
1. ページの `</body>` の前に、エージェントの根の `pages/_common/toc-sidebar.js` を読む 1 行を足す。
   部品の真値は根の 1 本で、階層ごとの `pages/_common/` へは写さない。path は、ページから根の部品への相対
   (`os.path.relpath`) で、ページの深さで変わる。根の階層のタブのページなら `../_common/toc-sidebar.js`、
   プロジェクトの階層のタブのページなら `../../../../pages/_common/toc-sidebar.js`
2. 既に部品を読む行が在れば、path だけを根の部品への path に直す (fixed)。階層の写しを指していた古い行
   (`../_common/toc-sidebar.js` など) もこれで直る。写しの file は消さず、残りは `check-tab-links.py` が名指す
3. 2 回流しても増えない。file ごとに added / fixed / ok を 1 行ずつ出す
4. git の作業木 (worktree) の中のページは、merge した後に置かれる場所 (本体の checkout の同じ相対の場所) から
   根の部品への path を入れる。作業木は階層の folder の中に切られる事があり (`<階層>/_wt/<名前>/`)、その分だけ
   深いので、置かれている場所から数えると merge の後に切れる
5. 組み立ての元は触らずに skipped と出す。元とみなすのは、階層から見て `src/` の下の file、タブのトップページの雛形の
   folder `_template-tab/` の下の file (path は client が埋め字で書く)、名前に `template` を
   含む `.html`。書き出し先から見た path は、
   この file の置き場からは決まらないので、元には人が書き出し先から見た path で 1 行を入れる
6. 行を入れたページの階層の一覧 `pages/_toc.json` (= 横の目次の左の木の出どころ。中身は toc_list.py) を、
   `pages/` の今の中身と食い違えば書き直し、`toc: <path>` を出す。`--tier-only` はページに触らず一覧だけを書き直す
   (ページを消した・題を変えた後と、起動の検査 startup-status.sh が起動した階層の分に打つ)。`--all-tiers` は同じ事を全部の階層に
   する (型の取り込み sync-from-base.sh が最後に打つ。一覧の形が道具の版で変わった時に、まだ起動していない階層のページが
   古い一覧を読まないように)。一覧は git に載せない生成物

小さな道具なので、読み書きと判定を 1 file に入れている (規則の「役割ごとに file」から外れる理由)。
"""

import os
import re
import sys
from pathlib import Path

# `python3 -I` では隣の file が import の道に乗らないので、自分の folder を足す
sys.path.insert(0, str(Path(__file__).resolve().parent))
from toc_list import LIST_NAME, child_tiers, save_list  # noqa: E402

AGENT_DIR = Path(__file__).resolve().parents[4]
COMPONENT_NAME = "toc-sidebar.js"
SOURCE = AGENT_DIR / "pages" / "_common" / COMPONENT_NAME
TIER_MARKER = "vision.md"
SCRIPT_TAG = re.compile(r'<script\b[^>]*\bsrc="([^"]*' + re.escape(COMPONENT_NAME) + r')"[^>]*>\s*</script>')
BODY_END = re.compile(r"</body\s*>", re.IGNORECASE)
SKIPPED_FOLDER = "_archive"
BUILD_SOURCE_FOLDER = "src"
BUILD_TEMPLATE_WORD = "template"
TAB_TEMPLATE_FOLDER = "_template-tab"
GIT_LINK_PREFIX = "gitdir:"
WORKTREES_FOLDER = "worktrees"
PAGES_FOLDER = "pages"
TIER_ONLY_OPTION = "--tier-only"
ALL_TIERS_OPTION = "--all-tiers"


def tier_of(page: Path) -> Path:
    """ページの階層の folder (`vision.md` の在る一番近い folder)。見つからなければエージェントの根。"""
    for folder in page.resolve().parents:
        if (folder / TIER_MARKER).is_file():
            return folder
        if folder == AGENT_DIR:
            break
    return AGENT_DIR


def merged_place(page: Path) -> Path:
    """ページが merge の後に置かれる場所。git の作業木の中なら本体の checkout の同じ相対の場所、ほかはそのまま。

    作業木の根の `.git` は file で、`gitdir: <本体>/.git/worktrees/<名前>` を持つ。それを辿って本体の根を引く。
    """
    resolved = page.resolve()
    for folder in resolved.parents:
        git_entry = folder / ".git"
        if git_entry.is_dir():
            return resolved
        if git_entry.is_file():
            line = git_entry.read_text(encoding="utf-8").strip()
            if not line.startswith(GIT_LINK_PREFIX):
                return resolved
            git_dir = (folder / line[len(GIT_LINK_PREFIX):].strip()).resolve()
            if git_dir.parent.name != WORKTREES_FOLDER:
                return resolved
            return git_dir.parents[2] / resolved.relative_to(folder)
    return resolved


def component_path_from(page: Path) -> str:
    """ページから根の部品への相対の path (merge の後に置かれる場所から数える)。"""
    return os.path.relpath(SOURCE, merged_place(page).parent)


def tagged(html: str, src: str) -> tuple[str, str]:
    """→ (新しい本文, added / fixed / ok)。読む行が無ければ `</body>` の前に足し、在れば path を src に揃える。"""
    tag = f'<script src="{src}" defer></script>'
    found = SCRIPT_TAG.search(html)
    if found:
        if found.group(1) == src:
            return html, "ok"
        return html[:found.start()] + tag + html[found.end():], "fixed"
    ends = list(BODY_END.finditer(html))
    if not ends:
        return html.rstrip("\n") + "\n" + tag + "\n", "added"
    at = ends[-1].start()
    return html[:at] + tag + "\n" + html[at:], "added"


def pages_in(target: Path) -> list[Path]:
    """渡された file か folder から、目次を入れるページの並び。"""
    if target.is_file():
        return [target]
    return sorted(p for p in target.rglob("*.html") if SKIPPED_FOLDER not in p.parts)


def archived_in(target: Path) -> list[Path]:
    """渡された folder の `_archive/` の下のページ (file が渡された時は無し)。在る行だけを直す相手。"""
    if target.is_file():
        return []
    return sorted(p for p in target.rglob("*.html") if SKIPPED_FOLDER in p.parts)


def is_archived(page: Path) -> bool:
    """`_archive/` の下のページか。目次の行を新しくは足さないが、在る行は直す (写しを消した後に切れないように)。"""
    return SKIPPED_FOLDER in page.parts


def is_build_source(page: Path) -> bool:
    """組み立ての元か。folder は階層から見た相対の path で見る (根が `src/` の下に在る repo でも全部を飛ばさない)。"""
    inside_tier = page.resolve().relative_to(tier_of(page)).parts[:-1]
    is_in_source_folder = BUILD_SOURCE_FOLDER in inside_tier or TAB_TEMPLATE_FOLDER in inside_tier
    return is_in_source_folder or BUILD_TEMPLATE_WORD in page.name.lower()


def install(page: Path) -> str:
    """ページ 1 本に、根の部品を読む行を入れ、結果の 1 語を返す。"""
    if is_build_source(page):
        return "skipped"
    src = component_path_from(page)
    html = page.read_text(encoding="utf-8")
    new_html, result = tagged(html, src)
    if result == "added" and is_archived(page):
        return "skipped"
    if new_html != html:
        page.write_text(new_html, encoding="utf-8")
    return result


def list_fallback_title(pages: Path) -> str:
    """階層のトップに題が無い時に一覧が使う名前 (= 階層の folder 名。作業木の中でも本体の名前)。"""
    return merged_place(pages).parent.name


def update_list(pages: Path) -> None:
    """階層の一覧を、食い違えば書き直して 1 行出す。"""
    if save_list(pages, list_fallback_title(pages)):
        print(f"toc: {pages / LIST_NAME}")


def update_tiers(tiers: list[Path]) -> int:
    """`--tier-only`: 渡された階層の一覧だけを書き直す。ページには触らない。"""
    failed = 0
    for tier in tiers:
        pages = tier.resolve() / PAGES_FOLDER
        if not pages.is_relative_to(AGENT_DIR) or not pages.is_dir():
            print(f"階層の folder ではない (この道具のエージェントの folder {AGENT_DIR} の中で pages/ を持つ folder を渡す): {tier}",
                  file=sys.stderr)
            failed += 1
            continue
        update_list(pages)
    return 1 if failed else 0


def all_tiers(folder: Path) -> list[Path]:
    """folder と、その下の何段でも続く `tiers/<名前>/` のうち、`pages/` を持つ階層。`_` で始まる雛形としまった物は除く。"""
    found = [folder] if (folder / PAGES_FOLDER).is_dir() else []
    for tier in child_tiers(folder):
        found += all_tiers(tier)
    return found


def main() -> int:
    """引数の file と folder のページに部品を入れて 1 本ずつ結果を出し、その階層の一覧を書き直す。"""
    arguments = sys.argv[1:]
    if arguments == [ALL_TIERS_OPTION]:
        return update_tiers(all_tiers(AGENT_DIR))
    is_tier_only = bool(arguments) and arguments[0] == TIER_ONLY_OPTION
    targets = [Path(arg).expanduser() for arg in (arguments[1:] if is_tier_only else arguments)]
    if not targets:
        print(f"使い方: python3 -I install_toc.py <ページの file か folder>... | {TIER_ONLY_OPTION} <階層の folder>... | {ALL_TIERS_OPTION}",
              file=sys.stderr)
        return 2
    if is_tier_only:
        return update_tiers(targets)
    if not SOURCE.is_file():
        print(f"部品の真値が無い: {SOURCE}", file=sys.stderr)
        return 1
    outside = 0
    listed: set[Path] = set()
    for target in targets:
        for page in pages_in(target) + archived_in(target):
            if not page.resolve().is_relative_to(AGENT_DIR):
                print(f"outside: {page} (この道具のエージェントの folder {AGENT_DIR} の外。そのエージェントの道具で流す)")
                outside += 1
                continue
            print(f"{install(page)}: {page}")
            pages = tier_of(page) / PAGES_FOLDER
            if page.resolve().is_relative_to(pages):
                listed.add(pages)
    for pages in sorted(listed):
        update_list(pages)
    return 1 if outside else 0


if __name__ == "__main__":
    sys.exit(main())
