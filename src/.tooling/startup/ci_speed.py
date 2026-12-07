#!/usr/bin/env python3
"""deployed-clones.txt に載った道具の repo ごとに、 merge までの速さと merge の後の漏れを 1 行にする。

`startup-status.sh` が起動のたびに呼ぶ (= 起動の検査の `step_ci_speed`)。 行の持ち主は宣言の 4 列目 (= `route_by_owner.py` が
持ち主の階層のタブにだけ出す)。 PR の検査が遅くなった・選んだ試験が漏れた (= PR では流さなかった試験が merge の後に赤) を、
その repo を持つタブが起動の画面で読むための段。

出す行 (道具 1 本に 1 行。 直近 14 日に merge の記録が 1 本も無い道具は出さない):
  ci_speed(<名前>): checks median <秒>s (14d, n=<数>) / push-to-merge median <秒>s / misses <数>
    checks         pr-land.sh が検査を待った秒の中央値 (= 器の `state/ci-runs/pr-land.jsonl`)
    push-to-merge  PR の先頭の commit から merge までの秒の中央値 (= 同じ記録)。 値の無い所は `none`
    misses         merge の後の全部の流しが赤だった merge の数。 public の repo は追う branch への push の Actions の run、
                   private の repo は `merge-runs.jsonl` (= merge_full_run.py が書く)。 gh が読めない時は `misses unknown (<理由>)`

gh と締め切りは `tool_actions.py` と同じ物を使う (= `TOOL_ACTIONS_GH`・`TOOL_ACTIONS_TIMEOUT_SEC`・`DEPLOYED_CLONES_FILE`)。
判定は `lib/ci_runs.py` と `actions_verdict.py`、 記録の読み書きは `lib/ci_runs_store.py`。

走らせ方:
  python3 .tooling/startup/ci_speed.py
"""
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
from actions_verdict import push_run_misses  # noqa: E402
from tool_actions import TOTAL_TIMEOUT_SEC, ActionsUnknown, declared_tools, gh_json, remote_slug  # noqa: E402

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from ci_runs import WINDOW_DAYS, of_repo, red_merge_count, speed_line, within_window  # noqa: E402
from ci_runs_store import LAND_RECORDS, MERGE_RUN_RECORDS, load_records  # noqa: E402

RUN_LIST_LIMIT = 200


def speed_of(name: str, clone: Path, branch: str, deadline: float, lands: list[dict[str, Any]],
             runs: list[dict[str, Any]], now: datetime) -> str | None:
    """道具 1 本の行 (= 窓の内に記録が無ければ None)。 `lands` と `runs` は窓の内の全部の repo の行。"""
    try:
        slug = remote_slug(clone, deadline)
    except ActionsUnknown:
        return None
    mine_lands = of_repo(lands, slug)
    mine_runs = of_repo(runs, slug)
    if not mine_lands and not mine_runs:
        return None
    since = now - timedelta(days=WINDOW_DAYS)
    try:
        pushed = gh_json(["run", "list", "--repo", slug, "--event", "push", "--branch", branch,
                          "--created", f">={since.date().isoformat()}", "--limit", str(RUN_LIST_LIMIT),
                          "--json", "headSha,workflowName,conclusion,createdAt"], deadline)
        pushed_in_window = within_window([{**run, "ts": run.get("createdAt")} for run in pushed], now)
    except (ActionsUnknown, TypeError, AttributeError) as error:
        return speed_line(name, mine_lands, None, str(error) or "unexpected gh output")
    return speed_line(name, mine_lands, red_merge_count(mine_runs) + push_run_misses(pushed_in_window))


def main() -> int:
    tools = declared_tools()
    if not tools:
        return 0
    now = datetime.now(timezone.utc)
    lands = within_window(load_records(LAND_RECORDS), now)
    runs = within_window(load_records(MERGE_RUN_RECORDS), now)
    if not lands and not runs:
        return 0
    deadline = time.monotonic() + TOTAL_TIMEOUT_SEC
    with ThreadPoolExecutor(max_workers=len(tools)) as pool:
        for line in pool.map(lambda tool: speed_of(*tool, deadline, lands, runs, now), tools):
            if line:
                print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
