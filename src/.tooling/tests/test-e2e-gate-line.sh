#!/bin/bash
# test-e2e-gate-line.sh - startup/e2e_gate_line.py が、 手元の e2e の関所の記録 (state/platform/e2e-gate.jsonl) から、 直近 24 時間に止めた数と
# 打ったタブを起動の検査の 1 行にするか。 作り物の記録と、 差し替えた時計 (E2E_GATE_NOW) で確かめる。 記録を書く側は tests/test-e2e-gate.sh が持つ。
#
#   bash .tooling/tests/test-e2e-gate-line.sh
set -u
TOOLING="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${TOOLING}/startup/e2e_gate_line.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
T="$(cd -P "${T}" && pwd)"
NOW="2026-12-20T15:00:00+09:00"
FILE="${T}/e2e-gate.jsonl"
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
line() { E2E_GATE_FILE="${FILE}" E2E_GATE_NOW="${NOW}" python3 "${SCRIPT}"; }
# 記録の行: <時刻> <verdict> <sid> <tier> [親]
row() { jq -cn --arg at "$1" --arg v "$2" --arg sid "$3" --arg tier "$4" --arg parent "${5:-}" \
    '{at: $at, verdict: $v, missing: [], sid: $sid, parent: $parent, tier: $tier, cwd: "/w", command: "pnpm e2e"}' >> "${FILE}"; }
equals() { [ "$1" = "$2" ]; }

rm -f "${FILE}"
check "記録が無い機械は ok" equals "$(line)" "e2e_gate: ok (0 blocked, 0 allowed in the last 24h)"
: > "${FILE}"
check "空の記録は ok" equals "$(line)" "e2e_gate: ok (0 blocked, 0 allowed in the last 24h)"
row "2026-12-20T14:00:00+09:00" allowed ses_head tiers/AP
row "2026-12-19T16:00:00+09:00" allowed ses_head tiers/AP
check "通した行だけなら ok で、 通した数を言う" equals "$(line)" "e2e_gate: ok (0 blocked, 2 allowed in the last 24h)"
row "2026-12-20T13:00:00+09:00" blocked ses_kid tiers/AP/tiers/Deck ses_parent
row "2026-12-20T13:30:00+09:00" blocked ses_kid tiers/AP/tiers/Deck ses_parent
row "2026-12-20T14:30:00+09:00" blocked ses_head tiers/AP
check "止めた行は数と、 打ったタブ (id・段・数・子なら親) を多い順に言う" equals "$(line)" \
    "e2e_gate: 3 blocked in the last 24h (ses_kid tiers/AP/tiers/Deck x2 child of ses_parent, ses_head tiers/AP x1)"
row "2026-12-18T09:00:00+09:00" blocked ses_old tiers/AP
row "2026-12-19T14:59:59+09:00" blocked ses_old tiers/AP
check "24 時間より前の行は数えない" equals "$(line)" \
    "e2e_gate: 3 blocked in the last 24h (ses_kid tiers/AP/tiers/Deck x2 child of ses_parent, ses_head tiers/AP x1)"
printf 'not json\n{"at": "x"}\n\n' >> "${FILE}"
check "読めない行は数えず、 読める行で言う" equals "$(line)" \
    "e2e_gate: 3 blocked in the last 24h (ses_kid tiers/AP/tiers/Deck x2 child of ses_parent, ses_head tiers/AP x1)"
rm -f "${FILE}"
for number in 1 2 3 4 5 6 7; do row "2026-12-20T14:00:0${number}+09:00" blocked "ses_${number}" tiers/AP; done
check "打ったタブが多い時は 5 つまで並べて残りを数える" bash -c "[ \"\$(E2E_GATE_FILE='${FILE}' E2E_GATE_NOW='${NOW}' python3 '${SCRIPT}' | grep -c '+2 more')\" = 1 ]"
printf 'not json\nstill not\n' > "${FILE}"
check "全部の行が読めない時は UNKNOWN で、 ok や 0 で埋めない" bash -c "E2E_GATE_FILE='${FILE}' E2E_GATE_NOW='${NOW}' python3 '${SCRIPT}' | grep -q '^e2e_gate: UNKNOWN (none of the 2 rows'"
rm -f "${FILE}"
mkdir "${FILE}"
check "記録が読めない時 (file でない) は UNKNOWN" bash -c "E2E_GATE_FILE='${FILE}' E2E_GATE_NOW='${NOW}' python3 '${SCRIPT}' | grep -q '^e2e_gate: UNKNOWN ('"

echo "test-e2e-gate-line: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
