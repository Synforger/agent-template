"""境界になる段のうち git に載せない物の名前を、 folder 名から出す部品。 `extract-operator-words.py` が import して呼ぶ。

境界になる段 = 段の中に `boundary.txt` を持つ段と、 番人の境界の設定 (`guard_areas.py`) が名指す folder の段。 客先や
製品の名前はどの深さの段にも在り得るので、 深さで絞らない。 境界でない段 (= 間に差し込む部やチーム) の名前は普通の語で、
禁じるとその語を持つ file が全部赤になるので出さない。 `_README.md` が無くて段に数えない folder も、 境界なら名前を出す
(= 名前を伏せる側は、 漏れない向きに広く取る)。
外すのは `_` 始まりと、 git が追う階層の名前 (= 公開の道具の名前を自分で禁じない) と、 普通の語の一覧
(= `.tooling/ordinary-tier-names.txt`、 1 行 1 名、 `#` はコメント、 無い機械では空) に載った名前。

shell からは `python3 local_tier_names.py [--root DIR]` が名前を 1 行 1 件、 名前順で出す。
"""

from __future__ import annotations

import subprocess
import sys
from collections.abc import Sequence
from pathlib import Path

from guard_areas import boundary_folder_keys, folder_key
from tier_paths import tier_folders

BOUNDARY_FILE = "boundary.txt"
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


def boundary_tiers(folders: Sequence[Path]) -> list[Path]:
    """`folders` のうち境界になる段。 番人の境界の設定が読めなければ `OSError` か `ValueError`。"""
    named = boundary_folder_keys()
    return [folder for folder in folders if (folder / BOUNDARY_FILE).is_file() or folder_key(folder) in named]


def local_tier_names(root: Path) -> list[str]:
    """境界になる段のうち git に載せない物の名前 (= 重なりを除いた名前順)。 git が答えられなければ
    `subprocess.CalledProcessError`、 番人の境界の設定が読めなければ `OSError` か `ValueError`。"""
    drawn = boundary_tiers(tier_folders(root, with_uncounted=True))
    local = ignored_paths(root, [folder.relative_to(root).as_posix() for folder in drawn])
    return sorted({tier.rsplit("/", 1)[-1] for tier in local} - ordinary_names(root))


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    for name in local_tier_names(root):
        print(name)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
