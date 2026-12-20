#!/usr/bin/env python3
"""rule file の section 単位重複検出。 LLM は使わず、 標準ライブラリだけで動く。

対象 file は起動時必読の常時 load 群:
  - CLAUDE.md
  - profile/profile*.md
  - rules/base.md と rules/always.md (= 根の 2 本。 同じ決まりが両方に書かれた組を名指す)
  - .claude/skills/*/SKILL.md と、 各階層の同じ path の skill

方針:
  - H2/H3 section 単位で chunk 化
  - 全 chunk ペアの最長共通部分文字列 (LCS の簡易版) が MIN_PHRASE_LEN 以上のペアを抽出
  - 出力 = .tooling/_output/duplicates.md
  - `--summary` は起動の検査の頭の 1 行 (`duplicates: files=… chunks=… dup_pairs=N`) と、 組ごとの字下げの行
    (`  pair: <file A> <file B>`、 path は agent の folder からの相対) を出す。 起動の検査は startup/owner_routing.py で、
    組の file の階層を持ち主に決める

起動: python3 <agent-repo-root>/.tooling/startup/detect-duplicates.py [--summary]
完遂条件: error なく走ること、 出力が空でも OK
"""

from __future__ import annotations

import datetime
import pathlib
import re
import sys

# worktree でも動くよう、 script の所在から ROOT を推定する
SCRIPT_DIR = pathlib.Path(__file__).resolve().parent
ROOT = SCRIPT_DIR.parent.parent
sys.path.insert(0, str(ROOT / ".tooling" / "lib"))
from tier_paths import tier_files  # noqa: E402

OUT_PATH = ROOT / ".tooling" / "_output" / "duplicates.md"
ALLOWLIST_PATH = SCRIPT_DIR / "duplicates-allowlist.txt"
# allowlist 形式: 1 行 1 ペア、 "labelA -- labelB"。 順不同で、 # 行と空行は無視する。
# 意図的な共通 command と path の参照だと判定済みのペアを恒久 suppress する。
WHOLE_FILE_SUFFIX = ":(全体)"  # 節に分かれていない file を 1 つの chunk にした時の名前の尻
MIN_PHRASE_LEN = 60  # 同一フレーズの最小長。 短い命令の片が組として居座る false positive を抑える長さ

TARGET_GLOBS = [
    "CLAUDE.md",
    "profile/profile*.md",
    "rules/base.md",
    "rules/always.md",
    ".claude/skills/*/SKILL.md",
]
# 全階層の folder からの相対。 階層は何段でも
TIER_TARGET_GLOBS = [".claude/skills/*/SKILL.md"]


def collect_targets() -> list[pathlib.Path]:
    targets: list[pathlib.Path] = []
    for pat in TARGET_GLOBS:
        if "*" in pat:
            targets.extend(sorted(ROOT.glob(pat)))
        else:
            p = ROOT / pat
            if p.is_file():
                targets.append(p)
    for pat in TIER_TARGET_GLOBS:
        targets.extend(tier_files(ROOT, pat))
    return targets


SECTION_RE = re.compile(r"^(#{2,3})\s+(.+)$", re.MULTILINE)


def chunk_by_section(path: pathlib.Path) -> list[tuple[str, str]]:
    """H2/H3 で分割、 (section_label, body) のリストを返す。"""
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        return []

    # frontmatter を除去
    if text.startswith("---\n"):
        end = text.find("\n---\n", 4)
        if end != -1:
            text = text[end + 5 :]

    matches = list(SECTION_RE.finditer(text))
    if not matches:
        return [(f"{path.relative_to(ROOT)}{WHOLE_FILE_SUFFIX}", text)]

    chunks: list[tuple[str, str]] = []
    rel = path.relative_to(ROOT)
    for i, m in enumerate(matches):
        start = m.end()
        end = matches[i + 1].start() if i + 1 < len(matches) else len(text)
        body = text[start:end].strip()
        if len(body) < MIN_PHRASE_LEN:
            continue
        label = f"{rel}#{m.group(2).strip()}"
        chunks.append((label, body))
    return chunks


def label_file(label: str) -> str:
    """組の名前 (`<path>#<節>` か `<path>:(全体)`) の file の path。"""
    return label.split("#", 1)[0].removesuffix(WHOLE_FILE_SUFFIX)


def normalize(s: str) -> str:
    """同一性を比べるため、 空白系を 1 個に潰す。"""
    return re.sub(r"\s+", " ", s).strip()


#: 空白を挟まずに `/` でつながる語 (= 囲まずに書いた path)。 別の文書が同じ段や file を指しただけの所
PATH_WORD = re.compile(r"[^\s`/]*(?:/[^\s`/]+)+/?|/")


def prose_length(phrase: str) -> int:
    """共通部分のうち、 `…` の外で path の形の語でもない所の字数。 path や命令の頭が揃っただけの組を、 重なりに数えないため。
    閉じていない ` は末尾まで外す。 path は `…` で囲まずに書いた物も外す (= 段を深く差し込んだ長い path を、 別の skill が指しただけの組)。"""
    return len(PATH_WORD.sub("", re.sub(r"`[^`]*(`|$)", "", phrase)))


def longest_common_substring(a: str, b: str) -> str:
    """最長共通部分文字列。 古典の DP で、 N=M=数千字なら問題なし。"""
    if not a or not b:
        return ""
    la, lb = len(a), len(b)
    prev = [0] * (lb + 1)
    best_len = 0
    best_end = 0
    for i in range(1, la + 1):
        curr = [0] * (lb + 1)
        ai = a[i - 1]
        for j in range(1, lb + 1):
            if ai == b[j - 1]:
                curr[j] = prev[j - 1] + 1
                if curr[j] > best_len:
                    best_len = curr[j]
                    best_end = i
        prev = curr
    return a[best_end - best_len : best_end] if best_len else ""


def windows(s: str, size: int = MIN_PHRASE_LEN) -> set[int]:
    """ペアを絞り込むための、 長さ size の全部分文字列のハッシュ集合。

    共通部分文字列が size 以上あるなら、 両者は必ず同じ size 窓を含む。 よって
    窓集合が交わらないペアは DP を回すまでもなく閾値未満と確定でき、 見落としの
    無い前段フィルタになる。 ハッシュ衝突があっても後段の DP が実体を検証する。
    """
    if len(s) < size:
        return set()
    return {hash(s[i : i + size]) for i in range(len(s) - size + 1)}


def load_allowlist() -> set[frozenset[str]]:
    pairs: set[frozenset[str]] = set()
    if ALLOWLIST_PATH.is_file():
        for line in ALLOWLIST_PATH.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            if " -- " in line:
                a, b = line.split(" -- ", 1)
                pairs.add(frozenset((a.strip(), b.strip())))
    return pairs


def main() -> int:
    summary_mode = "--summary" in sys.argv
    allow = load_allowlist()

    targets = collect_targets()
    chunks: list[tuple[str, str]] = []
    for t in targets:
        chunks.extend(chunk_by_section(t))

    # 正規化と窓集合は chunk ごとに 1 回だけ作る。 ペアごとに正規化し直して全ペアへ DP を回すと、
    # chunk 数の 2 乗で伸びるため
    prepared = [
        (label, label_file(label), norm, windows(norm))
        for label, norm in ((label, normalize(body)) for label, body in chunks)
    ]

    duplicates: list[tuple[str, str, str]] = []
    n = len(prepared)
    for i in range(n):
        label_a, file_a, norm_a, win_a = prepared[i]
        for j in range(i + 1, n):
            label_b, file_b, norm_b, win_b = prepared[j]
            if file_a == file_b:  # 同一 file 内は skip
                continue
            # 雛形とその複製は構造上かならず一致する。 `cp -R` した直後の階層は雛形そのままで、
            # その階層に最初の固有 file を足した時点で自然に解消する。 exact な allowlist 行で
            # 抑えると新設階層のたびに破れるので、 片側が雛形なら構造で外す。
            if "_template" in file_a or "_template" in file_b:
                continue
            if frozenset((label_a, label_b)) in allow:
                continue
            if win_a.isdisjoint(win_b):  # 閾値長の共通窓なし = DP を回すまでもない
                continue
            lcs = longest_common_substring(norm_a, norm_b)
            if prose_length(lcs) >= MIN_PHRASE_LEN:
                duplicates.append((label_a, label_b, lcs))

    if summary_mode:
        print(f"duplicates: files={len(targets)} chunks={len(chunks)} dup_pairs={len(duplicates)}")
        for label_a, label_b, _ in duplicates:
            print(f"  pair: {label_file(label_a)} {label_file(label_b)}")
        return 0

    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    lines: list[str] = []
    lines.append("---")
    lines.append("title: エージェント rule file 間重複検出 (自動生成)")
    lines.append("description: detect-duplicates.py による section 単位重複検出結果")
    lines.append(f"generated: {datetime.datetime.now().strftime('%Y-%m-%d %H:%M:%S')}")
    lines.append(f"min_phrase_len: {MIN_PHRASE_LEN}")
    lines.append("---")
    lines.append("")
    lines.append("# section 重複候補")
    lines.append("")
    lines.append(
        f"走査 file 数: {len(targets)} / 走査 chunk 数: {len(chunks)} / 重複ペア: {len(duplicates)}"
    )
    lines.append("")

    if not duplicates:
        lines.append("(重複検出なし)")
    else:
        for label_a, label_b, lcs in duplicates:
            lines.append(f"## {label_a}  vs  {label_b}")
            lines.append("")
            lines.append("共通部分:")
            lines.append("```")
            lines.append(lcs[:400] + ("..." if len(lcs) > 400 else ""))
            lines.append("```")
            lines.append("")

    OUT_PATH.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(
        f"detect-duplicates: {len(targets)} files / {len(chunks)} chunks / "
        f"{len(duplicates)} dup pairs = OUT: {OUT_PATH}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
