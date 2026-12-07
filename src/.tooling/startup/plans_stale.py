#!/usr/bin/env python3
"""起動の検査の `plans_stale:` の行: この階層の生きている plan のうち、長く変わっていない物の数と名前。

呼ぶのは `startup-status.sh`。階層は環境変数 `AGENT_TIER` (無ければ `normal`)。ほかの階層の plan は読まない
(= 名前がほかの境界の物でありうる)。生きている plan は、階層の `plans/` の下の `.md` のうち、`_` 始まりの file と
folder (`_README.md`・`_template.md`・`_archive/`) と、先の事の一覧 `later.md` を除いた物。先の事 (頭書きに
`status: not-started` と `start:` が揃った計画) は、着手の日が先でも来ていても数えない (= 日が来た物は `plans_due.py` が出す)。
変わった時刻は `lib/file_last_change.py` が出す。

    python3 .tooling/startup/plans_stale.py [--root DIR]
"""

from __future__ import annotations

import argparse
import os
import sys
import time
from collections.abc import Sequence
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(DEFAULT_ROOT / ".tooling" / "lib"))

from file_last_change import last_change  # noqa: E402
from plans_later import LATER_FILE, plan_later_item  # noqa: E402

NORMAL_TIER = "normal"
STALE_DAYS = 14
DAY_S = 86400


def living_plans(folder: Path) -> list[Path]:
    """`plans/` の下の生きている plan。folder が無ければ空。"""
    return sorted(path for path in folder.rglob("*.md")
                  if not any(part.startswith("_") for part in path.relative_to(folder).parts)
                  and path.relative_to(folder).as_posix() != LATER_FILE)


def is_later(path: Path) -> bool:
    """先の事の計画か (= 数えずに `plans_due.py` へ渡す物)。読めない file は先の事ではない。"""
    try:
        return plan_later_item(path.name, path.read_text(encoding="utf-8")) is not None
    except OSError:
        return False


def stale_line(changed: Sequence[tuple[str, float]], now: float) -> str:
    """(plan の名前, 変わった時刻) の並びから、起動の検査の 1 行を作る。"""
    stale = [name for name, changed_at in changed if now - changed_at >= STALE_DAYS * DAY_S]
    if not stale:
        return "plans_stale: 0"
    return f"plans_stale: {len(stale)} ({STALE_DAYS} 日以上変わっていない: {', '.join(stale)})"


def main(argv: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(description="長く変わっていない plan を数える")
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT)
    root = parser.parse_args(argv).root.resolve()
    tier = (os.environ.get("AGENT_TIER") or NORMAL_TIER).strip("/")
    folder = (root if tier == NORMAL_TIER else root / tier) / "plans"
    changed = [(path.relative_to(folder).as_posix(), last_change(path)) for path in living_plans(folder)
               if not is_later(path)]
    print(stale_line(changed, time.time()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
