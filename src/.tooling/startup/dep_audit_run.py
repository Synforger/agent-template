#!/usr/bin/env python3
"""器の道具の repo ごとに `task audit` を流し、 結果を `state/dep-audit/<名前>.json` に書く入口。 週に 1 回の深い監査の後に呼ぶ。

`task audit` は型が配る監査 (= 依存の脆弱性・履歴の gitleaks・匿名の走査) で、 起動のたびには流さない (= 1 本 約 20 秒)。
起動の検査の行にするのは `dep_audit_status.py` (= 判定は lib の `dep_audit.py`)。 持ち主のタブにだけ出す振り分けは
`route_by_owner.py` で、 持ち主は deployed-clones.txt の 4 列目。

道具の一覧は器の `manifest/repos.toml` と `config/platform/repos.toml` の `[[repo]]` の `name` と `path` (= 器の根からの相対)。
`agents/` の下の物 (= エージェントの体) は道具ではないので流さない。 clone の無い道具は UNKNOWN の結果にする。
各 repo の `task audit` に `AUDIT_REPORT_DIR` を渡し、 `audit.sh` が残す区画の出力と報告から件数を数える。
出力の末尾は `state/dep-audit/<名前>.log` に置く。

環境変数: `AGENT_PLATFORM_ROOT` は器の根 (既定 ~/agent-platform)、 `DEP_AUDIT_TASK` は `task` の代わりに呼ぶ命令、
`DEP_AUDIT_TIMEOUT_SEC` は 1 本の上限の秒 (既定 600)。

走らせ方:
  python3 .tooling/startup/dep_audit_run.py [<道具の名前>...]     名前を渡せばその道具だけ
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
from dep_audit import error_result, repo_line, result_of  # noqa: E402
from dep_audit_store import results_directory, save_result  # noqa: E402

TASK_COMMAND = shlex.split(os.environ.get("DEP_AUDIT_TASK") or "task")
TIMEOUT_SEC = int(os.environ.get("DEP_AUDIT_TIMEOUT_SEC") or 600)
REPOS_FILES = ("manifest/repos.toml", "config/platform/repos.toml")
AGENT_FOLDER = "agents"
LOG_KEEP_CHARS = 20000
REPORT_NAME = "report.tsv"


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


def main(argv: list[str]) -> int:
    chosen = set(argv)
    repos = [(name, clone) for name, clone in declared_repos(platform_root()) if not chosen or name in chosen]
    if not repos:
        print("dep_audit_run: no repository to audit (nothing declared, or no such name)", file=sys.stderr)
        return 2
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


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
