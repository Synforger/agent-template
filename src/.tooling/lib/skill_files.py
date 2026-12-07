#!/usr/bin/env python3
"""skill の folder に在る md (= SKILL.md と、 場面ごとに割った続きの file) を見分ける部品。

skill は `.claude/skills/<名前>/SKILL.md` を持つ folder で、 決まりの文はその folder の直下の md 全部に在る。
SKILL.md の無い folder (= `_archive/` など) の md は skill でない。 ルールの台帳と、 決まりの文の検査
(= check-positive-form・check-equals-asides・docs-check・precommit-conflict-check) が同じ線で拾うための 1 か所。
python からは import し (= `skill_files` / `keeps`)、 shell からは次の 2 つで呼ぶ:
  python3 skill_files.py [<folder>...]   その folder (既定は今の folder) の skill の md を、 渡した形の path で 1 行 1 件
  python3 skill_files.py --filter        標準入力の path のうち、 skills の下で skill でない物を落として出す
"""

from __future__ import annotations

import sys
from pathlib import Path

SKILLS_PARTS = (".claude", "skills")
SKILL_FILE_GLOB = ".claude/skills/*/*.md"
SKILL_ENTRY = "SKILL.md"


def under_skills(path: Path) -> bool:
    """path が `.claude/skills/` の下に在るか。"""
    parts = path.parts
    return any(parts[i:i + 2] == SKILLS_PARTS for i in range(len(parts) - 1))


def is_skill_file(path: Path) -> bool:
    """`.claude/skills/<名前>/<file>.md` の形で、 同じ folder に SKILL.md が在るか。"""
    return (path.suffix == ".md" and path.parts[-4:-2] == SKILLS_PARTS
            and (path.parent / SKILL_ENTRY).exists())


def keeps(path: Path) -> bool:
    """決まりの文の検査に残す path か (= skills の下なら skill の md だけ、 それ以外はそのまま残す)。"""
    return not under_skills(path) or is_skill_file(path)


def skill_files(folder: Path) -> list[Path]:
    """folder (= エージェントの根か階層の folder) の skill の md。 名前順。"""
    return sorted(p for p in folder.glob(SKILL_FILE_GLOB) if is_skill_file(p))


def main(argv: list[str]) -> int:
    if argv == ["--filter"]:
        for line in sys.stdin:
            path = line.rstrip("\n")
            if path and keeps(Path(path)):
                print(path)
        return 0
    for folder in argv or ["."]:
        for path in skill_files(Path(folder)):
            print(path.as_posix())
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
