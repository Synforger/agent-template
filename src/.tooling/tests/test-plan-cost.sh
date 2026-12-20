#!/bin/bash
# .tooling/work/plan_run.py の `status <計画の md>` (計画の消費) の test。 作り物の HOME (会話の記録)・器の根 (7 日枠の行・単位の記録)・
# 台帳を置き、 見本の計画 (終わった 2 本・走っている 1 本・始めていない 1 本・読めない行 2 本) から、
# 単位ごとの 見込み・実績・状態 の行、 見込みと実績の計、 台帳の計画の上限までの残り、 終わった単位の 実績 ÷ 見込み
# (2 倍を超えた物に印)、 読めなかった行の数が出る事、 頭のタブから並べて回す単位を `unit start --tab` で別の子のタブにすると実績が重ならない事、 実績は % だけで $ を出さない事、 走っている単位の実績はそのタブと子の会話から
# 今の物差しで積む事、 `unit start|end --plan <md>` が状態の列の無い走りの表の番号を記録し、 計画ごとに数えて設定の計画の同じ番号と混ざらない事、 2 台で使う口座の実績に ≤ が付く事、 計画の file が読めない・表が無い時は理由を出して終了コード 1 になる事を確かめる。
#
#   bash .tooling/tests/test-plan-cost.sh
set -uo pipefail

TOOL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/work/plan_run.py"
PYTHON="$(command -v python3)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0
export HOME="${T}/home"
unset CLAUDE_CONFIG_DIR PWA_SID
export AGENT_PLATFORM_ROOT="${T}/platform"
export OPERATOR_DECK_TABS="${T}/bin/no-such-tabs"
export USAGE_COST_TABS="${T}/bin/no-such-tabs"
LOG="${AGENT_PLATFORM_ROOT}/state/statusline/rate-limits.jsonl"
RUNS="${AGENT_PLATFORM_ROOT}/state/plan-run/units.jsonl"
SESSIONS="${HOME}/.claude/projects/-Users-x-agents-alpha"
mkdir -p "$(dirname "${LOG}")" "$(dirname "${RUNS}")" "${SESSIONS}" "${T}/ledgers" "${AGENT_PLATFORM_ROOT}/state/token-usage"

printf '[cache_write]\nephemeral_5m = 1.25\n[models.m-test]\ninput = 1.0\noutput = 5.0\ncache_read = 0.1\n' > "${T}/prices.toml"
iso() { "${PYTHON}" -c 'import datetime,sys; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone.utc).isoformat())' "$1"; }
answer() { # <file> <id> <ISO の時刻> <出力 token>
    echo "{\"type\": \"assistant\", \"timestamp\": \"$3\", \"message\": {\"id\": \"$2\", \"model\": \"m-test\", \"usage\": {\"output_tokens\": $4}}}" >> "$1"
}
row() { echo "{\"timestamp\": $1, \"session_id\": \"live\", \"account_id\": \"personal\", \"seven_day_pct\": $2, \"seven_day_resets_at\": $3}" >> "${LOG}"; }
check() { # <名前> <期待の正規表現> <引数...>
    local name="$1" want="$2" out
    shift 2
    out="$("${PYTHON}" "${TOOL}" --config "${T}/plan-run.toml" --prices "${T}/prices.toml" "$@" 2>&1)"
    if [[ "${out}" =~ ${want} ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL ${name}: ${out}"; fi
}
check_not() { # <名前> <出てはいけない正規表現> <引数...>
    local name="$1" unwanted="$2" out
    shift 2
    out="$("${PYTHON}" "${TOOL}" --config "${T}/plan-run.toml" --prices "${T}/prices.toml" "$@" 2>&1)"
    if [[ "${out}" =~ ${unwanted} ]]; then fail=$((fail + 1)); echo "FAIL ${name}: ${out}"; else pass=$((pass + 1)); fi
}
check_exit() { # <名前> <期待の終了コード> <引数...>
    local name="$1" want="$2" code
    shift 2
    "${PYTHON}" "${TOOL}" --config "${T}/plan-run.toml" --prices "${T}/prices.toml" "$@" >/dev/null 2>&1
    code=$?
    if [ "${code}" -eq "${want}" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL ${name}: exit ${code}, want ${want}"; fi
}

# 今の窓は 4 日後に戻り、 今は 20%。 前の窓は無いので物差しは今の窓の組: 窓の頭からの会話 2.0$ (0.5+0.5+0.3+0.2 と B1・B2 の 0.3+0.2) ÷ 20% = 1% あたり 0.1$
HOUR=$(( $(date +%s) / 3600 * 3600 ))
DAY=86400
BEGIN=$(( HOUR + 4 * DAY - 7 * DAY ))
row $(( BEGIN + 3600 )) 0 $(( HOUR + 4 * DAY ))
row $(( HOUR - 3600 )) 20 $(( HOUR + 4 * DAY ))
OTHER="${SESSIONS}/s2.jsonl"
MINE="${SESSIONS}/s1.jsonl"
CHILD="${SESSIONS}/s3.jsonl"
answer "${OTHER}" o1 "$(iso $(( BEGIN + DAY )))" 100000    # 別のタブ: 0.5$
answer "${OTHER}" o2 "$(iso $(( BEGIN + DAY + 60 )))" 100000 # 別のタブ: 0.5$
answer "${MINE}" m1 "$(iso $(( HOUR - 5400 )))" 60000      # 走っている単位のタブ: 0.3$
answer "${CHILD}" c1 "$(iso $(( HOUR - 4800 )))" 40000     # その子: 0.2$ (閉じて一覧に無く、 固定費の記録だけが親を知る)
# 頭のタブから並べて回す 2 単位 (B1・B2) の、 それぞれの子のタブの会話: 0.3$ と 0.2$
SIDE_A="${SESSIONS}/sa1.jsonl"
SIDE_B="${SESSIONS}/sb1.jsonl"
answer "${SIDE_A}" a1 "$(iso $(( HOUR - 2000 )))" 60000
answer "${SIDE_B}" b1 "$(iso $(( HOUR - 1500 )))" 40000
touch -t 203001010000 "${OTHER}" "${MINE}" "${CHILD}" "${SIDE_A}" "${SIDE_B}"
printf '{"session":"s1","tab":"ses_x"}\n{"session":"s3","tab":"ses_c","child":true,"parent":"ses_x"}\n{"session":"sa1","tab":"ses_a"}\n{"session":"sb1","tab":"ses_b"}\n' > "${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"

printf '[[plans]]\nname = "p"\nstart = %s\ncap_pct = 40\nagents = ["alpha"]\n' "$(iso $(( BEGIN - DAY )))" > "${T}/ledgers/personal.toml"
printf '[account_roots]\npersonal = "~/.claude"\n[status]\nplan = "%s"\nunits_heading = "単位の表"\nwaves_heading = "波"\n' "${T}/plan.md" > "${T}/plan-run.toml"

# 単位の記録 (設定の計画 = plan.md の行。`plan` の欄が無い): A1・A2 は終わり (実績は終わりの行の % のまま)、 A3 は始まりだけ (タブ ses_x)。 A4 は記録なし
printf '%s\n' \
    "{\"ts\": $(( HOUR - 90000 )), \"unit\": \"A1\", \"event\": \"start\", \"tab\": \"ses_y\"}" \
    "{\"ts\": $(( HOUR - 80000 )), \"unit\": \"A1\", \"event\": \"end\", \"tab\": \"ses_y\", \"account\": \"personal\", \"sessions\": 2, \"cost_usd\": 0.05, \"pct\": 0.5, \"has_peer_cost\": false}" \
    "{\"ts\": $(( HOUR - 70000 )), \"unit\": \"A2\", \"event\": \"start\", \"tab\": \"ses_y\"}" \
    "{\"ts\": $(( HOUR - 60000 )), \"unit\": \"A2\", \"event\": \"end\", \"tab\": \"ses_y\", \"account\": \"personal\", \"sessions\": 1, \"cost_usd\": 0.05, \"pct\": 0.5, \"has_peer_cost\": false}" \
    "{\"ts\": $(( HOUR - 7200 )), \"unit\": \"A3\", \"event\": \"start\", \"tab\": \"ses_x\"}" > "${RUNS}"

cat > "${T}/plan.md" <<'PLAN'
## 前置き
| 単位 | 中身 |
|---|---|
| Z9 | 見積もりの列が無い表は読まない |

## 走り

```
| 単位 | 見積もり |
| Z8 | 1% |
```

| 単位 | 中身 | 体 | 見積もり | 終わり |
|---|---|---|---|---|
| A1 | 型: 全部の試験を起こさない。 (長い説明) | 子 | 1% | 要る |
| A2 | 取り込み | 持ち主 | 0.1% | 要る |
| A3 | 消費を道具に出させる | 子 | 0.5% | 要る |
| A4 | まだ始めない物 | 頭 | 2% | 要る |
|  | 単位の欄が空の行 | 頭 | 1% | 要る |
| A6 | 見積もりに % が無い行 | 頭 | 未定 | 要る |
PLAN
PLAN="${T}/plan.md"

check "a unit that is done shows its recorded actual and its title up to the first sentence" 'A1 \[終わった\] 見込み 1\.00%・実績 0\.50%・型: 全部の試験を起こさない' status "${PLAN}"
check "a unit that is running counts its tab and the child from the start" 'A3 \[走っている\] 見込み 0\.50%・実績 5\.00%\(途中\)・消費を道具に出させる' status "${PLAN}"
check "a unit that is not started has no actual" 'A4 \[始めていない\] 見込み 2\.00%・実績 無し・まだ始めない物' status "${PLAN}"
check "the total of the estimates and of the actuals" '計: 見込み 3\.60% / 実績 6\.00% \(単位 4・終わった 2・走っている 1・始めていない 1\)' status "${PLAN}"
check "the remaining to the cap of the ledger plan" '上限: p 公式 20% / 上限 40% → 残り 20%' status "${PLAN}"
check "the drift marks only the unit over two times" '見積もりのずれ \(.*\): A1 0\.50 倍 / A2 5\.00 倍 ⚠・超えた 1 本 / 2 本' status "${PLAN}"
check "the unreadable rows are counted" '読めなかった行: 2 行' status "${PLAN}"
check_not "the title stops at the first sentence" '長い説明' status "${PLAN}"
check_not "no dollar in the plan lines" '\$' status "${PLAN}"
check_not "a table without the estimate column is not read" '(^|[^[:alnum:]])Z[89]([^[:alnum:]]|$)' status "${PLAN}"
check_exit "a readable plan exits 0" 0 status "${PLAN}"

# 並べて回す 2 単位: 頭のタブ (ses_head) から --tab で別々の子のタブを名指して始めると、 それぞれの子の会話だけが実績になり、 重ならない
cat > "${T}/side.md" <<'SIDE'
## 走り
| 単位 | 中身 | 見積もり |
|---|---|---|
| B1 | 並べた 1 本目 | 4% |
| B2 | 並べた 2 本目 | 4% |
SIDE
SIDE_PLAN="${T}/side.md"
STARTED="$(iso $(( HOUR - 3000 )))"
ENDED="$(iso $(( HOUR - 600 )))"
PWA_SID=ses_head check "unit start names the tab to count" 'unit: B1 start .*\(タブ ses_a\)' unit start B1 --plan "${SIDE_PLAN}" --tab ses_a --at "${STARTED}"
PWA_SID=ses_head check "a second side unit names another tab" 'unit: B2 start .*\(タブ ses_b\)' unit start B2 --plan "${SIDE_PLAN}" --tab ses_b --at "${STARTED}"
PWA_SID=ses_head check "side unit 1 counts only its own tab" 'unit: B1 end .*会話 1 本 \(子を含む\)・0\.30\$・3\.00%' unit end B1 --plan "${SIDE_PLAN}" --at "${ENDED}"
PWA_SID=ses_head check "side unit 2 counts only its own tab" 'unit: B2 end .*会話 1 本 \(子を含む\)・0\.20\$・2\.00%' unit end B2 --plan "${SIDE_PLAN}" --at "${ENDED}"
check "unit start without a tab or a name is refused" 'unit: タブの中で打つか --tab で名指す' unit start B1 --plan "${SIDE_PLAN}"
check_exit "--tab with end is refused" 2 unit end B1 --plan "${SIDE_PLAN}" --tab ses_a
check "status shows the side units without overlap" 'B1 \[終わった\] 見込み 4\.00%・実績 3\.00%.*B2 \[終わった\] 見込み 4\.00%・実績 2\.00%.*計: 見込み 8\.00% / 実績 5\.00%' status "${SIDE_PLAN}"

# 計画の md を --plan で名指す: 走りの表 (状態の列が無い) の番号を記録でき、 設定の計画 (plan.md) に同じ番号 A1 が在っても、 計画ごとに数えて混ざらない
cat > "${T}/run.md" <<'RUN'
## 走り
| 単位 | 中身 | 体 | 見積もり | 終わり | 待つ |
|---|---|---|---|---|---|
| A1 | 走りの 1 本目 | 子 | 0.4% | 要る | - |
| A7 | 走りの 2 本目 | 子 | 0.6% | 要る | A1 |
RUN
RUN_PLAN="${T}/run.md"
RUN_START="$(iso $(( HOUR - 3000 )))"
RUN_END="$(iso $(( HOUR - 1000 )))"
check "the run table is not read without --plan (the settings plan is)" 'plan_status: 単位の表が見つからない' unit start A7 --tab ses_a
check "a number that is in no table of the named plan is refused" 'unit: A4 は単位の表に無い' unit start A4 --plan "${RUN_PLAN}" --tab ses_a
check "a plan file that cannot be read is refused by unit" 'unit: 計画の file を読めない' unit start A1 --plan "${T}/no-such.md" --tab ses_a
check_exit "a refused unit start exits 1" 1 unit start A4 --plan "${RUN_PLAN}" --tab ses_a
PWA_SID=ses_head check "unit end before a start under the named plan is refused" 'unit: A1 の始まりが無い' unit end A1 --plan "${RUN_PLAN}" --at "${RUN_END}"
check "unit start with --plan records a unit of a table without a state column" 'unit: A1 start .*\(タブ ses_a\)' unit start A1 --plan "${RUN_PLAN}" --tab ses_a --at "${RUN_START}"
check "status of the run plan counts it as running with its tab's cost" 'A1 \[走っている\] 見込み 0\.40%・実績 3\.00%\(途中\)・走りの 1 本目' status "${RUN_PLAN}"
check "the other plan keeps its own A1 (done, 0.50%)" 'A1 \[終わった\] 見込み 1\.00%・実績 0\.50%' status "${PLAN}"
check_not "the other plan does not count the run plan's start" 'A3 \[走っている\].*実績 3\.00%' status "${PLAN}"
PWA_SID=ses_head check "unit end with --plan closes the unit and records its actual" 'unit: A1 end .*会話 1 本 \(子を含む\)・0\.30\$・3\.00%' unit end A1 --plan "${RUN_PLAN}" --at "${RUN_END}"
check "status of the run plan counts it as done with the recorded actual" 'A1 \[終わった\] 見込み 0\.40%・実績 3\.00%.*A7 \[始めていない\].*計: 見込み 1\.00% / 実績 3\.00% \(単位 2・終わった 1・走っている 0・始めていない 1\)' status "${RUN_PLAN}"
check "the other plan's A1 is still done by its own record" 'A1 \[終わった\] 見込み 1\.00%・実績 0\.50%.*計: 見込み 3\.60% / 実績 6\.00% \(単位 4・終わった 2・走っている 1' status "${PLAN}"
if grep -q '"unit": "A1", "event": "end", .*"plan": "\.\./' "${RUNS}"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL the record names the plan by the path from the agent folder"; fi
if ! grep '"unit": "A3"' "${RUNS}" | grep -q '"plan"'; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL a record of the settings plan has a plan field"; fi

# 2 台で使う口座の実績は上限としてしか言えないので、 実績と計に ≤ が付く
printf '[yardstick]\nshared_accounts = ["personal"]\n' >> "${T}/plan-run.toml"
check "an account used on two machines marks the actual as an upper bound" 'A1 \[終わった\] 見込み 1\.00%・実績 ≤0\.50%.*計: 見込み 3\.60% / 実績 ≤' status "${PLAN}"

check "a plan file that cannot be read" 'plan_cost: 計画の file を読めない' status "${T}/no-such.md"
check_exit "a plan file that cannot be read exits 1" 1 status "${T}/no-such.md"
printf '## 表なし\n| 単位 | 中身 |\n|---|---|\n| A1 | x |\n' > "${T}/no-estimate.md"
check "a plan without an estimate table says so" 'plan_cost: 見積もりの表が見つからない' status "${T}/no-estimate.md"
check_exit "a plan without an estimate table exits 1" 1 status "${T}/no-estimate.md"

echo "pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
