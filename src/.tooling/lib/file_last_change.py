"""file が最後に変わった時刻を、git と file の時刻から出す部品。

呼ぶのは `session-end/check_operator_routes.py` (台帳がこの session で変わったか) と `startup/plans_stale.py`
(plan がいつから変わっていないか)。

commit 済みで手元の変更が無い file は、最後の commit の時刻。手元の変更がある・git が追跡していない・git が無視する・
git が答えない file は、file の更新時刻。clone や checkout は file の更新時刻を新しくするので、commit 済みの file には使わない。
"""

from __future__ import annotations

import subprocess
from pathlib import Path

GIT_TIMEOUT_S = 20


def _git(folder: Path, *arguments: str) -> str | None:
    """`folder` で git を打った出力。打てない・失敗した時は None。"""
    try:
        done = subprocess.run(["git", "-C", str(folder), *arguments], capture_output=True, text=True,
                              timeout=GIT_TIMEOUT_S, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return done.stdout.strip() if done.returncode == 0 else None


def last_change(path: Path) -> float:
    """在る file `path` が最後に変わった時刻 (epoch 秒)。"""
    if _git(path.parent, "status", "--porcelain", "--ignored", "--", path.name) == "":
        committed = _git(path.parent, "log", "-1", "--format=%ct", "--", path.name)
        if committed:
            return float(committed)
    return path.stat().st_mtime
