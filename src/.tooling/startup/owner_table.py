"""起動の検査の行ごとの持ち主の階層の対応表。 データだけを持ち、 判定は owner_routing.py。

`owner_routing.py` が読む。 行を足す・持ち主を変える時はこの file の定数だけを直す。
階層は、 親が `normal`、 それ以外は agent の folder からの path (`projects/<P>` / `projects/<P>/subprojects/<S>` /
`orgs/<O>` / `orgs/<O>/projects/<P>` / `orgs/<O>/projects/<P>/subprojects/<S>`)。
"""

NORMAL = "normal"

# 持ち主が normal の行 → その行が健全な時の印の正規表現。 機械とエージェント自身の物の行。
# 印に当たらない行は警告で、 normal 以外のタブには `others:` の 1 行にまとめて出す。
# remote_sync は載せない: 全部のタブが同じ checkout を読むので、 遅れはどのタブにも自分の事として出す
NORMAL_ROWS: dict[str, str] = {
    "company_terms": r"^company_terms: (0 \(clean\)|\(skipped)",
    "git_guard": r"^git_guard: armed",
    "agent_guard": r"^agent_guard: installed",
    "claude_settings": r"^claude_settings: (in sync|distributed)",
    "model_pin": r"^model_pin: (ok|\(skipped)",
    "effort_pin": r"^effort_pin: (ok|\(skipped)",
    "guard_deploy": r"^guard_deploy: (ok|\(skipped)",
    "clone_deploy": r"^clone_deploy\([^)]*\): ok",
    "platform_check": r"^platform_check: clean",
    "tab_health": r"^tab_health: ok",
    # client の口座と要約の 2 行は全タブに同じ答えが出るので、 全部のタブが同じ口座の警告を口々に言わないよう、 言うのは normal だけ
    "same_login": r"^same_login: none",
    "compacted_first": r"^compacted_first: none",
    "peer": r"^peer\([^)]*\): ok",
    # 操作者待ちの票は全タブの数なので、 全部のタブが同じ票を口々に言わないよう、 言うのは 操作者と話す normal だけ
    "operator_tickets": r"^operator_tickets: 0$",
}

# A healthy `template_lag` line: every lock is current, or no repository holds one. Its other lines go to the tier
# that owns the repository the line names, or to normal when it names none
TEMPLATE_LAG_HEALTHY = r"^template_lag: (ok|not checked) "

# `tool_actions(<道具>)` の行が健全な時の印。 持ち主は下の表で決める
TOOL_ACTIONS_HEALTHY = r"^tool_actions\([^)]*\): ok"

# `plan_budget(<口座>)` の行が健全な時の印。 上限まで残りが正か、 起点の前の行で、 文は work/plan_run.py が出す。
# 残り 0% と負は、 action-policy.txt が上限を使い切った印として読む。 持ち主は台帳の計画の `owner` の欄
PLAN_BUDGET_HEALTHY = r"^plan_budget\([^)]*\): .*( \(残り [1-9]\d*%\)| 起点 [^(]* の前 \()"
