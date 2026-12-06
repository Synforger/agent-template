#!/bin/bash
# .tooling/startup/client_capacity.py の test。 作り物の `GET /capacity` の答え (= 環境変数 CLIENT_CAPACITY_JSON の file) で、
# 2 つの鍵が空なら 2 行とも none、 1 件ずつなら 2 行とも WARN (形まで)、 鍵が無い・壊れた答え・読めない file なら UNKNOWN、
# `tabs` の命令が無い機械 (= 答えの file も無い) では何も出ない事を確かめる。
#
#   bash .tooling/tests/test-client-capacity.sh
set -uo pipefail

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/startup/client_capacity.py"
PYTHON="$(command -v python3)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0
ANSWER="${T}/answer.json"
FAKE_BIN="${T}/bin"
mkdir -p "${FAKE_BIN}"
NL=$'\n'
WARN_NOTE="one login; the usage is one account's, a fallback gains nothing"
NO_SAME="same_login: UNKNOWN (the answer has no same_login list)"
NO_COMPACTED="compacted_first: UNKNOWN (the answer has no compacted_first list; an older client)"
NOT_READ="the capacity answer could not be read"

expect() { # <名前> <出力> <期待の出力 (= 全行)>
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s\n  got: %s\n' "$1" "${2//$'\n'/ | }"; fi
}

# 作り物の答えの file を渡して流す
check() { # <名前> <期待の出力 (= 全行)>
    expect "$1" "$(CLIENT_CAPACITY_JSON="${ANSWER}" "${PYTHON}" "${CHECK}")" "$2"
}

# `tabs` の身代わりだけを PATH に置いて流す (= 答えの file は渡さない)
check_tabs() { # <名前> <PATH> <期待の出力>
    expect "$1" "$(env -u CLIENT_CAPACITY_JSON PATH="$2" "${PYTHON}" "${CHECK}")" "$3"
}

echo '{"same_login": [], "compacted_first": []}' > "${ANSWER}"
check "2 つとも空" "same_login: none${NL}compacted_first: none (7d)"

cat > "${ANSWER}" <<'JSON'
{"same_login": [["personal", "work"]],
 "compacted_first": [
   {"at": "2026-12-06T10:00:00+00:00", "session": "ses_a", "uuid": "u-1", "pre_tokens": 367000, "line_pct": 50, "asks": 0},
   {"at": "2026-12-05T10:00:00+00:00", "session": "ses_b", "uuid": "u-2", "pre_tokens": null, "line_pct": null, "asks": 1}]}
JSON
check "1 件ずつ" "same_login: WARN personal=work (${WARN_NOTE})${NL}compacted_first: WARN 2 in 7d (latest 2026-12-06T10:00 ses_a pre_tokens=367000 line 50%)"

echo '{"same_login": [["a", "b"], ["c", "d"]], "compacted_first": []}' > "${ANSWER}"
check "組が複数" "same_login: WARN a=b; c=d (${WARN_NOTE})${NL}compacted_first: none (7d)"

echo '{"machine": "company"}' > "${ANSWER}"
check "鍵が無い (古い client)" "${NO_SAME}${NL}${NO_COMPACTED}"

echo '{"same_login": [], "machine": "company"}' > "${ANSWER}"
check "片方の鍵だけ無い" "same_login: none${NL}${NO_COMPACTED}"

echo 'not json {' > "${ANSWER}"
check "壊れた JSON" "same_login: UNKNOWN (the answer is not a JSON object)${NL}compacted_first: UNKNOWN (the answer is not a JSON object)"

rm -f "${ANSWER}"
check "答えの file が読めない" "same_login: UNKNOWN (${NOT_READ}: FileNotFoundError)${NL}compacted_first: UNKNOWN (${NOT_READ}: FileNotFoundError)"

# `tabs` の身代わり: 答える時と、 失敗で終わる時
printf '#!/bin/bash\necho '"'"'{"same_login": [], "compacted_first": []}'"'"'\n' > "${FAKE_BIN}/tabs"
chmod +x "${FAKE_BIN}/tabs"
check_tabs "tabs が答える" "${FAKE_BIN}:/usr/bin:/bin" "same_login: none${NL}compacted_first: none (7d)"

printf '#!/bin/bash\nexit 3\n' > "${FAKE_BIN}/tabs"
check_tabs "tabs が失敗で終わる" "${FAKE_BIN}:/usr/bin:/bin" "same_login: UNKNOWN (${NOT_READ}: CalledProcessError)${NL}compacted_first: UNKNOWN (${NOT_READ}: CalledProcessError)"

# `tabs` が PATH に無く、 答えの file も無い (= client の外) 時は何も出ない
rm -f "${FAKE_BIN}/tabs"
check_tabs "client の外" "${FAKE_BIN}" ""

echo "client-capacity: pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
