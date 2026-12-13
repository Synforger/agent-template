#!/usr/bin/env python3
"""merge の後の全部の試験の入口。 pr-land.sh が merge の後に呼び、 merge の記録を 1 行書き、 private の repo では merge の commit の全部の試験を裏で流す。

  after-merge  pr-land.sh が merge を確かめた直後に 1 回呼び、 標準入力に `gh pr view --json mergedAt,commits` の JSON を受ける。
               pr-land.jsonl に 1 行足し、 repo が private の時だけ下の `run` を切り離して起動して、 待たずに返る。 merge の commit と
               最初の親の差が文書だけ (= 全部の file の拡張子が `ci_runs.DOCUMENT_SUFFIXES` の物) なら、 行に `documents_only: true` を
               付けて起動しない。 文書に全部の試験は要らない
  run          merge の commit を repo の `.git` の外の temp folder に一時の worktree として出し、 `TEST_SELECT=all task -x ci` を流して、
               結果を merge-runs.jsonl に 1 行足す。 worktree は終わったら消す。 出力は `state/ci-runs/logs/` の 1 本。
               止められた時 (= SIGTERM・SIGHUP) も片付ける: 流している `task` の process group を止め、 worktree と temp folder を消し、
               merge-runs.jsonl に unknown と `stopped by signal <名前>` の行を足して、 終了コード 128 + signal の番号で返る。
               止められた後の 2 本目の signal は受け流す (= 片付けを途中で切らない)。 SIGKILL と電源断は受けられないので、 その残りは
               次の `run` が下の通りに消す。
               機械で 1 本の枠を取った後 (= 関所に入る前) に、 repo の `git worktree list` から path に `merge-full-run-` を含む worktree を
               全部 `worktree remove --force` して `worktree prune` する。 枠を持つ `run` は機械で 1 本だけなので、 その時点で在る物は前の回の
               残りだからだ。 消した数を `merge-full-run: removed <数> leftover worktree(s) ...` の 1 行で出す。 枠の file を開けずに枠なしで
               進む時は、 ほかの `run` の worktree かもしれないので消さない。
               worktree を作る前に 4 つの関所を通る:
                 1. 機械で 1 本ずつ: 記録と同じ folder の `merge-full-run.lock` の排他の lock (`fcntl.flock`) を取れるまで待ち、
                    記録の 1 行を書き終えるまで持つ。 切り離して起動した流しは Bash の hook も負荷の線も通らないので、
                    同じ repo への続けての merge が全部の流しを同時に何本も走らせないため
                 2. 古い merge は飛ばす: pr-land.jsonl に同じ repo で、 この commit の行より後に別の merge の行があれば流さない。
                    新しい merge の流しが、 この commit の変更も確かめる
                 3. 同じ木は流さない: merge-runs.jsonl に同じ repo で同じ木 (= commit の `^{tree}`) の green か red の行があれば
                    流さない。 版を出す時の昇格と back-merge のように、 commit が違っても中身が同じなら答えは同じだからだ。
                    赤の流し直しは原因を決めてからにする。 unknown の行は数えない
                 4. 負荷の線の下まで待つ: 線の state (= Bash の hook の負荷の関所と同じ `load_line.machine_state`) が under に
                    なるまで、 MERGE_FULL_RUN_POLL_SEC ごとに見て待つ。 見るたびに 2 と 3 の当てもやり直し、 待つ間に来た新しい merge と、
                    待つ間に記録された同じ木の結果で飛ばす。 MERGE_FULL_RUN_WAIT_SEC を過ぎても線の上なら流さない。
                    器の外 (= AGENT_PLATFORM_ROOT が無い) と、 線の設定 (A) か状態 (B) の無い機械では待たない
  record       この道具の外で流した全部の試験 (= repo の版を出す流しなど) の結果を、 その commit の木の行として merge-runs.jsonl に
               1 行足す。 `--source` は行の `source` に残る、 流した物の短い名前。 後の同じ木の merge は関所の 3 で流れない。
               commit の木が読めない時は書かずに終了コード 1

結果は green (`ci` が 0) / red (77 以外の 0 でない数) / unknown (流せなかった・流さなかった)。 unknown の行には `reason` を書き、
log にも `merge-full-run: not run: <reason>` を 1 行出す。 関所で流さなかった時の reason は、 2 が
`superseded by the newer merge <sha 7 桁>; its run covers this commit`、 3 が `same tree as <sha 7 桁> already <green|red>`、
4 が `the machine stayed over its load line for <秒>s`。
行の `tree` は commit の木の sha で、 読めない commit の行には無い。
行の `tier` は merge を打った checkout の階層 (= 起動の段 `AGENT_TIER`、 無ければ cwd の path が入る階層、 どちらでも決まらなければ
`normal`)。 pr-land.jsonl の行と merge-runs.jsonl の行に書き、 起動の検査の `merge_runs` が、 赤か流せなかった repo をその階層のタブに
出すために読む (`--tier` で渡さなければ、 呼んだ時の環境から同じ規則で決める)。
`seconds` は関所を通った後の流しの秒 (= 関所で流さなかった行は 0 に近く、 `record` の行は 0)。
`ci` の終了コード 77 は「流せなかった」と読む (GNU Automake と Meson が試験を飛ばした印に使う数)。 `ci` の task が無い・
Taskfile が読めない時も unknown で、 理由の文が「Taskfile に `ci` の task を足す」と案内する。 `-x` が無いと `task` は中の
命令の終了コードを返さず、 失敗は全部 201 になる。 `ci` が別の task を呼ぶ時は `task:` か `deps:` で呼ぶ。 shell の行の
`task <名前>` は中の 77 を 201 に変えるので、 red になる。

public の repo は Actions の push の run (型の `ci.yml`) が同じ全部の流しをするので、 ここでは流さない。 Actions の走らない
private の repo の merge の後の赤を、 起動の検査 (`tool_actions`・`ci_speed`) に届けるための物。
記録が書けない・流しを起動できない時は、 理由を stderr に 1 行出して終了コード 1 で返り、 pr-land は merge を止めない。
読み書きは `lib/ci_runs_store.py`、 行の中身の判定は `lib/ci_runs.py`。 試験 = tests/test-merge-full-run.sh・tests/test-pr-land.sh

負荷の線の読みは `lib/load_line_store.py`、 判定は `lib/load_line.py`。

調整する環境変数: MERGE_FULL_RUN_TASK は `task` の代わりに呼ぶ命令、 MERGE_FULL_RUN_TIMEOUT は流しの上限の秒 (既定 3600)、
MERGE_FULL_RUN_POLL_SEC は線の上で見直す間の秒 (既定 60)、 MERGE_FULL_RUN_WAIT_SEC は線の上で待つ上限の秒 (既定 7200)

  python3 .tooling/work/merge_full_run.py after-merge --repo <owner/name> --pr <番号> --commit <sha> \\
      --checks-wait-sec <秒> --visibility <PUBLIC|PRIVATE> --clone <repo の共通の .git> [--tier <階層>]
  python3 .tooling/work/merge_full_run.py run --repo <owner/name> --commit <sha> --clone <repo の共通の .git> [--tier <階層>]
  python3 .tooling/work/merge_full_run.py record --repo <owner/name> --commit <sha> --result <green|red> \\
      [--source <短い名前>] --clone <repo の共通の .git> [--tier <階層>]
"""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from collections.abc import Iterator
from types import FrameType
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from ci_runs import (  # noqa: E402
    GREEN,
    RED,
    SAME_TREE_REASON,
    SUPERSEDED_REASON,
    UNKNOWN,
    format_time,
    is_documents_only,
    land_record,
    newer_merge,
    of_repo,
    merge_tier,
    prs_since_green,
    same_tree_run,
)
from ci_runs_store import (  # noqa: E402
    LAND_RECORDS,
    MERGE_RUN_RECORDS,
    append_record,
    load_records,
    new_log_path,
    records_directory,
)
from load_line import STATE_UNDER, LoadLineConfig, machine_state  # noqa: E402
from load_line_store import LoadLineStore, current_machine_cpu, machine_cores  # noqa: E402

PRIVATE = "PRIVATE"
FULL_RUN_TIMEOUT_SEC = int(os.environ.get("MERGE_FULL_RUN_TIMEOUT") or 3600)
LOAD_POLL_SEC = int(os.environ.get("MERGE_FULL_RUN_POLL_SEC") or 60)
LOAD_WAIT_SEC = int(os.environ.get("MERGE_FULL_RUN_WAIT_SEC") or 7200)
LOCK_NAME = "merge-full-run.lock"
AGENT_FOLDER = Path(__file__).resolve().parents[2]
GIT_TIMEOUT_SEC = 300
# 止められた時に、 流している `task` の process group が SIGTERM で終わるのを待つ秒。 過ぎたら SIGKILL
STOP_GRACE_SEC = 10
# 止められた時に片付けて返る signal
STOP_SIGNALS = (signal.SIGTERM, signal.SIGHUP)
# 一時の worktree の temp folder の名前の頭。 前の回の残りを path で見分ける印
TEMPORARY_PREFIX = "merge-full-run-"
SHORT_SHA_LENGTH = 7
# `ci` が「流せなかった」を返す終了コード。 GNU Automake と Meson が試験を飛ばした印に使う数
SKIP_EXIT_CODE = 77
# `task --list-all` の一覧の、 `ci` の task の行 (`* ci:` の後に説明か行の終わり)
CI_TASK_LINE = re.compile(r"^\* ci:(\s|$)", re.MULTILINE)
ADD_CI_TASK = "add a `ci` task to the Taskfile that runs the full check before a merge"


class RunStopped(SystemExit):
    """`run` が SIGTERM か SIGHUP で止められた印。 SystemExit なので `finally` を通って片付き、 終了コードは 128 + signal の番号。"""

    def __init__(self, signal_number: int) -> None:
        self.exit_code = 128 + signal_number
        super().__init__(self.exit_code)
        self.signal_name = signal.Signals(signal_number).name


def record_land(arguments: argparse.Namespace) -> int:
    """pr-land.jsonl に 1 行足し、 private の repo なら全部の流しを切り離して起動する。"""
    text = sys.stdin.read() if not sys.stdin.isatty() else ""
    try:
        pull = json.loads(text) if text.strip() else {}
    except json.JSONDecodeError:
        pull = {}
    tier = arguments.tier or striking_tier()
    record = land_record(arguments.repo, arguments.pr, arguments.checks_wait_sec, arguments.commit,
                         pull if isinstance(pull, dict) else {}, datetime.now(timezone.utc), tier)
    if arguments.visibility == PRIVATE and arguments.commit and arguments.clone \
            and is_documents_only(changed_paths(Path(arguments.clone), arguments.commit)):
        record["documents_only"] = True
    code = 0
    try:
        append_record(LAND_RECORDS, record)
    except OSError as error:
        print(f"pr-land: the merge of #{arguments.pr} was not recorded ({error.strerror or error})", file=sys.stderr)
        code = 1
    if arguments.visibility != PRIVATE:
        return code
    if record.get("documents_only"):
        print(f"pr-land: no full test run after #{arguments.pr}: it changed documents only")
        return code
    if not arguments.commit or not arguments.clone:
        print(f"pr-land: the full run after #{arguments.pr} was not started (no merge commit or no clone)", file=sys.stderr)
        return 1
    try:
        log = new_log_path(arguments.repo, arguments.commit)
        with log.open("w", encoding="utf-8") as stream:
            subprocess.Popen(
                [sys.executable, str(Path(__file__).resolve()), "run", "--repo", arguments.repo,
                 "--commit", arguments.commit, "--clone", arguments.clone, "--tier", tier],
                stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT, start_new_session=True,
            )
    except OSError as error:
        print(f"pr-land: the full run after #{arguments.pr} was not started ({error.strerror or error})", file=sys.stderr)
        return 1
    print(f"pr-land: the full test run of {arguments.commit[:SHORT_SHA_LENGTH]} started in the background (log {log})")
    return code


def full_run(arguments: argparse.Namespace) -> int:
    """機械で 1 本の枠を取り、 前の回の残りの worktree を消し、 関所を通れば merge の commit を一時の worktree に出して全部の試験を
    流し、 結果を merge-runs.jsonl に 1 行足す。 関所で流さなかった時も unknown と理由の 1 行を足す。
    SIGTERM・SIGHUP で止められたら、 片付けた後に unknown と `stopped by signal <名前>` の行を足して 128 + signal の番号で返る。"""
    clone = Path(arguments.clone)
    tier = arguments.tier or striking_tier()
    tree = ""
    started = time.monotonic()
    with stop_signals_as_exit():
        try:
            with machine_slot() as holding_slot:
                if holding_slot:
                    remove_leftover_worktrees(clone)
                tree = tree_of(clone, arguments.commit)
                held_back = gate_reason(arguments.repo, arguments.commit, tree)
                started = time.monotonic()
                if held_back:
                    result, reason = unknown(held_back)
                else:
                    result, reason = run_in_temporary_worktree(clone, arguments.commit)
                return record_run(arguments.repo, arguments.commit, tree, result, reason,
                                  round(time.monotonic() - started), tier=tier)
        except RunStopped as stopped:
            _, reason = unknown(f"stopped by signal {stopped.signal_name}")
            record_run(arguments.repo, arguments.commit, tree, UNKNOWN, reason, round(time.monotonic() - started),
                       tier=tier)
            return stopped.exit_code


@contextmanager
def stop_signals_as_exit() -> Iterator[None]:
    """SIGTERM と SIGHUP を `RunStopped` に変えて受ける (= Python の既定は `finally` を通らずに終わる)。 1 本目の後の signal は
    受け流し、 片付けを途中で切らない。 受け流すのは Python の関数にする (= SIG_IGN は子の process にも引き継がれ、 子が止まらなくなる)。"""
    def ignore(number: int, frame: FrameType | None) -> None:
        return None

    def stop(number: int, frame: FrameType | None) -> None:
        for other in STOP_SIGNALS:
            signal.signal(other, ignore)
        raise RunStopped(number)

    previous = {number: signal.signal(number, stop) for number in STOP_SIGNALS}
    try:
        yield
    finally:
        for number, handler in previous.items():
            signal.signal(number, handler)


def record_outside_run(arguments: argparse.Namespace) -> int:
    """この道具の外で流した全部の試験の結果を、 commit の木の行として merge-runs.jsonl に 1 行足す。
    木が読めない行は同じ木の当てに使えないので、 書かずに終了コード 1。"""
    tree = tree_of(Path(arguments.clone), arguments.commit)
    if not tree:
        print(f"merge-full-run: the result was not recorded (no tree for {arguments.commit[:SHORT_SHA_LENGTH]}"
              f" in {arguments.clone})", file=sys.stderr)
        return 1
    return record_run(arguments.repo, arguments.commit, tree, arguments.result, "", 0, source=arguments.source,
                      tier=arguments.tier or striking_tier())


@contextmanager
def machine_slot() -> Iterator[bool]:
    """機械で 1 本だけ流す枠 (= 記録の folder の lock の file の排他の lock) を、 取れるまで待って持ち、 持った印に True を渡す。
    lock の file を開けない時は、 流しを捨てずに枠なしで進み (= 記録も書けない機械で、 止める物が無い)、 False を渡す。"""
    path = records_directory() / LOCK_NAME
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        handle = path.open("a", encoding="utf-8")
    except OSError as error:
        print(f"merge-full-run: no lock file ({error.strerror or error}); running without waiting for other runs",
              flush=True)
        yield False
        return
    with handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print(f"merge-full-run: another full run holds {path}; waiting for it to end", flush=True)
            fcntl.flock(handle, fcntl.LOCK_EX)
            print("merge-full-run: the other full run ended", flush=True)
        yield True


def gate_reason(repo: str, commit: str, tree: str) -> str:
    """流さない理由 (= 新しい merge が来た・同じ木の結果が在る・機械が線の上のまま上限を過ぎた)。 流してよければ空。
    線の上の間は LOAD_POLL_SEC ごとに見直し、 そのたびに新しい merge と同じ木の当てもやり直す。"""
    waiting_since = time.monotonic()
    while True:
        newer = newer_merge(of_repo(load_records(LAND_RECORDS), repo), commit)
        if newer:
            return f"{SUPERSEDED_REASON} {newer[:SHORT_SHA_LENGTH]}; its run covers this commit"
        judged = same_tree_run(of_repo(load_records(MERGE_RUN_RECORDS), repo), tree)
        if judged:
            return f"{SAME_TREE_REASON} {str(judged.get('commit'))[:SHORT_SHA_LENGTH]} already {judged['result']}"
        state = load_state()
        if state == STATE_UNDER:
            return ""
        waited = time.monotonic() - waiting_since
        if waited >= LOAD_WAIT_SEC:
            return f"the machine stayed over its load line for {round(waited)}s"
        print(f"merge-full-run: the machine is over its load line (state={state}); looking again in {LOAD_POLL_SEC}s"
              f" ({round(waited)}s of {LOAD_WAIT_SEC}s waited)", flush=True)
        time.sleep(min(LOAD_POLL_SEC, LOAD_WAIT_SEC - waited))


def load_state() -> str:
    """機械の負荷の線の state。 Bash の hook の負荷の関所と同じ判定で、 器の外と、 線の設定 (A) か状態 (B) の無い機械は under。"""
    store = LoadLineStore.from_environment()
    snapshot = store.load_snapshot() if store else None
    tables = store.load_tables() if store and snapshot is not None else None
    if snapshot is None or tables is None:
        return STATE_UNDER
    config = LoadLineConfig.from_tables(tables)
    return machine_state(snapshot, time.time(), config, cpu_reader=current_machine_cpu, cores=machine_cores()).state


def run_in_temporary_worktree(clone: Path, commit: str) -> tuple[str, str]:
    """repo の `.git` の外の temp folder に worktree を出して流し、 終わったら worktree を消す。 結果と unknown の時の理由。"""
    temporary = Path(tempfile.mkdtemp(prefix=TEMPORARY_PREFIX))
    worktree = temporary / "tree"
    try:
        return run_in_worktree(clone, commit, worktree)
    finally:
        git(clone, ["worktree", "remove", "--force", str(worktree)])
        shutil.rmtree(temporary, ignore_errors=True)
        git(clone, ["worktree", "prune"])


def remove_leftover_worktrees(clone: Path) -> None:
    """前の回の残り (= path に `merge-full-run-` を含む worktree) を全部消し、 消した数を 1 行出す。 枠を持つ `run` は機械で 1 本だけなので、
    いま在る物は止められなかった回 (= SIGKILL・電源断) の残りになる。"""
    leftovers = leftover_worktrees(clone)
    for worktree in leftovers:
        git(clone, ["worktree", "remove", "--force", str(worktree)])
        shutil.rmtree(worktree, ignore_errors=True)
        if worktree.parent.name.startswith(TEMPORARY_PREFIX):
            shutil.rmtree(worktree.parent, ignore_errors=True)
    git(clone, ["worktree", "prune"])
    remaining = set(leftover_worktrees(clone))
    removed = [worktree for worktree in leftovers if worktree not in remaining]
    print(f"merge-full-run: removed {len(removed)} leftover worktree(s) of earlier runs", flush=True)


def leftover_worktrees(clone: Path) -> list[Path]:
    """repo の worktree のうち、 path に `merge-full-run-` を含む物 (= 一番目の主の worktree は除く)。 読めなければ空。"""
    try:
        listed = subprocess.run(["git", "-C", str(clone), "worktree", "list", "--porcelain"], stdin=subprocess.DEVNULL,
                                capture_output=True, text=True, timeout=GIT_TIMEOUT_SEC, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return []
    if listed.returncode != 0:
        return []
    paths = [Path(line.removeprefix("worktree ")) for line in listed.stdout.splitlines() if line.startswith("worktree ")]
    return [path for path in paths[1:] if TEMPORARY_PREFIX in str(path)]


def striking_tier() -> str:
    """この命令を打った checkout の階層 (= `ci_runs.merge_tier`)。"""
    return merge_tier(os.environ.get("AGENT_TIER"), Path.cwd(), AGENT_FOLDER)


def record_run(repo: str, commit: str, tree: str, result: str, reason: str, seconds: int, *,
               source: str = "", tier: str = "") -> int:
    """流し 1 本の結果を merge-runs.jsonl に 1 行足し、 log にも同じ行を出す。 書けなければ終了コード 1。"""
    lands = of_repo(load_records(LAND_RECORDS), repo)
    runs = of_repo(load_records(MERGE_RUN_RECORDS), repo)
    record = {
        "ts": format_time(datetime.now(timezone.utc)),
        "repo": repo,
        "commit": commit,
        "result": result,
        "seconds": seconds,
        "prs_since_green": prs_since_green(lands, runs, commit),
    }
    for key, value in (("tree", tree), ("reason", reason), ("source", source), ("tier", tier)):
        if value:
            record[key] = value
    print(f"merge-full-run: {json.dumps(record, sort_keys=True)}", flush=True)
    try:
        append_record(MERGE_RUN_RECORDS, record)
    except OSError as error:
        print(f"merge-full-run: the result was not recorded ({error.strerror or error})", file=sys.stderr)
        return 1
    return 0


def run_in_worktree(clone: Path, commit: str, tree: Path) -> tuple[str, str]:
    """worktree を作って `TEST_SELECT=all task -x ci` を流した結果 (green / red / unknown) と、 unknown の時の理由。"""
    fetch_if_missing(clone, commit)
    if not git(clone, ["worktree", "add", "-q", "--detach", str(tree), commit]):
        return unknown(f"could not check out {commit[:SHORT_SHA_LENGTH]} into a worktree")
    task = shlex.split(os.environ.get("MERGE_FULL_RUN_TASK") or "task")
    missing = missing_ci_task(task, tree)
    if missing:
        return unknown(missing)
    command = [*task, "-x", "ci"]
    print(f"merge-full-run: TEST_SELECT=all {' '.join(command)} in {tree}", flush=True)
    try:
        returncode = run_in_own_group(command, cwd=tree, env={**os.environ, "TEST_SELECT": "all"},
                                      timeout_sec=FULL_RUN_TIMEOUT_SEC)
    except subprocess.TimeoutExpired:
        return unknown(f"not finished in {FULL_RUN_TIMEOUT_SEC}s")
    except OSError as error:
        return unknown(f"could not run {command[0]}: {error.strerror}")
    if returncode == SKIP_EXIT_CODE:
        return unknown(f"the ci task exited {SKIP_EXIT_CODE}: some of its tasks could not be run")
    return (GREEN if returncode == 0 else RED), ""


def run_in_own_group(command: list[str], *, cwd: Path, env: dict[str, str], timeout_sec: int) -> int:
    """命令を自分の process group で流して終了コードを返す。 上限の秒を過ぎた時と、 待つ間に例外 (= `RunStopped`) が来た時は、
    孫の process も残らないよう group ごと止めてから例外を投げ直す。"""
    with subprocess.Popen(command, cwd=cwd, env=env, stdin=subprocess.DEVNULL, start_new_session=True) as process:
        try:
            return process.wait(timeout=timeout_sec)
        except BaseException:
            stop_group(process)
            raise


def stop_group(process: subprocess.Popen[bytes]) -> None:
    """process group に SIGTERM を送り、 先頭の process が終わるのを STOP_GRACE_SEC 待ち、 最後に SIGKILL を送って group を空にする
    (= 先頭が先に終わっても、 SIGTERM を受け流す孫が残らない)。"""
    send_to_group(process.pid, signal.SIGTERM)
    try:
        process.wait(timeout=STOP_GRACE_SEC)
    except subprocess.TimeoutExpired:
        pass
    send_to_group(process.pid, signal.SIGKILL)
    process.wait()


def send_to_group(group: int, number: signal.Signals) -> None:
    """process group に signal を送る。 group が空なら何もしない。"""
    try:
        os.killpg(group, number)
    except ProcessLookupError:
        pass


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


def changed_paths(clone: Path, commit: str) -> list[str]:
    """merge の commit と最初の親の差の file の path (= squash の merge では PR が変えた file)。 読めなければ空。"""
    fetch_if_missing(clone, commit, quiet=True)
    try:
        listed = subprocess.run(["git", "-C", str(clone), "diff", "--name-only", f"{commit}^1", commit],
                                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=GIT_TIMEOUT_SEC,
                                check=False)
    except (OSError, subprocess.TimeoutExpired):
        return []
    return [line for line in listed.stdout.splitlines() if line] if listed.returncode == 0 else []


def tree_of(clone: Path, commit: str) -> str:
    """commit の木の sha。 clone に無い commit は origin から取り、 それでも読めなければ空。"""
    fetch_if_missing(clone, commit)
    try:
        parsed = subprocess.run(["git", "-C", str(clone), "rev-parse", "--verify", "-q", f"{commit}^{{tree}}"],
                                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=GIT_TIMEOUT_SEC,
                                check=False)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return parsed.stdout.strip() if parsed.returncode == 0 else ""


def fetch_if_missing(clone: Path, commit: str, quiet: bool = False) -> None:
    """clone に commit が無ければ origin から取る。 `quiet` は取る時の stderr も捨てる。"""
    if not git(clone, ["cat-file", "-e", f"{commit}^{{commit}}"], quiet=True):
        git(clone, ["fetch", "-q", "--no-write-fetch-head", "origin", commit], quiet=quiet)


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
    after.add_argument("--tier", default="")
    run = commands.add_parser("run")
    run.add_argument("--repo", required=True)
    run.add_argument("--commit", required=True)
    run.add_argument("--clone", required=True)
    run.add_argument("--tier", default="")
    record = commands.add_parser("record")
    record.add_argument("--repo", required=True)
    record.add_argument("--commit", required=True)
    record.add_argument("--result", required=True, choices=[GREEN, RED])
    record.add_argument("--source", default="")
    record.add_argument("--clone", required=True)
    record.add_argument("--tier", default="")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    arguments = parse_arguments(argv)
    if arguments.command == "after-merge":
        return record_land(arguments)
    if arguments.command == "record":
        return record_outside_run(arguments)
    return full_run(arguments)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
