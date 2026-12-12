#!/bin/bash
# .tooling/startup/action_policy.py の試験。 作り物の検査の出力で、 ok でない行に当たる決まりだけが出るかを確かめる。
#
#   bash .tooling/tests/test-action-policy.sh
set -u
POLICY="$(cd "$(dirname "$0")/.." && pwd)/startup/action_policy.py"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
pass=0
fail=0

check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
run() { printf '%s\n' "$@" > "${WORK}/status"; python3 "${POLICY}" "${WORK}/status" "${HOME}/agent"; }

out="$(run 'remote_sync: up to date with origin/master (ahead 0)' 'docs-check: PASS: 9 WARN: 1 FAIL: 0 ' 'claude_settings: in sync' \
    'pages_orphans: 0' 'peer(home): ok' 'pending_approval: none' 'git_guard: armed (no repo-local hooksPath overrides)')"
check "全部 ok なら決まりを 1 行も出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]

out="$(run 'remote_sync: BEHIND 3' 'docs-check: PASS: 9 WARN: 1 FAIL: 2 ' 'claude_settings: in sync')"
check "ok でない行の決まりは出す" grep -q 'remote_sync BEHIND ->' <<< "${out}"
check "FAIL のある docs-check の決まりは出す" grep -q 'docs-check FAIL >= 1' <<< "${out}"
check "ok の行の決まりは出さない" bash -c '! grep -q "claude_settings drifted" <<< "$1"' _ "${out}"

out="$(run 'guard_deploy: STALE (clone 1 behind origin/develop)' 'peer(home): DOWN 2h (3 messages wait)' 'pages_orphans: 2 (雛形だけ 2: ses_a ses_b)')"
check "決まりの {root} はエージェントの folder を ~ の形で埋める" grep -q 'bash ~/agent/.tooling/distribute/guard-update.sh' <<< "${out}"
check "peer( の行も頭で当てる" grep -q 'peer(<name>) DOWN' <<< "${out}"
check "0 でない pages_orphans は出す" grep -q 'pages_orphans >= 1' <<< "${out}"

out="$(run 'pages_orphans: 0 (別の機械のタブか不明 1: ses_a)')"
check "不明だけの pages_orphans は出さない" bash -c '! grep -q "pages_orphans >= 1" <<< "$1"' _ "${out}"

out="$(run 'git_guard: DISARMED repo-a' 'company_terms: 0 (clean)' 'unchecked_repos: none (written 2026-11-15)')"
check "armed でない git_guard は出す" grep -q "git_guard not 'armed'" <<< "${out}"
check "0 の company_terms は出さない" bash -c '! grep -q "company_terms LEAK" <<< "$1"' _ "${out}"
check "none の unchecked_repos は出さない" bash -c '! grep -q "unchecked_repos N ->" <<< "$1"' _ "${out}"
out="$(run 'company_terms: (skipped, script not found)')"
check "an agent without the leak detector gets no company_terms rule" bash -c '! grep -q "company_terms LEAK" <<< "$1"' _ "${out}"
out="$(run 'company_terms: 2 (LEAK)')"
check "a non-zero company_terms is shown" grep -q "company_terms LEAK" <<< "${out}"

out="$(run 'others: docs-check 2 (owner tiers/X)')"
check "others: の行が在れば、 その決まりを出す" grep -q 'others: lines ->' <<< "${out}"

out="$(run 'remote_sync: BEHIND 3' 'operator_tickets: 2 (一番古い home-261129-19・番人・7 時間 32 分)')"
check "操作者待ちの票が在れば、 その決まりを一番頭に出す" bash -c '[ "$(sed -n 2p <<< "$1")" = "  - operator_tickets >= 1 -> say it first in the briefing, before anything else: how many tickets wait for the" ]' _ "${out}"
out="$(run 'tickets_to_settle: 1 (company-1 overdue since 2026-11-24)')"
check "片付ける票が在れば、 閉じるか出し直すかの決まりを出す" grep -q 'tickets_to_settle >= 1 -> settle each named ticket' <<< "${out}"
out="$(run 'tickets_to_settle: 0')"
check "片付ける票が 0 なら決まりを出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'static_capacity: 1 tier(s) over limit')"
check "a tier over its capacity gets the capacity rule" grep -q 'static_capacity over limit ->' <<< "${out}"
out="$(run "static_capacity: OK (this tab's tier is within limits; 1 over limit elsewhere, listed under others:)")"
check "a tier within limits gets no capacity rule even when others overflow" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'startup_size: WARN 27.5% (a rollover start holds 110k)')"
check "a start over the target gets its rule" grep -q 'startup_size WARN ->' <<< "${out}"
out="$(run 'startup_size: ok 20.0% (a rollover start holds 80k)')"
check "a start within the target gets no rule" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'operator_tickets: 0')"
check "操作者待ちの票が 0 なら決まりを出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]

# 計画の予算: 残りが 0% 以下の行でだけ出る (行の形は work/plan_run.py の budget の 1 行目)
out="$(run 'plan_budget(personal): ap-improvement 公式 74% / 上限 40% (残り -34%)・会話から 70.0% (計画 35.0%)・窓の戻り 12/04 09:00')"
check "a plan over its cap gets the budget rule" grep -q 'plan_budget 残り 0% or below ->' <<< "${out}"
out="$(run 'plan_budget(personal): ap-improvement 公式 40% / 上限 40% (残り 0%)・会話から 38.0% (計画 20.0%)・窓の戻り 12/04 09:00')"
check "a plan at its cap gets the budget rule" grep -q 'plan_budget 残り 0% or below ->' <<< "${out}"
out="$(run 'plan_budget(personal): ap-improvement 公式 5% / 上限 40% (残り 35%)・会話から 5.0% (計画 2.0%)・窓の戻り 12/04 09:00')"
check "a plan under its cap gets no rule" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'plan_budget(personal): ap-improvement 起点 12/01 00:00 の前 (今の窓 95%・戻り 11/30 18:00)・上限 40%')"
check "a plan before its start gets no rule" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]

out="$(run 'operator_tickets: UNKNOWN (not counted, no answer from: other)')"
check "数え切れない時は、 分からない事を言う決まりを出す" grep -q 'operator_tickets UNKNOWN / not counted' <<< "${out}"
out="$(run 'operator_tickets: 1 (一番古い home-x・番人・1 時間 2 分) (not read: 1)')"
check "1 枚以上で読めない票もある時は、 両方の決まりを出す" bash -c 'grep -q "operator_tickets >= 1" <<< "$1" && grep -q "not counted / not read" <<< "$1"' _ "${out}"

out="$(run 'load: UNKNOWN (the load watch wrote no fresh state) 1m=3.0 cores=8 passes7d=0')"
check "見張りが書いていない load の UNKNOWN は、 その理由の決まりを出す" grep -q 'load UNKNOWN (the load watch wrote no fresh state) ->' <<< "${out}"
check "見張りが書いていない load の UNKNOWN に、 古い client の決まりは出さない" bash -c '! grep -q "an older client / could not be read" <<< "$1"' _ "${out}"
out="$(run 'load: UNKNOWN (the answer has no machine_load part with a state; an older client) passes7d=0')"
check "古い client の load の UNKNOWN は、 その決まりだけを出す" bash -c 'grep -q "an older client / could not be read" <<< "$1" && ! grep -q "wrote no fresh state) ->" <<< "$1"' _ "${out}"
out="$(run 'load: WARN narrow 1m=19.5 cores=8 tab_load=0.9 outside=3.0 heavy_bundles=0')"
check "印の付いた線の上の load の決まりも、 本文は出す" grep -q 'load WARN stop / narrow ->' <<< "${out}"
out="$(run 'load: under 1m=3.0 cores=8 tab_load=2.0 outside=1.0 pressure=1 heavy_bundles=0 passes7d=0')"
check "線の下の load の行には決まりを出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]

out="$(run 'children: 2 (作業中 1 / 完了 1 / 詰まり 0)')"
check "a child that reported done gets the children rule" grep -q 'children 完了 / 詰まり >= 1' <<< "${out}"
out="$(run 'children: 3 (作業中 2 / 完了 0 / 詰まり 1)')"
check "a stuck child gets the children rule" grep -q 'children 完了 / 詰まり >= 1' <<< "${out}"
out="$(run 'children: 12 (作業中 2 / 完了 10 / 詰まり 0)')"
check "ten children done get the children rule" grep -q 'children 完了 / 詰まり >= 1' <<< "${out}"
out="$(run 'children: 2 (作業中 2 / 完了 0 / 詰まり 0)')"
check "children that are all at work get no rule" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]

echo "test-action-policy: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
