#!/usr/bin/env python3
"""入れ子の checkout (= `.git` を file で持つ folder) を、木の検査が歩かないための判定の部品。

入れ子の checkout は、別のタブが切った worktree と submodule。 中身は別の木の写しで、 本体の木の一部ではないので、
本体の検査 (= docs-check の走査と journal 整合) に混ぜると、 本体に無い赤が出る。 根の `.git` は folder なので、
本体の根は入れ子に数えない。 呼ぶのは docs-scan.py (= 歩く folder の選別) と journal-integrity.py (= 見つけた file の選別)。
"""

from __future__ import annotations

import os
from functools import lru_cache
from pathlib import Path

GIT_ENTRY = ".git"


@lru_cache(maxsize=None)
def is_nested_checkout(folder: str) -> bool:
    """`folder` が入れ子の checkout か (= `.git` が file で在るか。 folder の `.git` は clone の根で、 ここでは数えない)。"""
    return os.path.isfile(os.path.join(folder, GIT_ENTRY))


def is_inside_nested_checkout(root: Path, relative: Path) -> bool:
    """`root` からの相対 path `relative` の途中の folder に、 入れ子の checkout が在るか。 `root` 自身は数えない。"""
    return any(
        is_nested_checkout(str(root / parent))
        for parent in relative.parents
        if parent != Path(".")
    )
