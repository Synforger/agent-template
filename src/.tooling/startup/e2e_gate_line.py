#!/usr/bin/env python3
"""手元の e2e の関所が直近 24 時間に止めた数と、 打ったタブを起動の検査の 1 行にする。

`startup-status.sh` が起動のたびに呼ぶ (= 起動の検査の `step_e2e_gate`)。 行の持ち主は機械を持つ normal で、 派生が
`row-owners.txt` に `e2e_gate <階層>` と書けばその階層のタブにだけ今の行で出し、 ほかの階層には `others:` の 1 行にまとまる。
記録 `state/platform/e2e-gate.jsonl` は `hooks/test_time_gate.py` が止めた時と通した時に 1 行ずつ足す (形は `lib/e2e_gate.py` の `log_row`:
`at`・`verdict` (blocked か allowed)・`missing`・`sid`・`parent`・`tier`・`cwd`・`command`)。 この段は読むだけで、 書かない。

出す行 (1 行):
  e2e_gate: ok (0 blocked, <N> allowed in the last 24h)
  e2e_gate: <N> blocked in the last 24h (<sid> <tier> x<数>[ child of <親>], …)    打ったタブごと、 多い順
  e2e_gate: UNKNOWN (<理由>)                                                        記録が読めない時 (= 0 や ok で埋めない)
記録の無い機械は ok (= 関所がまだ何も見ていない)。 読めない行は数えず、 全部が読めない時だけ UNKNOWN。

走らせ方:
  python3 .tooling/startup/e2e_gate_line.py
  (`E2E_GATE_FILE` で記録の在処を、 `E2E_GATE_NOW` (ISO 8601、 時差つき) で今の時刻を差し替えられる)
"""
import json
import os
from collections import Counter
from datetime import datetime, timedelta
from pathlib import Path

PLATFORM_ROOT = Path(os.environ.get("AGENT_PLATFORM_ROOT") or Path.home() / "agent-platform")
LOG_FILE = Path(os.environ.get("E2E_GATE_FILE") or PLATFORM_ROOT / "state/platform/e2e-gate.jsonl")
WINDOW = timedelta(hours=24)
VERDICT_BLOCKED, VERDICT_ALLOWED = "blocked", "allowed"
#: 打ったタブを並べる数の上限 (= 多い順。 残りは `+<数> more`)
LISTED_TABS = 5


def now() -> datetime:
    """今の時刻 (= `E2E_GATE_NOW` が在ればそれ)。"""
    given = os.environ.get("E2E_GATE_NOW")
    return datetime.fromisoformat(given) if given else datetime.now().astimezone()


def recent_rows(text: str, start: datetime) -> tuple[list[dict], int]:
    """記録の行のうち、 `start` 以後で読める物と、 読めなかった行の数。"""
    rows: list[dict] = []
    unreadable = 0
    for line in text.splitlines():
        if not line.strip():
            continue
        try:
            row = json.loads(line)
            at = datetime.fromisoformat(row["at"])
            verdict = row["verdict"]
        except (ValueError, KeyError, TypeError):
            unreadable += 1
            continue
        if at.tzinfo and at >= start and verdict in (VERDICT_BLOCKED, VERDICT_ALLOWED):
            rows.append(row)
    return rows, unreadable


def tab_label(sid: str, tier: str, parent: str, count: int) -> str:
    """打ったタブ 1 つの見せ方 (= `<sid> <tier> x<数>`、 子なら `child of <親>` を足す)。"""
    return f"{sid or '(no tab)'} {tier or '(no tier)'} x{count}" + (f" child of {parent}" if parent else "")


def line_for(rows: list[dict]) -> str:
    """直近の行から、 起動の検査の 1 行。"""
    blocked = [row for row in rows if row["verdict"] == VERDICT_BLOCKED]
    if not blocked:
        return f"e2e_gate: ok (0 blocked, {len(rows)} allowed in the last 24h)"
    tabs = Counter((str(row.get("sid") or ""), str(row.get("tier") or ""), str(row.get("parent") or "")) for row in blocked)
    ranked = tabs.most_common()
    listed = [tab_label(sid, tier, parent, count) for (sid, tier, parent), count in ranked[:LISTED_TABS]]
    if len(ranked) > LISTED_TABS:
        listed.append(f"+{len(ranked) - LISTED_TABS} more")
    return f"e2e_gate: {len(blocked)} blocked in the last 24h ({', '.join(listed)})"


def main() -> int:
    if not LOG_FILE.exists():
        print("e2e_gate: ok (0 blocked, 0 allowed in the last 24h)")
        return 0
    try:
        text = LOG_FILE.read_text(encoding="utf-8")
        rows, unreadable = recent_rows(text, now() - WINDOW)
    except (OSError, ValueError) as error:
        print(f"e2e_gate: UNKNOWN ({error})")
        return 0
    if unreadable and not rows and unreadable == len([line for line in text.splitlines() if line.strip()]):
        print(f"e2e_gate: UNKNOWN (none of the {unreadable} rows of {LOG_FILE} could be read)")
        return 0
    print(line_for(rows))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
