#!/usr/bin/env python3
"""起動の検査のうち、作業の木だけを読む 3 つ (重複・容量・docs-check) を流して、赤の行だけを出す。

呼ぶのは `startup-status.sh`。

    python3 .tooling/startup/tree_checks.py

3 つは同時に流し、重複・容量・docs-check の順に出す。緑の検査は何も出さず、緑だった時の木の値を repo の git の folder に
検査ごとに控える。値が同じ間は流し直さない。赤は控えない。

木の値は、日付と、エージェントの repo と自分の repo を持つ階層の repo の HEAD・index・差分・追跡外の file の中身。
git で中身を追えない階層 (無視されていて repo も無い) が在る時と、どこかが読めない時は、値が無いので毎回流す。

判定と読み書きと入口が 1 file にあるのは、1 つの命令の分で小さいため (規則の「役割ごとに file」から外れる理由)。
"""

from __future__ import annotations

import hashlib
import re
import subprocess
import sys
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / ".tooling" / "lib"))

from tier_paths import tier_folders  # noqa: E402

# 検査と締めが自分で書く物は、木の値に入れない
GENERATED = (":(exclude,glob)**/session-*-auto-index.jsonl", ":(exclude).tooling/_output")
RECORDS_NAME = "startup-checks"
COLOUR = re.compile(r"\x1b\[[0-9;]*m")
COUNT_LINE = re.compile(r"(PASS|WARN|FAIL):")
FAIL_PREFIX = "  FAIL: "
NO_PAIRS = re.compile(r"\bdup_pairs=0$", re.MULTILINE)


def duplicates_lines(code: int, output: str) -> list[str]:
    """重複の検査の赤の行。緑なら空。"""
    if code != 0:
        return [f"duplicates: (failed, detect-duplicates.py exited {code})"]
    return [] if NO_PAIRS.search(output) else output.splitlines()


def capacity_lines(code: int, output: str) -> list[str]:
    """容量の検査の赤の行。緑なら空。"""
    if code == 0:
        return []
    return output.splitlines() or [f"static_capacity: (failed, check-static-capacity.sh exited {code})"]


def docs_lines(code: int, output: str) -> list[str]:
    """docs-check の赤の行: 数の 1 行と、FAIL ごとの `  fail: <本文>` (持ち主の階層への振り分けが読む)。緑なら空。"""
    if code == 0:
        return []
    lines = COLOUR.sub("", output).splitlines()
    counts = " ".join(line for line in lines if COUNT_LINE.match(line))
    fails = [f"  fail: {line.removeprefix(FAIL_PREFIX)}" for line in lines if line.startswith(FAIL_PREFIX)]
    return [f"docs-check: {counts or f'(failed, docs-check.sh exited {code})'}", *fails]


@dataclass(frozen=True)
class Check:
    """検査 1 つ。`when_missing` は script の無いエージェントで出す行、`red` は終了コードと出力から赤の行を作る。"""

    name: str
    command: tuple[str, ...]
    red: Callable[[int, str], list[str]]
    when_missing: tuple[str, ...] = ()
    with_stderr: bool = False

    @property
    def script(self) -> str:
        return self.command[1]


CHECKS = (
    Check("duplicates", (sys.executable, ".tooling/startup/detect-duplicates.py", "--summary"), duplicates_lines,
          when_missing=("duplicates: (skipped, script not found)",)),
    Check("capacity", ("bash", ".tooling/startup/check-static-capacity.sh"), capacity_lines),
    Check("docs-check", ("bash", ".tooling/docs-check/docs-check.sh"), docs_lines,
          when_missing=("docs-check: (script not found)",), with_stderr=True),
)


def git(repo: Path, *arguments: str, given: bytes | None = None) -> bytes | None:
    """`repo` で git を打った出力。失敗した時は None。"""
    done = subprocess.run(["git", "-C", str(repo), *arguments], input=given, capture_output=True, check=False)
    return done.stdout if done.returncode == 0 else None


def repo_state(repo: Path) -> bytes | None:
    """git が見る 1 つの repo の中身の全部。読めない所があれば None。"""
    head = git(repo, "rev-parse", "HEAD")
    index = git(repo, "ls-files", "--stage")
    diff = git(repo, "diff", "--no-ext-diff", "--no-textconv", "--binary", "HEAD", "--", ".", *GENERATED)
    names = git(repo, "ls-files", "--others", "--exclude-standard", "--", ".", *GENERATED)
    if head is None or index is None or diff is None or names is None:
        return None
    contents = git(repo, "hash-object", "--no-filters", "--stdin-paths", given=names) if names else b""
    return None if contents is None else b"\0".join((head, index, diff, names, contents))


def tree_value(root: Path) -> str | None:
    """3 つの検査が見る物が変われば変わる値。git で追えない所がある時は None。"""
    repos = [root]
    for tier in tier_folders(root):
        if (tier / ".git").exists():
            repos.append(tier)
        elif git(root, "check-ignore", "-q", str(tier)) is not None:
            return None
    digest = hashlib.sha1(date.today().isoformat().encode())
    for repo in repos:
        state = repo_state(repo)
        if state is None:
            return None
        digest.update(state)
    return digest.hexdigest()


def records_folder(root: Path) -> Path | None:
    """緑の控えを置く folder (repo の git の folder の中)。git の repo でなければ None。"""
    found = git(root, "rev-parse", "--git-path", RECORDS_NAME)
    return None if found is None else root / found.decode().strip()


def remembered(record: Path) -> str:
    try:
        return record.read_text(encoding="utf-8")
    except OSError:
        return ""


def run_check(check: Check, root: Path, records: Path | None, value: str | None) -> list[str]:
    """検査 1 つを、要る時だけ流して、出す行を返す。"""
    if not (root / check.script).is_file():
        return list(check.when_missing)
    record = records / check.name if records and value else None
    if record and remembered(record) == value:
        return []
    done = subprocess.run(check.command, cwd=root, text=True, check=False, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT if check.with_stderr else None)
    lines = check.red(done.returncode, done.stdout)
    if record and not lines:
        try:
            record.parent.mkdir(parents=True, exist_ok=True)
            record.write_text(value, encoding="utf-8")
        except OSError:
            pass  # 控えが書けない時は、次の起動で流し直すだけ
    return lines


def main() -> int:
    records = records_folder(ROOT)
    value = tree_value(ROOT) if records else None
    with ThreadPoolExecutor(max_workers=len(CHECKS)) as pool:
        for lines in pool.map(lambda check: run_check(check, ROOT, records, value), CHECKS):
            for line in lines:
                print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
