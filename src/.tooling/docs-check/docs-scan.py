#!/usr/bin/env python3
"""docs-check の走査系 5 step を 1 パスで済ませる。

置き換え前は step 1 / 2 / 3 / 4 / 5 が同じ .md を何度も開き直し、 判定 1 個ごとに
head / awk / grep / wc を起こしていた (= 302 file で数千プロセス、 45 秒のうち 42 秒)。
file の中身を読むのは 1 回だけで足りるので、 ここで全部済ませて結果だけ shell へ返す。

ツリーを歩くのも 1 回で足りる。 検査対象の .md / _README.md / repo 内の全 file 名索引は
同じ走査から作れるので、 shell 側で find を複数回起こさない。

入出力:
    docs-scan.py [--local-excludes <file>] [--root <dir>]
    --root は歩く木の根 (= 既定はこの file の置き場から 3 段上の repo の根)。 別の repo の commit の検査が、
    その repo の木にこの判定をそのまま当てる時に渡す。 部品 (.tooling/lib) は常にこの file の置き場から読む。
    stdout に `<step>\t<level>\t<message>` を 1 行ずつ (= level は fail / warn / pass)。
    pass 行の message は件数 (= shell 側で加算する)。

判定と文言は docs-check.sh の元実装と 1 対 1。 出力順も元の loop 順を保つ。
"""

import fnmatch
import importlib.util
import os
import re
import subprocess
import sys
from pathlib import Path

# .tooling/docs-check/ から 2 段上が repo root (= 部品の置き場。 歩く木の根は main で --root に替えられる)
TOOL_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ROOT = TOOL_ROOT
# 道具が自分の cache の folder に置く印の file (Cache Directory Tagging の取り決め。pytest・cargo などが置く)
CACHE_DIR_TAG = "CACHEDIR.TAG"
sys.path.insert(0, os.path.join(TOOL_ROOT, ".tooling", "lib"))
from nested_checkouts import is_nested_checkout  # noqa: E402
from tier_paths import refused_tiers, tier_prefix  # noqa: E402

# 雛形の置き場 (= 階層を立てる時に cp する元。 step 5 の placeholder の真値はここに出る綴り)。 在る時だけ読む
TEMPLATE_DIR = "tiers/_template-tier"

# dead link 判定で「外部 repo の root 慣習 file」 として見逃す名前
EXTERNAL_ROOT_DOCS = {
    "README.md", "CONTRIBUTING.md", "SECURITY.md", "ROADMAP.md",
    "CHANGELOG.md", "THIRD_PARTY_NOTICES.md", "NOTICE.md",
}

# placeholder 真値の絞り込みに使う日本語文字 (= grep -E '[一-龯ぁ-んァ-ヶ]' 相当)
JA_CHARS = re.compile(r"[一-龯ぁ-んァ-ヶ]")

REF_PATTERN = re.compile(r"`([a-zA-Z0-9_/.~-]+\.md)`")
PLACEHOLDER_PATTERN = re.compile(r"\{\{[^}]+\}\}|<[^>]{1,80}>")
OWNER_LINE = re.compile(r"owner:\s*\S")
ROOT_SKILL = re.compile(r"^(\./)?\.claude/skills/[^/]+/SKILL\.md$")
INDEX_HEADING = re.compile(r"^##\s*(エントリ|ファイル|索引|各環境ファイル|エントリポイント)")

out = []


def emit(step, level, message):
    out.append(f"{step}\t{level}\t{message}")


def read_lines(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read().split("\n")


def frontmatter(lines):
    """先頭の --- で挟まれた block を返す (= awk '/^---$/{c++...}' 相当)。"""
    if not lines or lines[0] != "---":
        return []
    block = []
    for line in lines[1:]:
        if line == "---":
            break
        block.append(line)
    return block


def work_repo_basenames():
    """file → その階層 (と親プロ) が宣言した work repo の追跡 file 名の集合、 を返す関数。"""
    spec = importlib.util.spec_from_file_location(
        "check_rule_references", os.path.join(os.path.dirname(os.path.abspath(__file__)), "check-rule-references.py"))
    refs = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(refs)
    by_repo = {}

    def names_in(repo):
        if repo not in by_repo:
            try:
                out = subprocess.run(["git", "-C", repo, "ls-files"], capture_output=True, text=True, timeout=30).stdout
            except (OSError, subprocess.SubprocessError):
                out = ""
            by_repo[repo] = {os.path.basename(p) for p in out.splitlines()}
        return by_repo[repo]

    def lookup(md_path):
        parts = (md_path[2:] if md_path.startswith("./") else md_path).split("/")
        chain = tier_prefix(parts)
        if not chain:
            return set()
        # 自階層と、 下の段なら上の各段までの repo 宣言も見る (= 親の repo を引き継ぐ階層がある)
        tiers = ["/".join(chain[:end]) for end in range(len(chain), 1, -2)]
        names = set()
        for t in tiers:
            repo = refs.repo_for(t)
            if repo:
                names |= names_in(repo)
        return names

    return lookup


LOG_NAME = "log.md"
WORK_DIR = "work"
JOURNAL_DIR = "journal"


def is_history_log(dirpath, name):
    """Whether the file `name` in the folder `dirpath` is a `log.md` that records history by date and carries no frontmatter.

    Two forms are: the `log.md` of a task (`.../work/<folder>/log.md`, and `.../work/<project>/<task>/log.md` when the task's
    folder sits under its project's) and the `log.md` of a tier or of the root, which sits
    next to that tier's `journal/` folder (the one the close step and `tier_load.py` read as the tier's log). Any other
    `log.md` (`notes/log.md`) is an ordinary document."""
    if name != LOG_NAME:
        return False
    if WORK_DIR in os.path.normpath(dirpath).split(os.sep)[:-1]:
        return True
    return os.path.isdir(os.path.join(dirpath, JOURNAL_DIR))


def collect(local_excludes):
    """ツリー走査 1 回で 3 つの一覧を作る。

    返すのは (検査対象 .md、 _README.md、 repo 内の全 file 名索引)。
    除外条件は元の find の -not -path / -not -name と 1 対 1:
      - 検査対象 .md = .git / .tooling / journal / drafts /
        _scratch / _template* / CLAUDE.md / 経緯の記録の log.md (`is_history_log`: 隣に journal/ が在る段と根の log.md、
        タスクの work/<folder>/log.md。 journal と同じく日付で足していく記録で頭書きを持たない) を除く (+ 派生固有の local-excludes)
      - _README.md = .git のみ除く (= .tooling 配下も対象)
      - file 名索引 = .git / .tooling を除く
      - どの用途でも、入れ子の checkout (印は `.git` が file の folder。別のタブが切った worktree と submodule) は
        歩かない。 置き場は問わない (`.claude/worktrees` でも `_wt` でも)。 道具の cache の folder
        (印の file `CACHEDIR.TAG` を持つ folder。pytest の .pytest_cache など) も歩かない
      - 入口の番人が拒む段 (`tier_paths.refused_tiers`) とその下は、どの用途でも歩かない。 歩く側から見えない物は、
        FAIL の path にも出ない
    """
    md_list, readme_list, basenames = [], [], set()
    refused = {"./" + folder.relative_to(ROOT).as_posix() for folder in refused_tiers(Path(ROOT))}
    for dirpath, dirnames, filenames in os.walk("."):
        # .git は全用途で不要。入れ子の checkout は別の木の写しで、cache の folder は道具が書き出した物で、どちらも本体の文書ではない
        dirnames[:] = [
            d for d in dirnames
            if os.path.join(dirpath, d).replace(os.sep, "/") != "./.git"
            and os.path.join(dirpath, d).replace(os.sep, "/") not in refused
            and not is_nested_checkout(os.path.join(dirpath, d))
            and not os.path.isfile(os.path.join(dirpath, d, CACHE_DIR_TAG))
        ]
        for name in filenames:
            path = os.path.join(dirpath, name).replace(os.sep, "/")
            in_tooling = path.startswith("./.tooling/")
            if not in_tooling:
                basenames.add(name)
            if name == "_README.md":
                readme_list.append(path)
            if not name.endswith(".md") or name == "CLAUDE.md" or in_tooling:
                continue
            if any(seg in path for seg in ("/journal/", "/drafts/", "/_scratch/", "/_template")):
                continue
            if is_history_log(dirpath, name):
                continue
            if any(fnmatch.fnmatch(path, pat) for pat in local_excludes):
                continue
            md_list.append(path)
    return sorted(md_list), readme_list, basenames


def main():
    global ROOT
    args = dict(zip(sys.argv[1::2], sys.argv[2::2]))
    if "--root" in args:
        ROOT = os.path.abspath(args["--root"])
        if not os.path.isdir(ROOT):
            print(f"docs-scan: --root {ROOT} is not a folder", file=sys.stderr)
            return 2

    os.chdir(ROOT)

    # 派生固有除外 (= 1 行 1 path pattern、 base には混入させない)
    local_excludes = []
    lx = args.get("--local-excludes")
    if lx and os.path.exists(lx):
        for line in read_lines(lx):
            line = line.split("#", 1)[0].strip()
            if line:
                local_excludes.append(line)

    md_list, readme_list, all_basenames = collect(local_excludes)

    # file の中身は 1 度だけ読む (= step 1 / 2 / 4 / 5 が同じものを見る)
    cache = {}
    for f in md_list:
        try:
            with open(f, "rb") as fh:
                raw = fh.read()
        except OSError:
            continue
        text = raw.decode("utf-8", errors="replace")
        lines = text.split("\n")
        cache[f] = {"size": len(raw), "lines": lines, "fm": frontmatter(lines)}

    # ===== 1. frontmatter =====
    passes = 0
    for f in md_list:
        entry = cache.get(f)
        if entry is None or not entry["lines"] or entry["lines"][0] != "---":
            emit(1, "fail", f"{f}: no frontmatter (missing leading ---)")
            continue
        fm = entry["fm"]
        if not any(line.startswith("title:") for line in fm):
            emit(1, "fail", f"{f}: frontmatter title missing")
        # _archive は読み込まれない履歴なので、 説明文の推奨は当てない (= title は求める)
        if "/_archive/" not in f and not any(line.startswith("description:") for line in fm):
            emit(1, "warn", f"{f}: frontmatter description missing (recommended)")
        # 親の skill は全階層のタブが読むので、 直すタブを名乗らせる (= 階層の中の skill は置き場が持ち主を決める)
        if ROOT_SKILL.match(f) and not any(OWNER_LINE.match(line) for line in fm):
            emit(1, "fail", f"{f}: frontmatter owner missing (a skill every tier reads names the tab that fixes it)")
        passes += 1
    emit(1, "pass", passes)

    # ===== 2. capacity =====
    claude_md = os.path.join(ROOT, "CLAUDE.md")
    if os.path.exists(claude_md):
        size = os.path.getsize(claude_md)
        if size > 17408:
            emit(2, "fail", f"CLAUDE.md: {size} bytes > 17KB limit")
    for f in md_list:
        # _archive は読み込まれない履歴なので、 読み込み量の上限は当てない
        if "/_archive/" in f:
            continue
        # skill の本文は呼んだ時にだけ読まれる (= 毎回の文脈を食わない) ので上限を当てない。
        # 毎回文脈に入る一覧 (= description + when_to_use) は check-static-capacity.sh が数える
        if re.search(r"(^|/)\.claude/skills/([^/]+/SKILL|_template)\.md$", f):
            continue
        entry = cache.get(f)
        if entry is None:
            continue
        decl = next((line for line in entry["fm"] if line.startswith("capacity:")), None)
        if decl is None:
            continue
        num = re.search(r"[0-9]+", decl)
        if num is None:
            continue
        declared = int(num.group()) * 1024
        size = entry["size"]
        if size <= declared:
            continue
        # 常時 load 層はハード FAIL、 profile の分冊は目安 (= WARN)
        if f.endswith("/profile/profile.md"):
            emit(2, "fail", f"{f}: {size} bytes > declared capacity {num.group()}KB")
        elif re.search(r"/profile/profile-[^/]*\.md$", f):
            emit(2, "warn", f"{f}: {size} bytes > soft capacity {num.group()}KB (目安)")
        else:
            emit(2, "fail", f"{f}: {size} bytes > declared capacity {num.group()}KB")

    # ===== 3. _README.md 索引整合 =====
    for readme in readme_list:
        try:
            body = open(readme, encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        if not any(INDEX_HEADING.match(line) for line in body.split("\n")):
            continue
        d = os.path.dirname(readme) or "."
        try:
            siblings = sorted(n for n in os.listdir(d) if n.endswith(".md"))
        except OSError:
            continue
        for name in siblings:
            if not os.path.isfile(os.path.join(d, name)):
                continue
            if name in ("_README.md", "_template.md") or name.startswith("_template-"):
                continue
            base = name[:-3]
            if name not in body and base not in body:
                emit(3, "warn", f"{readme}: sibling {name} not mentioned (missing from the index?)")

    # ===== 4. dead link =====
    # 引き先の basename 索引は collect() が走査 1 回で作ったものを使う。
    # 階層が `## repo` で宣言した work repo の file 名も在り扱い (= 宣言の読み方は参照検査と同じ実装)
    repo_names = work_repo_basenames()
    for f in md_list:
        entry = cache.get(f)
        if entry is None:
            continue
        if "archive/" in f or "history/" in f:
            continue
        if any(re.match(r"^status: *snapshot", line) for line in entry["fm"]):
            continue
        # 別の場所の話だと宣言した file は測らない (= 参照検査と同じ扱い)
        if any(re.match(r"^external-paths: *true\b", line) for line in entry["fm"]):
            continue
        refs = sorted(set(REF_PATTERN.findall("\n".join(entry["lines"]))))
        for ref in refs:
            if any(tok in ref for tok in ("kebab-case", "session-NN", "_template", "YYYY-MM", "0000-", "000X-")):
                continue
            if ".tooling/_output/" in ref:
                continue
            if ref.startswith("~/") or ref.startswith("/"):
                continue
            d = os.path.dirname(f) or "."
            if os.path.isfile(os.path.join(d, ref)) or os.path.isfile(ref):
                continue
            refname = os.path.basename(ref)
            if refname in EXTERNAL_ROOT_DOCS:
                continue
            if refname in all_basenames:
                continue
            if refname in repo_names(f):
                continue
            # 第 1 階層が repo 内に無い path は外部 repo 引用と推定して見逃す
            first_seg = ref.split("/", 1)[0]
            if ref == first_seg or os.path.isdir(first_seg):
                emit(4, "warn", f"{f}: dead link → {ref}")

    # ===== 5. 雛形 placeholder の残り =====
    placeholders = set()
    for dirpath, _dirnames, filenames in os.walk(os.path.join(ROOT, TEMPLATE_DIR)):
        for name in filenames:
            if not name.endswith(".md"):
                continue
            try:
                body = open(os.path.join(dirpath, name), encoding="utf-8", errors="replace").read()
            except OSError:
                continue
            for hit in PLACEHOLDER_PATTERN.findall(body):
                # 二重中括弧は全部、 山括弧は日本語を含むものだけ (= `<project>` 等の path 例示を除く)
                if hit.startswith("{{") or JA_CHARS.search(hit):
                    placeholders.add(hit)

    if placeholders:
        for f in md_list:
            entry = cache.get(f)
            if entry is None:
                continue
            if "/_archive/" in f or "/_output/" in f:
                continue
            in_fence = False
            for no, line in enumerate(entry["lines"], 1):
                if line.startswith("```"):
                    in_fence = not in_fence
                    continue
                if in_fence:
                    continue
                if any(ph in line for ph in placeholders):
                    emit(5, "fail", f"{f}: leftover placeholder -> {no}:{line}")
    else:
        emit(5, "warn", f"placeholder truth ({TEMPLATE_DIR}) is empty, skipping")

    sys.stdout.write("\n".join(out) + ("\n" if out else ""))


if __name__ == "__main__":
    sys.exit(main())
