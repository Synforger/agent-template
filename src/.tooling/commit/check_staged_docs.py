#!/usr/bin/env python3
"""commit が名指した (stage した) md の docs-check の赤を、その commit で止める。

呼ぶのは `.githooks/pre-commit` の段 4b。 md を stage した commit にだけ呼ばれる (md が無い commit の秒は増えない)。
docs-check の全体 (docs-check.sh) は流さない。 docs-scan.py の出力は段 4 が 1 回取った物を標準入力で受け (= 木を二度歩かない)、
ほかの検査は、その検査が見る file を stage した時だけ流して、出力の path を stage した path で絞る。
赤なら、名指した file と理由を stderr に 1 行ずつ出して終了コード 1 を返す。 黄 (WARN) は止めない。

使い方: python3 .tooling/docs-check/docs-scan.py ... | python3 .tooling/commit/check_staged_docs.py [--root <agent root>]
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path

DOCS_CHECK_FOLDER = Path(__file__).resolve().parents[1] / "docs-check"
# docs-scan の step のうち、1 つの md の中身だけで決まる赤 (1 = 頭書き、5 = 雛形の埋め忘れ)。 容量 (2) は hook の段 4 が持つ
SCAN_STEPS_OF_ONE_FILE = frozenset({"1", "5"})
# 出力の path の後ろに付く `:<行>` の印
LINE_SUFFIX = re.compile(r":\d+$")
# 決まりの文を持つ file (= 常時 load・profile・skill の md)
RULE_TEXT = re.compile(r"(^|/)(CLAUDE|always|profile)\.md$|(^|/)\.claude/skills/")
RULE_REFERENCE_SOURCE = re.compile(r"(^|/)(CLAUDE|vision|profile|always|_README|SKILL)\.md$")
VISION = re.compile(r"(^|/)vision\.md$")
PLANS = re.compile(r"(^|/)plans/")
PLANS_OR_RESEARCH = re.compile(r"(^|/)(plans|research)/")


@dataclass(frozen=True)
class Check:
    """docs-check の検査 1 本。 gate に当たる md を stage した時だけ流す。"""

    script: str
    gate: re.Pattern[str]
    arguments: tuple[str, ...] = ()


CHECKS = (
    Check("check-positive-form.py", RULE_TEXT),
    Check("check-equals-asides.py", RULE_TEXT),
    Check("check-vision-shape.py", VISION, (".",)),
    Check("check-rule-references.py", RULE_REFERENCE_SOURCE),
    Check("check-unit-body.py", PLANS, (".",)),
    Check("check-bare-files.py", PLANS_OR_RESEARCH, (".",)),
)


def staged_markdown(root: Path) -> list[str]:
    """stage した md の path (追加・変更・改名の先。 root からの相対)。"""
    result = subprocess.run(
        ["git", "-C", str(root), "diff", "--cached", "--name-only", "--no-renames", "--diff-filter=ACMR", "-z", "--", "*.md"],
        capture_output=True, text=True, check=True,
    )
    return [path for path in result.stdout.split("\0") if path]


def names_staged(row_path: str, staged: frozenset[str]) -> bool:
    """検査の出力の path (`path`・`path:行`・`folder/`) が、stage した md を指すか。"""
    path = LINE_SUFFIX.sub("", row_path.removeprefix("./"))
    if path in staged:
        return True
    # folder を指す赤は、その直下に md を stage した commit が出した物
    return path.endswith("/") and any(c.startswith(path) and "/" not in c[len(path):] for c in staged)


def scan_findings(scan_output: str, staged: frozenset[str]) -> list[tuple[str, str]]:
    """docs-scan の出力のうち、stage した md の赤 (path か path:行, 理由)。"""
    found = []
    for row in scan_output.splitlines():
        step, _, rest = row.partition("\t")
        level, _, message = rest.partition("\t")
        if step not in SCAN_STEPS_OF_ONE_FILE or level != "fail":
            continue
        row_path, _, reason = message.partition(": ")
        if names_staged(row_path, staged):
            found.append((row_path.removeprefix("./"), reason))
    return found


def check_findings(check: Check, root: Path, staged: frozenset[str]) -> list[tuple[str, str]]:
    """検査 1 本を流し、出力のうち stage した md の赤 (path か path:行, 理由)。 gate に当たる md が無ければ流さない。"""
    if not any(check.gate.search(path) for path in staged):
        return []
    result = subprocess.run(
        [sys.executable, str(DOCS_CHECK_FOLDER / check.script), *check.arguments],
        cwd=root, capture_output=True, text=True, check=False,
    )
    found = []
    for row in result.stdout.splitlines():
        row_path, _, reason = row.partition("\t")
        if names_staged(row_path, staged):
            found.append((row_path.removeprefix("./"), reason))
    return found


def main() -> int:
    """stage した md の赤を出して、1 件でもあれば 1 を返す。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path.cwd(), help="the agent's root (default: the current folder)")
    root = parser.parse_args().root.resolve()
    started = time.monotonic()
    staged = frozenset(staged_markdown(root))
    if not staged:
        return 0
    found = scan_findings(sys.stdin.read(), staged)
    for check in CHECKS:
        found.extend(check_findings(check, root, staged))
    for path, reason in sorted(set(found)):
        print(f"docs-check: {path}: {reason}", file=sys.stderr)
    seconds = time.monotonic() - started
    if found:
        print(f"docs-check: {len(found)} red in the {len(staged)} md this commit names; fix them before committing", file=sys.stderr)
        return 1
    print(f"docs-check: {len(staged)} md named, no red ({seconds:.1f}s)", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
