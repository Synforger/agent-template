#!/bin/bash
# .tooling/lib/usage_records.py が、 会話の記録 1 本を窓を変えて何度読んでも 1 回しか開かず、 数える応答は窓ごとに今までと同じである事の test。 7 日枠の行の file も同じに 1 回だけ開く事。
# 窓の外で出た同じ応答の行は、 窓の中の行を数える (= 先に 1 つへ畳まない) 事、 file が育ったら読み直して足す事も確かめる。
# 作り物の HOME に会話の記録を 1 本置き、 helpers/usage_records_probe.py が窓を変えて読んだ結果を出す。
#
#   bash .tooling/tests/test-usage-records-cache.sh
set -uo pipefail

TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$(cd "${TESTS}/../lib" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0
export HOME="${T}/home"
export AGENT_PLATFORM_ROOT="${T}/platform"
unset CLAUDE_CONFIG_DIR
RECORD="${HOME}/.claude/projects/-Users-x-agents-alpha/s1.jsonl"
mkdir -p "$(dirname "${RECORD}")" "${AGENT_PLATFORM_ROOT}"

answer() { # <id> <ISO の時刻> <出力 token>   (= 出力 100 万 token は 5$)
    echo "{\"type\": \"assistant\", \"timestamp\": \"$2\", \"message\": {\"id\": \"$1\", \"model\": \"m-test\", \"usage\": {\"output_tokens\": $3, \"service_tier\": \"standard\"}}}" >> "${RECORD}"
}
# 同じ id "d" の行が、 窓の外 (時刻 500) と中 (時刻 1800) に 1 本ずつ在る
answer d 1970-01-01T00:08:20+00:00 200000     # 500: 1$
answer a1 1970-01-01T00:16:40+00:00 1000000   # 1000: 5$
answer d 1970-01-01T00:30:00+00:00 400000     # 1800: 2$
answer a2 1970-01-01T00:33:20+00:00 2000000   # 2000: 10$

out="$(python3 "${TESTS}/helpers/usage_records_probe.py" "${LIB}" "${RECORD}" 2>&1)"
check() { # <名前> <行>
    if grep -qxF -- "$2" <<< "${out}"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL $1: wanted '$2'"; echo "${out}" | sed 's/^/    /'; fi
}
check "the whole window counts the first row of a repeated answer" "wide n=3 cost=16.0000"
check "a repeated answer whose first row is before the window counts the row inside it" "narrow n=2 cost=12.0000"
check "a window that ends early leaves the later rows out" "until n=2 cost=6.0000"
check "three windows open the record once" "opens_after_3_windows 1"
check "the same window again opens it no more" "opens_after_again 1"
check "a record that grew is counted with its new row" "grown n=4 cost=21.0000"
check "a record that grew is read again" "opens_after_growth 2"
check "the 7-day limit rows are read from the file once however often they are asked for" "limit_rows 1 1"
check "the limit file was opened once for those reads" "limit_opens 1"
check "a caller that empties the list it got does not empty what is kept" "limit_rows_after_caller_clears 1"
check "a limit file that grew is read again" "limit_rows_grown 2"
check "the grown limit file was opened a second time" "limit_opens_after_growth 2"

echo "test-usage-records-cache: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
