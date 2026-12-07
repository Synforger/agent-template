#!/usr/bin/env python3
"""階層の頭のタブが直近 7 日に自分で打った読む・探す・試験の呼びの割合と、 子に渡した単位の数を 1 行にする起動の検査の段の入口。

`startup-status.sh` が起動のたびに呼ぶ (= 起動の検査の `step_parent_hands`)。 既定は起動した階層 (= `AGENT_TIER`、 無ければ normal) の 1 行で、
行の持ち主は行が名指す階層 (= `owner_routing.py` がその階層のタブにだけ出す)。 頭が手を動かした割合を、 その階層の頭が起動の画面で読むための段。

出す行 (階層 1 つに 1 行):
  parent_hands: <階層> 7d head read/search/test <n> of <m> calls (<p>%; read <r> search <s> test <t>) / child units <k> / turns at 12+ <u> (<c> calls)
    m          頭の会話の道具の呼びの全部 (= 7 日の窓の内)。 0 の時の割合は none
    child units  その間に `tabs new` で立てた子の数
    turns at   起動の turn を除いて、 読む・探す・試験が `HAND_LIMIT` に届いた turn の数とその呼びの数 (= hook の `[hands]` の行が出た turn)

数えの判定は `lib/parent_hands.py`、 記録の読みは `lib/parent_hands_store.py`。

走らせ方:
  python3 .tooling/startup/parent_hands_line.py                 起動した階層の 1 行
  python3 .tooling/startup/parent_hands_line.py --tier <階層>    名指した階層の 1 行
  python3 .tooling/startup/parent_hands_line.py --all-tiers     記録に在る全部の階層 (= 測りの手で流す時)
"""
import argparse
import os
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from parent_hands import WINDOW_DAYS, week_line  # noqa: E402
from parent_hands_store import fixed_path, head_sessions, tier_turns  # noqa: E402

NORMAL_TIER = "normal"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", default=str(Path(__file__).resolve().parents[2]), help="エージェントの folder")
    parser.add_argument("--tier", default=os.environ.get("AGENT_TIER") or NORMAL_TIER)
    parser.add_argument("--all-tiers", action="store_true")
    args = parser.parse_args()
    sessions = head_sessions(fixed_path(), Path(args.root).resolve().name)
    tiers = sorted(sessions) if args.all_tiers else [args.tier]
    since = datetime.now(timezone.utc) - timedelta(days=WINDOW_DAYS)
    home = Path.home()
    for tier in tiers:
        print(week_line(tier, tier_turns(home, sessions.get(tier, []), since)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
