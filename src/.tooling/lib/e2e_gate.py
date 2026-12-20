#!/usr/bin/env python3
"""手元で e2e (playwright) を打つ命令を、 通すか止めるかの判定と文 (= file・状態・外の命令に触らない計算)。

呼ぶのは `hooks/test_time_gate.py` (= PreToolUse の Bash と Monitor)。 命令から e2e を打つ段を読むのは `test_time.e2e_runs`、
claim と記録と親への知らせの読み書きは `e2e_gate_store.py`、 起動の検査の行は `startup/e2e_gate_line.py`。
試験 = tests/test-e2e-gate.sh

e2e は消さない。 止めるのは乱用の形だけで、 通すのは次を全部満たす時 (`CI` の環境変数が在る時は判定せず通す):
  - 打ったタブが子のタブでない (`AGENT_CHILD` が 1 でない)
  - 受付の命令 (`heavy-run`) の包みの中で走る
  - `--project` がちょうど 1 つ、 `--workers` (`-j`) が明示で 1
  - 命令の中の e2e が 1 本で、 機械で走っている e2e (= 受付の命令の生きている claim の命令) が 0 本
版を切る時の 1 回 (= 命令に `FULL_RUN_REASON=release` が前置きされている) は、 `--project` の数を問わない (= 全ブラウザを順に流してよい)。
ほかの条件は同じ。 欠けた条件は全部を名指しで返す。
"""

from __future__ import annotations

import re
from collections.abc import Mapping, Sequence

from test_time import FULL_RUN_REASON_VARIABLE, REASON_RELEASE, E2eRun, e2e_runs, full_run_reason

CHILD_VARIABLE, CHILD_VALUE = "AGENT_CHILD", "1"
CI_VARIABLE = "CI"
VERDICT_BLOCKED, VERDICT_ALLOWED = "blocked", "allowed"
#: 記録に残す命令の頭の字数
COMMAND_CHARACTERS = 300
#: 機械で走っている e2e と数える命令行の印 (= claim の命令の命令行に在る語。 命令行も `e2e_runs` で読む)
RUNNING_MARK = "playwright"
PROJECT_FLAG, WORKERS_FLAG, WORKERS_SHORT_FLAG = "--project", "--workers", "-j"
WORKERS_SHORT_JOINED = re.compile(r"^-j(\d+)$")
WORKERS_REQUIRED = "1"
GUIDANCE = (
    "e2e は版を切る時 (main 向けの PR) に CI が流す。 手元では打たない。 例外は、 その CI の赤を直す頭のタブが当たる 1 本だけ "
    "(heavy-run・--project 1 つ・--workers 1・機械で 1 本)。 子は打たない。 画面の確かめは画面なしの Chrome で絵を 1 枚 (skill browser-use)。 "
    f"版を切る時の 1 回は {FULL_RUN_REASON_VARIABLE}={REASON_RELEASE} heavy-run … --workers 1 で通る "
    "(Actions の無い repo・版を切る道具が e2e を流す repo)"
)


def should_judge(environ: Mapping[str, str]) -> bool:
    """関所で判定する環境か (= `CI` が在る時は CI が流す e2e なので判定しない)。"""
    return not environ.get(CI_VARIABLE)


def is_running_e2e(command_line: str) -> bool:
    """claim の命令の命令行が、 e2e を走らせているか (= playwright を名指す物と、 `e2e_runs` が e2e と読む物)。"""
    return RUNNING_MARK in command_line.lower() or bool(e2e_runs(command_line))


def project_count(words: Sequence[str]) -> int:
    """段の字句の `--project` の数 (= `--project=x` は 1、 `--project a b` は次の旗までの名前の数。 playwright の旗は名前を続けて取る)。"""
    count = 0
    rest = list(words)
    while rest:
        word = rest.pop(0)
        if word.startswith(PROJECT_FLAG + "="):
            count += 1
        elif word == PROJECT_FLAG:
            while rest and not rest[0].startswith("-"):
                rest.pop(0)
                count += 1
    return count


def workers_value(words: Sequence[str]) -> str | None:
    """段の字句の `--workers` か `-j` の値 (= 最後に書いた物。 無ければ None)。"""
    value: str | None = None
    rest = list(words)
    while rest:
        word = rest.pop(0)
        joined = WORKERS_SHORT_JOINED.match(word)
        if word.startswith(WORKERS_FLAG + "="):
            value = word.split("=", 1)[1]
        elif word in (WORKERS_FLAG, WORKERS_SHORT_FLAG):
            value = rest.pop(0) if rest else ""
        elif joined:
            value = joined[1]
    return value


def missing_conditions(
    runs: Sequence[E2eRun], *, command: str, is_child: bool, running_commands: Sequence[str],
) -> list[str]:
    """通す条件のうち欠けた物の文 (= 無ければ空で、 通す)。 命令に `FULL_RUN_REASON=release` が前置きされていれば、
    版を切る時の 1 回として `--project` の数は問わない (= 全ブラウザを順に流してよい)。"""
    missing: list[str] = []
    if is_child:
        missing.append(f"打ったタブが子のタブ ({CHILD_VARIABLE}={CHILD_VALUE})")
    if not all(run.wrapped for run in runs):
        missing.append("heavy-run の包みの中で走らせていない")
    counts = {project_count(run.words) for run in runs}
    if counts != {1} and full_run_reason(command) != REASON_RELEASE:
        missing.append(f"--project がちょうど 1 つでない (数 {', '.join(str(count) for count in sorted(counts))})")
    if any(workers_value(run.words) != WORKERS_REQUIRED for run in runs):
        missing.append("--workers (-j) が明示の 1 でない")
    if len(runs) > 1:
        missing.append(f"1 つの命令に e2e が {len(runs)} 本在る")
    if running_commands:
        missing.append(f"機械で e2e が {len(running_commands)} 本走っている ({'; '.join(command[:80] for command in running_commands[:3])})")
    return missing


def refusal_message(missing: Sequence[str]) -> str:
    """止める理由の文 (= 欠けた条件を名指し、 手元の e2e の決まりを続ける)。"""
    return f"手元の e2e の関所が止めた。 欠けた条件: {' / '.join(missing)}。 {GUIDANCE}"


def log_row(at_iso: str, missing: Sequence[str], *, environ: Mapping[str, str], cwd: str, command: str) -> dict:
    """記録 (`state/platform/e2e-gate.jsonl`) の 1 行。 止めた時は欠けた条件を持ち、 通した時は空。"""
    return {
        "at": at_iso, "verdict": VERDICT_BLOCKED if missing else VERDICT_ALLOWED, "missing": list(missing),
        "sid": environ.get("PWA_SID") or "", "parent": environ.get("PWA_PARENT_SID") or "",
        "tier": environ.get("AGENT_TIER") or "", "cwd": cwd, "command": command[:COMMAND_CHARACTERS],
    }


def parent_notice(row: Mapping[str, object]) -> str:
    """止めたのが子のタブの時に親へ送る本文 (= 子の本文を直させる)。"""
    return (
        f"子 {row['sid']} の手元の e2e を関所で止めた: {row['cwd']} で `{row['command']}`。 "
        f"欠けた条件: {' / '.join(str(item) for item in row['missing'])}。 子に e2e を打たせない (CI に任せる)\n"
    )
