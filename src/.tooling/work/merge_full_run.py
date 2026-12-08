#!/usr/bin/env python3
"""pr-land.sh が merge の後に呼ぶ入口。 merge の記録を 1 行書き、 private の repo では merge の commit の全部の試験を裏で流す。

  after-merge  pr-land.sh が merge を確かめた直後に 1 回呼び、 標準入力に `gh pr view --json mergedAt,commits` の JSON を受ける。
               pr-land.jsonl に 1 行足し、 repo が private の時だけ下の `run` を切り離して起動して、 待たずに返る
  run          merge の commit を repo の `.git` の外の temp folder に一時の worktree として出し、 `TEST_SELECT=all task -x ci` を流して、
               結果を merge-runs.jsonl に 1 行足す。 worktree は終わったら消す。 出力は `state/ci-runs/logs/` の 1 本

結果は green (`ci` が 0) / red (77 以外の 0 でない数) / unknown (流せなかった)。 unknown の行には `reason` を書く。
`ci` の終了コード 77 は「流せなかった」と読む (GNU Automake と Meson が試験を飛ばした印に使う数)。 `ci` の task が無い・
Taskfile が読めない時も unknown で、 理由の文が「Taskfile に `ci` の task を足す」と案内する。 `-x` が無いと `task` は中の
命令の終了コードを返さず、 失敗は全部 201 になる。 `ci` が別の task を呼ぶ時は `task:` か `deps:` で呼ぶ。 shell の行の
`task <名前>` は中の 77 を 201 に変えるので、 red になる。

public の repo は Actions の push の run (型の `ci.yml`) が同じ全部の流しをするので、 ここでは流さない。 Actions の走らない
private の repo の merge の後の赤を、 起動の検査 (`tool_actions`・`ci_speed`) に届けるための物。
記録が書けない・流しを起動できない時は、 理由を stderr に 1 行出して終了コード 1 で返り、 pr-land は merge を止めない。
読み書きは `lib/ci_runs_store.py`、 行の中身の判定は `lib/ci_runs.py`。 試験 = tests/test-merge-full-run.sh・tests/test-pr-land.sh

調整する環境変数: MERGE_FULL_RUN_TASK は `task` の代わりに呼ぶ命令、 MERGE_FULL_RUN_TIMEOUT は流しの上限の秒 (既定 3600)

  python3 .tooling/work/merge_full_run.py after-merge --repo <owner/name> --pr <番号> --commit <sha> \\
      --checks-wait-sec <秒> --visibility <PUBLIC|PRIVATE> --clone <repo の共通の .git>
  python3 .tooling/work/merge_full_run.py run --repo <owner/name> --commit <sha> --clone <repo の共通の .git>
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from ci_runs import GREEN, RED, UNKNOWN, land_record, format_time, of_repo, prs_since_green  # noqa: E402
from ci_runs_store import LAND_RECORDS, MERGE_RUN_RECORDS, append_record, load_records, new_log_path  # noqa: E402

PRIVATE = "PRIVATE"
FULL_RUN_TIMEOUT_SEC = int(os.environ.get("MERGE_FULL_RUN_TIMEOUT") or 3600)
GIT_TIMEOUT_SEC = 300
SHORT_SHA_LENGTH = 7
# `ci` が「流せなかった」を返す終了コード。 GNU Automake と Meson が試験を飛ばした印に使う数
SKIP_EXIT_CODE = 77
# `task --list-all` の一覧の、 `ci` の task の行 (`* ci:` の後に説明か行の終わり)
CI_TASK_LINE = re.compile(r"^\* ci:(\s|$)", re.MULTILINE)
ADD_CI_TASK = "add a `ci` task to the Taskfile that runs the full check before a merge"


def record_land(arguments: argparse.Namespace) -> int:
    """pr-land.jsonl に 1 行足し、 private の repo なら全部の流しを切り離して起動する。"""
    text = sys.stdin.read() if not sys.stdin.isatty() else ""
    try:
        pull = json.loads(text) if text.strip() else {}
    except json.JSONDecodeError:
        pull = {}
    record = land_record(arguments.repo, arguments.pr, arguments.checks_wait_sec, arguments.commit,
                         pull if isinstance(pull, dict) else {}, datetime.now(timezone.utc))
    code = 0
    try:
        append_record(LAND_RECORDS, record)
    except OSError as error:
        print(f"pr-land: the merge of #{arguments.pr} was not recorded ({error.strerror or error})", file=sys.stderr)
        code = 1
    if arguments.visibility != PRIVATE:
        return code
    if not arguments.commit or not arguments.clone:
        print(f"pr-land: the full run after #{arguments.pr} was not started (no merge commit or no clone)", file=sys.stderr)
        return 1
    try:
        log = new_log_path(arguments.repo, arguments.commit)
        with log.open("w", encoding="utf-8") as stream:
            subprocess.Popen(
                [sys.executable, str(Path(__file__).resolve()), "run", "--repo", arguments.repo,
                 "--commit", arguments.commit, "--clone", arguments.clone],
                stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT, start_new_session=True,
            )
    except OSError as error:
        print(f"pr-land: the full run after #{arguments.pr} was not started ({error.strerror or error})", file=sys.stderr)
        return 1
    print(f"pr-land: the full test run of {arguments.commit[:SHORT_SHA_LENGTH]} started in the background (log {log})")
    return code


def full_run(arguments: argparse.Namespace) -> int:
    """merge の commit を一時の worktree に出して全部の試験を流し、 結果を merge-runs.jsonl に 1 行足す。"""
    started = time.monotonic()
    clone = Path(arguments.clone)
    temporary = Path(tempfile.mkdtemp(prefix="merge-full-run-"))
    tree = temporary / "tree"
    try:
        result, reason = run_in_worktree(clone, arguments.commit, tree)
    finally:
        git(clone, ["worktree", "remove", "--force", str(tree)])
        shutil.rmtree(temporary, ignore_errors=True)
        git(clone, ["worktree", "prune"])
    lands = of_repo(load_records(LAND_RECORDS), arguments.repo)
    runs = of_repo(load_records(MERGE_RUN_RECORDS), arguments.repo)
    record = {
        "ts": format_time(datetime.now(timezone.utc)),
        "repo": arguments.repo,
        "commit": arguments.commit,
        "result": result,
        "seconds": round(time.monotonic() - started),
        "prs_since_green": prs_since_green(lands, runs, arguments.commit),
    }
    if reason:
        record["reason"] = reason
    print(f"merge-full-run: {json.dumps(record, sort_keys=True)}", flush=True)
    try:
        append_record(MERGE_RUN_RECORDS, record)
    except OSError as error:
        print(f"merge-full-run: the result was not recorded ({error.strerror or error})", file=sys.stderr)
        return 1
    return 0


def run_in_worktree(clone: Path, commit: str, tree: Path) -> tuple[str, str]:
    """worktree を作って `TEST_SELECT=all task -x ci` を流した結果 (green / red / unknown) と、 unknown の時の理由。"""
    if not git(clone, ["cat-file", "-e", f"{commit}^{{commit}}"], quiet=True):
        git(clone, ["fetch", "-q", "--no-write-fetch-head", "origin", commit])
    if not git(clone, ["worktree", "add", "-q", "--detach", str(tree), commit]):
        return unknown(f"could not check out {commit[:SHORT_SHA_LENGTH]} into a worktree")
    task = shlex.split(os.environ.get("MERGE_FULL_RUN_TASK") or "task")
    missing = missing_ci_task(task, tree)
    if missing:
        return unknown(missing)
    command = [*task, "-x", "ci"]
    print(f"merge-full-run: TEST_SELECT=all {' '.join(command)} in {tree}", flush=True)
    try:
        done = subprocess.run(command, cwd=tree, env={**os.environ, "TEST_SELECT": "all"},
                              stdin=subprocess.DEVNULL, timeout=FULL_RUN_TIMEOUT_SEC, check=False)
    except subprocess.TimeoutExpired:
        return unknown(f"not finished in {FULL_RUN_TIMEOUT_SEC}s")
    except OSError as error:
        return unknown(f"could not run {command[0]}: {error.strerror}")
    if done.returncode == SKIP_EXIT_CODE:
        return unknown(f"the ci task exited {SKIP_EXIT_CODE}: some of its tasks could not be run")
    return (GREEN if done.returncode == 0 else RED), ""


def missing_ci_task(task: list[str], tree: Path) -> str:
    """`ci` の task が流せない理由。 Taskfile が読めない時と `ci` が一覧に無い時に文を返し、 在れば空。"""
    try:
        listed = subprocess.run([*task, "--list-all"], cwd=tree, stdin=subprocess.DEVNULL, capture_output=True,
                                text=True, timeout=GIT_TIMEOUT_SEC, check=False)
    except subprocess.TimeoutExpired:
        return "the task list did not answer in time"
    except OSError as error:
        return f"could not run {task[0]}: {error.strerror}"
    if listed.returncode != 0:
        return f"no readable Taskfile at the merge commit: {ADD_CI_TASK}"
    if not CI_TASK_LINE.search(listed.stdout):
        return f"no ci task in the Taskfile: {ADD_CI_TASK}"
    return ""


def unknown(reason: str) -> tuple[str, str]:
    """流せなかった結果。 理由は log にも 1 行出す。"""
    print(f"merge-full-run: not run: {reason}", flush=True)
    return UNKNOWN, reason


def git(clone: Path, args: list[str], quiet: bool = False) -> bool:
    """clone の中で git を打ち、 通ったか。 出力は log へそのまま流す。 `quiet` は、 失敗が答えの 1 つでしかない当ての stderr を捨てる。"""
    try:
        done = subprocess.run(["git", "-C", str(clone), *args], stdin=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL if quiet else None, timeout=GIT_TIMEOUT_SEC, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return False
    return done.returncode == 0


def parse_arguments(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="merge_full_run.py")
    commands = parser.add_subparsers(dest="command", required=True)
    after = commands.add_parser("after-merge")
    after.add_argument("--repo", required=True)
    after.add_argument("--pr", required=True, type=int)
    after.add_argument("--commit", default="")
    after.add_argument("--checks-wait-sec", required=True, type=int)
    after.add_argument("--visibility", default="")
    after.add_argument("--clone", default="")
    run = commands.add_parser("run")
    run.add_argument("--repo", required=True)
    run.add_argument("--commit", required=True)
    run.add_argument("--clone", required=True)
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    arguments = parse_arguments(argv)
    if arguments.command == "after-merge":
        return record_land(arguments)
    return full_run(arguments)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
