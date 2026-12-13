#!/usr/bin/env python3
"""commit に入る path から、 commit の前に流す試験を選ぶ。 呼ぶのはエージェントの `.githooks/pre-commit`。

出力は、 流す試験の path (= repo の根から) を 1 行ずつ。 全部を流す時は `ALL` の 1 行。 何も無ければ何も出さない。
どの試験がどの道具の約束を守るかは、 約束の表 (`.tooling/contracts.base.txt` と `.tooling/contracts.txt`) が真値で、
ここに path ごとの例外は足さない。 path ごとに上から順に決める:

1. `.tooling/tests/` の試験そのもの → その試験
   `.tooling/tests/` の下の試験でない code (= 試験の手伝い) → その名前を書いている試験。 書いている試験が無ければ `ALL`
2. 表の行の対象 (file か folder) に当たる → その行の守る試験 (`-` の行は試験なし)
3. `.tooling/` の下の code (拡張子か実行の印) で表に当たらない → `ALL`
4. それ以外 (文書・設定・データ・`.tooling/` の外) → なし

表の読みは `docs-check/check-declarations.py` にも在る。 あちらは名前が import できないので、 選ぶのに要る
「対象と試験」だけをここで読む。 表の読みを `lib/` へ移す時は、 2 か所をそこへ寄せる。
読み書きと判定を 1 本に置くのは、 呼び手が 1 つの短い入口だから (= 判定は `select_tests` だけで試せる)。
試験 = tests/test-select-tests.sh
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

TOOLING = ".tooling/"
TEST_PATTERN = "test-*.sh"
TEST_FOLDER = "tests/"
CONTRACT_FILES = ("contracts.base.txt", "contracts.txt")
CODE_SUFFIXES = (".py", ".sh", ".mjs", ".js")
EXECUTABLE_MODE = "100755"
ALL = "ALL"


@dataclass(frozen=True)
class Change:
    """commit に入る path 1 つ。 path は repo の根から。"""

    path: str
    is_executable: bool


def contract_tests(base_text: str, own_text: str) -> dict[str, set[str]]:
    """2 枚の表を足した「対象 → 守る試験」 (path は `.tooling/` から)。 試験の無い対象は空の集まりで残す。
    派生の `!<対象>` の行は、 型の表のその対象の行を外す。"""
    dropped = {line.split("#")[0].strip()[1:].split("|")[0].strip().lstrip("?")
               for line in own_text.splitlines() if line.strip().startswith("!")}
    targets: dict[str, set[str]] = {}
    for text, skipped in ((base_text, dropped), (own_text, set())):
        for line in text.splitlines():
            parts = [part.strip() for part in line.split("#")[0].split("|")]
            if len(parts) != 3 or not parts[0] or parts[0].startswith("!"):
                continue
            target = parts[0].lstrip("?").rstrip("/")
            if target in skipped:
                continue
            tests = targets.setdefault(target, set())
            if parts[1] != "-" and not parts[1].startswith("- "):
                tests.add(parts[1])
    return targets


def helper_users(tests: dict[str, str], helper: str) -> set[str]:
    """試験の手伝い 1 本の名前 (= Python が import する拡張子なしの名前) を書いている試験。 `tests` は試験の path と中身。"""
    name = re.compile(rf"\b{re.escape(Path(helper).stem)}\b")
    return {test for test, text in tests.items() if name.search(text)}


def select_tests(changes: list[Change], targets: dict[str, set[str]], tests: dict[str, str]) -> set[str] | None:
    """流す試験 (path は `.tooling/` から)。 全部を流す時は None。 `tests` は試験の path と中身。"""
    selected: set[str] = set()
    for change in changes:
        if not change.path.startswith(TOOLING):
            continue
        path = change.path[len(TOOLING):]
        name = path.removeprefix(TEST_FOLDER)
        if path.startswith(TEST_FOLDER) and "/" not in name and Path(name).match(TEST_PATTERN):
            selected.add(path)
            continue
        if path.startswith(TEST_FOLDER) and (path.endswith(CODE_SUFFIXES) or change.is_executable):
            users = helper_users(tests, path)
            if not users:
                return None
            selected.update(users)
            continue
        hits = [tests for target, tests in targets.items() if path == target or path.startswith(target + "/")]
        if hits:
            selected.update(*hits)
        elif path.endswith(CODE_SUFFIXES) or change.is_executable:
            return None
    return selected


def staged_changes(root: Path) -> list[Change]:
    """index に入っている変更。 名前を変えた file は、 前の path と後の path の両方を出す。
    hook が渡す `GIT_INDEX_FILE` はそのまま使う (= `git commit -- <path>` の時は、 その commit の中身だけが見える)。"""
    raw = subprocess.run(
        ["git", "-C", str(root), "diff", "--cached", "--raw", "-z", "--no-renames"],
        capture_output=True, check=True,
    ).stdout.decode("utf-8", "surrogateescape")
    fields = raw.split("\0")
    # -z の --raw は「:<前の mode> <後の mode> … <状態>」と path が交互に並ぶ
    return [Change(path, EXECUTABLE_MODE in header.lstrip(":").split()[:2]) for header, path in zip(fields[::2], fields[1::2])]


def load_tests(tooling: Path) -> dict[str, str]:
    """この派生の試験の path (= `.tooling/` から) と中身。"""
    return {str(test.relative_to(tooling)): test.read_text(encoding="utf-8", errors="replace")
            for test in sorted((tooling / TEST_FOLDER).glob(TEST_PATTERN))}


def load_text(path: Path) -> str:
    """表 1 枚の中身。 派生が持たない表は空。"""
    return path.read_text(encoding="utf-8") if path.is_file() else ""


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2], help="エージェントの repo の根")
    root = parser.parse_args(argv).root.resolve()
    tooling = root / TOOLING
    targets = contract_tests(*(load_text(tooling / name) for name in CONTRACT_FILES))
    selected = select_tests(staged_changes(root), targets, load_tests(tooling))
    if selected is None:
        print(ALL)
        return 0
    # 消した試験と、 この派生が持たない試験は流せない
    for test in sorted(selected):
        if (tooling / test).is_file():
            print(TOOLING + test)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
