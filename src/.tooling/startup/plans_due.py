#!/usr/bin/env python3
"""起動の検査の `plans_due:` の行: 着手の日が来た先の事 (今日 >= start) の数と名前。

呼ぶのは `startup-status.sh`。先の事は、計画の頭書きの `status: not-started` と `start: YYYY-MM-DD`、
階層の `plans/later.md` の `- 日付 | 何を | 何のため | 何を待つか` の行 (読み方は `lib/plans_later.py`、決めの真値は
エージェントの `plans/_README.md § 先の事`)。日付が読めない物も、直す要があるので `日付が読めない` と付けて数える。

読むのは、起動した階層 (環境変数 `AGENT_TIER`、無ければ `normal`) とその下の階層の `plans/` だけ。上の階層と
ほかの枝は読まない (= ほかの境界の物でありうる)。出す形:

    plans_due: 0                                          自分の階層に日が来た物が無い
    plans_due: <数> (日が来た先の事: <名前>; <名前>)         自分の階層の物
    others: plans_due <数> (owner <階層>)                  下の階層の物 (= 持ち主が起きていなければ見た側が起こす)

    python3 .tooling/startup/plans_due.py [--root DIR] [--today YYYY-MM-DD]
"""

from __future__ import annotations

import argparse
import os
import sys
from collections.abc import Sequence
from datetime import date
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(DEFAULT_ROOT / ".tooling" / "lib"))

from plans_later import LATER_FILE, LaterItem, later_file_items, parse_date, plan_later_item  # noqa: E402
from tier_paths import PROJECTS_DIR, SUBPROJECTS_DIR, child_tiers  # noqa: E402

NORMAL_TIER = "normal"
PLANS_DIR = "plans"
WHAT_LIMIT = 40
UNREADABLE_DATE = "日付が読めない"


def tier_chain(root: Path, tier: str) -> list[str]:
    """階層とその下の階層 (サブプロが何段でも)。自分が先頭で、親が子より先。"""
    base = root if tier == NORMAL_TIER else root / tier
    chain = [tier]

    def walk(parent: Path) -> None:
        for folder in child_tiers(parent):
            chain.append(folder.relative_to(root).as_posix())
            walk(folder / SUBPROJECTS_DIR)

    walk(base / (PROJECTS_DIR if tier == NORMAL_TIER else SUBPROJECTS_DIR))
    return chain


def read_text(path: Path) -> str:
    """file の本文。読めなければ空。"""
    try:
        return path.read_text(encoding="utf-8")
    except OSError:
        return ""


def tier_items(plans_folder: Path) -> list[LaterItem]:
    """1 つの階層の `plans/` にある先の事の全部。`_` 始まりの file と folder は読まない。"""
    items: list[LaterItem] = []
    for path in sorted(plans_folder.rglob("*.md")):
        parts = path.relative_to(plans_folder).parts
        if any(part.startswith("_") for part in parts):
            continue
        source = path.relative_to(plans_folder).as_posix()
        text = read_text(path)
        if source == LATER_FILE:
            items += later_file_items(source, text)
        else:
            item = plan_later_item(source, text)
            if item:
                items.append(item)
    return items


def item_name(item: LaterItem) -> str:
    """行に並べる名前: 計画は file 名、`later.md` は行番号と何をするか。日付が読めなければ印を付ける。"""
    where = item.source if item.line == 0 else f"{item.source}:{item.line} {item.what[:WHAT_LIMIT]}"
    return f"{where} ({UNREADABLE_DATE})" if item.start is None else where


def due_names(items: Sequence[LaterItem], today: date) -> list[str]:
    """日が来た (日付が読めない物も含む) 先の事の名前。"""
    return [item_name(item) for item in items if item.is_due(today)]


def report_lines(due_by_tier: Sequence[tuple[str, list[str]]], me: str) -> list[str]:
    """(階層, 日が来た物の名前) の並び (自分が先頭) から、出す行。"""
    own = next((names for tier, names in due_by_tier if tier == me), [])
    lines = [f"plans_due: {len(own)} (日が来た先の事: {'; '.join(own)})" if own else "plans_due: 0"]
    lines += [f"others: plans_due {len(names)} (owner {tier})" for tier, names in due_by_tier if tier != me and names]
    return lines


def main(argv: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(description="着手の日が来た先の事を出す")
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT)
    parser.add_argument("--today", help="今日の日付 YYYY-MM-DD (試験と確かめ用。無ければこの機械の今日)")
    args = parser.parse_args(argv)
    today = parse_date(args.today) if args.today else date.today()
    if today is None:
        parser.error("--today は YYYY-MM-DD で書く")
    root = args.root.resolve()
    me = (os.environ.get("AGENT_TIER") or NORMAL_TIER).strip("/")
    due_by_tier = []
    for tier in tier_chain(root, me):
        folder = (root if tier == NORMAL_TIER else root / tier) / PLANS_DIR
        due_by_tier.append((tier, due_names(tier_items(folder), today)))
    print("\n".join(report_lines(due_by_tier, me)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
