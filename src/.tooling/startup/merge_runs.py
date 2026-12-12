#!/usr/bin/env python3
"""merge の後の全部の流し (= 器の `state/ci-runs/merge-runs.jsonl`) が赤か流せなかった repo を、 merge を打った階層のタブへの行にする入口。

`startup-status.sh` が起動のたびに呼ぶ (= 起動の検査の `step_merge_runs`)。 記録を読むだけで、 流しはしない。
repo ごとの判定と行の形は lib の `ci_runs.py` (= `merge_run_problem`・`merge_run_line`)。 行の末尾の `[tier <階層>]` は、 記録の行の
`tier` の欄 (= pr-land の後の流しが、 merge を打った checkout の階層として書く。 欄の無い古い行は normal) で、 持ち主はその階層。
`route_by_owner.py` がその階層のタブにだけ出す。

deployed-clones.txt に載った道具の repo は、 `tool_actions.py` の行が同じ赤を `RED merge-run` で持つので、 ここでは出さない
(= 道具の repo は、 持ち主が宣言の 4 列目で決まる)。 それ以外の repo、 例えば客先の repo の merge の後の赤が、 起動の画面に出る。

出す行:
  merge_runs(<owner/name>): RED <commit 7 桁> (PRs #a,#b) [tier <階層>]      最後の流しが赤 (= 緑の流しが来るまで続く)
  merge_runs(<owner/name>): UNKNOWN <commit 7 桁> (<理由>) [tier <階層>]     最新の merge の流しが流せなかった
  merge_runs: ok (<n> repo(s))                                               赤も流せなかった物も無い (= 数えた repo が 1 本以上の時)
  (何も出さない)                                                              記録が無い・数える repo が無い

走らせ方:
  python3 .tooling/startup/merge_runs.py
"""

from __future__ import annotations

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from ci_runs import merge_run_line, merge_run_problem, of_repo  # noqa: E402
from ci_runs_store import MERGE_RUN_RECORDS, load_records  # noqa: E402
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


def status_lines(records: list[dict], covered: set[str]) -> list[str]:
    """記録の全部の行と、 別の行が持つ repo から、 起動の検査に出す行。"""
    repos = sorted({str(record["repo"]) for record in records if isinstance(record.get("repo"), str)} - covered)
    problems = [(repo, found) for repo in repos if (found := merge_run_problem(of_repo(records, repo))) is not None]
    if problems:
        return [merge_run_line(repo, kind, run) for repo, (kind, run) in problems]
    return [f"merge_runs: ok ({len(repos)} repo(s))"] if repos else []


def main() -> int:
    for line in status_lines(load_records(MERGE_RUN_RECORDS), covered_slugs()):
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
