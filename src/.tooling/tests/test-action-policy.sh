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
NOTHING="action policy: nothing to act on (every line above is ok)"
run_in() { local place="$1"; shift; printf '%s\n' "$@" > "${WORK}/status"; python3 "${POLICY}" "${place}" "${WORK}/status" "${HOME}/agent"; }
# 起動と締めの両方の節に当てて、 何か出た方だけを並べる (= どちらの場所の決まりでも、 本文が出るかを見る試験の書き方)
run() {
    local place shown out=""
    for place in start close; do
        shown="$(run_in "${place}" "$@")"
        [ "${shown}" = "${NOTHING}" ] || out="${out}${shown}"$'\n'
    done
    printf '%s' "${out:-${NOTHING}}"
}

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

out="$(run_in start 'remote_sync: BEHIND 3' 'operator_deck: 2 (一番古い personal#4・ses_x・7 時間 32 分)')"
check "操作者が担当の行が在れば、 その決まりを起動の節の一番頭に出す" bash -c '[ "$(sed -n 2p <<< "$1")" = "  - operator_deck >= 1 -> say it first in the briefing, before anything else: how many Deck rows wait for the" ]' _ "${out}"
out="$(run_in close 'operator_deck: 2 (一番古い personal#4・ses_x・7 時間 32 分)')"
check "操作者が担当の行の決まりは締めの節には無い" [ "${out}" = "${NOTHING}" ]
out="$(run 'deck_to_settle: 1 (personal#1 overdue since 2026-11-24)')"
check "片付ける行が在れば、 済にするか日付を直すかの決まりを出す" grep -q 'deck_to_settle >= 1 -> settle each named Deck row' <<< "${out}"
out="$(run 'deck_to_settle: 0')"
check "片付ける行が 0 なら決まりを出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'static_capacity: 1 tier(s) over limit')"
check "a tier over its capacity gets the capacity rule" grep -q 'static_capacity over limit ->' <<< "${out}"
out="$(run "static_capacity: OK (this tab's tier is within limits; 1 over limit elsewhere, listed under others:)")"
check "a tier within limits gets no capacity rule even when others overflow" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'startup_size: WARN 27.5% (a rollover start holds 110k)')"
check "a start over the target gets its rule" grep -q 'startup_size WARN ->' <<< "${out}"
out="$(run 'startup_size: ok 20.0% (a rollover start holds 80k)')"
check "a start within the target gets no rule" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'operator_deck: 0')"
check "操作者が担当の行が 0 なら決まりを出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'e2e_gate: 3 blocked in the last 24h (ses_kid tiers/AP/tiers/Deck x2 child of ses_p, ses_head tiers/AP x1)')"
check "手元の e2e を関所が止めた行は、 打ったタブの持ち主へ渡し、 子なら親が子の本文を直す決まりを出す" bash -c 'grep -q "e2e_gate N blocked ->" <<< "$1" && grep -q "its parent fixes the task text" <<< "$1"' _ "${out}"
out="$(run 'e2e_gate: ok (0 blocked, 2 allowed in the last 24h)')"
check "関所が何も止めていない行は決まりを出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'e2e_gate: UNKNOWN (none of the 3 rows of x could be read)')"
check "関所の記録が読めない時は、 分からない事を言う決まりを出す" grep -q 'e2e_gate UNKNOWN ->' <<< "${out}"

# 計画の予算: 残りが 0% 以下の行でだけ出る (行の形は work/plan_run.py の budget の 1 行目)
out="$(run 'plan_budget(personal): ap-improvement 公式 74% / 上限 40% (残り -34%)・会話から 70.0% (計画 35.0%)・窓の戻り 12/04 09:00')"
check "a plan over its cap gets the budget rule" grep -q 'plan_budget 残り 0% or below ->' <<< "${out}"
out="$(run 'plan_budget(personal): ap-improvement 公式 40% / 上限 40% (残り 0%)・会話から 38.0% (計画 20.0%)・窓の戻り 12/04 09:00')"
check "a plan at its cap gets the budget rule" grep -q 'plan_budget 残り 0% or below ->' <<< "${out}"
out="$(run 'plan_budget(personal): ap-improvement 公式 5% / 上限 40% (残り 35%)・会話から 5.0% (計画 2.0%)・窓の戻り 12/04 09:00')"
check "a plan under its cap gets no rule" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'plan_budget(personal): ap-improvement 起点 12/01 00:00 の前 (今の窓 95%・戻り 11/30 18:00)・上限 40%')"
check "a plan before its start gets no rule" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]

out="$(run 'operator_deck: UNKNOWN (not counted, no answer from: other)')"
check "数え切れない時は、 分からない事を言う決まりを出す" grep -q 'operator_deck UNKNOWN / not counted' <<< "${out}"
out="$(run 'operator_deck: 1 (一番古い personal#9・ses_x・1 時間 2 分) (not read: 1)')"
check "1 行以上で読めない行もある時は、 両方の決まりを出す" bash -c 'grep -q "operator_deck >= 1" <<< "$1" && grep -q "not counted / not read" <<< "$1"' _ "${out}"

out="$(run 'load: UNKNOWN (the load watch wrote no fresh state) 1m=3.0 cores=8 passes7d=0')"
check "見張りが書いていない load の UNKNOWN は、 その理由の決まりを出す" grep -q 'load UNKNOWN (the load watch wrote no fresh state) ->' <<< "${out}"
check "見張りが書いていない load の UNKNOWN に、 古い client の決まりは出さない" bash -c '! grep -q "an older client / could not be read" <<< "$1"' _ "${out}"
out="$(run 'load: UNKNOWN (the answer has no machine_load part with a state; an older client) passes7d=0')"
check "古い client の load の UNKNOWN は、 その決まりだけを出す" bash -c 'grep -q "an older client / could not be read" <<< "$1" && ! grep -q "wrote no fresh state) ->" <<< "$1"' _ "${out}"
out="$(run 'load: WARN narrow 1m=19.5 cores=8 tab_load=0.9 outside=3.0 heavy_bundles=0')"
check "印の付いた線の上の load の決まりも、 本文は出す" grep -q 'load WARN stop / narrow ->' <<< "${out}"
out="$(run 'load: under 1m=3.0 cores=8 tab_load=2.0 outside=1.0 pressure=1 heavy_bundles=0 passes7d=0')"
check "線の下の load の行には決まりを出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]

out="$(run 'ticket_stays: 46 open (outside_boundary 45, opener_removed 1); 3 closed kept as records')"
check "閉じていない票が在れば、 code ごとに読んで 1 枚で訊く決まりを出す" grep -q 'ticket_stays N open -> N counts only the tickets that are not closed' <<< "${out}"
out="$(run 'ticket_stays: none open (46 closed kept as records)')"
check "閉じた票だけなら決まりを出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]
out="$(run 'ticket_stays: UNKNOWN (tabs ticket stays exited 1)')"
check "数えられない時も同じ項目で、 理由を言う決まりを出す" grep -q 'UNKNOWN -> say the reason' <<< "${out}"
out="$(run 'ticket_stays: none')"
check "残った票が 0 なら決まりを出さない" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]

out="$(run 'children: 2 (作業中 1 / 完了 1 / 詰まり 0)')"
check "a child that reported done gets the children rule" grep -q 'children 完了 / 詰まり >= 1' <<< "${out}"
out="$(run 'children: 3 (作業中 2 / 完了 0 / 詰まり 1)')"
check "a stuck child gets the children rule" grep -q 'children 完了 / 詰まり >= 1' <<< "${out}"
out="$(run 'children: 12 (作業中 2 / 完了 10 / 詰まり 0)')"
check "ten children done get the children rule" grep -q 'children 完了 / 詰まり >= 1' <<< "${out}"
out="$(run 'children: 2 (作業中 2 / 完了 0 / 詰まり 0)')"
check "children that are all at work get no rule" [ "${out}" = "action policy: nothing to act on (every line above is ok)" ]

# --- 出る場所ごとの節: 起動の行の決まりは起動の節だけ、 締めの行の決まりは締めの節だけ ---------------------------
out="$(run_in start 'pages_orphans: 2 (雛形だけ 2: ses_a ses_b)' 'git_guard: DISARMED repo-a')"
check "起動の節は、 締めの検査の行 (pages_orphans) の決まりを出さない" bash -c '! grep -q "pages_orphans >= 1" <<< "$1"' _ "${out}"
check "起動の節は、 常駐の行 (git_guard) の決まりを出す" grep -q "git_guard not 'armed'" <<< "${out}"
out="$(run_in close 'pages_orphans: 2 (雛形だけ 2: ses_a ses_b)' 'git_guard: DISARMED repo-a')"
check "締めの節は、 締めの検査の行の決まりを出す" grep -q 'pages_orphans >= 1' <<< "${out}"
check "締めの節は、 常駐の行 (git_guard) の決まりを出さない" bash -c '! grep -q "git_guard not" <<< "$1"' _ "${out}"
out="$(run_in close 'leftovers: repo 3 本・branch 1 / dirty 1')"
check "締めの節は、 残った repo の決まりを出す" grep -q 'leftovers -> repos this tab' <<< "${out}"
out="$(run_in close 'leftovers: repo 3 本・なし')"
check "残りが無い leftovers は決まりを出さない" [ "${out}" = "${NOTHING}" ]
out="$(run_in start 'close_residue: tiers/AP (closed 12-19 18:00, 1 line(s))' 'pages_orphans: 2')"
check "前の締めの残りの行には、 起動の節が決まりを出す" grep -q 'close_residue -> the last close' <<< "${out}"
out="$(run_in start 'resident_checks: failed (exit 3)')"
check "常駐の測りの失敗には、 起動の節が決まりを出す" grep -q 'resident_checks failed / UNKNOWN / STALE' <<< "${out}"
out="$(run_in close 'unresolved: pages_orphans 2 回の締めで続く (最初 12-18)')"
check "続く未解決の決まりは締めの節にも在り、 締めの言い方で出る" grep -q 'was red at this close' <<< "${out}"

# 直せる赤の行: 印の無い決まりに当たった行と字下げの続き。 others: と印のある行 (操作者の手待ち) と ok の行は入れない
printf '%s\n' 'pages_orphans: 2 (雛形だけ 2)' '  ses_a' 'children: 2 (作業中 2 / 完了 0 / 詰まり 0)' 'others: docs-check 2 (owner tiers/X)' \
    'operator_deck: 3 (一番古い personal#4)' 'leftovers: repo 1 本・dirty 1' > "${WORK}/status"
out="$(python3 "${POLICY}" --red close "${WORK}/status")"
check "赤の行は、 当たった行とその字下げの続き、 残りの repo の行だけ" [ "${out}" = "$(printf '%s\n' 'pages_orphans: 2 (雛形だけ 2)' '  ses_a' 'leftovers: repo 1 本・dirty 1')" ]
printf '%s\n' 'children: 2 (作業中 2 / 完了 0 / 詰まり 0)' > "${WORK}/status"
check "赤が 1 行も無ければ何も出さない" [ -z "$(python3 "${POLICY}" --red close "${WORK}/status")" ]
printf '%s\n' 'children: 2 (作業中 1 / 完了 1 / 詰まり 0)' 'children_done: ses_a UNKNOWN (no time for its report), still open: x' > "${WORK}/status"
check "報告したばかりの子と、 時間の取れない子は赤にしない" [ -z "$(python3 "${POLICY}" --red close "${WORK}/status")" ]
printf '%s\n' 'children: 2 (作業中 0 / 完了 1 / 詰まり 1)' 'children_done: ses_a reported done 1h01m ago, still open: x' > "${WORK}/status"
check "詰まった子と、 1 時間を超えて残った子は赤" [ "$(python3 "${POLICY}" --red close "${WORK}/status")" = "$(cat "${WORK}/status")" ]
out="$(run 'children_done: ses_a reported done 1h01m ago, still open: x')"
check "残った子には閉じる決まりを出す" grep -q 'children_done ->' <<< "${out}"
out="$(run 'children: 3 (作業中 1 / 完了 1 / 詰まり 1)')"
check "完了と詰まりが両方在る時、 子の決まりは 1 回だけ出る" [ "$(grep -c 'children 完了 / 詰まり >= 1' <<< "${out}")" = 1 ]

echo "test-action-policy: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
