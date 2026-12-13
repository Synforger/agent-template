#!/usr/bin/env python3
"""改善の作業の線を超えている間、 本文に `頼み主: 操作者` の行が無い `tabs new` を、 打つ前に止める hook の入口。

入口だけ。 payload の命令に `tabs new` が在る時だけ、 本文の file を読み、 印が無ければ台帳と 7 日枠の記録を読んで `lib/budget_gate.py` (判定) を呼ぶ。
止める形なら理由を出す (= deny。 出し方は `process_name_gate.py` と同じ)。 線を超えた計画が無い・印が在る・台帳が無い・値が読めない・読めない入力は、 何も出さずに通す (= fail-open)。
台帳の folder は設定 `work/plan-run.toml` の隣の `ledgers/` で、 試験は環境変数 `BUDGET_GATE_LEDGERS` で差し替え、 7 日枠の記録は `AGENT_PLATFORM_ROOT` の下の物を読む。
`templates/claude-parent.json` の PreToolUse (matcher Bash) から呼ぶ。 外す時はその 1 行を消す。 試験 = tests/test-budget-gate.sh
"""
import json
import os
import sys
import tomllib

TOOLING = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(TOOLING, "lib"))

import budget_gate  # noqa: E402
import plan_ledger  # noqa: E402
import usage_records  # noqa: E402

GATED_TOOL = "Bash"
PRE = "PreToolUse"
CONFIG_PATH = os.path.join(TOOLING, "work", "plan-run.toml")
LEDGERS_ENV = "BUDGET_GATE_LEDGERS"
MAX_TASK_BYTES = 1_000_000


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


def ledgers_folder() -> str:
    """台帳の folder (= 環境変数があればそれ。 無ければ設定の隣)。"""
    if os.environ.get(LEDGERS_ENV):
        return os.environ[LEDGERS_ENV]
    try:
        with open(CONFIG_PATH, "rb") as handle:
            config = tomllib.load(handle)
    except (OSError, tomllib.TOMLDecodeError):
        config = {}
    return budget_gate.ledger_folder(CONFIG_PATH, config)


def asks_without_request(command: str, cwd: str) -> bool:
    """命令の `tabs new` のどれかが、 本文を読めて、 操作者の頼みの印が命令にも本文にも無い形か。"""
    if budget_gate.is_operator_request(command):
        return False
    for path in budget_gate.task_files(command):
        text = read_task(path, cwd) if path else None
        if text is not None and not budget_gate.is_operator_request(text):
            return True
    return False


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        tool_input = payload.get("tool_input")
        if payload.get("hook_event_name") != PRE or payload.get("tool_name") != GATED_TOOL or not isinstance(tool_input, dict):
            return 0
        command = tool_input.get("command") or ""
        if not asks_without_request(command, payload.get("cwd") or os.getcwd()):
            return 0
        overs = budget_gate.plans_over_cap(plan_ledger.load_ledgers(ledgers_folder()), usage_records.load_limit_rows())
        if overs:
            emit(budget_gate.stop_reason(overs))
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
