#!/bin/bash
# .tooling/startup/journal_index.py の test。作り物の agent の根に journal を置いて打ち、全文の 1 本の選び方
# (自分のタブの最新・自分の物が無い時)、一覧 (基準より後・自分の物が無い時は前の 2 本・自分から分かれた fork が先頭・
# `tab:` と `pc:` の無い古い物は残す・別の機械の物は外す)、新しさの順、階層の folder の決め方、機械の label の引き方、
# description の 1 文目を、出力の形ごと確かめる。HOME は置き直さず、git も使わない。
#
#   bash .tooling/tests/test-journal-index.sh
set -uo pipefail

TOOL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/startup/journal_index.py"
PYTHON="$(command -v python3)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() {
    local name="$1" got="$2" want="$3"
    if [ "${got}" = "${want}" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL ${name}"
        echo "  want: ${want}"
        echo "  got:  ${got}"
    fi
}

# journal を 1 本置く: <根からの journal の folder> <日付> <番号> <欄の行>... (欄の行は frontmatter にそのまま書く)
journal() {
    local folder="${ROOT}/$1/$2" number="$3"
    mkdir -p "${folder}"
    shift 3
    { echo '---'; echo 'type: journal'; printf '%s\n' "$@"; echo '---'; echo; echo '# 本文'; } > "${folder}/session-${number}.md"
}
# 根を作り直す: <名前>
new_root() {
    ROOT="${T}/$1"
    mkdir -p "${ROOT}/journal" "${ROOT}/.tooling/startup"
}
# 根で打つ。外の環境の階層とタブは持ち込まない。所要時間の行と stderr は落とす
run_all() { (cd "${ROOT}" && env -u AGENT_TIER -u PWA_SID "${PYTHON}" "${TOOL}" "$@" 2>/dev/null) | grep -v '^elapsed: '; }
# 全文の 1 本と一覧の行まで (= 決めた事の行より前)
run() { run_all "$@" | sed '/^decisions: /,$d'; }
# 決めた事の行
run_words() { run_all "$@" | sed -n '/^decisions: /,$p'; }
lines() { printf '%s\n' "$@"; }

# --- 自分のタブの journal が在る時 ---
new_root own
journal journal 2026-01-01 01 'pc: home' 'tab: ses_me' 'description: 古い自分。'
journal journal 2026-01-01 02 'pc: home' 'tab: ses_fork' 'forked_from: ses_me' 'description: 締める前の fork。'
journal journal 2026-01-02 01 'pc: home' 'tab: ses_me' 'description: 今の自分。'
journal journal 2026-01-02 02 'pc: home' 'tab: ses_fork' 'forked_from: ses_me' 'description: fork が決めた事。2 文目は出ない。'
journal journal 2026-01-02 03 'pc: work' 'tab: ses_far' 'description: 別の機械。'
journal journal 2026-01-02 04 'description: 欄の無い古い物。'
journal journal 2026-01-03 01 'pc: home' 'tab: ses_other' 'forked_from: ses_elsewhere' 'description: ほかのタブの fork。'
check "自分の最新を全文にし、1 つ前の自分より後の物を並べる (自分の fork が先頭、別の機械は外し、tab と pc の無い物は残す)" \
    "$(run --tab ses_me --pc home)" \
    "$(lines \
        'journal_full: journal/2026-01-02/session-01.md  (自分のタブの最新)' \
        'journal_others: 4 本 (journal/2026-01-01/session-01.md の後に、同じ階層・同じ機械のほかのタブが書いた物)' \
        '- [fork] 2026-01-02 session-02 ses_fork — fork が決めた事 (journal/2026-01-02/session-02.md)' \
        '- [fork] 2026-01-01 session-02 ses_fork — 締める前の fork (journal/2026-01-01/session-02.md)' \
        '- 2026-01-03 session-01 ses_other — ほかのタブの fork (journal/2026-01-03/session-01.md)' \
        '- 2026-01-02 session-04 - — 欄の無い古い物 (journal/2026-01-02/session-04.md)')"
check "自分の物が 1 本だけなら、その後の全部と、前の 2 本" \
    "$(run --tab ses_other --pc home)" \
    "$(lines \
        'journal_full: journal/2026-01-03/session-01.md  (自分のタブの最新)' \
        'journal_others: 2 本 (journal/2026-01-03/session-01.md より後の全部と、前の直近 2 本まで。自分の journal が 1 本だけなので)' \
        '- 2026-01-02 session-04 - — 欄の無い古い物 (journal/2026-01-02/session-04.md)' \
        '- 2026-01-02 session-02 ses_fork — fork が決めた事 (journal/2026-01-02/session-02.md)')"
check "環境変数のタブを読み、--tab が上書きする" \
    "$( (cd "${ROOT}" && env -u AGENT_TIER PWA_SID=ses_other "${PYTHON}" "${TOOL}" --pc home) | head -1
        (cd "${ROOT}" && env -u AGENT_TIER PWA_SID=ses_other "${PYTHON}" "${TOOL}" --pc home --tab ses_me) | head -1)" \
    "$(lines \
        'journal_full: journal/2026-01-03/session-01.md  (自分のタブの最新)' \
        'journal_full: journal/2026-01-02/session-01.md  (自分のタブの最新)')"

# --- メインが動いている間に締めた fork ---
new_root during
journal journal 2026-01-01 01 'tab: ses_main' 'description: 2 つ前のメイン。'
journal journal 2026-01-01 02 'tab: ses_old' 'description: 前の会話より前の物。'
journal journal 2026-01-02 01 'tab: ses_main' 'description: 前の会話の始まりの頃のメイン。'
journal journal 2026-01-02 02 'tab: ses_fork' 'forked_from: ses_main' 'description: 作業中に締めた fork。'
journal journal 2026-01-02 03 'tab: ses_main' 'description: 今締めたメイン。'
check "メインが動いている間に締めた fork が、次の起動の一覧に出る (基準は 1 つ前の自分で、その前の物は出ない)" \
    "$(run --tab ses_main --pc home)" \
    "$(lines \
        'journal_full: journal/2026-01-02/session-03.md  (自分のタブの最新)' \
        'journal_others: 1 本 (journal/2026-01-02/session-01.md の後に、同じ階層・同じ機械のほかのタブが書いた物)' \
        '- [fork] 2026-01-02 session-02 ses_fork — 作業中に締めた fork (journal/2026-01-02/session-02.md)')"

# --- 自分の journal が 1 本だけの時 ---
new_root single
journal journal 2026-01-01 01 'tab: ses_a' 'description: 前の 3 本目。'
journal journal 2026-01-01 02 'tab: ses_b' 'description: 前の 2 本目。'
journal journal 2026-01-01 03 'pc: work' 'tab: ses_far' 'description: 別の機械。'
journal journal 2026-01-01 04 'tab: ses_c' 'description: 前の 1 本目。'
journal journal 2026-01-02 01 'pc: home' 'tab: ses_me' 'description: 自分。'
journal journal 2026-01-02 02 'tab: ses_d' 'description: 後の 1 本目。'
journal journal 2026-01-02 03 'tab: ses_e' 'description: 後の 2 本目。'
journal journal 2026-01-02 04 'tab: ses_fork' 'forked_from: ses_me' 'description: 後の fork。'
check "後の物は全部、前の物は直近の 2 本で、fork が先頭" \
    "$(run --tab ses_me --pc home | tail -n +3 | cut -d' ' -f2-3)" \
    "$(lines '[fork] 2026-01-02' '2026-01-02 session-03' '2026-01-02 session-02' '2026-01-01 session-04' '2026-01-01 session-02')"
new_root alone
journal journal 2026-01-01 01 'tab: ses_me' 'description: 自分だけ。'
check "ほかに journal が無ければ 0 本" "$(run --tab ses_me --pc home | tail -1)" \
    'journal_others: 0 本 (journal/2026-01-01/session-01.md より後の全部と、前の直近 2 本まで。自分の journal が 1 本だけなので)'

# --- 自分の journal が無い時 ---
new_root fresh
journal journal 2026-01-01 01 'pc: home' 'tab: ses_a' 'description: 一番古い。'
journal journal 2026-01-02 01 'pc: home' 'tab: ses_fork' 'forked_from: ses_new' 'description: 締めていないタブの fork。'
journal journal 2026-01-02 02 'tab: ses_b' 'description: pc の無い物。'
journal journal 2026-01-03 01 'pc: home' 'tab: ses_c' 'description: この機械の最新。'
journal journal 2026-01-04 01 'pc: work' 'tab: ses_far' 'description: 別の機械の最新。'
check "自分の物が無ければ、この機械の最新を全文にし、その前の 2 本を並べる" \
    "$(run --tab ses_nobody --pc home)" \
    "$(lines \
        'journal_full: journal/2026-01-03/session-01.md  (自分の journal が無いので階層の最新)' \
        'journal_others: 2 本 (journal/2026-01-03/session-01.md より前の物。自分の journal が無いので直近を出す)' \
        '- 2026-01-02 session-02 ses_b — pc の無い物 (journal/2026-01-02/session-02.md)' \
        '- 2026-01-02 session-01 ses_fork — 締めていないタブの fork (journal/2026-01-02/session-01.md)')"
check "前の 2 本の中でも、自分から分かれた fork が先頭" \
    "$(run --tab ses_new --pc home | sed -n 3p)" \
    '- [fork] 2026-01-02 session-01 ses_fork — 締めていないタブの fork (journal/2026-01-02/session-01.md)'
check "タブの id が無ければ、fork の印は付けない" \
    "$(run --pc home | grep -c '\[fork\]')" "0"
check "機械を替えれば、その機械の最新が全文になる" \
    "$(run --tab ses_nobody --pc work | head -1)" \
    'journal_full: journal/2026-01-04/session-01.md  (自分の journal が無いので階層の最新)'

# --- 新しさの順と、数えない file ---
new_root order
journal journal 2026-01-05 9 'description: 九。'
journal journal 2026-01-05 10 'description: 十。'
journal journal 2026-01-04 11 'description: 前の日。'
journal journal/_archive 2026-02-01 01 'description: 退避。'
journal journal drafts 01 'description: 日付でない folder。'
echo '{}' > "${ROOT}/journal/2026-01-05/session-12-auto-index.jsonl"
echo x > "${ROOT}/journal/2026-01-05/session-13-notes.md"
check "日付、次に番号の数の順で並べ、退避・日付でない folder・journal でない file は数えない" \
    "$(run --pc home)" \
    "$(lines \
        'journal_full: journal/2026-01-05/session-10.md  (自分の journal が無いので階層の最新)' \
        'journal_others: 2 本 (journal/2026-01-05/session-10.md より前の物。自分の journal が無いので直近を出す)' \
        '- 2026-01-05 session-9 - — 九 (journal/2026-01-05/session-9.md)' \
        '- 2026-01-04 session-11 - — 前の日 (journal/2026-01-04/session-11.md)')"

# --- description と欄の読み方 ---
new_root text
journal journal 2026-01-01 01 'tab: ses_me' 'description: 基準。'
journal journal 2026-01-02 01 'tab: {{締めの時の PWA_SID}}' 'forked_from: {{元のタブ}}' 'description: {{一文}}'
journal journal 2026-01-02 02 'tab: "ses_q"' "description: '引用の「止めて。」を受けた (理由。) 話。次の文。'"
journal journal 2026-01-02 03 'description: 句点の無い 1 行'
mkdir -p "${ROOT}/journal/2026-01-02"
echo '# 頭の無い journal' > "${ROOT}/journal/2026-01-02/session-04.md"
check "1 文目は括弧の中の句点で切らず、引用符を外し、雛形のままの欄と無い欄は無い物にする" \
    "$(run --tab ses_me --pc home | tail -n +3)" \
    "$(lines \
        '- 2026-01-02 session-04 - — (description 無し) (journal/2026-01-02/session-04.md)' \
        '- 2026-01-02 session-03 - — 句点の無い 1 行 (journal/2026-01-02/session-03.md)' \
        '- 2026-01-02 session-02 ses_q — 引用の「止めて。」を受けた (理由。) 話 (journal/2026-01-02/session-02.md)' \
        '- 2026-01-02 session-01 - — (description 無し) (journal/2026-01-02/session-01.md)')"

# --- 階層の folder ---
new_root tiers
journal journal 2026-01-01 01 'description: 根。'
journal tiers/見本/journal 2026-01-02 01 'description: 親。'
journal tiers/見本/tiers/子/tiers/孫/journal 2026-01-03 01 'description: 孫。'
mkdir -p "${ROOT}/tiers/空"
full_of() { run --pc home "$@" | head -1; }
check "normal は根の journal/" "$(full_of --tier normal)" \
    'journal_full: journal/2026-01-01/session-01.md  (自分の journal が無いので階層の最新)'
check "階層を渡さず環境にも無ければ normal" "$(full_of)" \
    'journal_full: journal/2026-01-01/session-01.md  (自分の journal が無いので階層の最新)'
check "project は <階層>/journal/ (下の段の物は数えない)" "$(run --pc home --tier tiers/見本 | head -2)" \
    "$(lines \
        'journal_full: tiers/見本/journal/2026-01-02/session-01.md  (自分の journal が無いので階層の最新)' \
        'journal_others: 0 本 (tiers/見本/journal/2026-01-02/session-01.md より前の物。自分の journal が無いので直近を出す)')"
check "AGENT_TIER の深い段も同じ形で決まる" \
    "$( (cd "${ROOT}" && env -u PWA_SID AGENT_TIER=tiers/見本/tiers/子/tiers/孫 "${PYTHON}" "${TOOL}" --pc home) | head -1)" \
    'journal_full: tiers/見本/tiers/子/tiers/孫/journal/2026-01-03/session-01.md  (自分の journal が無いので階層の最新)'
journal orgs/会社/journal 2026-01-04 01 'description: org。'
journal orgs/会社/projects/受託/subprojects/客/journal 2026-01-05 01 'description: org の下の subproject。'
check "org は <階層>/journal/ (下の段の物は数えない)" "$(full_of --tier orgs/会社)" \
    'journal_full: orgs/会社/journal/2026-01-04/session-01.md  (自分の journal が無いので階層の最新)'
check "org の下の subproject も <階層>/journal/" "$(full_of --tier orgs/会社/projects/受託/subprojects/客)" \
    'journal_full: orgs/会社/projects/受託/subprojects/客/journal/2026-01-05/session-01.md  (自分の journal が無いので階層の最新)'
check "journal の無い階層は - と 0 本" "$(run --pc home --tier tiers/空)" \
    "$(lines \
        'journal_full: -  (この階層・この機械の journal が無い)' \
        'journal_others: 0 本 (journal が無い)')"
(cd "${ROOT}" && "${PYTHON}" "${TOOL}" --pc home --tier tiers/無い > /dev/null 2>&1)
check "階層の folder が無ければ 2 で終わる" "$?" "2"
(cd "${T}" && "${PYTHON}" "${TOOL}" --pc home --tier normal > /dev/null 2>&1)
check "根でない folder (journal/ が無い) で打てば 2 で終わる" "$?" "2"
check "最後の行は所要時間" \
    "$( (cd "${ROOT}" && "${PYTHON}" "${TOOL}" --pc home --tier normal) | tail -1 | grep -cE '^elapsed: [0-9]+\.[0-9]s$')" "1"

# --- 機械の label (起動の検査と同じ表を、同じ名前で引く) ---
new_root label
journal journal 2026-01-01 01 'pc: home' 'description: 家。'
journal journal 2026-01-02 01 'pc: work' 'description: 会社。'
HOST="$(scutil --get LocalHostName 2>/dev/null || hostname -s)"
printf '# コメント\nother-host work\n%s home\n' "${HOST}" > "${ROOT}/.tooling/startup/pc-labels.txt"
check "--pc が無ければ pc-labels.txt の label で絞る" "$(run --tier normal | head -1)" \
    'journal_full: journal/2026-01-01/session-01.md  (自分の journal が無いので階層の最新)'
printf 'other-host home\n' > "${ROOT}/.tooling/startup/pc-labels.txt"
check "表に無い機械は絞らない" "$(run --tier normal | head -1)" \
    'journal_full: journal/2026-01-02/session-01.md  (自分の journal が無いので階層の最新)'
check "絞らない時は stderr に 1 行" \
    "$( (cd "${ROOT}" && "${PYTHON}" "${TOOL}" --tier normal 2>&1 >/dev/null) | grep -c '機械で絞らない')" "1"
rm -f "${ROOT}/.tooling/startup/pc-labels.txt"
check "表の無い根も絞らない" "$(run --tier normal | head -1)" \
    'journal_full: journal/2026-01-02/session-01.md  (自分の journal が無いので階層の最新)'

# --- 決めた事の束 (journal が 0 本・1 本・5 本) ---
# journal に節を足す: <根からの path> <本文の行>...
body() { local path="${ROOT}/$1"; shift; printf '%s\n' "$@" >> "${path}"; }
HEAD_TAIL='(全文の 1 本より前の直近 3 本の「決めた事」。新しい順)'
new_root words0
check "journal が 0 本なら、決めた事は 0 行で、言葉の台帳の行は出ない" "$(run_all --pc home | sed -n '$p')" \
    "decisions: 0 行 ${HEAD_TAIL}"
check "言葉の台帳を指す行は出ない" "$(run_all --pc home | grep -c '^operator_words:')" "0"
new_root words1
journal journal 2026-01-01 01 'tab: ses_me' 'description: 1 本だけ。'
body journal/2026-01-01/session-01.md '## 決めた事' '- 全文の 1 本の決め'
check "journal が 1 本なら、全文の 1 本の決めた事は束に入れない" "$(run_words --tab ses_me --pc home)" \
    "decisions: 0 行 ${HEAD_TAIL}"
new_root words5
for day in 01 02 03 04 05; do
    journal journal "2026-01-${day}" 01 'tab: ses_other' 'description: 話。'
done
journal journal 2026-01-04 02 'pc: work' 'description: 別の機械。'
body journal/2026-01-01/session-01.md '## 決めた事' '- 4 つ前の決め'
body journal/2026-01-02/session-01.md '## 決まった設計と決めた事 (何を・何のために・どの発話から・どこに)' '- 3 つ前の決め (新しい見出し)' '' '## 別の節' '- 決めた事でない'
body journal/2026-01-03/session-01.md '## 決めた事だけではない節' '- 拾わない'
body journal/2026-01-04/session-01.md '## 決めた事 (今回)' '- 1 つ前の決め' '  - 下の段' '-' '### 内訳' '2 行目'
body journal/2026-01-04/session-02.md '## 決めた事' '- 別の機械の決め'
body journal/2026-01-05/session-01.md '## 決めた事' '- 全文の 1 本の決め'
check "直近 3 本の節の行を、日付と番号つきで新しい順に出す (全文の 1 本・4 本目・別の機械・ほかの節は入れない)" \
    "$(run_words --pc home)" \
    "$(lines "decisions: 5 行 ${HEAD_TAIL}" \
        '- 2026-01-04 session-01: 1 つ前の決め' \
        '- 2026-01-04 session-01: 下の段' \
        '- 2026-01-04 session-01: ### 内訳' \
        '- 2026-01-04 session-01: 2 行目' \
        '- 2026-01-02 session-01: 3 つ前の決め (新しい見出し)')"
new_root wordscap
journal journal 2026-01-01 01 'description: 古い。'
journal journal 2026-01-02 01 'description: 新しい。'
journal journal 2026-01-03 01 'description: 全文。'
body journal/2026-01-01/session-01.md '## 決めた事' '- 古い 1' '- 古い 2'
body journal/2026-01-02/session-01.md '## 決めた事'
for n in $(seq 1 39); do body journal/2026-01-02/session-01.md "- 新しい ${n}"; done
check "40 行を超える分は古い方から省き、数を言う" "$(run_words --pc home | sed -n '1p;$p')" \
    "$(lines 'decisions: 40 行 (全文の 1 本より前の直近 3 本の「決めた事」。新しい順。古い方の 1 行は省いた)' \
        '- 2026-01-01 session-01: 古い 1')"

new_root wordslong
journal journal 2026-01-01 01 'description: 古い。'
journal journal 2026-01-02 01 'description: 全文。'
LONG_200="$(printf 'あ%.0s' $(seq 1 200))"
body journal/2026-01-01/session-01.md '## 決めた事' "- ${LONG_200}" "- ${LONG_200}い"
check "決めた事の 1 行は 200 字までにし、切った行だけ末尾に … を付ける" "$(run_words --pc home | sed -n '2,3p')" \
    "$(lines "- 2026-01-01 session-01: ${LONG_200}" "- 2026-01-01 session-01: ${LONG_200}…")"

# --- 段の log.md が journal より新しい時 (締めは log.md に 1 件を書き、session-NN.md を書かない) ---
# log.md に 1 件足す: <根からの path> <日付> <回 (空なら回の行を書かない)>
log_entry() {
    local path="${ROOT}/$1"
    mkdir -p "$(dirname "${path}")"
    { echo "## $2 09:00"; [ -n "$3" ] && echo "- 回: $3"; echo '- 起きた事: 何か'; } >> "${path}"
}
LOG_SKIPPED=(
    'journal_others: 0 本 (段の log.md が新しいので出さない)'
    'decisions: 0 行 (段の log.md が新しいので出さない)')
new_root lognew
journal journal 2026-01-01 01 'tab: ses_me' 'description: 古い。'
journal journal 2026-01-02 01 'tab: ses_me' 'description: 全文だった物。'
body journal/2026-01-01/session-01.md '## 決めた事' '- 古い決め'
log_entry log.md 2026-01-02 01
log_entry log.md 2026-01-03 04
check "log.md の最後の 1 件が journal より新しい時は、全文の印を - にして理由を書き、一覧と決めた事を 0 にする" \
    "$(run_all --tab ses_me --pc home)" \
    "$(lines 'journal_full: -  (段の log.md の最後の 1 件 (2026-01-03 回 04) が journal より新しいので読まない)' "${LOG_SKIPPED[@]}")"
new_root logequal
journal journal 2026-01-02 01 'tab: ses_me' 'description: 同じ回。'
log_entry log.md 2026-01-02 01
check "同じ日で回も同じなら log.md を新しいと数える" \
    "$(run_all --tab ses_me --pc home | head -1)" \
    'journal_full: -  (段の log.md の最後の 1 件 (2026-01-02 回 01) が journal より新しいので読まない)'

new_root logsameday
journal journal 2026-01-02 03 'tab: ses_me' 'description: その日の 3 本目。'
log_entry log.md 2026-01-02 ''
check "回の無い 1 件は日付だけで比べ、同じ日なら log.md を新しいと数える (理由は日付だけ)" \
    "$(run_all --tab ses_me --pc home)" \
    "$(lines 'journal_full: -  (段の log.md の最後の 1 件 (2026-01-02) が journal より新しいので読まない)' "${LOG_SKIPPED[@]}")"

new_root logolder
journal journal 2026-01-03 01 'tab: ses_me' 'description: 新しい。'
journal journal 2026-01-01 01 'tab: ses_me' 'description: 古い。'
log_entry log.md 2026-01-03 00
check "journal の方が新しい時は、今の選び方のまま (同じ日で log.md の回が小さい)" \
    "$(run --tab ses_me --pc home | head -1)" \
    'journal_full: journal/2026-01-03/session-01.md  (自分のタブの最新)'
check "journal の方が新しい時は、決めた事の束も今のまま" \
    "$(run_words --pc home | head -1)" "decisions: 0 行 ${HEAD_TAIL}"

new_root lognone
journal journal 2026-01-01 01 'tab: ses_me' 'description: 古い。'
check "log.md が無い時は、今の選び方のまま" \
    "$(run --tab ses_me --pc home | head -1)" \
    'journal_full: journal/2026-01-01/session-01.md  (自分のタブの最新)'
printf '# log\n\n見出しの無い本文だけ\n' > "${ROOT}/log.md"
check "log.md に 1 件も無い時も、今の選び方のまま" \
    "$(run --tab ses_me --pc home | head -1)" \
    'journal_full: journal/2026-01-01/session-01.md  (自分のタブの最新)'

new_root logtier
mkdir -p "${ROOT}/tiers/a"
journal tiers/a/journal 2026-01-01 01 'tab: ses_me' 'description: 古い。'
log_entry tiers/a/log.md 2026-01-02 02
check "段の log.md は <階層>/log.md を読む (根の log.md は見ない)" \
    "$(run_all --tier tiers/a --tab ses_me --pc home)" \
    "$(lines 'journal_full: -  (段の log.md の最後の 1 件 (2026-01-02 回 02) が journal より新しいので読まない)' "${LOG_SKIPPED[@]}")"
log_entry log.md 2026-02-01 09
check "階層を打つ時、根の log.md は比べない" \
    "$(run --tier tiers/a --tab ses_me --pc home | head -1)" \
    'journal_full: -  (段の log.md の最後の 1 件 (2026-01-02 回 02) が journal より新しいので読まない)'

echo "test-journal-index: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
