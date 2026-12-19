#!/usr/bin/env python3
"""改善の作業の線を超えている間、 本文に `頼み主: 操作者` の行が無い `tabs new` を、 打つ前に止める hook の入口。

入口。 payload の命令に `tabs new` が在る時だけ、 本文の file を読み、 印が無ければ台帳と 7 日枠の記録を読んで `lib/budget_gate.py` (判定) を呼ぶ。
見る台帳は立てる子が走る口座の物。 線を超えた計画がどれかの口座に在る時だけ、 client の `tabs child-account` (`tabs new` に `--account` が在れば同じ値を付ける) に
口座を聞く。 終了コード 0 で名前 1 行の答えでなければ (= 断り・分からない・時間切れ・命令が無い)、 全部の口座の台帳を見る。
止める形なら理由を出す (= deny。 出し方は `process_name_gate.py` と同じ)。 線を超えた計画が無い・印が在る・台帳が無い・値が読めない・読めない入力は、 何も出さずに通す (= fail-open)。
台帳の folder は設定 `work/plan-run.toml` の隣の `ledgers/`。 試験は設定を環境変数 `BUDGET_GATE_CONFIG`、 台帳の folder を `BUDGET_GATE_LEDGERS`、
`tabs` の命令を `BUDGET_GATE_TABS` で差し替え、 7 日枠の記録は `AGENT_PLATFORM_ROOT` の下の物を読む。
`templates/claude-parent.json` の PreToolUse (matcher Bash) から呼ぶ。 外す時はその 1 行を消す。 試験 = tests/test-budget-gate.sh
"""
import json
import os
import subprocess
import sys
import tomllib

TOOLING = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(TOOLING, "lib"))

import budget_gate  # noqa: E402
import plan_ledger  # noqa: E402
import usage_records  # noqa: E402
from client_tabs import client_tabs  # noqa: E402

GATED_TOOL = "Bash"
PRE = "PreToolUse"
CONFIG_PATH = os.path.join(TOOLING, "work", "plan-run.toml")
CONFIG_ENV = "BUDGET_GATE_CONFIG"
LEDGERS_ENV = "BUDGET_GATE_LEDGERS"
TABS_ENV = "BUDGET_GATE_TABS"
MAX_TASK_BYTES = 1_000_000
#: `tabs child-account` を待つ上限の秒 (= 負荷の線の上の実測 0.22 秒の 20 倍余り)
ACCOUNT_TIMEOUT_SEC = 5


def emit(reason: str) -> None:
    """止める理由を hook の出力にする。"""
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": PRE,
        "permissionDecision": "deny",
        "permissionDecisionReason": reason,
    }}, ensure_ascii=False))


def read_task(path: str, cwd: str) -> str | None:
    """本文の file の中身 (= 読めない時は None)。 相対 path は命令を打つ場所から読む。"""
    try:
        with open(os.path.join(cwd, os.path.expanduser(path)), encoding="utf-8") as handle:
            return handle.read(MAX_TASK_BYTES)
    except (OSError, ValueError):
        return None


def ask_child_account(named: str | None) -> str | None:
    """client に聞いた、 今 `tabs new` (`--account` の値が `named`) で立てる子が走る口座。 答えが無ければ None。"""
    tabs = client_tabs(TABS_ENV)
    if tabs is None:
        return None
    command = [tabs, budget_gate.CHILD_ACCOUNT]
    if named is not None:
        command += [budget_gate.ACCOUNT_FLAG, named]
    try:
        done = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                              timeout=ACCOUNT_TIMEOUT_SEC, check=False)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None
    return budget_gate.account_answer(done.stdout) if done.returncode == 0 else None


def overs_for(calls: list[budget_gate.NewCall]) -> list[budget_gate.PlanOver]:
    """呼び出しの子の口座の台帳で、 線を超えた計画。"""
    config_path = os.environ.get(CONFIG_ENV) or CONFIG_PATH
    try:
        with open(config_path, "rb") as handle:
            config = tomllib.load(handle)
    except (OSError, tomllib.TOMLDecodeError):
        config = {}
    folder = os.environ.get(LEDGERS_ENV) or budget_gate.ledger_folder(config_path, config)
    ledgers = plan_ledger.load_ledgers(folder)
    rows = usage_records.load_limit_rows()
    if not budget_gate.plans_over_cap(ledgers, rows, {None}):  # どの口座も線の下なら、 口座は聞かない
        return []
    accounts = {ask_child_account(named) for named in {call.account for call in calls}}
    return budget_gate.plans_over_cap(ledgers, rows, accounts)


def calls_without_request(command: str, cwd: str) -> list[budget_gate.NewCall]:
    """命令の `tabs new` のうち、 本文を読めて、 操作者の頼みの印が命令にも本文にも無い物。"""
    if budget_gate.is_operator_request(command):
        return []
    found: list[budget_gate.NewCall] = []
    for call in budget_gate.new_calls(command):
        text = read_task(call.task_file, cwd) if call.task_file else None
        if text is not None and not budget_gate.is_operator_request(text):
            found.append(call)
    return found


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        tool_input = payload.get("tool_input")
        if payload.get("hook_event_name") != PRE or payload.get("tool_name") != GATED_TOOL or not isinstance(tool_input, dict):
            return 0
        command = tool_input.get("command") or ""
        calls = calls_without_request(command, payload.get("cwd") or os.getcwd())
        if not calls:
            return 0
        overs = overs_for(calls)
        if overs:
            emit(budget_gate.stop_reason(overs))
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
