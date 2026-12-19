#!/usr/bin/env python3
"""全部の試験 (= 器の `state/ci-runs/merge-runs.jsonl`) が赤か流せなかった repo と、 最後の全部の試験からの経ち具合を、 merge を打った階層のタブへの行にする入口。

`startup-status.sh` が起動のたびに呼ぶ (= 起動の検査の `step_merge_runs`)。 記録を読むだけで、 流しはしない。
全部の試験は merge のたびには流れず、 タブが手で流す (= `work/merge_full_run.py run`)。 長く流していない repo をタブが見つけて流す
きっかけが、 下の経ち具合の行。
repo ごとの問題の判定と行の形は lib の `ci_runs.py` (= `merge_run_problem`・`merge_run_line`)。 行の末尾の `[tier <階層>]` は、 記録の行の
`tier` の欄 (= merge を打った checkout の階層として書く。 欄の無い古い行は normal) で、 持ち主はその階層。
`route_by_owner.py` がその階層のタブにだけ出す。 経ち具合の行の階層は、 その repo の最後の merge の行の階層。

deployed-clones.txt に載った道具の repo は、 `tool_actions.py` の行が同じ赤を `RED merge-run` で持つので、 ここでは出さない
(= 道具の repo は、 持ち主が宣言の 4 列目で決まる)。 それ以外の repo、 例えば客先の repo の merge の後の赤が、 起動の画面に出る。

出す行:
  merge_runs(<owner/name>): RED <commit 7 桁> (PRs #a,#b) [tier <階層>]      最後の流しが赤 (= 緑の流しが来るまで続く)
  merge_runs(<owner/name>): UNKNOWN <commit 7 桁> (<理由>) [tier <階層>]     最新の merge の流しが流せなかった
  merge_runs: ok (<n> repo(s))                                               赤も流せなかった物も無い (= 数えた repo が 1 本以上の時)
  merge_runs(<owner/name>): last full run <green|red> <commit 7 桁> <日数>d ago, <n> merge(s) since [tier <階層>]
                                                                            repo ごとの、 最後の全部の試験 (= green か red の行) の後の merge の数と日数
  merge_runs(<owner/name>): last full run none, <n> merge(s) recorded [tier <階層>]
                                                                            全部の試験が 1 度も無い repo (= 0 や偽の日数で埋めない)
  (何も出さない)                                                              記録が無い・数える repo が無い

走らせ方:
  python3 .tooling/startup/merge_runs.py
"""

from __future__ import annotations

import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from ci_runs import (  # noqa: E402
    NORMAL_TIER,
    SHORT_SHA_LENGTH,
    latest,
    latest_judged,
    merge_run_line,
    merge_run_problem,
    of_repo,
    parse_time,
)
from ci_runs_store import LAND_RECORDS, MERGE_RUN_RECORDS, load_records  # noqa: E402
from tool_actions import ActionsUnknown, declared_tools, remote_slug  # noqa: E402

SLUG_TIMEOUT_SEC = 10


def covered_slugs() -> set[str]:
    """`tool_actions.py` が行を持つ道具の repo の `<owner>/<repo>`。 origin が読めない clone は数えない。"""
    deadline = time.monotonic() + SLUG_TIMEOUT_SEC
    slugs = set()
    for _name, clone, _branch in declared_tools():
        try:
            slugs.add(remote_slug(clone, deadline))
        except ActionsUnknown:
            continue
    return slugs


def age_line(repo: str, lands: list[dict], runs: list[dict], now: datetime) -> str:
    """1 つの repo の、 最後の全部の試験 (= green か red の行) の後の merge の数と日数の行。 `lands` と `runs` はその repo の行。

    全部の試験の区切りは、 その commit の merge の時刻 (= 行が無ければ流しが始まった時刻)。 区切りの後の merge の行を数える。
    全部の試験が 1 度も無ければ、 merge の数は記録の全部で、 日数は書かない。 時刻を読めない行は数えない。"""
    tier = str((latest(lands) or latest(runs) or {}).get("tier") or NORMAL_TIER)
    judged = latest_judged(runs)
    if judged is None:
        return f"merge_runs({repo}): last full run none, {len(lands)} merge(s) recorded [tier {tier}]"
    landed_at = {record.get("merge_commit"): parse_time(record.get("ts")) for record in lands}
    finished = parse_time(judged.get("ts"))
    began = landed_at.get(judged.get("commit")) or (
        finished - timedelta(seconds=float(judged.get("seconds") or 0)) if finished else None)
    sha = str(judged.get("commit") or "?")[:SHORT_SHA_LENGTH]
    if began is None:
        return f"merge_runs({repo}): last full run {judged['result']} {sha} (time unreadable), {len(lands)} merge(s) recorded [tier {tier}]"
    since = [record for record in lands if (moment := parse_time(record.get("ts"))) is not None and moment > began]
    days = max(0, (now - began).days)
    return f"merge_runs({repo}): last full run {judged['result']} {sha} {days}d ago, {len(since)} merge(s) since [tier {tier}]"


def age_lines(lands: list[dict], runs: list[dict], covered: set[str], now: datetime) -> list[str]:
    """merge か全部の試験の記録が在る repo (= 別の行が持つ道具の repo を除く) ごとの `age_line`。"""
    names = {str(record["repo"]) for record in [*lands, *runs] if isinstance(record.get("repo"), str)} - covered
    return [age_line(repo, of_repo(lands, repo), of_repo(runs, repo), now) for repo in sorted(names)]


def status_lines(records: list[dict], covered: set[str]) -> list[str]:
    """記録の全部の行と、 別の行が持つ repo から、 起動の検査に出す行。"""
    repos = sorted({str(record["repo"]) for record in records if isinstance(record.get("repo"), str)} - covered)
    problems = [(repo, found) for repo in repos if (found := merge_run_problem(of_repo(records, repo))) is not None]
    if problems:
        return [merge_run_line(repo, kind, run) for repo, (kind, run) in problems]
    return [f"merge_runs: ok ({len(repos)} repo(s))"] if repos else []


def main() -> int:
    runs = load_records(MERGE_RUN_RECORDS)
    covered = covered_slugs()
    lands = load_records(LAND_RECORDS)
    for line in [*status_lines(runs, covered), *age_lines(lands, runs, covered, datetime.now(timezone.utc))]:
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
