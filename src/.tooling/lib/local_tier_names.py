"""git に載せない階層の名前を folder 名から出す部品。 `extract-operator-words.py` が import して呼ぶ。

載せない階層 = git が無視する階層 (= 無視された段と、 その下の段の全部)。 客先や製品の名前はどの深さにも在り得る
(= `tiers/<A>/tiers/<B>/tiers/<客先>`) ので、 深さで絞らずに全部の名前を出す。 `_README.md` が無くて段に数えない folder の
名前も出す (= 名前を伏せる側は、 漏れない向きに広く取る)。
外すのは `_` 始まりと、 載せている階層の名前 (= 公開の道具の名前を自分で禁じない) と、 普通の語の一覧
(= `.tooling/ordinary-tier-names.txt`、 1 行 1 名、 `#` はコメント、 無い機械では空) に載った名前。 仕事のやり方を表す
段の名前のような普通の語を禁じると、 その語を持つ file が全部赤になり、 誰も commit できなくなるためだ。

shell からは `python3 local_tier_names.py [--root DIR]` が名前を 1 行 1 件、 名前順で出す。
"""

from __future__ import annotations

import subprocess
import sys
from collections.abc import Sequence
from pathlib import Path

from tier_paths import tier_folders

ORDINARY_NAMES_FILE = ".tooling/ordinary-tier-names.txt"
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


def ordinary_names(root: Path) -> set[str]:
    """禁じない普通の語の一覧 (= 無い時は空)。"""
    path = root / ORDINARY_NAMES_FILE
    if not path.is_file():
        return set()
    lines = (line.split("#", 1)[0].strip() for line in path.read_text(encoding="utf-8").splitlines())
    return {line for line in lines if line}


def local_tier_names(root: Path) -> list[str]:
    """git に載せない階層の名前 (= 重なりを除いた名前順)。 git が答えられなければ `subprocess.CalledProcessError`。"""
    tiers = [folder.relative_to(root).as_posix() for folder in tier_folders(root, with_uncounted=True)]
    local = ignored_paths(root, tiers)
    return sorted({tier.rsplit("/", 1)[-1] for tier in local} - ordinary_names(root))


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    for name in local_tier_names(root):
        print(name)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
