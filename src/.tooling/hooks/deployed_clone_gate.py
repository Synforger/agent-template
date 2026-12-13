#!/usr/bin/env python3
"""配備の clone の中で git の書く命令 (`pull`・`merge`・`checkout`・`reset`・`commit` ほか) を、 打つ前に止める hook の入口。

入口だけ。 payload を受けて、 `lib/deployed_clone_store.py` で配備の clone の一覧を読み、 `lib/deployed_clone.py` (判定) を呼ぶ。
止める形なら理由を出す (= deny。 出し方は `process_name_gate.py` と同じ)。 読むだけの git と、 本線の checkout を変えない物 (`fetch`・`worktree add` など) と、 clone の外 (`<clone>.worktrees/` を含む) は通す。
一覧の file が無い・読めない・壊れた入力は、 何も出さずに通す (= fail-open)。 一覧は `.tooling/startup/deployed-clones.txt` で、 試験は環境変数 `DEPLOYED_CLONES_FILE` で差し替える。
器の自動の更新 (`platform update`) は launchd から動き、 Claude の hook を通らないので、 この hook と見分ける必要は無い。
`templates/claude-parent.json` の PreToolUse (matcher Bash) から呼ぶ。 外す時はその 1 行を消す。 試験 = tests/test-deployed-clone-gate.sh
"""
import json
import os
import sys

TOOLING = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(TOOLING, "lib"))

import deployed_clone  # noqa: E402
import deployed_clone_store  # noqa: E402

GATED_TOOL = "Bash"
PRE = "PreToolUse"
STOP_REASON = (
    "配備の clone ({clone}) の中で `{form}` を止めました。\n"
    "この clone は本番が動く code で、 手で動かすと build と再起動の無いまま本番の code が変わるためです。\n"
    "代わりの手: (a) 直すのは `{clone}.worktrees/` に切った worktree で行う"
    " (`git -C {clone} worktree add {clone}.worktrees/<名前> -b <branch>`)。\n"
    "(b) 本番へ今すぐ載せる時は `$AGENT_PLATFORM_ROOT/manifest/bin/platform update` (器の自動の更新と同じ道で、 build と要る再起動まで行う)。"
)


def emit(stopped: deployed_clone.Stopped) -> None:
    """止める理由を hook の出力にする。"""
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": PRE,
        "permissionDecision": "deny",
        "permissionDecisionReason": STOP_REASON.format(clone=stopped.clone, form=stopped.form),
    }}, ensure_ascii=False))


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        tool_input = payload.get("tool_input")
        if payload.get("hook_event_name") != PRE or payload.get("tool_name") != GATED_TOOL or not isinstance(tool_input, dict):
            return 0
        clones = deployed_clone_store.load_clones(deployed_clone_store.clones_file(TOOLING))
        stopped = deployed_clone.judge(tool_input.get("command") or "", payload.get("cwd") or os.getcwd(), clones)
        if stopped:
            emit(stopped)
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
