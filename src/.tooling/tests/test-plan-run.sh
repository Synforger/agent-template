#!/bin/bash
# .tooling/work/plan_run.py の test。 作り物の HOME (会話の記録)・器の根 (7 日枠の行)・repo を置き、
# 台帳 (ledgers/<口座>.toml) の計画ごとの、 起点の前と後の budget の行 (公式の % が頭・会話からの見当が内訳。 割り当ては口座の最初の行に添え、
# 台帳が無い・読めない時はその 1 行)、 古い値を持つ行に引かれない事、 別の口座の根の会話を
# 数えない事、 覚えた物差しを使う事、 2 つが離れた印、 単価の無い model を数えない事、 窓の途中で枠の大きさが変わった時に
# 公式の % を変わった後の値で読み (物差しは窓の頭からの会話をその % で割る)、 物差しは戻り終えた窓の組を使い (今の窓の組は参考に並べるだけ)、
# 前の窓が無い・10% 未満の時だけ今の窓の組を使ってその事を出し、 計画の起点が窓の戻りより前なら窓の戻りから後の会話だけを積む事、 cost の並び、 leftovers が開いたままの物を拾う事、 status が単位の表を波ごとの木にする事、
# unit の始まりと終わりが、 その間のそのタブと子のタブ (= 閉じても固定費の記録の親で引ける) の会話だけを実績 ($ と公式の %) にし、
# 表に無い番号・タブの外・始まりの無い終わりを断る事、 status が済んだ単位に実績を、 まだの単位に同じ持つタブの実績の中央値
# (無ければ「実績 無し」) を添える事を確かめる。
# 2 台で使う口座は、別の機械の $ (作り物の tabs が答える) を足して割ると「≤」が消え、聞けない時はこの機械の分だけの形と理由が出る事、
# 口座を切り替えて 2 つの根に写った会話の応答が、どちらか 1 つの口座にだけ 1 回数えられる事も確かめる。
#
#   bash .tooling/tests/test-plan-run.sh
set -uo pipefail

TOOL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/work/plan_run.py"
PYTHON="$(command -v python3)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0
FAKE_HOME="${T}/home" # 作り物の家。 下の会話の記録の folder はこの変数から組む
export HOME="${FAKE_HOME}"
unset CLAUDE_CONFIG_DIR # unit start が見る口座を、 試験を流すタブから継がない
export AGENT_PLATFORM_ROOT="${T}/platform"
# status が本物の client (tabs status) を叩かないよう、既定は無い命令にする。頭に出す段だけ作り物を渡す
export OPERATOR_DECK_TABS="${T}/bin/no-such-tabs"
# 別の機械の $ も本物には聞かない。聞く段だけ作り物を渡す
export USAGE_COST_TABS="${T}/bin/no-such-tabs"
LOG="${AGENT_PLATFORM_ROOT}/state/statusline/rate-limits.jsonl"
EFFECT_ROOT="${T}/agent" # session・effect の試験の agent の folder
mkdir -p "$(dirname "${LOG}")" "${FAKE_HOME}/.claude/projects/${EFFECT_ROOT//\//-}" "${FAKE_HOME}/.claude/projects/-Users-x-agents-alpha" "${FAKE_HOME}/.claude/projects/-Users-x-agents-beta" "${T}/repos"
mkdir -p "${FAKE_HOME}/.claude-work/projects/-Users-x-agents-alpha"

# 窓 A は 1000 に始まり 2000 に戻る (95% まで進んだ)。 窓 B は 2000 に始まり 3000 に戻る
row() { echo "{\"timestamp\": $1, \"session_id\": \"${4:-}\", \"account_id\": \"personal\", \"seven_day_pct\": $2, \"seven_day_resets_at\": $3}" >> "${LOG}"; } # <時刻> <%> <戻る時刻> [session]
answer() { # <file> <id> <ISO の時刻> <出力 token> [model]
    echo "{\"type\": \"assistant\", \"timestamp\": \"$3\", \"message\": {\"id\": \"$2\", \"model\": \"${5:-m-test}\", \"usage\": {\"output_tokens\": $4}}}" >> "$1"
}
# 単価の見本: 出力 100 万 token = 5$ (= 出力 1.9M token は 9.5$)
printf '[cache_write]\nephemeral_5m = 1.25\n[models.m-test]\ninput = 1.0\noutput = 5.0\ncache_read = 0.1\n' > "${T}/prices.toml"
config() { # <起点の ISO>   (= 台帳 ledgers/personal.toml の計画 p の起点)
    mkdir -p "${T}/ledgers"
    printf '[[plans]]\nname = "p"\nstart = %s\ncap_pct = 40\nagents = ["alpha"]\n' "$1" > "${T}/ledgers/personal.toml"
    printf '[leftovers]\nroots = ["%s"]\ngh = []\n' "${T}/repos" > "${T}/plan-run.toml"
    printf '[account_roots]\npersonal = "~/.claude"\nwork = "~/.claude-work"\n' >> "${T}/plan-run.toml"
    printf '[status]\nplan = "%s"\nunits_heading = "単位の表"\nwaves_heading = "波"\n' "${T}/plan.md" >> "${T}/plan-run.toml"
}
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

EPOCH_A="1970-01-01T00:16:40+00:00" # 1000
EPOCH_B="1970-01-01T00:33:20+00:00" # 2000
row 1100 10 2000 live
row 1900 95 2000 live
row 1950 64 2000 old # 古い値を持つ session の行
ALPHA="${FAKE_HOME}/.claude/projects/-Users-x-agents-alpha/s1.jsonl"
BETA="${FAKE_HOME}/.claude/projects/-Users-x-agents-beta/s2.jsonl"
answer "${ALPHA}" a1 "1970-01-01T00:20:00+00:00" 1900000   # 窓 A: 9.5$
answer "${ALPHA}" a1 "1970-01-01T00:20:00+00:00" 1900000   # 同じ id は 1 回だけ
touch -t 203001010000 "${ALPHA}" "${BETA}"

config "${EPOCH_B}"
check "before the start" 'plan_budget\(personal\): p 起点 .* の前 \(今の窓 95%' budget

row 2100 5 3000
answer "${ALPHA}" b1 "1970-01-01T00:35:00+00:00" 40000    # 窓 B: alpha 0.2$
answer "${BETA}" b2 "1970-01-01T00:36:00+00:00" 60000   # 窓 B: beta 0.3$
answer "${BETA}" b3 "1970-01-01T00:36:30+00:00" 200000 m-unknown # 窓 B: 単価の無い model の 0.2M token (数えない)
WORK="${FAKE_HOME}/.claude-work/projects/-Users-x-agents-alpha/s3.jsonl"
answer "${WORK}" w1 "1970-01-01T00:37:00+00:00" 1000000 # 窓 B: 会社の口座の根の alpha 5.0$ (個人の計画には数えない)
touch -t 203001010000 "${ALPHA}" "${BETA}" "${WORK}"
# 物差しは戻った窓 A の 9.5$ / 95% = 1% あたり 0.1$。 公式は窓 B の 5%、 会話からは alpha 0.2$ = 2.0%・この機械の計 5.0%
check "after the start" 'plan_budget\(personal\): p 公式 5% / 上限 40% \(残り 35%\)・会話から 5\.0% \(計画 2\.0%\)・窓の戻り' budget
check_not "close enough" '離れている' budget
check "local share" 'この機械の会話の計 5\.0% \(beta 3\.0% / alpha 2\.0%\)・物差し 1% = 0\.1\$ \(.* に戻った窓の 95% の実績.*単価の無い model の 0\.2M token は数えていない' budget
check "cost order" '1 \| 0\.30 \| 3\.00% \| 2 \| beta .*2 \| 0\.20 \| 2\.00% \| 1 \| alpha' cost --since "${EPOCH_B}"
# 物差しは窓・測る間 (= 窓の戻りの 7 日前から。 作り物の窓なので負の時刻)・% ごとに覚える。 覚えた値を 0.2$ に書き換えると、 会話を読み直さずにその値で割る (alpha 0.2$ は 1.0%)。
# 会話からの見当 2.5% は公式の 5% (丸めの幅で 4〜6%) より 1.1 倍を越えて小さいので、 離れた印と model ごとの内訳が付く
STICK="${AGENT_PLATFORM_ROOT}/state/token-usage/yardstick.json"
if [ "$(cat "${STICK}" 2>/dev/null)" = '{"personal:2000:-602800:95:usd-once": 0.1}' ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL yardstick stored: $(cat "${STICK}" 2>&1)"; fi
echo '{"personal:2000:-602800:95:usd-once": 0.2}' > "${STICK}"
check "yardstick remembered" '公式 5% / 上限 40% .*会話から 2\.5% \(計画 1\.0%\)・公式と会話からの見当が 0\.50 倍 \(会話から / 公式\) 離れている.*物差し 1% = 0\.2\$' budget
# client が読む口座ごとの今の物差しは、出した物差しの値で上書きされる
NOW="${AGENT_PLATFORM_ROOT}/state/token-usage/yardstick-now.json"
if [ "$(cat "${NOW}" 2>/dev/null)" = '{"personal": 0.2}' ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL yardstick now: $(cat "${NOW}" 2>&1)"; fi
check "model shares when apart" '  離れた時の内訳: model ごとの会話から m-test 2\.5%' budget
# 線は 1.1 倍: 会話からの見当 7.1% (= 0.5$ / 0.07$) は 6% × 1.1 = 6.6% を越えるので鳴る (1.25 倍の 7.5% なら鳴らなかった)
echo '{"personal:2000:-602800:95:usd-once": 0.07}' > "${STICK}"
check "the gap line is 1.1 times" '公式 5% / 上限 40% .*会話から 7\.1% .*離れている' budget

# 窓 D (9395200 に始まり 10000000 に戻る) は途中で枠の大きさが変わった: 1 時間ごとの最大が 50% → 2% に落ち、 その後 30%。
# 測り直された % は窓の頭からの全部を言い直した値なので、 物差しは窓の頭からの会話 (前の 1.0$ と後の 2.0$) をその 30% で割った 0.1$。 公式の % も変わった後の 30%
rm -f "${STICK}"
row 9395300 30 10000000
row 9398900 50 10000000
row 9402500 2 10000000
row 9406000 30 10000000
answer "${ALPHA}" d1 "1970-04-19T18:00:00+00:00" 200000  # 変わる前: 1.0$
answer "${ALPHA}" d2 "1970-04-19T20:30:00+00:00" 400000  # 変わった後: 2.0$
touch -t 203001010000 "${ALPHA}" "${BETA}" "${WORK}"
config "1970-04-19T17:46:40+00:00"
check "resized official" 'plan_budget\(personal\): p 公式 30% / 上限 40% \(残り 10%\).*に枠の大きさが変わった \(変わった後の値\)' budget
check "resized yardstick" '物差し 1% = 0\.1\$ \(.* に戻った窓、枠の大きさが変わった窓の変わった後の 30% の実績' budget

# 台帳: 書かれた割り当ては口座の最初の行に添え、 計画が 2 本なら 2 行。 台帳が無い・読めない時はその 1 行
printf '[fixed]\npct = 10\n[[plans]]\nname = "p"\nstart = 1970-04-19T17:46:40+00:00\ncap_pct = 40\nagents = ["alpha"]\n[[plans]]\nname = "q"\nstart = 1970-04-19T17:46:40+00:00\ncap_pct = 5\nagents = ["beta"]\n' > "${T}/ledgers/personal.toml"
check "ledger allocation and two plans" 'plan_budget\(personal\): p 公式 30% / 上限 40% .*・割り当て 固定費 10%.*plan_budget\(personal\): q 公式 30% / 上限 5% \(残り -25%\)' budget
check_not "allocation only on the first line" 'q 公式 [^\n]*割り当て' budget
printf '[[plans]]\nname = "p"\nstart = "yesterday"\ncap_pct = 40\n' > "${T}/ledgers/personal.toml"
check "ledger unreadable" 'plan_budget\(personal\): 台帳を読めない' budget
rm -rf "${T}/ledgers"
check "no ledger" 'plan_budget: 台帳が無い' budget
config "1970-04-19T17:46:40+00:00"

cat > "${T}/plan.md" <<'PLAN'
## 設計
### 波 (波の順に進む)
| 波 | 中身 |
|---|---|
| W0 片付け | 棚卸し |
| W1 固定費 | 入れ替え |
## 単位の表 (進行の単位)
| 単位 | 中身 | 持つタブ | 何の後か | 見積もり | 状態 |
|---|---|---|---|---|---|
| W0-1 | 棚卸し: 全行に印 | normal | - | 0.5% | ✅ 済み |
| W0-2 | 物差し (測り直す) | normal | W0-1 | 0.5% | ⬜ |
| W1-1 | 入れ替え。階層ごと | client | W0-1 | 1% | 行は渡し済み |
PLAN
check "status count" 'plan_status: ✅ 1 / ⬜ 2 \(単位 3・残りの見積もり 1\.5%\)' status
# 操作者が担当の Deck の行の 1 行 (`tabs deck list` から作る) を木の頭に出す。tabs が無い時は何も出さない
mkdir -p "${T}/bin"
printf '#!/bin/sh\necho '"'"'{"ok": true, "items": [{"id": 7, "book": "personal", "counterpart_tab": "ses_x", "created_at": "2020-01-01T00:00:00+00:00"}, {"id": 8, "book": "personal", "counterpart_tab": "ses_y", "created_at": "2020-01-02T00:00:00+00:00"}]}'"'"'\n' > "${T}/bin/tabs"
chmod +x "${T}/bin/tabs"
export OPERATOR_DECK_TABS="${T}/bin/tabs"
check "status heads with the operator Deck rows" '^operator_deck: 2 \(一番古い personal#7・ses_x・[0-9]+ 時間 [0-9]+ 分\).plan_status: ' status
export OPERATOR_DECK_TABS="${T}/bin/no-such-tabs"
check_not "status without tabs has no operator line" 'operator_deck' status
check "status tree" '⬜ W0 片付け 1/2.*  ✅ W0-1 棚卸し.*  ⬜ W0-2 物差し \[normal・0\.5%・実績 無し・W0-1 の後\].*⬜ W1 固定費 0/1.*  ⬜ W1-1 入れ替え \[client・1%・実績 無し・W0-1 の後・行は渡し済み\]' status

# 単位の実績: タブ ses_x の会話 s1 と、 その子 (閉じて一覧に無く、 固定費の記録だけが親を知る) の会話 s4 を数え、 別のタブの s2 は数えない。
# 間 (20:00〜21:00) の量は s1 の d2 2.0$ + s4 の 1.0$ = 3.0$。 物差しは窓 D の覚えた 0.1$ なので 30%
mkdir -p "${AGENT_PLATFORM_ROOT}/state/token-usage"
printf '{"session":"s1","tab":"ses_x"}\n{"session":"s4","tab":"ses_c","child":true,"parent":"ses_x"}\n' > "${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"
CHILD="${FAKE_HOME}/.claude/projects/-Users-x-agents-alpha/s4.jsonl"
answer "${CHILD}" e1 "1970-04-19T20:40:00+00:00" 200000
answer "${BETA}" e2 "1970-04-19T20:45:00+00:00" 200000
touch -t 203001010000 "${ALPHA}" "${BETA}" "${WORK}" "${CHILD}"
unset PWA_SID AGENT_CHILD
check "unit outside a tab" 'unit: タブの中で打つ' unit start W0-1
export PWA_SID=ses_x
check "unit not in the table" 'unit: W9-9 は単位の表に無い' unit start W9-9
check "unit end before start" 'unit: W0-1 の始まりが無い' unit end W0-1
check "unit start" 'unit: W0-1 start' unit start W0-1 --at "1970-04-19T20:00:00+00:00"
check "unit end" 'unit: W0-1 end .*会話 2 本 \(子を含む\)・3\.00\$・30\.00%' unit end W0-1 --at "1970-04-19T21:00:00+00:00"
check "status actual and median" '✅ W0-1 棚卸し \[実績 30\.00%\].*⬜ W0-2 物差し \[normal・0\.5%・実績の中央値 30\.00% \(1 本\)・W0-1 の後\].*⬜ W1-1 入れ替え \[client・1%・実績 無し' status
# 別の計画 (--plan) の同じ番号 W0-1 を後から閉じても、 設定の計画の木の実績は混ざらず、 --plan の無い end は設定の計画の始まりを使う
printf '## 走り\n| 単位 | 中身 | 見積もり |\n|---|---|---|\n| W0-1 | 別の計画の同じ番号 | 1%% |\n' > "${T}/other.md"
check "another plan's unit of the same number starts" 'unit: W0-1 start' unit start W0-1 --plan "${T}/other.md" --at "1970-04-19T22:00:00+00:00"
check "another plan's unit ends" 'unit: W0-1 end .*会話 0 本' unit end W0-1 --plan "${T}/other.md" --at "1970-04-19T23:00:00+00:00"
check "the tree of the settings plan keeps its own actual" '✅ W0-1 棚卸し \[実績 30\.00%\]' status
check "unit end without --plan does not take another plan's start" 'unit: W0-1 の始まりが無い' unit end W0-1 --at "1970-04-19T23:30:00+00:00"
unset PWA_SID

# 物差しは戻り終えた窓の組 (窓の頭からの会話の $ ÷ その窓の公式の %) で測り、 今の窓には当てるだけにする。
# 時刻は今を基準にし (今の窓は戻る時刻が今より後)、 これまでの作り物の記録は捨てて測り直す
rm -f "${STICK}" "${LOG}"
HOUR=$(( $(date +%s) / 3600 * 3600 ))
iso() { "${PYTHON}" -c 'import datetime,sys; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone.utc).isoformat())' "$1"; }
DAY=86400
NEW_CHILD="${FAKE_HOME}/.claude/projects/-Users-x-agents-alpha/n1.jsonl"
touch_all() { touch -t 203001010000 "${NEW_CHILD}"; }

# ① 前の窓が無い時だけ今の窓の組を使い、 その事を出す。 今の窓は途中で枠の大きさが変わった: 窓の頭から 1 日目に 6.0$、
# 2 日目に % が 50 → 5 に落ち (測り直し)、 今 20%、 その後に 2.0$。 物差しは窓の頭からの 8.0$ を変わった後の最大 20% で割った 0.4$
# (変わった後の 2.0$ だけで割ると 0.1$ になる)
rm -f "${NEW_CHILD}"
BEGIN=$(( HOUR + 4 * DAY - 7 * DAY ))
row $(( BEGIN + 3600 )) 40 $(( HOUR + 4 * DAY ))
row $(( BEGIN + 2 * DAY )) 50 $(( HOUR + 4 * DAY ))
row $(( BEGIN + 2 * DAY + 3600 * 2 )) 5 $(( HOUR + 4 * DAY ))
row $(( HOUR - 3600 )) 20 $(( HOUR + 4 * DAY ))
answer "${NEW_CHILD}" n1 "$(iso $(( BEGIN + DAY )))" 1200000
answer "${NEW_CHILD}" n2 "$(iso $(( HOUR - 7200 )))" 400000
touch_all
config "$(iso $(( BEGIN - DAY )))"
check "no earlier window uses the current pair" '公式 20% / 上限 40% .*会話から 20\.0% \(計画 20\.0%\)・窓の戻り.*物差し 1% = 0\.4\$ \(.* に戻る今の窓、枠の大きさが変わった窓の変わった後の 20% の実績.*前の窓が無い、または 10% 未満しか進まなかったので今の窓の組を使った' budget
check_not "no reference when the current pair is the yardstick" '参考' budget

# ② 前の窓が 10% 未満しか進まずに戻った時も、 今の窓の組を使う (前の窓は 5%・0.2$)。 今の窓は 20% に 1.0$ = 0.05$
rm -f "${LOG}" "${NEW_CHILD}"
BEGIN=$(( HOUR + 4 * DAY - 7 * DAY ))
row $(( BEGIN - DAY )) 5 "${BEGIN}"
row $(( BEGIN + 3600 )) 0 $(( HOUR + 4 * DAY ))
row $(( HOUR - 3600 )) 20 $(( HOUR + 4 * DAY ))
answer "${NEW_CHILD}" j1 "$(iso $(( BEGIN - DAY )))" 40000
answer "${NEW_CHILD}" j2 "$(iso $(( BEGIN + DAY )))" 200000
touch_all
config "$(iso $(( BEGIN - 2 * DAY )))"
check "a small earlier window is not used" '公式 20% / 上限 40% .*会話から 20\.0% .*物差し 1% = 0\.1\$ \(.* に戻る今の窓の 20% の実績.*今の窓の組を使った' budget

# ③ 計画の起点が窓の戻りより前: 起点と窓の戻りの間 (前の窓の中) の 5.0$ は今の窓の % に入らないので積まない。
# 物差しは前の窓 (50% に 5.0$ = 0.1$) で、 窓の中の 1.0$ は 10.0% で公式の 10% と合い、 今の窓の組 (1.0$ / 10% = 0.1$) は参考に並ぶ。
# 積んでしまうと 60% になり、 公式の 10% と大きく離れる
rm -f "${LOG}" "${NEW_CHILD}" "${STICK}"
BEGIN=$(( HOUR + 5 * DAY - 7 * DAY ))
row $(( BEGIN - DAY )) 50 "${BEGIN}"
row $(( BEGIN + 3600 )) 0 $(( HOUR + 5 * DAY ))
row $(( HOUR - 3600 )) 10 $(( HOUR + 5 * DAY ))
answer "${NEW_CHILD}" m0 "$(iso $(( BEGIN - DAY )))" 800000
answer "${NEW_CHILD}" m1 "$(iso $(( BEGIN - DAY + 60 )))" 200000
answer "${NEW_CHILD}" m2 "$(iso $(( BEGIN + DAY )))" 200000
touch_all
config "$(iso $(( BEGIN - 2 * DAY )))"
check "start before the window returned" '公式 10% / 上限 40% .*会話から 10\.0% \(計画 10\.0%\).*起点の後に窓が戻った.*物差し 1% = 0\.1\$ \(.* に戻った窓の 50% の実績.*参考 今の窓の組 1% = 0\.1\$ \(10%\)' budget
check_not "start before the window returned is not apart" '離れている' budget

# ④ 前の窓の物差しで今の窓を見積もる形が公式から離れた時は、 離れた印が鳴る。 今の窓は公式 6% で 1.8$: 前の窓の物差し 0.1$ では 18.0% (3.00 倍)。
# 今の窓の組は 0.3$ で、 参考に並ぶだけで離れの判定には使わない (使うと 6.0% で必ず合ってしまう)
rm -f "${LOG}" "${NEW_CHILD}" "${STICK}"
row $(( BEGIN - DAY )) 50 "${BEGIN}"
row $(( BEGIN + 3600 )) 0 $(( HOUR + 5 * DAY ))
row $(( HOUR - 3600 )) 6 $(( HOUR + 5 * DAY ))
answer "${NEW_CHILD}" k1 "$(iso $(( BEGIN - DAY )))" 1000000
answer "${NEW_CHILD}" k2 "$(iso $(( HOUR - 7200 )))" 360000
touch_all
check "the earlier yardstick rings when apart" '公式 6% / 上限 40% .*会話から 18\.0% .*公式と会話からの見当が 3\.00 倍 \(会話から / 公式\) 離れている.*物差し 1% = 0\.1\$ \(.* に戻った窓の 50% の実績.*参考 今の窓の組 1% = 0\.3\$ \(6%\)' budget

# ⑤ 前の窓が無く、 今の窓も 3% 未満 (公式 2%) なら割れないので、 見当は出さずに理由を出す
rm -f "${LOG}" "${NEW_CHILD}" "${STICK}"
row $(( BEGIN + 3600 )) 0 $(( HOUR + 5 * DAY ))
row $(( HOUR - 3600 )) 2 $(( HOUR + 5 * DAY ))
answer "${NEW_CHILD}" z1 "$(iso $(( HOUR - 7200 )))" 60000
touch_all
check "too small to divide" '公式 2% / 上限 40% .*会話からの見当は出せない \(物差しなし \(10% 以上進んだ前の窓も、3% 以上進んだ今の窓も無い\)\)' budget

# ⑥ 2 台で使う口座 (設定の shared_accounts) は、公式の % が 2 台の合計で $ がこの機械の分だけなので、直近 24 時間の組を物差しにして
# 下限 (≥) と言い、$ を直した % は上限 (≤) で出す。24 時間の間にこの機械が 609$ 使い、% が 68 → 77 と進むと 1% ≥ 67.7$ で、
# 30$ の会話は ≤0.44%。24 時間より前の 100$ は組に入れない
rm -f "${LOG}" "${NEW_CHILD}" "${STICK}"
SMALL="${FAKE_HOME}/.claude/projects/-Users-x-agents-alpha/u2.jsonl"
RESET=$(( HOUR + 3 * DAY ))
row $(( HOUR - 26 * 3600 )) 67 "${RESET}" a
row $(( HOUR - 25 * 3600 )) 68 "${RESET}" a
row $(( HOUR - 7200 )) 76 "${RESET}" a
row $(( HOUR - 600 )) 77 "${RESET}" a
answer "${NEW_CHILD}" s0 "$(iso $(( HOUR - 30 * 3600 )))" 20000000   # 24 時間より前: 100$
answer "${NEW_CHILD}" s1 "$(iso $(( HOUR - 7200 )))" 115800000       # 579$
answer "${SMALL}" s2 "$(iso $(( HOUR - 7000 )))" 6000000             # 30$
touch -t 203001010000 "${NEW_CHILD}" "${SMALL}"
config "$(iso $(( HOUR - 3 * DAY )))"
printf '[yardstick]\nshared_accounts = ["personal"]\n' >> "${T}/plan-run.toml"
NO_PEER='。相手の機械が決まらない: client の設定を読めない'
SHARED="物差し 1% ≥ 67\.7\\\$ \\(直近 24 時間の、この機械の \\\$ ÷ 2 台の %。% の見当は上限${NO_PEER}\\)"
check "shared account yardstick is a floor" "${SHARED}" cost --since "$(iso $(( HOUR - DAY )))"
check "shared account cost is a ceiling" '1 \| 579\.00 \| ≤8\.56% \|.*2 \| 30\.00 \| ≤0\.44% \|' cost --since "$(iso $(( HOUR - DAY )))"
check "shared account budget is a ceiling" "会話から ≤10\.5% \(計画 ≤10\.5%\).*この機械の会話の計 ≤10\.5% \(alpha ≤10\.5%\)・${SHARED}" budget
# この見本は公式 77% に会話からの見当 10.5% で大きく離れるが、上限の見当と 2 台の合計は比べられないので印を出さない
check_not "shared account budget has no gap mark" '離れて' budget
check "shared account status marks the recorded pct" '✅ W0-1 棚卸し \[実績 ≤30\.00%\].*⬜ W0-2 物差し \[normal・0\.5%・実績の中央値 ≤30\.00% \(1 本\)' status
echo '{"session":"u2","tab":"ses_u"}' >> "${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"
export PWA_SID=ses_u
# 公式 77% が上限 40% を超えた間は、 単位を始めない (= 記録を書かず、 終了コード 1)。 上限を上げると始まる
check "unit start over the cap is refused" 'unit: W0-2 を始めない.*公式 77% / 上限 40%' unit start W0-2 --at "$(iso $(( HOUR - 10800 )))"
"${PYTHON}" "${TOOL}" --config "${T}/plan-run.toml" --prices "${T}/prices.toml" unit start W0-2 >/dev/null 2>&1
if [ $? -eq 1 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL unit start over the cap exits 1"; fi
if ! grep -q '"unit": "W0-2"' "${AGENT_PLATFORM_ROOT}/state/plan-run/units.jsonl"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL a refused unit start wrote a record"; fi
# 見るのは打ったタブの口座の台帳だけ (= personal が線の上でも、 work のタブは始める。 どの根にも当たらないタブは全部の台帳)
CLAUDE_CONFIG_DIR="${FAKE_HOME}/.claude-other" check "unit start from an unknown account reads every ledger" 'unit: W0-2 を始めない' unit start W0-2 --at "$(iso $(( HOUR - 10800 )))"
CLAUDE_CONFIG_DIR="${FAKE_HOME}/.claude-work" check "unit start ignores another account's cap" 'unit: W0-2 start' unit start W0-2 --at "$(iso $(( HOUR - 10800 )))"
printf '[[plans]]\nname = "p"\nstart = %s\ncap_pct = 100\nagents = ["alpha"]\n' "$(iso $(( HOUR - 3 * DAY )))" > "${T}/ledgers/personal.toml"
check "shared account unit start" 'unit: W0-2 start' unit start W0-2 --at "$(iso $(( HOUR - 10800 )))"
check "shared account unit end is a ceiling" "unit: W0-2 end .*・30\.00\\\$・≤0\.44%・${SHARED}" unit end W0-2 --at "$(iso $(( HOUR - 3600 )))"
unset PWA_SID

# 別の機械の名前 (peer) を設定に書くと、その機械の $ を聞いて足す。この機械の 609$ + 相手の 291$ = 900$ を 9% で割った 1% = 100$ で、
# 579$ の会話は 5.79%。「≤」も「≥」も付かない。聞けない時は、この機械の分だけの形に落ちて理由を添える
peer_says() { # <作り物の tabs の中身>
    printf '#!/bin/sh\n%s\n' "$1" > "${T}/bin/peer-tabs"
    chmod +x "${T}/bin/peer-tabs"
}
echo 'peer = "home"' >> "${T}/plan-run.toml"
export USAGE_COST_TABS="${T}/bin/peer-tabs"
peer_says "echo \"\$*\" > '${T}/peer-args'; echo '{\"account\": \"personal\", \"usd\": 291.0, \"unpriced_tokens\": 0}'"
SUMMED='物差し 1% = 100\.0\$ \(直近 24 時間の、2 台の \$ ÷ 2 台の %: この機械 609\.0\$ \+ home 291\.0\$ を 9% で割った\)'
SINCE_DAY="$(iso $(( HOUR - DAY )))"
check "peer cost is added to the yardstick" "${SUMMED}" cost --since "${SINCE_DAY}"
check "peer cost removes the ceiling mark" '1 \| 579\.00 \| 5\.79% \|.*2 \| 30\.00 \| 0\.30% \|' cost --since "${SINCE_DAY}"
check_not "no bound mark with the peer cost" '[≤≥]' cost --since "${SINCE_DAY}"
check "budget with the peer cost" "会話から 7\.1% \(計画 7\.1%\).*この機械の会話の計 7\.1% \(alpha 7\.1%\)・${SUMMED}" budget
check_not "budget with the peer cost has no bound or gap mark" '[≤≥]|離れて' budget
asked="$(cat "${T}/peer-args" 2>&1)"
if [[ "${asked}" =~ ^usage-cost\ --peer\ home\ --account\ personal\ --since\ ([0-9]+)$ ]] && (( BASH_REMATCH[1] >= HOUR - DAY && BASH_REMATCH[1] <= $(date +%s) - DAY )); then
    pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL the peer is asked for the same span: ${asked}"; fi
export PWA_SID=ses_u
check "peer unit start" 'unit: W0-1 start' unit start W0-1 --at "$(iso $(( HOUR - 10800 )))"
check "peer unit end has no mark" "unit: W0-1 end .*・30\.00\\\$・0\.30%・${SUMMED}" unit end W0-1 --at "$(iso $(( HOUR - 3600 )))"
unset PWA_SID
check "status does not mark a pct made with the peer cost" '✅ W0-1 棚卸し \[実績 0\.30%\].*⬜ W0-2 物差し \[normal・0\.5%・実績の中央値 0\.30% \(1 本\)' status
peer_says "echo '{\"usd\": 291.0, \"unpriced_tokens\": 2500000}'"
check "unpriced tokens of the peer are told" 'を 9% で割った。home の単価の無い model の 2\.5M token は入っていない\)' cost --since "${SINCE_DAY}"
FLOOR='物差し 1% ≥ 67\.7\$ \(直近 24 時間の、この機械の \$ ÷ 2 台の %。% の見当は上限。home の分が取れない: '
peer_says 'echo "tabs: usage-cost [agent_message_peer_offline]: no answer" >&2; exit 3'
check "peer out of reach" "${FLOOR}home に届かない\).*1 \| 579\.00 \| ≤8\.56% \|" cost --since "${SINCE_DAY}"
peer_says 'echo "tabs: usage-cost [usage_account_unknown]: no such account" >&2; exit 1'
check "peer command fails" "${FLOOR}tabs が 1 で終わった: usage-cost \[usage_account_unknown\]: no such account\).*≤8\.56%" cost --since "${SINCE_DAY}"
peer_says 'echo hello'
check "peer answer is not JSON" "${FLOOR}tabs の答えが usd を持つ JSON でない\).*≤8\.56%" cost --since "${SINCE_DAY}"
export USAGE_COST_TABS="${T}/bin/no-such-tabs"
check "no tabs command" "${FLOOR}tabs の命令が無い\).*≤8\.56%" cost --since "${SINCE_DAY}"

# peer を書かない時は、client の設定 (USAGE_COST_CLIENT_CONFIG) の agent_message_peers の鍵が 1 つの時だけ、その鍵を相手に聞く。
# 0 個・2 個以上・設定が無い・読めない時は、この機械の分だけの形に落ちて理由を添える。peer を書けば client の設定より先
config "$(iso $(( HOUR - 3 * DAY )))"
printf '[yardstick]\nshared_accounts = ["personal"]\n' >> "${T}/plan-run.toml"
export USAGE_COST_TABS="${T}/bin/peer-tabs"
export USAGE_COST_CLIENT_CONFIG="${T}/client-config.json"
peer_says "echo \"\$*\" > '${T}/peer-args'; echo '{\"account\": \"personal\", \"usd\": 291.0, \"unpriced_tokens\": 0}'"
SUMMED_COMPANY='物差し 1% = 100\.0\$ \(直近 24 時間の、2 台の \$ ÷ 2 台の %: この機械 609\.0\$ \+ company 291\.0\$ を 9% で割った\)'
NOT_DECIDED='物差し 1% ≥ 67\.7\$ \(直近 24 時間の、この機械の \$ ÷ 2 台の %。% の見当は上限。相手の機械が決まらない: '
rm -f "${T}/peer-args"
echo '{"agent_message_peers": {"company": {"url": "http://x"}}, "other": 1}' > "${USAGE_COST_CLIENT_CONFIG}"
check "one peer in the client config is the peer" "${SUMMED_COMPANY}" cost --since "${SINCE_DAY}"
asked="$(cat "${T}/peer-args" 2>&1)"
if [[ "${asked}" =~ ^usage-cost\ --peer\ company\ --account\ personal\ --since\ [0-9]+$ ]]; then
    pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL the one peer of the client config is asked: ${asked}"; fi
echo '{"agent_message_peers": {"company": {}, "office": {}}}' > "${USAGE_COST_CLIENT_CONFIG}"
check "two peers in the client config: no peer is chosen" "${NOT_DECIDED}client の設定の agent_message_peers が 2 個ある \(設定の peer で選ぶ\)\).*≤8\.56%" cost --since "${SINCE_DAY}"
echo '{"agent_message_peers": {}}' > "${USAGE_COST_CLIENT_CONFIG}"
check "no peer in the client config" "${NOT_DECIDED}client の設定に agent_message_peers が無い\).*≤8\.56%" cost --since "${SINCE_DAY}"
echo '{"other": 1}' > "${USAGE_COST_CLIENT_CONFIG}"
check "client config without the peers key" "${NOT_DECIDED}client の設定に agent_message_peers が無い\)" cost --since "${SINCE_DAY}"
echo '{"agent_message_peers": ' > "${USAGE_COST_CLIENT_CONFIG}"
check "client config that is not JSON" "${NOT_DECIDED}client の設定を読めない\)" cost --since "${SINCE_DAY}"
rm -f "${USAGE_COST_CLIENT_CONFIG}"
check "no client config" "${NOT_DECIDED}client の設定を読めない\)" cost --since "${SINCE_DAY}"
echo '{"agent_message_peers": {"company": {}}}' > "${USAGE_COST_CLIENT_CONFIG}"
rm -f "${T}/peer-args"
printf 'peer = "home"\n' >> "${T}/plan-run.toml"
check "a peer written in the config wins over the client config" "${SUMMED}" cost --since "${SINCE_DAY}"
asked="$(cat "${T}/peer-args" 2>&1)"
if [[ "${asked}" =~ ^usage-cost\ --peer\ home\  ]]; then
    pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL the written peer is asked, not the client config's: ${asked}"; fi
unset USAGE_COST_CLIENT_CONFIG
export USAGE_COST_TABS="${T}/bin/no-such-tabs"

# 24 時間の進みが 3% に届かない時は、今の窓の頭からの組にする (709$ / 77% = 9.2$)。窓も 3% 未満なら物差しなし
rm -f "${LOG}"
row $(( HOUR - 25 * 3600 )) 76 "${RESET}" a
row $(( HOUR - 600 )) 77 "${RESET}" a
check "shared account falls back to the whole window" '物差し 1% ≥ 9\.2\$ \(今の窓の頭から今までの、この機械の \$ ÷ 2 台の %' cost --since "$(iso $(( HOUR - DAY )))"
rm -f "${LOG}"
row $(( HOUR - 600 )) 2 "${RESET}" a
check "shared account with too small a window" '物差しなし \(直近 24 時間も今の窓も 3% 以上進んでいない\).*\| 30\.00 \| - \|' cost --since "$(iso $(( HOUR - DAY )))"
rm -f "${LOG}" "${NEW_CHILD}" "${SMALL}"

# cost --tab: タブ ses_p (1$)・その子 ses_k (2$)・子の子 ses_g (4$) を足し、親の分からない子 ses_o (8$) は数えずに別の行に出し、
# 別のタブ ses_b (16$) は名指した時だけ足す。ses_k と ses_g は閉じて一覧に無く、固定費の記録だけが親を知る (ses_k は親を持たない
# 後の行が続く)。ses_p の窓の頭より前の 32$ は、--since が無ければ入らない。物差しは今の窓の 31$ / 10% = 1% あたり 3.1$
BEGIN=$(( HOUR + 5 * DAY - 7 * DAY ))
row $(( BEGIN + 3600 )) 0 $(( HOUR + 5 * DAY ))
row $(( HOUR - 3600 )) 10 $(( HOUR + 5 * DAY ))
{
    echo '{"session":"tp","tab":"ses_p"}'
    echo '{"session":"tk","tab":"ses_k","child":true,"parent":"ses_p"}'
    echo '{"session":"tk","tab":"ses_k","child":true}'
    echo '{"session":"tg","tab":"ses_g","child":true,"parent":"ses_k"}'
    echo '{"session":"to","tab":"ses_o","child":true}'
    echo '{"session":"tb","tab":"ses_b"}'
} >> "${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"
FAMILY="${FAKE_HOME}/.claude/projects/-Users-x-agents-alpha"
answer "${FAMILY}/tp.jsonl" p0 "$(iso $(( BEGIN - 3600 )))" 6400000  # ses_p の窓の前: 32$
answer "${FAMILY}/tp.jsonl" p1 "$(iso $(( HOUR - 7200 )))" 200000    # 1$
answer "${FAMILY}/tk.jsonl" k1 "$(iso $(( HOUR - 7200 )))" 400000    # 2$
answer "${FAMILY}/tg.jsonl" g1 "$(iso $(( HOUR - 7200 )))" 800000    # 4$
answer "${FAMILY}/to.jsonl" o1 "$(iso $(( HOUR - 10800 )))" 1600000  # 8$
answer "${FAMILY}/tb.jsonl" t1 "$(iso $(( HOUR - 7200 )))" 3200000   # 16$
touch -t 203001010000 "${FAMILY}"/t?.jsonl
config "$(iso "${BEGIN}")"
ORPHANS='親の分からない子の会話 1 本・計 8\.00\$ \(数えていない\)'
check "tab cost adds children and grandchildren" "^cost: [0-9-]+ [0-9:]+ から [0-9-]+ [0-9:]+ まで・タブ 3・会話 3 本 \\(子を含む\\)・7\\.00\\\$・2\\.26%・物差し 1% = 3\\.1\\\$ [^"$'\n'"]*"$'\n'"${ORPHANS}"$'\n'"elapsed" cost --tab ses_p
check "tab cost of two tabs" 'タブ 4・会話 4 本 \(子を含む\)・23\.00\$・7\.42%' cost --tab ses_p,ses_b
check "tab cost with since" 'タブ 3・会話 3 本 \(子を含む\)・39\.00\$' cost --tab ses_p --since "$(iso $(( BEGIN - 7200 )))"
check_not "tab cost has no list" '順 \|' cost --tab ses_p
check_not "tab cost without orphans has one line" '親の分からない' cost --tab ses_p --since "$(iso $(( HOUR - 9000 )))"
check "cost without tab needs since" 'error: --since is required without --tab' cost
check "empty tab list" 'error: --tab needs at least one tab id' cost --tab ,
check "tab cost of another account without a window" 'cost: work の今の 7 日の窓の記録が無く' cost --tab ses_p --account work
printf '[yardstick]\nshared_accounts = ["personal"]\n' >> "${T}/plan-run.toml"
check "tab cost on a shared account is a ceiling" '7\.00\$・≤2\.26%・物差し 1% ≥ 3\.1\$' cost --tab ses_p
rm -f "${LOG}" "${FAMILY}"/t?.jsonl

# 口座を切り替えると、会話の記録は切り替え先の根へ別の session の file として写る (写した行の session_id は出した session のまま)。
# 同じ応答は 1 回だけ数える。会話 cw (会社の口座で 1$ と 2$) を個人へ写した cp が 4$ を足すと、会社 3$ + 個人 4$ = 会話 1 本分の 7$。
# ここまでに残る見本の記録は 1970 年の応答だけなので、--since より後はこの段の見本だけになる
OWN="${FAMILY}"                # 個人の口座の根
THEIRS="$(dirname "${WORK}")"  # 会社の口座の根
copied() { # <file> <id> <時刻 (epoch)> <出力 token> [出した session]
    local producer=""
    [ -n "${5:-}" ] && producer="\"session_id\": \"$5\", "
    echo "{\"type\": \"assistant\", ${producer}\"timestamp\": \"$(iso "$3")\", \"message\": {\"id\": \"$2\", \"model\": \"m-test\", \"usage\": {\"output_tokens\": $4}}}" >> "$1"
}
place() { # <時刻> <session> <口座>   (= その session がその時刻にその口座に居た 7 日枠の行)
    echo "{\"timestamp\": $1, \"session_id\": \"$2\", \"account_id\": \"$3\", \"seven_day_pct\": 1, \"seven_day_resets_at\": $(( HOUR + DAY ))}" >> "${LOG}"
}
rm -f "${LOG}"
config "$(iso $(( HOUR - DAY )))"
copied "${THEIRS}/cw.jsonl" x1 $(( HOUR - 9000 )) 200000 cw   # 1$
copied "${THEIRS}/cw.jsonl" x2 $(( HOUR - 8000 )) 400000 cw   # 2$
copied "${OWN}/cp.jsonl" x1 $(( HOUR - 9000 )) 200000 cw
copied "${OWN}/cp.jsonl" x2 $(( HOUR - 8000 )) 400000 cw
copied "${OWN}/cp.jsonl" x3 $(( HOUR - 7000 )) 800000 cp      # 4$ (写した後の個人の分)
place $(( HOUR - 9000 )) cw work
place $(( HOUR - 8000 )) cw work
place $(( HOUR - 7000 )) cp personal
touch -t 203001010000 "${THEIRS}/cw.jsonl"
touch -t 203001020000 "${OWN}/cp.jsonl"
check "a copied conversation counts its old answers in the account it came from" '会話 1 本・単価で直した計 3\.00\$.*1 \| 3\.00 \| [^|]* \| 2 \| alpha' cost --since "${SINCE_DAY}" --account work
check "a copied conversation counts only its own answers in the new account" '会話 1 本・単価で直した計 4\.00\$.*1 \| 4\.00 \| [^|]* \| 1 \| alpha' cost --since "${SINCE_DAY}" --account personal
echo '{"session":"cw","tab":"ses_m"}' >> "${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"
echo '{"session":"cp","tab":"ses_m"}' >> "${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"
check "tab cost counts a copied answer once" '会話 1 本 \(子を含む\)・4\.00\$' cost --tab ses_m --since "${SINCE_DAY}"
# 写しが先に作られて出した session の欄も無い y1 (8$) は、7 日枠の行が会社に居たと言うので会社に付く
copied "${OWN}/fp.jsonl" y1 $(( HOUR - 6000 )) 1600000
copied "${THEIRS}/fw.jsonl" y1 $(( HOUR - 6000 )) 1600000
place $(( HOUR - 6000 + 5 )) fw work
touch -t 203001010000 "${OWN}/fp.jsonl"
touch -t 203001020000 "${THEIRS}/fw.jsonl"
check "the limit rows decide the account of a copied answer" '会話 2 本・単価で直した計 11\.00\$' cost --since "${SINCE_DAY}" --account work
check "the other account does not count it" '会話 1 本・単価で直した計 4\.00\$' cost --since "${SINCE_DAY}" --account personal
# 7 日枠の行が無い時は元の口座: 出した session の file の口座 (z1 16$。写しの方が先に作られていても)、欄も無ければ先に作られた file の口座 (v1 32$)
copied "${OWN}/gp.jsonl" z1 $(( HOUR - 5000 )) 3200000 gw
copied "${THEIRS}/gw.jsonl" z1 $(( HOUR - 5000 )) 3200000 gw
touch -t 203001010000 "${OWN}/gp.jsonl"
touch -t 203001020000 "${THEIRS}/gw.jsonl"
copied "${THEIRS}/hw.jsonl" v1 $(( HOUR - 4000 )) 6400000
copied "${OWN}/hp.jsonl" v1 $(( HOUR - 4000 )) 6400000
touch -t 203001010000 "${THEIRS}/hw.jsonl"
touch -t 203001020000 "${OWN}/hp.jsonl"
check "without limit rows a copied answer stays in the account it came from" '会話 4 本・単価で直した計 59\.00\$' cost --since "${SINCE_DAY}" --account work
# 同じ根の中の写し (分けた会話) も 1 回
copied "${OWN}/iq.jsonl" w9 $(( HOUR - 3000 )) 12800000 iq     # 64$
copied "${OWN}/ir.jsonl" w9 $(( HOUR - 3000 )) 12800000 iq
check "a copy within one account counts once" '会話 2 本・単価で直した計 68\.00\$' cost --since "${SINCE_DAY}" --account personal
rm -f "${LOG}"

REPO="${T}/repos/tool"
git init -q -b develop "${REPO}"
git -C "${REPO}" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
git -C "${REPO}" branch feature/left
git -C "${REPO}" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m more
echo x > "${REPO}/draft.txt"
check "leftover branch" 'tool \| branch \| feature/left \| develop より 0 commit 先' leftovers
check "leftover dirty" 'tool \| dirty \| 1 \|' leftovers
check "leftover count" 'leftovers: repo 1 本・branch 1 / dirty 1' leftovers

# stash: 配備の clone の一覧 (DEPLOYED_CLONES_FILE) に載る clone の stash は数えず、 数えない本数を数えの行の末尾に出す。 載らない clone の stash は数える
PLAIN="${T}/repos/plain"
HELD="${T}/repos/held"
git init -q -b develop "${PLAIN}"
echo a > "${PLAIN}/f.txt"
git -C "${PLAIN}" add f.txt
git -C "${PLAIN}" -c user.name=t -c user.email=t@example.com commit -q -m base
echo 1 > "${PLAIN}/f.txt"
git -C "${PLAIN}" -c user.name=t -c user.email=t@example.com stash push -q -m "wip 1"
cp -R "${PLAIN}" "${HELD}" # held は plain の写しに 1 本足して、 stash 2 本
echo 2 > "${HELD}/f.txt"
git -C "${HELD}" -c user.name=t -c user.email=t@example.com stash push -q -m "wip 2"
printf '# 名前 clone の場所 追う branch\nheld %s/repos/held develop\n' "${T}" > "${T}/deployed-clones.txt"
export DEPLOYED_CLONES_FILE="${T}/deployed-clones.txt"
check "a stash of a clone that is not deployed is counted" 'plain \| stash \| 1 \|' leftovers
check_not "a stash of a deployed clone is not listed" 'held \| stash' leftovers
check "the stashes left out are named at the end of the count line" 'leftovers: repo 3 本・branch 1 / dirty 1 / stash 1・配備の clone の stash 2 本は数えない' leftovers
printf '# 名前 clone の場所 追う branch\n' > "${T}/deployed-clones.txt"
check "with no deployed clone every stash is counted and no note is added" 'stash 2[^・]*$' leftovers
unset DEPLOYED_CLONES_FILE
rm -rf "${T}/repos/plain" "${T}/repos/held"

# owners: 設定 [leftovers] の owners (repo の path → 持ち主の段) と環境変数 AGENT_TIER で、 その段が持つ repo だけを並べる。
# 表に無い repo は normal の物。 owners の無い設定は全部を並べる。 数えなかった他の段の repo は要約の行の末尾に出す。
# 前の試験の repo と混ざらないよう、 この節だけの根 (owned) に 3 本置く
OWNED="${T}/owned"
OWNED_A="${T}/owned/alpha"
OWNED_B="${T}/owned/beta"
OWNED_C="${T}/owned/gamma"
git init -q -b develop "${OWNED_A}"
git -C "${OWNED_A}" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
git -C "${OWNED_A}" branch feature/alpha
git init -q -b develop "${OWNED_B}"
git -C "${OWNED_B}" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
git -C "${OWNED_B}" branch feature/beta
git init -q -b develop "${OWNED_C}"
git -C "${OWNED_C}" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
git -C "${OWNED_C}" branch feature/gamma
printf '[leftovers]\nroots = ["%s"]\ngh = []\nowners = { "%s" = "tiers/A", "%s/" = "tiers/A/tiers/B" }\n' \
    "${OWNED}" "${OWNED}/alpha" "${OWNED}/beta" > "${T}/owners.toml"
printf '[leftovers]\nroots = ["%s"]\ngh = []\n' "${OWNED}" > "${T}/no-owners.toml"
leftovers_of() { # <設定> [AGENT_TIER の値。 空なら変数を渡さない]
    if [[ -n "${2:-}" ]]; then
        AGENT_TIER="$2" "${PYTHON}" "${TOOL}" --config "$1" leftovers --no-pr 2>&1
    else
        env -u AGENT_TIER "${PYTHON}" "${TOOL}" --config "$1" leftovers --no-pr 2>&1
    fi
}
expect() { # <名前> <出力> <期待の正規表現>
    if [[ "$2" =~ $3 ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL $1: $2"; fi
}
expect_not() { # <名前> <出力> <出てはいけない正規表現>
    if [[ "$2" =~ $3 ]]; then fail=$((fail + 1)); echo "FAIL $1: $2"; else pass=$((pass + 1)); fi
}
out="$(leftovers_of "${T}/owners.toml" tiers/A)"
expect "a tier lists the repos it owns" "${out}" 'alpha \| branch'
expect_not "a tier does not list the repos of another tier" "${out}" '(beta|gamma) \| branch'
expect "the count line counts the repos of the tier and names the others left out" "${out}" 'leftovers: repo 1 本・branch 1・ほかの段の repo 2 本は数えない'
out="$(leftovers_of "${T}/owners.toml" tiers/A/tiers/B)"
expect "a tier under a tier owns its own repo" "${out}" 'beta \| branch'
expect_not "a tier under a tier does not own the repo of its parent" "${out}" 'alpha \| branch'
out="$(leftovers_of "${T}/owners.toml" normal)"
expect "a repo that is not in the table is normal's" "${out}" 'gamma \| branch'
expect "normal counts only the repos no table row claims" "${out}" 'leftovers: repo 1 本・branch 1・ほかの段の repo 2 本は数えない'
out="$(leftovers_of "${T}/owners.toml")"
expect "without AGENT_TIER the tier is normal" "${out}" 'gamma \| branch'
out="$(leftovers_of "${T}/owners.toml" tiers/Z)"
expect "a tier that owns nothing prints none and still names the others left out" "${out}" 'leftovers: repo 0 本・なし・ほかの段の repo 3 本は数えない'
out="$(leftovers_of "${T}/no-owners.toml" tiers/A)"
expect "a config without owners lists every repo" "${out}" 'alpha \| branch.*beta \| branch.*gamma \| branch'
expect "a config without owners counts every repo" "${out}" 'leftovers: repo 3 本・branch 3'
expect_not "a config without owners adds no note about the other tiers" "${out}" 'ほかの段'
# 判定だけを直接呼ぶ: file にも環境にも触らないので、 作り物の path の文字列で当てる
pure="$(LIB="$(dirname "${TOOL}")/../lib" "${PYTHON}" - <<'EOF'
import os, sys
sys.path.insert(0, os.environ["LIB"])
import repo_leftovers as r
owners = {"/x/a": "tiers/A", "/x/b/": "tiers/A/tiers/B"}
repos = ["/x/a", "/x/b", "/x/c"]
print(r.owner_of("/x/b", owners), r.owner_of("/x/c", owners), r.owner_of("/x//a", owners))
print(r.split_by_tier(repos, owners, "tiers/A"))
print(r.split_by_tier(repos, {}, "tiers/A"))
EOF
)"
expect "owner_of aligns a trailing slash and gives normal to a repo not in the table" "${pure}" $'tiers/A/tiers/B normal tiers/A\n'
expect "split_by_tier splits mine from the others in the given order" "${pure}" "\(\['/x/a'\], \['/x/b', '/x/c'\]\)"
expect "split_by_tier with no table keeps every repo as mine" "${pure}" "\(\['/x/a', '/x/b', '/x/c'\], \[\]\)"
rm -rf "${OWNED}"

# keep: 設定の [[leftovers.keep]] で宣言した branch と worktree は数えない。 repo は `~` を展開して比べるので、 作り物の家の下に置く
KEPT="${FAKE_HOME}/kept"
KEPT_TOOL="${KEPT}/tool"
KEPT_ALPHA="${KEPT}/alpha"
KEPT_TREE="${T}/kept-tree"
PC_ROOT="${T}/pc-agent"
git init -q -b develop "${KEPT_TOOL}"
git -C "${KEPT_TOOL}" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
git -C "${KEPT_TOOL}" branch feature/left
git -C "${KEPT_TOOL}" worktree add -q -b feature/tree "${KEPT_TREE}"
git init -q -b develop "${KEPT_ALPHA}"
git -C "${KEPT_ALPHA}" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
mkdir -p "${PC_ROOT}/.tooling/startup"
printf '%s home\n' "$(scutil --get LocalHostName 2>/dev/null || hostname -s)" > "${PC_ROOT}/.tooling/startup/pc-labels.txt"
kept_config() { # [宣言の本文...]: keep の宣言を足した設定を書く
    printf '[leftovers]\nroots = ["~/kept"]\ngh = []\nowners = { "~/kept/alpha" = "tiers/A" }\n' > "${T}/kept.toml"
    printf '%s\n' "$@" >> "${T}/kept.toml"
}
keep() { # <repo> <kind> <name> [足す行]: 欄の揃った宣言 1 件
    printf '[[leftovers.keep]]\nrepo = "%s"\nkind = "%s"\nname = "%s"\nreason = "r"\nuntil = "u-%s"\n%s' "$1" "$2" "$3" "$3" "${4:-}"
}
kept_run() { # [AGENT_TIER の値]
    AGENT_ROOT="${PC_ROOT}" AGENT_TIER="${1:-normal}" "${PYTHON}" "${TOOL}" --config "${T}/kept.toml" leftovers --no-pr 2>&1
}
TREE_SHOWN="$(cd "${KEPT_TREE}" && pwd -P)"
LAST_DAY="$(git -C "${KEPT_TOOL}" log -1 --format=%cs)"
kept_config
out="$(kept_run | grep -v '^elapsed:')"
want="tool | branch | feature/left | develop より 0 commit 先・最後 ${LAST_DAY}
tool | branch | feature/tree | develop より 0 commit 先・最後 ${LAST_DAY}
tool | worktree | kept-tree | ${TREE_SHOWN}
leftovers: repo 1 本・branch 2 / worktree 1・ほかの段の repo 1 本は数えない"
if [[ "${out}" == "${want}" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL a config without keep prints as before: ${out}"; fi
ALL_KEPT=("$(keep "~/kept/tool" branch feature/left)" "$(keep "~/kept/tool/" branch feature/tree)" "$(keep "~/kept/tool" worktree kept-tree)")
kept_config "${ALL_KEPT[@]}"
out="$(kept_run)"
expect "declared branches and a declared worktree are not counted" "${out}" 'leftovers: repo 1 本・なし・意図して残す 3 件・ほかの段の repo 1 本は数えない'
expect_not "a declared thing is not listed" "${out}" 'tool \|'
kept_config "${ALL_KEPT[@]}" "$(keep "~/kept/tool" branch feature/gone)"
out="$(kept_run)"
expect "a declaration with nothing behind it is listed with its repo, name and condition" "${out}" 'tool \| 宣言だけ \| feature/gone \| [^|]*u-feature/gone'
expect "a declaration with nothing behind it makes the count line red" "${out}" 'leftovers: repo 1 本・宣言だけ 1・意図して残す 3 件'
kept_config "$(keep "~/kept/tool" branch feature/left 'pc = "work"')" "$(keep "~/kept/tool" branch feature/gone 'pc = "work"')" "$(keep "~/kept/tool" branch feature/tree 'pc = "home"')"
out="$(kept_run)"
expect "a declaration for another machine leaves nothing out, one for this machine does" "${out}" 'leftovers: repo 1 本・branch 1 / worktree 1・意図して残す 1 件'
expect_not "a declaration for another machine is not counted as declaration only" "${out}" '宣言だけ'
kept_config "${ALL_KEPT[@]}" "$(keep "~/kept/alpha" branch feature/gone)"
expect_not "a declaration for a repo of another tier is not counted" "$(kept_run)" '宣言だけ'
expect "the tier that owns the repo counts that declaration" "$(kept_run tiers/A)" 'leftovers: repo 1 本・宣言だけ 1・ほかの段'
kept_config "${ALL_KEPT[@]}" "$(keep "~/kept/absent" branch feature/gone)"
expect_not "a declaration for a repo that is not on this machine is not counted" "$(kept_run)" '宣言だけ'
kept_config "$(printf '[[leftovers.keep]]\nrepo = "~/kept/tool"\nkind = "branch"\nname = "feature/left"')" "$(keep "~/kept/tool" stash feature/tree)"
out="$(kept_run)"
expect "a declaration with fields missing says which" "${out}" 'tool \| 宣言の誤り \| feature/left \| keep の 1 件目: 欠けた欄 reason, until'
expect "a declaration with a wrong kind says so" "${out}" 'tool \| 宣言の誤り \| feature/tree \| keep の 2 件目: kind は branch か worktree \(今は stash\)'
expect "broken declarations are counted and leave nothing out" "${out}" 'leftovers: repo 1 本・branch 2 / worktree 1 / 宣言の誤り 2'
kept_config "${ALL_KEPT[@]}" "$(printf '[[leftovers.keep]]\nrepo = "~/kept/alpha"\nkind = "branch"\nname = "feature/x"')"
expect "a broken declaration is not counted in another tier" "$(kept_run)" 'leftovers: repo 1 本・なし・意図して残す 3 件・'
expect "the tier that owns the repo counts the broken declaration" "$(kept_run tiers/A)" 'alpha \| 宣言の誤り \| feature/x .*leftovers: repo 1 本・宣言の誤り 1・'
kept_config "${ALL_KEPT[@]}" "$(printf '[[leftovers.keep]]\nkind = "branch"\nname = "feature/x"\nreason = "r"\nuntil = "u"')"
expect "normal counts a broken declaration without a repo" "$(kept_run)" '\? \| 宣言の誤り \| feature/x \| keep の 4 件目: 欠けた欄 repo.*leftovers: repo 1 本・宣言の誤り 1・'
expect_not "another tier does not count a broken declaration without a repo" "$(kept_run tiers/A)" '宣言の誤り'
printf '[leftovers]\nroots = ["~/kept"]\ngh = []\n[[leftovers.keep]]\nrepo = "~/kept/alpha"\n' > "${T}/kept.toml"
expect "a config without owners counts every broken declaration" "$(kept_run tiers/A)" 'leftovers: repo 2 本・[^・]*宣言の誤り 1'
rm -rf "${KEPT}" "${KEPT_TREE}" "${PC_ROOT}"

# session / effect: 会話の記録を偽の HOME の下の、作り物の agent (階層 alpha と beta) の folder に置く。
# session は、1 つの応答が 3 行に分かれて同じ usage を繰り返す・失敗の結果・結果の無い呼び・文脈が 6 万跳ねる呼びを 1 つずつ持つ記録を読み、
# 応答を 1 回だけ数えた内訳の合計・失敗の道具の名前とエラーの頭・結果の無い呼び・跳ねの前後の大きさと元の tool 呼びが出る事、
# 無指定は走っている session (無ければ agent の folder の一番新しい会話)、session id でも引ける事、無い記録と別の階層の記録を断る事を確かめる。
# effect は、境目 2026-12-10 の前 7 日 (発話 3 本の 1 会話で「？」2 本) と後 7 日 (発話 2 本ずつの 2 会話で「？」3 本) を並べる。
# ID の効いた・違反は ID で書いた記録だけを数え、発火の記録が 1 本も無い期間は 0 でなく「無し」、skill は階層の持ち物の記録の Skill の呼びの数
# (`plugin:name` の形も。別の階層の記録は数えない)、台帳に無い ID はそう言う。
EFFECT_FOLDER="${EFFECT_ROOT//\//-}" # 記録の folder の名前は agent の path の `/` を `-` にした物 (= lib/session_transcript.py の引き方)
EFFECT_RECORDS="${FAKE_HOME}/.claude/projects/${EFFECT_FOLDER}"
EFFECT_TIER="${EFFECT_ROOT}/tiers/alpha"
OTHER_TIER="${EFFECT_ROOT}/tiers/beta"
unset CLAUDE_CODE_SESSION_ID
append_lines() { cat >> "$1"; } # <file>: 標準入力を足す
skill_use() { # <file> <時刻> <skill> <cwd>
    echo "{\"type\":\"assistant\",\"timestamp\":\"$2\",\"cwd\":\"$4\",\"message\":{\"id\":\"$2\",\"content\":[{\"type\":\"tool_use\",\"id\":\"$2\",\"name\":\"Skill\",\"input\":{\"skill\":\"$3\"}}]}}" >> "$1"
}
skill_use "${EFFECT_RECORDS}/skill-fixture.jsonl" 2026-12-05T12:00:00Z sample-skill "${EFFECT_TIER}"
skill_use "${EFFECT_RECORDS}/skill-fixture.jsonl" 2026-12-11T12:00:00Z sample-skill "${EFFECT_TIER}"
skill_use "${EFFECT_RECORDS}/skill-fixture.jsonl" 2026-12-12T12:00:00Z plugin:sample-skill "${EFFECT_TIER}"
skill_use "${EFFECT_RECORDS}/skill-fixture.jsonl" 2026-12-12T13:00:00Z other-skill "${EFFECT_TIER}"
skill_use "${EFFECT_RECORDS}/beta-fixture.jsonl" 2026-12-11T12:00:00Z sample-skill "${OTHER_TIER}"

SESSION_ID="views-fixture"
SESSION_FILE="${EFFECT_RECORDS}/${SESSION_ID}.jsonl"
XS="$(head -c 4000 /dev/zero | tr '\0' x)"
YS="$(head -c 90000 /dev/zero | tr '\0' y)"
CWD="\"cwd\":\"${EFFECT_TIER}\""
append_lines "${SESSION_FILE}" <<EOF
{"type":"user","timestamp":"2026-12-01T00:00:00Z",${CWD},"message":{"content":"最初の発話"}}
{"type":"assistant","timestamp":"2026-12-01T00:00:01Z",${CWD},"message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":4990,"cache_read_input_tokens":0,"output_tokens":100},"content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"/small.txt"}}]}}
{"type":"assistant","timestamp":"2026-12-01T00:00:02Z",${CWD},"message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":4990,"cache_read_input_tokens":0,"output_tokens":100},"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"false-command"}}]}}
{"type":"assistant","timestamp":"2026-12-01T00:00:03Z",${CWD},"message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":4990,"cache_read_input_tokens":0,"output_tokens":100},"content":[{"type":"tool_use","id":"t3","name":"Bash","input":{"command":"sleep 99"}}]}}
{"type":"user","timestamp":"2026-12-01T00:00:05Z",${CWD},"message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"${XS}"},{"type":"tool_result","tool_use_id":"t2","is_error":true,"content":"boom: first line\nsecond line"}]}}
{"type":"assistant","timestamp":"2026-12-01T00:00:06Z",${CWD},"message":{"id":"m2","usage":{"input_tokens":10,"cache_creation_input_tokens":5990,"cache_read_input_tokens":5000,"output_tokens":50},"content":[{"type":"tool_use","id":"t4","name":"Read","input":{"file_path":"/big.txt"}}]}}
{"type":"user","timestamp":"2026-12-01T00:00:09Z",${CWD},"message":{"content":[{"type":"tool_result","tool_use_id":"t4","content":[{"type":"text","text":"${YS}"}]}]}}
{"type":"assistant","timestamp":"2026-12-01T00:00:10Z",${CWD},"message":{"id":"m3","usage":{"input_tokens":10,"cache_creation_input_tokens":60000,"cache_read_input_tokens":11000,"output_tokens":70},"content":[{"type":"text","text":"done"}]}}
EOF
export AGENT_ROOT="${EFFECT_ROOT}" AGENT_TIER="tiers/alpha"
check "session names the record and counts calls once" '呼び: 3 回 .*tool 呼び: 4 回' session "${SESSION_ID}"
check "session total counts each answer once" '87,230 +100\.0% +全体' session "${SESSION_ID}"
check "session re-read is the cache read" '16,000 +18\.3% +読み直し' session "${SESSION_ID}"
check "session lists the failed call with its tool and first error line" '失敗 1 件 / 結果の無い tool 呼び 1 件.*失敗 +[0-9-]+ [0-9:]+ +Bash +boom: first line' session "${SESSION_ID}"
check_not "session keeps the second error line out" 'second line' session "${SESSION_ID}"
check "session lists the call without a result" '未解決 +[0-9-]+ [0-9:]+ +Bash +sleep 99' session "${SESSION_ID}"
check "session shows the jump and the tool call that caused it" '11,000 → 71,010 \(\+60,010\).*直前の tool 呼び: Read +/big\.txt +\(結果 90,000 字\)' session "${SESSION_ID}"
check_not "session does not call the small growth a jump" '5,000 →' session "${SESSION_ID}"
check "session without an argument reads the newest record of the agent's folder" "記録: .*/${SESSION_ID}\.jsonl" session
CLAUDE_CODE_SESSION_ID="${SESSION_ID}" check "session reads the running session when its id is known" "記録: .*/${SESSION_ID}\.jsonl" session
append_lines "${T}/copied-record.jsonl" < "${SESSION_FILE}"
check "session reads a record by its path" "記録: ${T}/copied-record.jsonl.*呼び: 3 回" session "${T}/copied-record.jsonl"
check "session refuses a record that is not there" 'session: 会話の記録が無い \(no-such-id\)' session no-such-id
check "session refuses a record of another tier" '持ち物でない記録は読まない' session beta-fixture

words_of() { # <file> <text>...
    local file="$1"
    shift
    printf '{"text": "%s"}\n' "$@" > "${file}"
}
mkdir -p "${EFFECT_TIER}/rules" "${EFFECT_TIER}/journal/2026-12-05" "${EFFECT_TIER}/journal/2026-12-11" "${EFFECT_TIER}/journal/2026-12-12"
echo '# tier' > "${EFFECT_TIER}/_README.md"
echo '{"id": "P-0007", "file": "tiers/alpha/rules/always.md", "heading": "見本の決まり", "retired": false}' > "${EFFECT_TIER}/rules/registry.jsonl"
words_of "${EFFECT_TIER}/journal/2026-12-05/session-01-operator-words.jsonl" "これは何？" "普通の文" "どうして？"
words_of "${EFFECT_TIER}/journal/2026-12-11/session-01-operator-words.jsonl" "はい？" "普通の文"
words_of "${EFFECT_TIER}/journal/2026-12-12/session-01-operator-words.jsonl" "なぜ？？" "普通の文"
echo '{"session": "a", "ts": "2026-12-12T01:00:00+09:00", "fired": ["P-0007"], "violated": []}' > "${EFFECT_TIER}/journal/2026-12-12/session-01-rule-hits.jsonl"
echo '{"session": "b", "ts": "2026-12-12T02:00:00+09:00", "fired": ["P-0007", "R-0001"], "violated": [{"id": "P-0007", "by": "self"}]}' >> "${EFFECT_TIER}/journal/2026-12-12/session-01-rule-hits.jsonl"
export QUESTION_MARKS_TODAY="2026-12-20"
check "effect names the rule with its ledger row" 'P-0007 \(決まりの ID\) = tiers/alpha/rules/always\.md「見本の決まり」' effect P-0007 --at 2026-12-10
check "effect lays the two equal periods side by side" '境目 2026-12-10 / 前 2026-12-03 〜 2026-12-09 / 後 2026-12-10 〜 2026-12-16 \(各 7 日\)' effect P-0007 --at 2026-12-10
check "effect counts marks per conversation before and after" '会話 \(発話の記録の本数\) +1 +2.*1 会話あたりの「？」を含む発話 +2\.00 +1\.00' effect P-0007 --at 2026-12-10
check "effect counts fired and violated only after, and says none before" '発火の記録 \(本\) +無し +2.*効いた \(fired\) +無し +2.*違反 \(violated\) +無し +1' effect P-0007 --at 2026-12-10
check "effect counts only the id asked for" '効いた \(fired\) +無し +1[^0-9]' effect R-0001 --at 2026-12-10
check "effect says an id that is in no ledger" 'R-0001 \(決まりの ID\) = 台帳に無い ID' effect R-0001 --at 2026-12-10
check "effect counts skill calls of its own tier, with the plugin form" 'skill が呼ばれた回数 +1 +2' effect sample-skill --at 2026-12-10
check "effect warns when the after period is not over" '注意: 後の期間は今日 \(2026-12-20\) で終わっていない' effect sample-skill --at 2026-12-18
check "effect takes a different length" '各 2 日.*会話 \(発話の記録の本数\) +0 +2' effect sample-skill --at 2026-12-11 --days 2
check "effect shows none, not 0, when nothing was said before" '「？」を含む発話 / 発話 +無し' effect sample-skill --at 2026-12-04 --days 1
unset AGENT_ROOT AGENT_TIER QUESTION_MARKS_TODAY

# 窓の戻る時刻が途中で早まった時 (12-07 の実例の形): 戻る時刻 1000000 の窓 X の行が 500 で止まり、 戻る時刻の早い 900000 の窓 Y の
# 行が 501 から続く。 X は置き換わった窓で、 今の窓は Y。 古い session が自分の時刻より前に戻った窓 (400) を名乗って 900 に書いた行は、
# Y を置き換わった窓にしない。 600 からの進みは Y の 12 → 40 の 28、 起点 500 の後に窓は Y の 1 つだけ
LIB="$(dirname "${TOOL}")/../lib"
superseded_out="$(LIB="${LIB}" "${PYTHON}" - <<'EOF'
import os, sys
sys.path.insert(0, os.environ["LIB"])
import usage_window as u
rows = [{"timestamp": t, "account_id": "personal", "seven_day_pct": p, "seven_day_resets_at": 1000000} for t, p in ((100, 0), (300, 5), (500, 9))]
rows += [{"timestamp": t, "account_id": "personal", "seven_day_pct": p, "seven_day_resets_at": 900000} for t, p in ((501, 12), (650, 20), (800, 40))]
rows += [{"timestamp": 900, "account_id": "personal", "seven_day_pct": 99, "seven_day_resets_at": 400}]
now = 850
print("latest", u._latest_window(rows, "personal")[0])
print("superseded", sorted(u._superseded(u._account_rows(rows, "personal"))))
print("progress", u.pct_progress(rows, "personal", 600))
print("windows", [(w.resets_at, w.is_current) for w in u._measured_windows(rows, "personal", now)])
print("changed", u.window_use(rows, "personal", 500).window_changed)
EOF
)"
for want in "latest 900000" "superseded [1000000]" "progress 28.0" "windows [(900000, True), (400, False)]" "changed False"; do
    if grep -qxF "${want}" <<< "${superseded_out}"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL superseded window: want '${want}' in: ${superseded_out}"; fi
done

# 窓の % は、直近の 1 時間に値が動いた session の一番新しい行で読む (= 開いたままの session が書き続ける古い値に引かれない)。
# stale: 動いている session が 68 → 70 → 77 と書く間、古い session が 87 と 80 を書き続け、1 回だけ 88 の行も在る。session の id の
# 無い行はそれぞれ別の session なので、値が違っても「動いた」にならない。
# drop: 動いている session が 88 → 70 へ落ちた後も古い session が 87 を書き続ける。1 時間ごとの最大は落ちないが、落ちを見つける。
# idle: 直近の 1 時間にどの session も動いていなければ、最後に値が動いた行の値 (一番新しい行が古い値でも引かれない)。
# false drop: 誰も動かない 1 時間の一番新しい行が古い 87 でも、次の 1 時間との差を落ちと読まない。
# never: 値が動いた行が 1 つも無ければ、一番新しく書かれた行の値
reading_out="$(LIB="${LIB}" "${PYTHON}" - <<'EOF'
import os, sys
sys.path.insert(0, os.environ["LIB"])
import usage_window as u
def rows(*items):
    return [{"timestamp": t, "session_id": s, "account_id": "personal", "seven_day_pct": p, "seven_day_resets_at": 600000} for t, s, p in items]
stale = rows((3700, "new1", 67), (3800, "new1", 68),
             (3900, "old1", 87), (3950, "old2", 80), (3960, "old3", 88),
             (7300, "new1", 70), (7400, "old1", 87), (7500, "old2", 80),
             (10900, "new2", 76), (11000, "new2", 77), (11100, "old1", 87), (11200, "old2", 80), (11250, None, 85), (11260, None, 86))
print("stale progress", u.pct_progress(stale, "personal", 3850))
print("stale used", u.window_use(stale, "personal", 0).used_pct)
print("stale resize", u.resize_at(stale, "personal", 600000))
print("stale window", u._measured_windows(stale, "personal", 11300)[0].pct)
drop = rows((3700, "live", 87), (3800, "live", 88), (3900, "old", 87),
            (7300, "live", 70), (7400, "old", 87), (7500, "old", 87),
            (10900, "live", 72), (11000, "old", 87))
print("drop resize", u.resize_at(drop, "personal", 600000))
print("drop used", u.window_use(drop, "personal", 0).used_pct)
print("drop progress after", u.pct_progress(drop, "personal", 7350))
idle = rows((100, "live", 70), (200, "live", 72), (300, "old", 80), (9000, "old", 80))
print("idle used", u.window_use(idle, "personal", 0).used_pct)
quiet = rows((3700, "live", 70), (3800, "live", 72), (3900, "old", 87), (10900, "old", 87), (14500, "live", 73))
print("false drop", u.resize_at(quiet, "personal", 600000))
never = rows((9000, "b", 55), (9100, "c", 62))
print("never moved", u.window_use(never, "personal", 0).used_pct)
# 落ちをまたぐ進みは、起点の値を落ちの比 (落ちの後 ÷ 落ちの前) で今の大きさに直してから引く: 68 → 87 → 70 → 78 は
# 78 - 68 × 70/87 = 23.3。起点が落ちの後なら素の差 (落ちた 1 時間の中でも、落ちる前の起点は直す)。落ちが 2 回なら比を順に掛ける
once = rows((3700, "live", 67), (3800, "live", 68), (7300, "live", 87), (10900, "live", 87), (11000, "live", 70),
            (11100, "old", 87), (14500, "live", 78), (14600, "old", 87))
print("across a drop", round(u.pct_progress(once, "personal", 3850), 1))
print("before the drop in its hour", round(u.pct_progress(once, "personal", 10950), 1))
print("after the drop", round(u.pct_progress(once, "personal", 11100), 1))
twice = once + rows((18100, "live", 80), (21700, "live", 40), (25300, "live", 50))
print("across two drops", round(u.pct_progress(twice, "personal", 3850), 1))
# 直近 24 時間 (86400 秒) の間に枠の大きさが変わると前後の % は引けないので、窓の頭からの組になる
resized = rows((100000, "live", 80), (150000, "live", 87), (200000, "live", 70), (210000, "live", 77))
pair = u.recent_window(resized, "personal", 220000)
print("recent after a resize", pair.begins, pair.pct)
EOF
)"
for want in "stale progress 9.0" "stale used 77.0" "stale resize None" "stale window 77.0" \
            "drop resize 7200" "drop used 72.0" "drop progress after 2.0" "idle used 72.0" "false drop None" "never moved 62.0" \
            "across a drop 23.3" "before the drop in its hour 8.0" "after the drop 8.0" "across two drops 22.6" \
            "recent after a resize -4800 77.0"; do
    if grep -qxF "${want}" <<< "${reading_out}"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL window reading: want '${want}' in: ${reading_out}"; fi
done

echo "pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
