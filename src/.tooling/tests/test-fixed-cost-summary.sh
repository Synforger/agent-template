#!/bin/bash
# .tooling/startup/fixed_cost_summary.py の test。 記録を書く hook (= hooks/fixed_cost.py) を持たない派生でも流れるように、
# 記録の行を直に置き、 記録が無い時に no record yet を出す事、 起動の検査の 1 行が 4 つの種類 (起動・入れ替え・起こし・締め) を
# 全体と今の階層で出し、 切り方を直す前の行 (= `cut` の無い起動) を数えない事、 1 日 1 行が前の切り方の行に印を付けて境目の
# 1 行を挟む事、 階層ごとの表が出る事を確かめる。 hook と通しで確かめるのは tests/test-fixed-cost.sh。
#
#   bash .tooling/tests/test-fixed-cost-summary.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SUMMARY="${HERE}/startup/fixed_cost_summary.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
export AGENT_PLATFORM_ROOT="${T}/platform"
LOG="${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"
pass=0
fail=0
ok() { if [ "$1" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL $3: got [$1] want [$2]"; fi; }

ok "$(python3 "${SUMMARY}")" "fixed_cost: no record yet" "記録が無い"

# hook が書く形の行: 前の切り方の起動 (= cut 無し、 数えない) の後に、 新しい切り方の起動・入れ替え・起こし・締め
mkdir -p "$(dirname "${LOG}")"
DAY="$(date +%Y-%m-%d)"
row() { # <time> <phase> <kind> <tier> <weighted> [cut] [agent folder]
    local cut=""
    [ -n "${6:-}" ] && cut=",\"cut\":\"$6\""
    printf '{"ts":"%sT%s+0900","phase":"%s","session":"s","agent_dir":"%s","tier":"%s","tab":"","child":false,"kind":"%s","answers":1,"context_tokens":%s,"used_tokens":%s,"used_weighted":%s%s}\n' \
        "${DAY}" "$1" "$2" "${7:-alpha}" "$4" "$3" "$5" "$5" "$5" "${cut}" >> "${LOG}"
}
row 00:00:01 startup rollover normal 900000
row 00:00:02 startup rollover normal 2065 reads
row 00:00:03 close rollover normal 500
row 00:00:04 startup child normal 11256 reads
row 00:00:05 startup wake normal 50000 first-answer
row 00:00:06 startup tab-open tiers/P 3000 reads
ok "$(AGENT_TIER=normal python3 "${SUMMARY}" --root /x/alpha)" \
   "fixed_cost: 直近 7 日 (重みつき) 起動 2 回・中央値 7k・計 14k / 入れ替え 1 回・中央値 2k・計 2k / 起こし 1 回・中央値 50k・計 50k / 締め 1 回・中央値 0k・計 0k | この階層: 起動 1 回・中央値 11k・計 11k / 入れ替え 1 回・中央値 2k・計 2k / 起こし 1 回・中央値 50k・計 50k / 締め 1 回・中央値 0k・計 0k" "1 行"
ok "$(python3 "${SUMMARY}" --daily)" \
   "${DAY} 起動 0 回 / 入れ替え 1 回・中央値 900k・計 900k / 起こし 0 回 / 締め 0 回 (前の切り方)
--- ${DAY} 00:00 から、起動と入れ替えは起動の手順を読み終えた所で切る ---
${DAY} 起動 2 回・中央値 7k・計 14k / 入れ替え 1 回・中央値 2k・計 2k / 起こし 1 回・中央値 50k・計 50k / 締め 1 回・中央値 0k・計 0k" "1 日 1 行と境目"
ok "$(python3 "${SUMMARY}" --by-tier | grep '| tiers/P |')" "alpha | tiers/P | 1 回・中央値 3k・計 3k | 0 回 | 0 回 | 0 回" "階層ごとの表"

# 同じ階層の名前を持つ別の agent の行は、 全体には数え、 今の階層には数えない
row 00:00:07 startup rollover normal 9000 reads beta
ok "$(AGENT_TIER=normal python3 "${SUMMARY}" --root /x/beta | sed 's/.*| この階層: //')" \
   "入れ替え 1 回・中央値 9k・計 9k" "今の階層は agent でも絞る"
ok "$(AGENT_TIER=normal python3 "${SUMMARY}" --root /x/alpha | grep -o '入れ替え [0-9]* 回' | tr '\n' ' ')" \
   "入れ替え 2 回 入れ替え 1 回 " "全体は両方、 今の階層は自分の分"

# 写しのタブ (fork) の行: 元の会話の先頭を引き継ぐので、 量は元と同じで session・時刻・tab だけが違う。 同じ会話は 1 回に数える。
# 量が違う別の会話と、 量が 0 の起こしの行 (= 会話を特定できない) は数え直さない
copy_row() { # <time> <kind> <session> <tab> <tokens>
    printf '{"ts":"%sT%s+0900","phase":"startup","session":"%s","agent_dir":"gamma","tier":"normal","tab":"%s","child":false,"kind":"%s","answers":6,"context_tokens":%s,"used_tokens":%s,"used_weighted":%s,"cut":"reads"}\n' \
        "${DAY}" "$1" "$3" "$4" "$2" "$5" "$5" "$5" >> "${LOG}"
}
copy_row 01:00:01 rollover origin ses_origin 144000
copy_row 01:00:02 rollover copy-1 ses_fork_1 144000
copy_row 01:00:03 rollover copy-2 ses_fork_2 144000
copy_row 01:00:04 rollover other ses_other 54000
copy_row 01:00:05 wake sleeper-1 ses_a 0
copy_row 01:00:06 wake sleeper-2 ses_b 0
ok "$(AGENT_TIER=normal python3 "${SUMMARY}" --root /x/gamma | sed 's/.*| この階層: //')" \
   "入れ替え 2 回・中央値 99k・計 198k / 起こし 2 回・中央値 0k・計 0k" "写しの行は 1 回に数え、 量 0 の起こしは数え直さない"
ok "$(python3 "${SUMMARY}" --daily | tail -1 | grep -o '入れ替え [0-9]* 回')" "入れ替え 4 回" "1 日 1 行も写しを数えない"

echo "fixed-cost-summary: pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
