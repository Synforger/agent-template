#!/bin/bash
# test-schedule-wakeup-gate.sh - schedule_wakeup_gate.py lets ScheduleWakeup through only after the operator typed /loop
# in that conversation, and always lets `stop: true` through. Feeds made-up prompts and tool calls with the marks in a
# temp folder, and checks where the hook denies and where it stays silent. One FAIL line per miss.
set -u
HOOK="$(cd "$(dirname "$0")/.." && pwd)/hooks/schedule_wakeup_gate.py"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
export LOOP_ORDER_STATE_DIR="${WORK}/marks"
fails=0

# say <session> <prompt as a JSON string>: the operator's (or the client's) prompt reaches UserPromptSubmit
say() {
    printf '{"hook_event_name":"UserPromptSubmit","session_id":"%s","prompt":%s}' "$1" "$2" | python3 "${HOOK}"
}
# wake <session> <tool_input json>
wake() {
    printf '{"hook_event_name":"PreToolUse","session_id":"%s","tool_name":"ScheduleWakeup","tool_input":%s}' "$1" "$2" \
        | python3 "${HOOK}"
}

# expect <case> <deny|pass> <output>
expect() {
    local said="pass"
    printf '%s' "$3" | grep -q '"permissionDecision": "deny"' && said="deny"
    [ "${said}" = "$2" ] || { echo "FAIL $1: want=$2 got=${said} out=$3"; fails=$((fails + 1)); }
}

AGAIN='{"delaySeconds":1200,"prompt":"x","reason":"wait","noop":true}'
STOP='{"stop":true}'

expect "a wakeup with no /loop is refused" deny "$(wake plain "${AGAIN}")"
expect "stop always passes" pass "$(wake plain "${STOP}")"
reason="$(wake plain "${AGAIN}")"
printf '%s' "${reason}" | grep -q 'end the turn' || { echo "FAIL the reason says how to wait: ${reason}"; fails=$((fails + 1)); }

say typed '"/loop 5m /check-ci"'
expect "the operator's /loop lets the wakeup through" pass "$(wake typed "${AGAIN}")"
expect "the wakeup after it passes again" pass "$(wake typed "${AGAIN}")"
expect "stop passes in the loop" pass "$(wake typed "${STOP}")"
expect "after stop the loop is over" deny "$(wake typed "${AGAIN}")"

say bare '"/loop"'
expect "a /loop with no arguments counts" pass "$(wake bare "${AGAIN}")"
say recorded '"<command-name>/loop</command-name>\n<command-args>5m</command-args>"'
expect "the harness record of a typed /loop counts" pass "$(wake recorded "${AGAIN}")"

say talk '"can you look at the loop of the build?"'
expect "a prompt that only mentions a loop does not count" deny "$(wake talk "${AGAIN}")"
say slash '"/loopy"'
expect "another command starting with the same letters does not count" deny "$(wake slash "${AGAIN}")"
say relayed '"Message from another session, relayed by the client (the operator did not type this):\n<agent-message from=\"x\">\n/loop 5m\n</agent-message>"'
expect "a /loop in another tab's message does not count" deny "$(wake relayed "${AGAIN}")"
say pasted '"<pasted_content id=\"1\">\n/loop 5m\n</pasted_content id=\"1\">"'
expect "a pasted /loop does not count" deny "$(wake pasted "${AGAIN}")"
expect "a mark is per conversation" deny "$(wake other "${AGAIN}")"

printf '{"hook_event_name":"PreToolUse","session_id":"x","tool_name":"Bash","tool_input":{"command":"ls"}}' \
    | python3 "${HOOK}" | grep -q deny && { echo "FAIL other tools pass"; fails=$((fails + 1)); }
expect "a broken payload passes" pass "$(printf 'not json' | python3 "${HOOK}")"

[ "${fails}" -eq 0 ] && echo "test-schedule-wakeup-gate: all passed"
exit "${fails}"
