#!/bin/bash
# .tooling/startup/deck_lines.py と lib/deck_settle.py・lib/operator_deck.py の試験。 作り物の tabs が答える Deck の行の並びから、
# 持つ行の内訳 (`deck:`)・今日片付ける行 (`deck_to_settle:`)・操作者が担当の行 (`operator_deck:`) が、 決めた形の 3 行に出るかを確かめる。
#
#   bash .tooling/tests/test-deck-lines.sh
set -u
ENTRY="$(cd "$(dirname "$0")/.." && pwd)/startup/deck_lines.py"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
pass=0
fail=0

check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
tabs_answers() { # <deck mine の答え> <deck list の答え> : 作り物の tabs を置く (第 2 語が mine か list かで答えを分ける)
    printf '%s\n' "$1" > "${WORK}/mine.json"
    printf '%s\n' "$2" > "${WORK}/list.json"
    printf '#!/bin/bash\n[ "$2" = mine ] && cat "%s" || cat "%s"\n' "${WORK}/mine.json" "${WORK}/list.json" > "${WORK}/tabs"
    chmod +x "${WORK}/tabs"
}
run() { DECK_TABS="${WORK}/tabs" OPERATOR_DECK_TABS="${WORK}/tabs" python3 "${ENTRY}"; }

EMPTY='{"ok": true, "items": []}'
MINE='{"ok": true, "items": [
  {"id": 1, "book": "personal", "state": "doing", "marks": [], "due": null, "deadline": null, "updated_at": "2026-11-28T10:00:00+00:00"},
  {"id": 2, "book": "personal", "state": "waiting", "marks": ["wait_stale"], "due": null, "deadline": null, "updated_at": "2026-11-20T10:00:00+00:00"},
  {"id": 3, "book": "personal", "state": "todo", "marks": ["due_passed"], "due": "2026-11-26", "deadline": null, "updated_at": "2026-11-21T10:00:00+00:00"},
  {"id": 4, "book": "personal", "state": "doing", "marks": ["overdue", "due_passed"], "due": "2026-11-20", "deadline": "2026-11-24", "updated_at": "2026-11-21T10:00:00+00:00"},
  {"id": 5, "book": "personal", "state": "todo", "marks": [], "due": null, "deadline": null, "updated_at": "2026-11-21T10:00:00+00:00"},
  {"id": 6, "book": "personal", "state": "done", "marks": ["overdue"], "due": null, "deadline": "2026-11-01", "updated_at": "2026-11-02T10:00:00+00:00"}]}'
OPERATOR='{"ok": true, "items": [
  {"id": 8, "book": "personal", "state": "todo", "counterpart_tab": "ses_new", "created_at": "2026-12-01T10:00:00+00:00"},
  {"id": 7, "book": "personal", "state": "todo", "counterpart_tab": "ses_old", "created_at": "2026-11-01T10:00:00+00:00"}]}'

tabs_answers "${MINE}" "${OPERATOR}"
out="$(run)"
check "持つ行は済を除いて状態ごとに数える" grep -qx 'deck: 5 (doing 2, waiting 1, todo 2)' <<< "${out}"
check "期限切れを先に、 期限の過ぎた行、 待ちの行の順に並べる" grep -q '^deck_to_settle: 3 (personal#4 overdue since 2026-11-24, personal#3 due passed 2026-11-26, personal#2 waits, [0-9][0-9]* days unmoved)$' <<< "${out}"
check "動いている行と印の無い行と済の行は片付ける所に数えない" bash -c '! grep "deck_to_settle" <<< "$1" | grep -qE "#1|#5|#6"' _ "${out}"
check "操作者が担当の行は数と一番古い行を出す" grep -qE '^operator_deck: 2 \(一番古い personal#7・ses_old・[0-9]+ 時間 [0-9]+ 分\)$' <<< "${out}"

tabs_answers "${EMPTY}" "${EMPTY}"
out="$(run)"
check "持つ行が無ければ 0" grep -qx 'deck: 0' <<< "${out}"
check "片付ける行が無ければ 0" grep -qx 'deck_to_settle: 0' <<< "${out}"
check "操作者が担当の行が無ければ 0" grep -qx 'operator_deck: 0' <<< "${out}"

tabs_answers 'not json' 'not json'
out="$(run)"
check "読めない答えの持つ行は UNKNOWN" grep -qx 'deck: UNKNOWN' <<< "${out}"
check "読めない答えの片付ける行は UNKNOWN" grep -qx 'deck_to_settle: UNKNOWN' <<< "${out}"
check "読めない答えの 操作者の行は UNKNOWN と理由" grep -q '^operator_deck: UNKNOWN (not read: ' <<< "${out}"

tabs_answers "${MINE}" "${OPERATOR}"
out="$(DECK_TABS="${WORK}/tabs" OPERATOR_DECK_TABS="${WORK}/tabs" python3 "${ENTRY}" --only operator_deck)"
check "--only operator_deck は操作者が担当の行だけ" bash -c '[ "$(grep -c . <<< "$1")" = 1 ] && grep -q "^operator_deck: 2 " <<< "$1"' _ "${out}"
out="$(DECK_TABS="${WORK}/tabs" OPERATOR_DECK_TABS="${WORK}/no-such-tabs" python3 "${ENTRY}" --only deck deck_to_settle)"
check "--only deck deck_to_settle は持つ行の 2 行だけで、 操作者の行は訊かない" bash -c '[ "$(grep -c . <<< "$1")" = 2 ] && grep -q "^deck: 5" <<< "$1" && grep -q "^deck_to_settle: 3" <<< "$1"' _ "${out}"

check "tabs の命令が無いタブでは何も出さない" [ -z "$(DECK_TABS="${WORK}/no-such-tabs" OPERATOR_DECK_TABS="${WORK}/no-such-tabs" python3 "${ENTRY}")" ]
# OS の folder の `tabs` (= macOS の端末のタブ幅の命令) は client の `tabs` ではないので、 それだけの PATH でも何も出さない
PYTHON="$(command -v python3)"
check "OS の folder の tabs だけの PATH では何も出さない" [ -z "$(env -u DECK_TABS -u OPERATOR_DECK_TABS PATH=/usr/bin:/bin:/usr/sbin:/sbin "${PYTHON}" "${ENTRY}")" ]

echo "test-deck-lines: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
