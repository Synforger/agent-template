#!/bin/bash
# .tooling/startup/ticket_stays.py の test。 作り物の `tabs` (= PATH の先頭の folder) で、 票が 0 枚なら none、
# 数が在れば合計と code ごとの数を数の多い順 (同じ数は名前順) に並べ、 命令が無い・終了コードが 0 でない・JSON が壊れている・
# `ok` が偽・`stays` が無い時は 0 や none で埋めず UNKNOWN になる事を確かめる。
#
#   bash .tooling/tests/test-ticket-stays.sh
set -uo pipefail

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/startup/ticket_stays.py"
PYTHON="$(command -v python3)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0
FAKE_BIN="${T}/bin"
mkdir -p "${FAKE_BIN}"

# 作り物の tabs: `ticket stays --json` に <終了コード> と <標準出力の file> を返す
fake_tabs() { # <終了コード> <答えの本文>
    printf '%s' "$2" > "${T}/answer"
    printf '#!/bin/bash\n[ "$*" = "ticket stays --json" ] || exit 64\ncat "%s"\nexit %s\n' "${T}/answer" "$1" > "${FAKE_BIN}/tabs"
    chmod +x "${FAKE_BIN}/tabs"
}

check() { # <名前> <期待の行 (= 全文)> [<PATH>]
    local out
    out="$(env -i PATH="${3:-${FAKE_BIN}:/usr/bin:/bin}" "${PYTHON}" "${CHECK}")"
    if [ "${out}" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s\n  got:  %s\n  want: %s\n' "$1" "${out}" "$2"; fi
}

fake_tabs 0 '{"ok": true, "stays": {}, "judged_at": null}'
check "票が 0 枚" 'ticket_stays: none'

fake_tabs 0 '{"ok": true, "stays": {"opener_removed": ["a-1"], "outside_boundary": ["a-2", "a-3", "a-4"]}, "judged_at": 1}'
check "数の多い code から並べる" 'ticket_stays: 4 (outside_boundary 3, opener_removed 1)'

fake_tabs 0 '{"ok": true, "stays": {"zeta": ["a"], "alpha": ["b"], "empty": []}, "judged_at": 1}'
check "同じ数は名前順で、 空の code は出さない" 'ticket_stays: 2 (alpha 1, zeta 1)'

fake_tabs 0 '{"ok": true, "stays": {"empty": []}, "judged_at": 1}'
check "空の code だけなら none" 'ticket_stays: none'

fake_tabs 1 ''
check "backend が答えない (終了コード 1)" 'ticket_stays: UNKNOWN (tabs ticket stays exited 1)'

fake_tabs 0 'not json'
check "JSON が壊れている" 'ticket_stays: UNKNOWN (the answer is not JSON)'

fake_tabs 0 '{"ok": false, "error": "x"}'
check "ok が偽" 'ticket_stays: UNKNOWN (the answer has no stays map)'

fake_tabs 0 '{"ok": true, "stays": ["a"]}'
check "stays が map でない" 'ticket_stays: UNKNOWN (the answer has no stays map)'

fake_tabs 0 '{"ok": true, "stays": {"outside_boundary": "a"}}'
check "code の値が並びでない" 'ticket_stays: UNKNOWN (the answer has no stays map)'

fake_tabs 0 '[1]'
check "答えが object でない" 'ticket_stays: UNKNOWN (the answer has no stays map)'

check "tabs が無い" "ticket_stays: UNKNOWN (the client's tabs command is not on this machine)" "/usr/bin:/bin"

echo "ticket-stays: pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
