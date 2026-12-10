"""番人の境界の設定が名指す folder を読む部品。 `local_tier_names.py` が呼ぶ。

読むのは番人の `areas.txt` と、 境界ごとの `areas/<境界>/areas.txt`。 置き場は `guard-place.sh` に訊く。
行は `<境界の名前> <folder> ...` で、 次のように読む。
- `_` で始まる名前の行は、 境界を作らないので読まない
- 名前に `*` の在る行の `<folder>/*` は、 直下の folder の 1 つずつが境界
- 名前に `*` の無い行の `<folder>/*` は、 `<folder>` を名指す
- `/`・`~`・`$` のどれでも始まらない語 (= 別の機械の行き先 `host:…` など) は、 この機械の folder ではないので数えない

設定の無い機械では空を返す。 在るのに読めない時は例外にする (= 境界が分からないまま空を返すと、 伏せるはずの名前が出る)。
"""

from __future__ import annotations

import os
import shlex
import subprocess
import unicodedata
from pathlib import Path

GUARD_PLACE = Path(__file__).resolve().parent / "guard-place.sh"
AREAS_FILE = "areas.txt"
#: 境界ごとの設定の folder の名前
AREAS_FOLDER = "areas"


def folder_key(folder: Path) -> str:
    """同じ folder を同じ綴りにした物 (= link を辿り、 大文字小文字と Unicode の合成の違いを畳む)。"""
    return unicodedata.normalize("NFC", os.path.realpath(folder)).casefold()


def _setting(name: str) -> Path:
    """番人の設定の置き場。 訊けなければ `OSError`。"""
    done = subprocess.run(["bash", "-c", '. "$1" && guard_place "$2"', "_", str(GUARD_PLACE), name],
                          capture_output=True, encoding="utf-8")
    if done.returncode != 0 or not done.stdout.strip():
        raise OSError(f"guard-place.sh cannot say where {name} is: {done.stderr.strip()}")
    return Path(done.stdout.strip())


def _folders_of(line: str) -> list[Path]:
    """境界の設定の 1 行が名指す folder。 行が壊れていれば `ValueError`。"""
    words = shlex.split(line, comments=True)
    if len(words) < 2 or words[0].startswith("_"):
        return []
    per_child = "*" in words[0]
    folders: list[Path] = []
    for word in words[1:]:
        if not word.startswith(("/", "~", "$")):
            continue
        folder = Path(os.path.expanduser(os.path.expandvars(word.removesuffix("/*"))))
        if per_child and word.endswith("/*"):
            folders += [child for child in folder.iterdir() if child.is_dir()] if folder.is_dir() else []
        else:
            folders.append(folder)
    return folders


def boundary_folder_keys() -> set[str]:
    """番人の境界の設定が名指す folder の全部 (`folder_key` の綴り)。 読めなければ `OSError` か `ValueError`。"""
    files = [_setting(AREAS_FILE), *sorted(_setting(AREAS_FOLDER).glob(f"*/{AREAS_FILE}"))]
    keys: set[str] = set()
    for file in files:
        if not os.path.lexists(file):
            continue
        for line in file.read_text(encoding="utf-8").splitlines():
            keys.update(folder_key(folder) for folder in _folders_of(line))
    return keys
