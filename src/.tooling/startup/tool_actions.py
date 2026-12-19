#!/usr/bin/env python3
"""deployed-clones.txt に載った道具の repo ごとに、 develop の最新の commit と開いている PR の Actions の結果を 1 行にする。

`startup-status.sh` が起動のたびに呼ぶ (= 起動の検査の `step_tool_actions`)。 判定は `actions_verdict.py`、 行の持ち主は
宣言の 4 列目 (= `route_by_owner.py` が読む)。 道具の repo の Actions が赤のまま merge されていないかを、 起動の画面で見つけるための段。

出す行 (道具 1 本に 1 行):
  tool_actions(<名前>): ok (…)                    develop の最新の commit も、 開いている PR も赤が無い
                                                 (= develop の結果は、 その commit の run、 無ければ作った PR の検査)
  tool_actions(<名前>): RED develop (…), RED PR #N  赤の在処を全部並べる
  tool_actions(<名前>): RED merge-run <sha> (PRs #a,#b)  merge の後の全部の流し (= private の repo。 器の
                                                 `state/ci-runs/merge-runs.jsonl` のその repo の、 結果が green か red の最後の行) が赤
  tool_actions(<名前>): <ok か RED の行> [N min ago]  締め切りに間に合わなかった道具の、 前の回の ok か RED の行 (= 古さを付けて出す)
  tool_actions(<名前>): UNKNOWN (<理由>)           gh が動かない / 上限を超えた / repo が読めない
                                                 (= 上限を超えた理由には、 その時の機械の負荷を `load N` で添える)
  (何も出さない)                                    宣言の file が無い機械

`gh` は道具の folder の token が要るので、 既定は `direnv exec <器の根>/tools gh` (= `TOOL_ACTIONS_GH` で差し替えられる)。
道具ごとの gh の呼びは、 前の結果に頼らない 3 本 (= branch の commit・merge した PR・開いている PR) を並べて打ち、 その commit の run だけを後に打つ。
全部で 20 秒 (= `TOOL_ACTIONS_TIMEOUT_SEC` で差し替えられる) を超えたら、 終わっていない道具は、 前の回の行が `STALE_LIMIT_MINUTES` 以内に
在ればそれを古さつきで出し、 無ければ UNKNOWN。 前の回の行は器の `state/startup/<エージェントの名前>/tool_actions.json` が持つ。
宣言の file は `DEPLOYED_CLONES_FILE` で差し替えられる。

走らせ方:
  python3 .tooling/startup/tool_actions.py
"""
import json
import os
import re
import shlex
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
from actions_verdict import branch_state, merge_run_red, red_pull_requests, unknown_line, verdict_line  # noqa: E402
from startup_state import agent_state  # noqa: E402

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from ci_runs import latest_judged, of_repo  # noqa: E402
from ci_runs_store import MERGE_RUN_RECORDS, load_records  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
PLATFORM_ROOT = Path(os.environ.get("AGENT_PLATFORM_ROOT") or Path.home() / "agent-platform")
DECLARATION = Path(os.environ.get("DEPLOYED_CLONES_FILE") or ROOT / ".tooling/startup/deployed-clones.txt")
GH_COMMAND = shlex.split(os.environ.get("TOOL_ACTIONS_GH") or f"direnv exec {PLATFORM_ROOT / 'tools'} gh")
TOTAL_TIMEOUT_SEC = int(os.environ.get("TOOL_ACTIONS_TIMEOUT_SEC") or 20)
LIST_LIMIT = 50
#: 前の回の行を使ってよい長さ。 常駐の検査は 60 分に 1 回なので、 3 回分
STALE_LIMIT_MINUTES = 180
SECONDS_PER_MINUTE = 60
LAST_RESULTS_FILE = "tool_actions.json"
#: gh の呼びのうち、 branch の commit を待たずに打てる本数
PARALLEL_GH_CALLS = 3
#: `tool_line` が返す、 行の取れ方 (= 結果が出た / 締め切りに間に合わなかった / gh などの失敗)
OUTCOME_RESULT, OUTCOME_DEADLINE, OUTCOME_FAILED = "result", "deadline", "failed"
REMOTE_SLUG = re.compile(r"github[\w.-]*[:/](?P<slug>[^/\s]+/[^/\s]+?)(?:\.git)?/?$")


class ActionsUnknown(Exception):
    """結果を取れなかった理由 (= UNKNOWN の行の括弧の中身)。"""


class DeadlineMissed(ActionsUnknown):
    """全体の締め切りに間に合わなかった (= 前の回の行で代えてよい。 gh の失敗は代えない)。 理由に今の機械の負荷を添える。"""

    def __init__(self) -> None:
        try:
            load = f", load {os.getloadavg()[0]:.1f}"
        except OSError:
            load = ""
        super().__init__(f"not finished in {TOTAL_TIMEOUT_SEC}s{load}")


def run(command: list[str], deadline: float) -> str:
    """命令の標準出力。 締め切りまでの残りで待ち、 動かせない・失敗・超過は ActionsUnknown。"""
    remaining = deadline - time.monotonic()
    if remaining <= 0:
        raise DeadlineMissed
    try:
        done = subprocess.run(command, capture_output=True, text=True, timeout=remaining, check=False)
    except subprocess.TimeoutExpired as error:
        raise DeadlineMissed from error
    except OSError as error:
        raise ActionsUnknown(f"could not run {command[0]}: {error.strerror}") from error
    if done.returncode != 0:
        last = next((line for line in reversed(done.stderr.splitlines()) if line.strip()), "no message")
        raise ActionsUnknown(f"{' '.join(command[:2])} exited {done.returncode}: {last.strip()[:120]}")
    return done.stdout


def gh_json(args: list[str], deadline: float) -> Any:
    """`gh <args>` の JSON。"""
    text = run([*GH_COMMAND, *args], deadline)
    try:
        return json.loads(text)
    except json.JSONDecodeError as error:
        raise ActionsUnknown("gh printed no JSON") from error


def remote_slug(clone: Path, deadline: float) -> str:
    """clone の origin の `<owner>/<repo>`。"""
    url = run(["git", "-C", str(clone), "remote", "get-url", "origin"], deadline).strip()
    found = REMOTE_SLUG.search(url)
    if found is None:
        raise ActionsUnknown("origin is not a GitHub remote")
    return found["slug"]


def tool_line(name: str, clone: Path, branch: str, deadline: float,
              merge_runs: list[dict] | None = None) -> tuple[str, str]:
    """道具 1 本の (行, 行の取れ方 = `OUTCOME_*`)。 取れなかった理由は UNKNOWN の行にする。 `merge_runs` は merge-runs.jsonl の全部の行。

    締め切りに間に合わなかった UNKNOWN だけ、 前の回の行で代えられる (`settle_line`)。 gh の失敗は代えずにそのまま出す。"""
    try:
        slug = remote_slug(clone, deadline)
        with ThreadPoolExecutor(max_workers=PARALLEL_GH_CALLS) as pool:
            tip = pool.submit(gh_json, ["api", f"repos/{slug}/branches/{branch}", "--jq", "{sha: .commit.sha}"], deadline)
            merged = pool.submit(gh_json, ["pr", "list", "--repo", slug, "--state", "merged", "--base", branch,
                                           "--limit", "5", "--json", "number,statusCheckRollup,mergeCommit"], deadline)
            pulls = pool.submit(gh_json, ["pr", "list", "--repo", slug, "--state", "open", "--limit", str(LIST_LIMIT),
                                          "--json", "number,statusCheckRollup"], deadline)
            sha = str(tip.result()["sha"])
            runs = gh_json(["run", "list", "--repo", slug, "--commit", sha, "--limit", str(LIST_LIMIT),
                            "--json", "workflowName,conclusion,status"], deadline)
            merged_pulls, open_pulls = merged.result(), pulls.result()
    except DeadlineMissed as error:
        return unknown_line(name, str(error)), OUTCOME_DEADLINE
    except (ActionsUnknown, KeyError, TypeError) as error:
        return unknown_line(name, str(error) or "unexpected gh output"), OUTCOME_FAILED
    branch_red, basis = branch_state(runs, merged_pulls, sha)
    merge_run = merge_run_red(latest_judged(of_repo(merge_runs or [], slug)))
    return verdict_line(name, branch, sha, branch_red, basis, red_pull_requests(open_pulls), len(open_pulls), merge_run), OUTCOME_RESULT


def last_results_path() -> Path:
    """前の回の行を置く file (`<器の state>/startup/<エージェントの名前>/tool_actions.json`)。"""
    return agent_state(ROOT) / LAST_RESULTS_FILE


def load_last_results() -> dict[str, dict]:
    """前の回の道具ごとの行 (`{名前: {"at": 時刻の秒, "line": 行}}`)。 file が無い・読めない・壊れている時は空。"""
    try:
        data = json.loads(last_results_path().read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    return data if isinstance(data, dict) else {}


def save_last_results(results: dict[str, dict]) -> None:
    """前の回の道具ごとの行を書く。 書けなくても検査は止めない (= 次の回が UNKNOWN になるだけ)。"""
    path = last_results_path()
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        temporary = path.with_name(f"{path.name}.{os.getpid()}.tmp")
        temporary.write_text(json.dumps(results, ensure_ascii=False, sort_keys=True), encoding="utf-8")
        temporary.replace(path)
    except OSError:
        pass


def stale_line(previous: dict | None, now: float) -> str | None:
    """前の回の行が `STALE_LIMIT_MINUTES` 以内なら、 古さ (`[N min ago]`) を付けた行。 無い・古すぎる・壊れている時は None。"""
    if not isinstance(previous, dict):
        return None
    line, at = previous.get("line"), previous.get("at")
    if not isinstance(line, str) or isinstance(at, bool) or not isinstance(at, (int, float)):
        return None
    minutes = int((now - at) // SECONDS_PER_MINUTE)
    if minutes < 0 or minutes > STALE_LIMIT_MINUTES:
        return None
    return f"{line} [{minutes} min ago]"


def settle_line(name: str, line: str, outcome: str, last_results: dict[str, dict], now: float) -> str:
    """道具 1 本の最終の行。 結果が出た行は前の回の行として覚え、 締め切りに間に合わなかった行は前の回の行 (古さつき) で代える。"""
    if outcome == OUTCOME_DEADLINE:
        return stale_line(last_results.get(name), now) or line
    if outcome == OUTCOME_RESULT:
        last_results[name] = {"at": now, "line": line}
    return line


def declared_tools() -> list[tuple[str, Path, str]]:
    """宣言の file の (名前, clone, 追う branch)。 file が無ければ空。"""
    if not DECLARATION.is_file():
        return []
    tools = []
    for line in DECLARATION.read_text(encoding="utf-8").splitlines():
        fields = line.split("#", 1)[0].split()
        if len(fields) >= 3:
            tools.append((fields[0], Path(fields[1]).expanduser(), fields[2]))
    return tools


def main() -> int:
    tools = declared_tools()
    if not tools:
        return 0
    deadline = time.monotonic() + TOTAL_TIMEOUT_SEC
    merge_runs = load_records(MERGE_RUN_RECORDS)
    last_results = load_last_results()
    with ThreadPoolExecutor(max_workers=len(tools)) as pool:
        results = list(pool.map(lambda tool: tool_line(*tool, deadline, merge_runs), tools))
    now = time.time()
    settled = [settle_line(tool[0], line, outcome, last_results, now) for tool, (line, outcome) in zip(tools, results)]
    save_last_results(last_results)
    print("\n".join(settled))
    return 0


if __name__ == "__main__":
    sys.exit(main())
