"""起動の検査の行ごとの持ち主の階層の対応表。 データだけを持ち、 判定は owner_routing.py。

`owner_routing.py` が読む。 行を足す・型の既定の持ち主を変える時はこの file の定数だけを直す。
ここの `normal` は型の既定で、 派生は `.tooling/startup/row-owners.txt` に書いた行の持ち主を自分の階層へ変えられる
(書き方は `row-owners.example.txt`)。
階層は、 親が `normal`、 それ以外は agent の folder からの path (`tiers/<A>` / `tiers/<A>/tiers/<B>` / …)。
"""

NORMAL = "normal"

# 持ち主の既定が normal の行 → その行が健全な時の印の正規表現。 機械とエージェント自身の物の行。
# 印に当たらない行は警告で、 持ち主でないタブには `others:` の 1 行にまとめて出す。 鍵は派生の宣言が行を名指す名前でもある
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
    "ticket_stays": r"^ticket_stays: none",
    # client の口座と要約の 2 行は全タブに同じ答えが出るので、 全部のタブが同じ口座の警告を口々に言わないよう、 言うのは持ち主の階層だけ
    "same_login": r"^same_login: none",
    "compacted_first": r"^compacted_first: none",
    "peer": r"^peer\([^)]*\): ok",
    # 操作者が担当の Deck の行は全タブの数なので、 全部のタブが同じ行を口々に言わないよう、 言うのは持ち主の階層だけ
    "operator_deck": r"^operator_deck: 0$",
    # 手元の e2e の関所が止めた行は機械の全タブの数なので、 言うのは持ち主の階層だけ (= 止めた行は打ったタブの持ち主へ渡す)
    "e2e_gate": r"^e2e_gate: ok",
}

# A healthy `template_lag` line: every lock is current, or no repository holds one. Its other lines go to the tier
# that owns the repository the line names, or to normal when it names none or no owner is declared for it
TEMPLATE_LAG_HEALTHY = r"^template_lag: (ok|not checked) "

# `tool_actions(<道具>)` の行が健全な時の印。 持ち主は派生の宣言で決まる (`owner_routing.tool_owner`)
TOOL_ACTIONS_HEALTHY = r"^tool_actions\([^)]*\): ok"

# `merge_runs` の行が健全な時の印 (= 赤も流せなかった物も無い)。 警告の行 `merge_runs(<repo>): …` の末尾の `[tier <階層>]` が持ち主
MERGE_RUNS_HEALTHY = r"^merge_runs: ok"

# `dep_audit` の全体の行 (`dep_audit: <n> of <m> repo(s) clean …`) が健全な時の印。 道具ごとの行 `dep_audit(<道具>): …` は問題の行
# なので、 持ち主は道具の持ち主 (`owner_routing.tool_owner`)。 結果が無い `dep_audit: NO RUN` も警告で、 持ち主は normal
DEP_AUDIT_HEALTHY = r"^dep_audit: \d+ of \d+ repo"

# `plan_budget(<口座>)` の行が健全な時の印。 上限まで残りが正か、 起点の前の行で、 文は work/plan_run.py が出す。
# 残り 0% と負は、 action-policy.txt が上限を使い切った印として読む。 持ち主は台帳の計画の `owner` の欄
PLAN_BUDGET_HEALTHY = r"^plan_budget\([^)]*\): .*( \(残り [1-9]\d*%\)| 起点 [^(]* の前 \()"
