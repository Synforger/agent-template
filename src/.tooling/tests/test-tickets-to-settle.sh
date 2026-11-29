#!/bin/bash
# .tooling/startup/tickets_to_settle.py と lib/ticket_settle.py の試験。 作り物の tabs が答える票の並びから、
# 期限切れと操作者を待って動いていない物だけが、 期限切れを先にして 1 行に出るかを確かめる。
#
#   bash .tooling/tests/test-tickets-to-settle.sh
set -u
ENTRY="$(cd "$(dirname "$0")/.." && pwd)/startup/tickets_to_settle.py"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
pass=0
fail=0

check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
answer() { # <tabs ticket mine --json の答え> : 作り物の tabs を置く
    printf '%s\n' "$1" > "${WORK}/answer.json"
    printf '#!/bin/bash\ncat "%s"\n' "${WORK}/answer.json" > "${WORK}/tabs"
    chmod +x "${WORK}/tabs"
}
run() { TICKETS_TABS="${WORK}/tabs" python3 "${ENTRY}"; }

answer '{"ok": true, "tickets": [
  {"id": "t-open", "status": "open", "marks": [], "due": null, "last_at": "2026-11-28T10:00:00+00:00"},
  {"id": "t-hold", "status": "waiting", "marks": ["waiting_stale"], "due": null, "last_at": "2026-11-20T10:00:00+00:00"},
  {"id": "t-asked", "status": "waiting-operator", "marks": ["waiting_stale"], "due": null, "last_at": "2026-11-20T10:00:00+00:00"},
  {"id": "t-late", "status": "waiting", "marks": ["overdue", "waiting_stale"], "due": "2026-11-24", "last_at": "2026-11-21T10:00:00+00:00"}]}'
out="$(run)"
check "期限切れと動いていない操作者待ちの 2 枚を数える" grep -q '^tickets_to_settle: 2 (' <<< "${out}"
check "期限切れを先に並べる" grep -q '^tickets_to_settle: 2 (t-late overdue since 2026-11-24, t-asked waits for the operator, ' <<< "${out}"
check "操作者待ちは動いていない日数を添える" grep -q 't-asked waits for the operator, [0-9][0-9]* days unmoved)$' <<< "${out}"
check "タブどうしの待ちは、 動いていなくても数えない" bash -c '! grep -q t-hold <<< "$1"' _ "${out}"
check "動いている票は数えない" bash -c '! grep -q t-open <<< "$1"' _ "${out}"

answer '{"ok": true, "tickets": [{"id": "t-open", "status": "open", "marks": [], "due": null, "last_at": null}]}'
check "片付ける票が無ければ 0" [ "$(run)" = "tickets_to_settle: 0" ]

answer '{"ok": true, "tickets": []}'
check "票を持たなければ 0" [ "$(run)" = "tickets_to_settle: 0" ]

answer 'not json'
check "読めない答えは UNKNOWN" [ "$(run)" = "tickets_to_settle: UNKNOWN" ]

check "tabs の命令が無いタブでは何も出さない" [ -z "$(TICKETS_TABS="${WORK}/no-such-tabs" python3 "${ENTRY}")" ]

echo "test-tickets-to-settle: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
