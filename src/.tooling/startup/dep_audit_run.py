#!/usr/bin/env python3
"""器の道具の repo ごとに `task audit` を流し、 結果を `state/dep-audit/<名前>.json` に書く入口。 週に 1 回、 起動の検査が起こす。

`task audit` は型が配る監査 (= 依存の脆弱性・履歴の gitleaks・匿名の走査) で、 起動のたびには流さない (= 1 本 約 20 秒)。
`--if-due` は起動の検査 (`step_dep_audit`) が毎回呼ぶ形で、 宣言された道具のどれかの結果が無いか 7 日より古い時だけ、 流しを切り離した
子に任せて自分はすぐ返る (= 起動は待たない)。 新しければ何もせず 0 で返る。 流しは `state/dep-audit/run.lock` の排他の lock (`LOCK_NB`)
を持つ間だけ走り、 取れなければ (= 別の流しが走っている) 何もせず 0 で返る。 lock は子が引き継ぐので、 呼び手が返った後も走る間は残り、
起動の検査はそれを読んで `NO RUN (first run started …)` と言える。
起動の検査の行にするのは `dep_audit_status.py` (= 判定は lib の `dep_audit.py`)。 持ち主のタブにだけ出す振り分けは
`route_by_owner.py` で、 持ち主は deployed-clones.txt の 4 列目。

道具の一覧は器の `manifest/repos.toml` と `config/platform/repos.toml` の `[[repo]]` の `name` と `path` (= 器の根からの相対)。
`agents/` の下の物 (= エージェントの体) は道具ではないので流さない。 clone の無い道具は UNKNOWN の結果にする。
各 repo の `task audit` に `AUDIT_REPORT_DIR` を渡し、 `audit.sh` が残す区画の出力と報告から件数を数える。
出力の末尾は `state/dep-audit/<名前>.log` に置く。

環境変数: `AGENT_PLATFORM_ROOT` は器の根 (既定 ~/agent-platform)、 `DEP_AUDIT_TASK` は `task` の代わりに呼ぶ命令、
`DEP_AUDIT_TIMEOUT_SEC` は 1 本の上限の秒 (既定 600)。

走らせ方:
  python3 .tooling/startup/dep_audit_run.py [<道具の名前>...]     名前を渡せばその道具だけ (= 今流す。 lock が取れなければ 0)
  python3 .tooling/startup/dep_audit_run.py --if-due              流す時だけ切り離して起こす (= 起動の検査の呼び方)
"""

from __future__ import annotations

import os
import shlex
import subprocess
import sys
import tempfile
import tomllib
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from dep_audit import error_result, is_due, repo_line, result_of  # noqa: E402
from dep_audit_store import load_results, results_directory, run_lock, save_result  # noqa: E402

TASK_COMMAND = shlex.split(os.environ.get("DEP_AUDIT_TASK") or "task")
TIMEOUT_SEC = int(os.environ.get("DEP_AUDIT_TIMEOUT_SEC") or 600)
REPOS_FILES = ("manifest/repos.toml", "config/platform/repos.toml")
AGENT_FOLDER = "agents"
LOG_KEEP_CHARS = 20000
REPORT_NAME = "report.tsv"
IF_DUE_FLAG = "--if-due"
#: 切り離した子に渡す印 (= lock は親から引き継いだ物なので、 子は取り直さない)
HELD_ENV = "DEP_AUDIT_RUN_LOCK_HELD"


def platform_root() -> Path:
    """器の根 (`AGENT_PLATFORM_ROOT`、 無ければ `~/agent-platform`)。"""
    return Path(os.environ.get("AGENT_PLATFORM_ROOT") or Path.home() / "agent-platform")


def declared_repos(root: Path) -> list[tuple[str, Path]]:
    """器の宣言の道具の (名前, clone の path)。 エージェントの体と、 読めない・名前か path の無い項目は載せない。"""
    repos: dict[str, Path] = {}
    for relative in REPOS_FILES:
        try:
            tables = tomllib.loads((root / relative).read_text(encoding="utf-8")).get("repo", [])
        except (OSError, tomllib.TOMLDecodeError):
            continue
        for table in tables if isinstance(tables, list) else []:
            name, path = table.get("name"), table.get("path")
            if isinstance(name, str) and isinstance(path, str) and not path.startswith(f"{AGENT_FOLDER}/"):
                repos.setdefault(name, root / path)
    return sorted(repos.items())


def last_line(text: str) -> str:
    """出力の最後の空でない行 (= 流せなかった理由に添える)。"""
    return next((line.strip()[:120] for line in reversed(text.splitlines()) if line.strip()), "no message")


def audit_repo(name: str, clone: Path) -> tuple[dict[str, Any], str]:
    """道具 1 本の `task audit` を流して (結果, 出力の末尾)。 流せなかった理由は結果の `error` に書く。"""
    now = datetime.now(timezone.utc)
    if not clone.is_dir():
        return error_result(name, now, "no clone at the declared path"), ""
    with tempfile.TemporaryDirectory() as report_folder:
        env = {**os.environ, "AUDIT_REPORT_DIR": report_folder}
        try:
            done = subprocess.run([*TASK_COMMAND, "audit"], cwd=clone, env=env, stdin=subprocess.DEVNULL,
                                  capture_output=True, text=True, timeout=TIMEOUT_SEC, check=False)
        except subprocess.TimeoutExpired:
            return error_result(name, now, f"task audit not finished in {TIMEOUT_SEC}s"), ""
        except OSError as error:
            return error_result(name, now, f"could not run {TASK_COMMAND[0]}: {error.strerror}"), ""
        output = (done.stdout + done.stderr)[-LOG_KEEP_CHARS:]
        report_path = Path(report_folder) / REPORT_NAME
        if not report_path.is_file():
            if done.returncode != 0:
                return error_result(name, now, f"task audit exit {done.returncode} and left no report:"
                                    f" {last_line(output)}"), output
            return result_of(name, now, "", {}, 0), output
        outputs = {path.name: path.read_text(encoding="utf-8", errors="replace")
                   for path in Path(report_folder).glob("section-*.out")}
        report = report_path.read_text(encoding="utf-8", errors="replace")
    return result_of(name, now, report, outputs, done.returncode), output


def run_all(repos: list[tuple[str, Path]]) -> int:
    """道具ごとに流して結果と出力の末尾を置き、 道具 1 本に 1 行を言う。 置けなかった物があれば終了コード 1。"""
    results_directory().mkdir(parents=True, exist_ok=True)
    code = 0
    for name, clone in repos:
        result, output = audit_repo(name, clone)
        try:
            save_result(result)
            (results_directory() / f"{name}.log").write_text(output, encoding="utf-8")
        except OSError as error:
            print(f"dep_audit_run: the result of {name} was not saved ({error.strerror or error})", file=sys.stderr)
            code = 1
        print(repo_line(result, datetime.now(timezone.utc)) or f"dep_audit({name}): clean", flush=True)
    return code


def start_detached(names: list[str], lock_fd: int) -> None:
    """流しを、 `lock_fd` の lock を引き継ぐ切り離した子に任せる (= 呼び手は待たない)。"""
    os.set_inheritable(lock_fd, True)
    subprocess.Popen([sys.executable, str(Path(__file__).resolve()), *names], stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True,
                     pass_fds=(lock_fd,), env={**os.environ, HELD_ENV: "1"})


def main(argv: list[str]) -> int:
    if_due = IF_DUE_FLAG in argv
    names = [name for name in argv if name != IF_DUE_FLAG]
    repos = [(name, clone) for name, clone in declared_repos(platform_root()) if not names or name in names]
    if not repos:
        print("dep_audit_run: no repository to audit (nothing declared, or no such name)", file=sys.stderr)
        return 0 if if_due else 2
    if os.environ.get(HELD_ENV):
        return run_all(repos)
    with run_lock() as lock:
        if lock is None:
            print("dep_audit_run: another run holds state/dep-audit/run.lock; nothing started", file=sys.stderr)
            return 0
        if not if_due:
            return run_all(repos)
        if not is_due([name for name, _ in repos], load_results(), datetime.now(timezone.utc)):
            return 0
        start_detached(names, lock.fileno())
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
