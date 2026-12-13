#!/usr/bin/env python3
"""起動の検査の `plans_stale:` の行: この階層の生きている plan のうち、長く変わっていない物の数と名前。

呼ぶのは `startup-status.sh`。階層は環境変数 `AGENT_TIER` (無ければ `normal`)。ほかの階層の plan は読まない
(= 名前がほかの境界の物でありうる)。生きている plan は、階層の `plans/` の下の `.md` のうち、`_` 始まりの file と
folder (`_README.md`・`_template.md`・`_archive/`) を除いた物。頭書きが `status: not-started` の計画 (着手が先の仕事) は、
`start:` の有無によらず数えない (= 着手の日は Deck の行の `due` だけが持ち、期限は Deck が出す)。
変わった時刻は `lib/file_last_change.py` が出す。

    python3 .tooling/startup/plans_stale.py [--root DIR]
"""

from __future__ import annotations

import argparse
import os
import re
import sys
import time
from collections.abc import Sequence
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(DEFAULT_ROOT / ".tooling" / "lib"))

from file_last_change import last_change  # noqa: E402

FRONTMATTER_MARK = "---"
STATUS_FIELD = re.compile(r"status:\s*[\"']?(?P<value>[^\"'\s]*)[\"']?\s*")
NOT_STARTED = "not-started"
NORMAL_TIER = "normal"
STALE_DAYS = 14
DAY_S = 86400


def living_plans(folder: Path) -> list[Path]:
    """`plans/` の下の生きている plan。folder が無ければ空。"""
    return sorted(path for path in folder.rglob("*.md")
                  if not any(part.startswith("_") for part in path.relative_to(folder).parts))


def is_not_started(text: str) -> bool:
    """頭書き (先頭の `---` から次の `---` まで) の `status` が `not-started` か。頭書きが無い・閉じていなければ偽。"""
    lines = text.splitlines()
    if not lines or lines[0].strip() != FRONTMATTER_MARK:
        return False
    for end, line in enumerate(lines[1:], start=1):
        if line.strip() == FRONTMATTER_MARK:
            return any(found and found["value"] == NOT_STARTED
                       for found in map(STATUS_FIELD.fullmatch, lines[1:end]))
    return False


def is_waiting_for_start(path: Path) -> bool:
    """着手が先の計画か (= 数えない物)。読めない file は数える側に残す。"""
    try:
        return is_not_started(path.read_text(encoding="utf-8"))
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
               if not is_waiting_for_start(path)]
    print(stale_line(changed, time.time()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
