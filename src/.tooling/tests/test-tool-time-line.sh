#!/bin/bash
# test-tool-time-line.sh - tool_time_line.py が、 1 秒以上かかった道具の呼び出しにだけ、 道具の名前と秒の 1 行を文脈に返す事を試す。
# 作り物の PostToolUse の入力を渡し、 出た行と黙った所を見る。 外れた所ごとに FAIL を 1 行出す。
set -u
HOOK="$(cd "$(dirname "$0")/.." && pwd)/hooks/tool_time_line.py"
fails=0

# run <payload json>
run() {
    printf '%s' "$1" | python3 "${HOOK}"
}

# context <output>: additionalContext の文字 (= 出力が無ければ空)
context() {
    printf '%s' "$1" | python3 -c 'import json,sys
text = sys.stdin.read()
print(json.loads(text)["hookSpecificOutput"]["additionalContext"] if text.strip() else "", end="")'
}

# expect <case> <want> <payload>
expect() {
    local out got
    out="$(run "$3")"
    got="$(context "${out}")"
    [ "${got}" = "$2" ] || { echo "FAIL $1: want='$2' got='${got}'"; fails=$((fails + 1)); }
}

expect "12.3 秒の Bash は行を出す" "[time] Bash 12.3s" '{"hook_event_name":"PostToolUse","tool_name":"Bash","duration_ms":12300}'
expect "ちょうど 1 秒は出す" "[time] Bash 1.0s" '{"tool_name":"Bash","duration_ms":1000}'
expect "999 ms は黙る" "" '{"tool_name":"Bash","duration_ms":999}'
expect "Read の 12 ms は黙る" "" '{"tool_name":"Read","duration_ms":12}'
expect "100 秒からは整数の秒" "[time] Bash 145s" '{"tool_name":"Bash","duration_ms":145400}'
expect "99.9 秒は小数 1 桁" "[time] Bash 99.9s" '{"tool_name":"Bash","duration_ms":99900}'
expect "道具は何でも出す" "[time] WebFetch 2.5s" '{"tool_name":"WebFetch","duration_ms":2500}'
expect "MCP の道具も出す" "[time] mcp__claude-in-chrome__computer 3.0s" '{"tool_name":"mcp__claude-in-chrome__computer","duration_ms":3000}'
expect "所要の無い payload は黙る" "" '{"tool_name":"Bash"}'
expect "数でない所要は黙る" "" '{"tool_name":"Bash","duration_ms":"12000"}'
expect "真偽の所要は黙る" "" '{"tool_name":"Bash","duration_ms":true}'
expect "負の所要は黙る" "" '{"tool_name":"Bash","duration_ms":-5}'
expect "読めない入力は黙る" "" 'not json'
expect "空の入力は黙る" "" ''

[ "${fails}" -eq 0 ] && echo "test-tool-time-line: all passed"
exit "${fails}"
