"""git に載せない階層の名前を folder 名から出す部品。 `extract-operator-words.py` が import して呼ぶ。

載せない階層 = git が `projects/<P>` を無視する物。 出すのは `<P>` と、 その直下の `subprojects/<S>` の folder 名だけ
(= `_` 始まりは除く)。 客先や製品を名指すのはこの 2 段で、 その下の段は親の中の作業の置き場の名前 (= 普通の語) なので
出さない。 普通の語を禁じると、 その語を持つ既存の file が全部赤になり、 誰も commit できなくなる。 載せている階層の
名前も出さない (= 公開の道具の名前を自分で禁じない)。

shell からは `python3 local_tier_names.py [--root DIR]` が名前を 1 行 1 件、 名前順で出す。
"""

from __future__ import annotations

import subprocess
import sys
from collections.abc import Sequence
from pathlib import Path

from tier_paths import tier_folders

# 階層の path の部品の数 (= `projects/<P>` と、 名前を出す一番深い `projects/<P>/subprojects/<S>`)
PROJECT_PARTS = 2
NAMED_PARTS = 4
# `git check-ignore` が答えた時の終了コード (= 0 は無視する path が在る、 1 は無い)
CHECK_IGNORE_ANSWERS = (0, 1)


def ignored_paths(root: Path, paths: Sequence[str]) -> set[str]:
    """`paths` (= `root` からの path) のうち git が無視する物。 git が答えられなければ `subprocess.CalledProcessError`。"""
    if not paths:
        return set()
    command = ["git", "-C", str(root), "check-ignore", "-z", "--stdin"]
    done = subprocess.run(command, input="".join(f"{path}\0" for path in paths), capture_output=True, encoding="utf-8")
    if done.returncode not in CHECK_IGNORE_ANSWERS:
        raise subprocess.CalledProcessError(done.returncode, command, done.stdout, done.stderr)
    return {path for path in done.stdout.split("\0") if path}


def local_tier_names(root: Path) -> list[str]:
    """git に載せない階層の名前 (= 重なりを除いた名前順)。 git が答えられなければ `subprocess.CalledProcessError`。"""
    tiers = [folder.relative_to(root).parts for folder in tier_folders(root)]
    named = [("/".join(parts[:PROJECT_PARTS]), parts[-1]) for parts in tiers if len(parts) <= NAMED_PARTS]
    local_projects = ignored_paths(root, sorted({project for project, _ in named}))
    return sorted({name for project, name in named if project in local_projects})


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    for name in local_tier_names(root):
        print(name)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
