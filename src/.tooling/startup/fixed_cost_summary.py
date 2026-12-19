"""起動・起こし・締めの固定費の記録 (hook `hooks/fixed_cost.py` が書く) を読み、起動の検査の 1 行か、1 日 1 行か、階層ごとの表にする。

  python3 .tooling/startup/fixed_cost_summary.py            起動の検査の 1 行 (直近 7 日の全体と今の階層)
  python3 .tooling/startup/fixed_cost_summary.py --root <agent の folder>   今の階層を数える agent (無ければこの script の agent)
  python3 .tooling/startup/fixed_cost_summary.py --daily    1 日 1 行 (起動・入れ替え・起こし・締めの回数・中央値・計)
  python3 .tooling/startup/fixed_cost_summary.py --by-tier  agent と階層ごとの表 (どのプロジェクトがどれだけ減らしたか)
種類は 4 つ: 起動 (新しい会話。階層のタブ・子のタブ・手で開いた会話) / 入れ替え / 起こし (眠りの後の開き直し) / 締め。
起動と入れ替えは、hook が起動の手順を読み終えた所で切った行 (`cut` を持つ行) だけを数える。切り方を直す前の行は
最初の Stop までの仕事を含むので、`--daily` が境目の 1 行の前に「前の切り方」と印を付けて出すだけにし、書き換えない。
「この階層」は、階層と agent の folder の名前の両方が同じ行を数える (= `normal` の名前は agent ごとに在る)。
写しのタブ (fork) は元の会話の先頭を引き継ぐので、同じ会話の起動の行が別の session・時刻・タブで重ねて書かれる。
読む時に、量が全部同じ行を最初の 1 本だけ数える (`without_copies`。`startup_size.py` も `load` を通して同じ数え方になる)。
線は引かず素の値で出す。記録が無い時は `fixed_cost: no record yet`。
"""

import json
import os
import statistics
import sys
import time
from collections import defaultdict
from pathlib import Path

DAYS = 7
GROUPS = (("boot", "起動"), ("rollover", "入れ替え"), ("wake", "起こし"), ("close", "締め"))
OLD_MARK = " (前の切り方)"
# 同じ会話の行を見分ける欄。 写しのタブ (fork) は元の会話の先頭を引き継ぐので、 起動の手順を読み終えた所までの量
# (answers・context_tokens・used_tokens・used_weighted) が元と一致する。 session・ts・tab は写しごとに変わるので使わない。
SAME_CONVERSATION_FIELDS = (
    "agent_dir", "tier", "phase", "kind", "answers", "context_tokens", "used_tokens", "used_weighted",
)


def without_copies(rows: list[dict]) -> list[dict]:
    """同じ会話の行を最初の 1 本だけにした並び。 量が 0 の行 (= 起こしの印だけの行) は会話を特定できないので全部残す。"""
    seen: set[tuple] = set()
    kept = []
    for row in rows:
        key = tuple(row.get(field) for field in SAME_CONVERSATION_FIELDS)
        if row.get("used_tokens") and key in seen:
            continue
        seen.add(key)
        kept.append(row)
    return kept


def load() -> list[dict]:
    root = os.environ.get("AGENT_PLATFORM_ROOT", os.path.expanduser("~/agent-platform"))
    path = os.path.join(root, "state", "token-usage", "fixed.jsonl")
    rows = []
    try:
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                try:
                    rows.append(json.loads(line))
                except ValueError:
                    continue
    except OSError:
        pass
    return without_copies(rows)


def group_of(row: dict) -> str:
    if row.get("phase") == "close":
        return "close"
    kind = row.get("kind")
    return kind if kind in ("rollover", "wake") else "boot"


def boundary(rows: list[dict]) -> str | None:
    """新しい切り方の最初の行の時刻 (= 前後の境目)。まだ無ければ None。"""
    return next((r["ts"] for r in rows if "cut" in r), None)


def is_counted(row: dict) -> bool:
    return row.get("phase") == "close" or "cut" in row


def brief(rows: list[dict]) -> str:
    if not rows:
        return "0 回"
    used = statistics.median(r["used_weighted"] for r in rows) / 1e3
    total = sum(r["used_weighted"] for r in rows) / 1e3
    return f"{len(rows)} 回・中央値 {used:.0f}k・計 {total:.0f}k"


def by_group(rows: list[dict]) -> dict[str, list[dict]]:
    groups: dict[str, list[dict]] = defaultdict(list)
    for r in rows:
        groups[group_of(r)].append(r)
    return groups


def line_of(rows: list[dict]) -> str:
    groups = by_group(rows)
    return " / ".join(f"{name} {brief(groups[key])}" for key, name in GROUPS)


def daily(rows: list[dict]) -> list[str]:
    """1 日 1 行。境目より前の行は「前の切り方」の印を付けて分け、境目に 1 行を挟む。"""
    edge = boundary(rows)
    days: dict[tuple[bool, str], list[dict]] = defaultdict(list)
    for r in rows:
        days[(edge is not None and r["ts"] >= edge, r["ts"][:10])].append(r)
    lines, edge_shown = [], False
    for (is_new, day), day_rows in sorted(days.items()):
        if is_new and not edge_shown:
            lines.append(f"--- {edge[:16].replace('T', ' ')} から、起動と入れ替えは起動の手順を読み終えた所で切る ---")
            edge_shown = True
        lines.append(f"{day} {line_of(day_rows)}{'' if is_new else OLD_MARK}")
    return lines


def within_days(rows: list[dict]) -> list[dict]:
    since = time.strftime("%Y-%m-%d", time.localtime(time.time() - DAYS * 86400))
    return [r for r in rows if r.get("ts", "") >= since]


def recent(rows: list[dict]) -> list[dict]:
    return [r for r in within_days(rows) if is_counted(r)]


def agent_name() -> str:
    """今の階層を数える agent の folder の名前 (`--root` が無ければ、この script を持つ agent)。"""
    if "--root" in sys.argv[:-1]:
        return Path(sys.argv[sys.argv.index("--root") + 1]).resolve().name
    return Path(__file__).resolve().parents[2].name


def main() -> None:
    rows = load()
    if not rows:
        print("fixed_cost: no record yet")
        return
    if "--daily" in sys.argv:
        print("\n".join(daily(rows)))
        return
    counted = recent(rows)
    if "--by-tier" in sys.argv:
        tiers = defaultdict(list)
        for r in counted:
            tiers[(r.get("agent_dir") or "?", r.get("tier") or "-")].append(r)
        print(f"直近 {DAYS} 日 (重みつき) | agent | 階層 | " + " | ".join(name for _, name in GROUPS))
        for (agent, tier), tier_rows in sorted(tiers.items(), key=lambda kv: -sum(r["used_weighted"] for r in kv[1])):
            groups = by_group(tier_rows)
            print(f"{agent} | {tier} | " + " | ".join(brief(groups[key]) for key, _ in GROUPS))
        return
    tier = os.environ.get("AGENT_TIER", "normal")
    agent = agent_name()
    mine = by_group([r for r in counted if r.get("tier") == tier and r.get("agent_dir") == agent])
    mine_text = " / ".join(f"{name} {brief(mine[key])}" for key, name in GROUPS if mine[key]) or "0 回"
    print(f"fixed_cost: 直近 {DAYS} 日 (重みつき) {line_of(counted)} | この階層: {mine_text}")


if __name__ == "__main__":
    main()
