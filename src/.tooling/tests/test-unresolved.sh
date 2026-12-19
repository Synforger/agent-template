#!/bin/bash
# test-unresolved.sh - unresolved.py が、 反応の決まりに当たった行の鍵を起動ごとに貯め、 2 回以上続いた鍵だけを名指し、
# 印 (`operator`・`state`) のある決まりにだけ当たる行は数えず、 Deck の行に結んだ鍵は行が閉じるまで結んだ 1 行にし、 機械と階層を混ぜない事を、
# 作り物の検査の出力と作り物の `tabs` で確かめる。
# 記録は一時の folder (= AGENT_PLATFORM_ROOT) に向け、 本物の器の state/ には書かない。
#   bash .tooling/tests/test-unresolved.sh
set -u
TOOL="$(cd "$(dirname "$0")/.." && pwd)/startup/unresolved.py"
W="$(mktemp -d)"
trap 'rm -rf "${W}"' EXIT
export AGENT_PLATFORM_ROOT="${W}/platform"
export UNRESOLVED_MACHINE="machine-a"
ROOT="${W}/agent"
mkdir -p "${ROOT}" "${W}/bin"
RECORD="${AGENT_PLATFORM_ROOT}/state/startup-unresolved/agent"
pass=0
fail=0
check() { # <説明> <コマンド...>
    local what="$1"; shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what} (out='${out:-}')"; fi
}
has() { grep -qxF -- "$1" <<< "${out}"; }
lacks() { ! grep -qF -- "$1" <<< "${out}"; }

# 作り物の `tabs`: `deck show <番号> [--book B] --json` に FAKE_ROW_STATE の状態で答える (= 空なら失敗する)
cat > "${W}/bin/tabs" <<'SH'
#!/bin/bash
[ "$1 $2" = "deck show" ] && [ -n "${FAKE_ROW_STATE:-}" ] || exit 1
echo "{\"ok\": true, \"item\": {\"id\": $3, \"state\": \"${FAKE_ROW_STATE}\"}}"
SH
chmod +x "${W}/bin/tabs"
# python3 only, as a link in a folder of its own: the real folder of python3 may hold a link to the client's `tabs`, which would make
# "without tabs" reach the real Deck
mkdir -p "${W}/pybin"
ln -s "$(command -v python3)" "${W}/pybin/python3"
BASE_PATH="${W}/pybin:/usr/bin:/bin"
export PATH="${W}/bin:${BASE_PATH}"

# start <日時> <検査の行>...: 検査の出力を 1 回分書き、 その起動を記録して出た行を out に入れる
start() {
    local when="$1"; shift
    printf '%s\n' "$@" > "${W}/status"
    out="$(UNRESOLVED_NOW="${when}" python3 "${TOOL}" record "${W}/status" --root "${ROOT}")"
}
RED_REMOTE="remote_sync: BEHIND 2 commit(s) vs origin/main (ahead 0) — everything read so far is stale"
RED_DOCS="docs-check: FAIL: 1"
OK_REMOTE="remote_sync: up to date with origin/main (ahead 0)"
RED_TOOL="tool_actions(some tool): RED develop"
OTHERS="others: unchecked_repos 1 (owner normal)"
TIER_FAIL="tier_check: tiers/p/check.sh failed (exit 1: ledger mismatch)"

export AGENT_TIER=tiers/p

# --- 1 回だけの鍵は出ない / 2 回続くと名指す ---
start 2026-12-05T09:00 "${RED_REMOTE}" "${RED_DOCS}" "${OTHERS}" "  fail: docs-check: detail line"
check "最初の起動は何も出さない" [ -z "${out}" ]
start 2026-12-06T09:00 "${RED_REMOTE}" "${OK_REMOTE}" "${OTHERS}" "${RED_TOOL}" "${TIER_FAIL}"
check "2 回続いた鍵は回数と最初の日で名指す" has "unresolved: remote_sync 2 回の起動で続く (最初 12-05)"
check "1 回だけ当たった鍵 (docs-check・tool_actions・tier_check) は出ない" \
    bash -c '! grep -q "docs-check\|tool_actions\|tier_check" <<< "$1"' _ "${out}"
check "others: の行は 2 回続いても数えない" lacks "others"
check "字下げの詳細の行は数えない" lacks "fail"
start 2026-12-07T09:00 "${RED_REMOTE}" "${RED_TOOL}" "${TIER_FAIL}"
check "3 回続けば 3 回" has "unresolved: remote_sync 3 回の起動で続く (最初 12-05)"
check "括弧つきの鍵は括弧まで鍵" has "unresolved: tool_actions(some tool) 2 回の起動で続く (最初 12-06)"
check "失敗した階層の確かめは続けば名指す" has "unresolved: tier_check 2 回の起動で続く (最初 12-06)"
check "起動 1 回につき 1 行で貯める" [ "$(wc -l < "${RECORD}/machine-a/tiers--p.jsonl")" -eq 3 ]

# --- 場所 (`--place`): 締めの記録は起動の記録と別の file で、 回の数え方の語は「締め」、 その場所の節の決まりにだけ当たる行を数える ---
close_start() { # <日時> <検査の行>...
    local when="$1"; shift
    printf '%s\n' "$@" > "${W}/status"
    out="$(UNRESOLVED_NOW="${when}" python3 "${TOOL}" record "${W}/status" --root "${ROOT}" --place close)"
}
ORPHANS="pages_orphans: 2 (雛形だけ 2: ses_a ses_b)"
AGENT_TIER=tiers/c close_start 2026-12-05T09:00 "${ORPHANS}" "${RED_REMOTE}"
AGENT_TIER=tiers/c close_start 2026-12-06T09:00 "${ORPHANS}" "${RED_REMOTE}"
check "締めの記録は「締め」で数える" has "unresolved: pages_orphans 2 回の締めで続く (最初 12-05)"
check "起動の節にだけ在る決まりの行 (remote_sync) は締めの記録に数えない" lacks "remote_sync"
check "締めの記録は起動の記録と別の file" [ -f "${RECORD}/machine-a/tiers--c.close.jsonl" ] && [ ! -f "${RECORD}/machine-a/tiers--c.jsonl" ]

# --- 操作者の手を待つ印 (= 決まりの 3 つ目の欄 `operator`) の決まりにだけ当たる行は数えない ---
OP_WAIT="operator_deck: 2 (oldest home-x, 3h)"
OP_OFF="agent_guard: OFF (the operator switched it off)"
OP_UNKNOWN="operator_deck: UNKNOWN (not counted, no answer from: other)"
AGENT_TIER=tiers/op start 2026-12-05T09:00 "${OP_WAIT}" "${OP_OFF}"
AGENT_TIER=tiers/op start 2026-12-06T09:00 "${OP_WAIT}" "${OP_OFF}"
check "印の決まりにだけ当たる行は 2 回続いても出ない" [ -z "${out}" ]
AGENT_TIER=tiers/op start 2026-12-07T09:00 "${OP_UNKNOWN}"
AGENT_TIER=tiers/op start 2026-12-08T09:00 "${OP_UNKNOWN}"
check "印の無い決まりに当たる同じ頭の行は続けば出る" has "unresolved: operator_deck 2 回の起動で続く (最初 12-07)"

# --- 今の機械の状態の写しの印 (= `state`) の決まりにだけ当たる負荷の行は数えない ---
LOAD_NARROW="load: WARN narrow 1m=19.5 cores=8 tab_load=0.9 outside=3.0 heavy_bundles=0"
LOAD_STOP="load: WARN stop 1m=30.0 cores=8 tab_load=0.9 outside=9.0 heavy_bundles=0"
AGENT_TIER=tiers/st start 2026-12-05T09:00 "${LOAD_NARROW}"
AGENT_TIER=tiers/st start 2026-12-06T09:00 "${LOAD_STOP}"
check "線の上の負荷の行は 2 回続いても出ない" [ -z "${out}" ]
# 同じ load の頭でも、 印の無い決まりに当たる行 (長い束・2 つの UNKNOWN) は続けば出る
number=0
for line in "load: WARN narrow 1m=19.5 cores=8 heavy_bundles=1 long>30m (ses_a)" \
    "load: UNKNOWN (the load watch wrote no fresh state) 1m=3.0 cores=8" \
    "load: UNKNOWN (the answer has no machine_load part with a state; an older client)"; do
    number=$((number + 1))
    AGENT_TIER="tiers/load${number}" start 2026-12-05T09:00 "${line}"
    AGENT_TIER="tiers/load${number}" start 2026-12-06T09:00 "${line}"
    check "印の無い負荷の決まりに当たる行は続けば出る: ${line}" has "unresolved: load 2 回の起動で続く (最初 12-05)"
done
# 印として読むのは operator と state だけで、 ほかの語の 3 つ目の欄は正規表現の続き
out="$(python3 -c 'import sys
sys.path.insert(0, sys.argv[1])
from action_policy import load_policy
for entry in load_policy("@ a: | w | operator\n@ b: | x | state\n@ c: | y\n@ d: | z | later\n"):
    print(f"{entry.prefix} [{entry.pattern.pattern}] [{entry.mark}]")' "$(dirname "${TOOL}")")"
check "operator の欄は印" has "a: [w] [operator]"
check "state の欄は印" has "b: [x] [state]"
check "欄の無い行は印なし" has "c: [y] []"
check "ほかの語の欄は印にせず、 正規表現の続きに読む" has "d: [z | later] []"

# --- 途切れたら数え直す ---
start 2026-12-08T09:00 "${OK_REMOTE}" "${RED_TOOL}"
check "当たらなかった鍵は出ない" lacks "remote_sync"
start 2026-12-09T09:00 "${RED_REMOTE}" "${RED_TOOL}"
check "途切れた後の 1 回目は出ない" lacks "remote_sync"
check "途切れない鍵は数え続ける" has "unresolved: tool_actions(some tool) 4 回の起動で続く (最初 12-06)"

# --- Deck の行に結ぶ ---
out="$(python3 "${TOOL}" route "tool_actions(some tool)" personal#1 --root "${ROOT}")"
check "route は結んだ事を 1 行で言う" has "unresolved: tool_actions(some tool) routed personal#1 (tier tiers/p)"
FAKE_ROW_STATE=doing start 2026-12-10T09:00 "${RED_TOOL}"
check "動いている行に結んだ鍵は行の id と状態の 1 行だけ" bash -c '[ "$1" = "unresolved: tool_actions(some tool) routed personal#1 (doing)" ]' _ "${out}"
FAKE_ROW_STATE=waiting start 2026-12-11T09:00 "${RED_TOOL}"
check "待ちの行も閉じていない行" has "unresolved: tool_actions(some tool) routed personal#1 (waiting)"
start 2026-12-12T09:00 "${RED_TOOL}"
check "行の状態が読めない時は state unknown" has "unresolved: tool_actions(some tool) routed personal#1 (state unknown)"
PATH="${BASE_PATH}" start 2026-12-13T09:00 "${RED_TOOL}"
check "tabs の命令が無い時も state unknown" has "unresolved: tool_actions(some tool) routed personal#1 (state unknown)"
FAKE_ROW_STATE=done start 2026-12-14T09:00 "${RED_TOOL}"
check "済の行の後も当たり続ければ普通の行に戻る" has "unresolved: tool_actions(some tool) 9 回の起動で続く (最初 12-06)"

# --- 階層と機械は混ざらない ---
AGENT_TIER=tiers/q start 2026-12-14T10:00 "${RED_TOOL}"
check "別の階層の記録は数えない" [ -z "${out}" ]
UNRESOLVED_MACHINE=machine-b start 2026-12-14T10:00 "${RED_TOOL}"
check "別の機械の記録は数えない" [ -z "${out}" ]
AGENT_TIER= start 2026-12-14T10:00 "${RED_TOOL}"
check "階層が無ければ normal に貯める" [ -f "${RECORD}/machine-a/normal.jsonl" ]

# --- 直近 20 回だけ残す ---
for day in 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
    start "2026-12-${day}T09:00" "${RED_TOOL}"
done
check "記録は直近 20 回" [ "$(wc -l < "${RECORD}/machine-a/tiers--p.jsonl")" -eq 20 ]
FAKE_ROW_STATE=done start 2026-12-31T09:00 "${RED_TOOL}"
check "20 回を超えて続く鍵の最初は残った一番古い起動" has "unresolved: tool_actions(some tool) 20 回の起動で続く (最初 12-12)"

# --- 記録が書けない時は 1 行で言い、 起動は止めない ---
rm -rf "${RECORD}/machine-c" && mkdir -p "${RECORD}" && : > "${RECORD}/machine-c"
UNRESOLVED_MACHINE=machine-c start 2026-12-31T10:00 "${RED_TOOL}"
check "書けない時は UNKNOWN の 1 行" grep -q "^unresolved: UNKNOWN (" <<< "${out}"
check "書けない時も終了コードは 0" env UNRESOLVED_MACHINE=machine-c python3 "${TOOL}" record "${W}/status" --root "${ROOT}" > /dev/null

# --- 本物の器に書かない ---
check "試験の記録は一時の folder にだけ在る" [ -d "${RECORD}/machine-a" ]

echo "test-unresolved: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
