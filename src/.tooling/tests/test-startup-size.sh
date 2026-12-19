#!/bin/bash
# Test of .tooling/startup/startup_size.py (+ startup_size_verdict.py) over made-up records and a made-up client
# config: the median of the starts that are counted, the working line with and without a tier's replacement, the agent
# the line is read for, the window, a line that cannot be read, and both sides of the target.
#
#   bash .tooling/tests/test-startup-size.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SIZE="${HERE}/startup/startup_size.py"
T="$(cd -P "$(mktemp -d)" && pwd)"
trap 'rm -rf "${T}"' EXIT
export AGENT_PLATFORM_ROOT="${T}/platform"
unset PWA_SID AGENT_TIER
AGENT="${T}/alpha"
mkdir -p "${AGENT}" "${T}/beta" "${AGENT_PLATFORM_ROOT}/state/token-usage" "${AGENT_PLATFORM_ROOT}/state/statusline" \
    "${AGENT_PLATFORM_ROOT}/config/claude-pwa-client" "${AGENT_PLATFORM_ROOT}/state/claude-pwa-client/data"
LOG="${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"
CONFIG="${AGENT_PLATFORM_ROOT}/config/claude-pwa-client/config.json"
STATUSLINE="${AGENT_PLATFORM_ROOT}/state/statusline/rate-limits.jsonl"
pass=0
fail=0
ok() { if [ "$1" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL $3: got [$1] want [$2]"; fi; }
size() { python3 "${SIZE}" --root "${AGENT}"; }
head_of() { size | sed 's/ \[.*//'; }

config() { # <alpha's working pct> [tiers JSON]
    cat > "${CONFIG}" <<EOF
{"agents": {
  "main": {"cwd": "${AGENT}", "child_agent": "helper", "rollover": {"working": {"context_pct": $1}}, "tiers": ${2:-{\}}},
  "helper": {"cwd": "${AGENT}", "rollover": {"working": {"context_pct": 60}}},
  "narrator": {"cwd": "${AGENT}", "ask": true},
  "other": {"cwd": "${T}/beta", "rollover": {"working": {"context_pct": 10}}}
}}
EOF
}
TODAY="$(date +%Y-%m-%d)"
row() { # <kind> <context tokens> [tier] [child] [agent folder] [date] [cut] [session]
    local cut=',"cut":"reads"'
    [ "${7:-reads}" = none ] && cut=""
    printf '{"ts":"%sT00:00:00+0900","phase":"startup","session":"%s","agent_dir":"%s","tier":"%s","child":%s,"kind":"%s","context_tokens":%s,"used_weighted":1%s}\n' \
        "${6:-${TODAY}}" "${8:-s}" "${5:-alpha}" "${3:-normal}" "${4:-false}" "$1" "$2" "${cut}" >> "${LOG}"
}

ok "$(size)" "startup_size: no record yet" "no record"

# counted: 80k, 100k, 120k, 140k (median 110k). Left out: a child, another agent's folder, a folder that is not the
# agent's, a start older than the days counted, a wake, another tier. Counted only as left out: two without a cut
config 40
row rollover 80000
row rollover 140000
row rollover 100000
row rollover 120000
row rollover 900000 normal false drifted-folder
row rollover 900000 normal true
row rollover 900000 normal false beta
row rollover 900000 normal false alpha 2000-01-01
row rollover 900000 normal false alpha "${TODAY}" none
row child 900000 normal false alpha "${TODAY}" none
row wake 900000
row rollover 900000 tiers/P
row child 60000
row tab-open 80000
ok "$(size)" \
   "startup_size: WARN 27.5% (a rollover start holds 110k of the 400k working line, target 25%) [7d: rollover starts 4, median 110k = 27.5% / new starts 2, median 70k = 17.5% / records without a cut 2, left out · line main 40% of 1000k, window not recorded: the client's default]" \
   "median, rows left out, new starts beside"

# the target: exactly on it is ok, just over it warns
config 44
ok "$(head_of)" "startup_size: ok 25.0% (a rollover start holds 110k of the 440k working line, target 25%)" "on the target"
config 43.9
ok "$(head_of)" "startup_size: WARN 25.1% (a rollover start holds 110k of the 439k working line, target 25%)" "over the target"

# a tier's rollover replaces the agent's whole section; a tier that replaces something else keeps the agent's
config 40 '{"normal": {"rollover": {"working": {"context_pct": 50}}}}'
ok "$(head_of)" "startup_size: ok 22.0% (a rollover start holds 110k of the 500k working line, target 25%)" "tier replaces"
config 40 '{"normal": {"sleep": null}, "tiers/P": {"rollover": {"working": {"context_pct": 90}}}}'
ok "$(head_of)" "startup_size: WARN 27.5% (a rollover start holds 110k of the 400k working line, target 25%)" "tier keeps"
ok "$(AGENT_TIER=tiers/P head_of)" "startup_size: WARN 100.0% (a rollover start holds 900k of the 900k working line, target 25%)" "the tier asked"

# the agent of the tab, unless it is the children's: then the folder's
printf '[{"id":"ses_own","agent_id":"other"},{"id":"ses_child","agent_id":"helper"}]' \
    > "${AGENT_PLATFORM_ROOT}/state/claude-pwa-client/data/session_meta.json"
config 40
ok "$(PWA_SID=ses_own head_of)" "startup_size: WARN 110.0% (a rollover start holds 110k of the 100k working line, target 25%)" "the tab's agent"
ok "$(PWA_SID=ses_child head_of)" "startup_size: WARN 27.5% (a rollover start holds 110k of the 400k working line, target 25%)" "a child's agent"

# the window comes from the newest statusline record of a counted session that tells it
row rollover 110000 normal false alpha "${TODAY}" reads mine
{
    echo '{"session_id":"mine","input_tokens":600000,"context_pct":60}'
    echo '{"session_id":"mine","input_tokens":52000,"context_pct":26}'
    echo '{"session_id":"mine","input_tokens":3900,"context_pct":1}'
    echo '{"session_id":"elsewhere","input_tokens":500000,"context_pct":50}'
} > "${STATUSLINE}"
ok "$(size | sed 's/.*· //')" "line main 40% of 200k]" "window from the statusline"

# a line that cannot be read: said so, without a percentage
config 40 '{"normal": {"rollover": null}}'
ok "$(size)" \
   "startup_size: UNKNOWN (cannot read the line: main has no rollover.working.context_pct in normal) [7d: rollover starts 5, median 110k / new starts 2, median 70k / records without a cut 2, left out]" \
   "no line in the tier"
rm "${CONFIG}"
ok "$(head_of)" "startup_size: UNKNOWN (cannot read the line: no agents in ${CONFIG})" "no config"
config 40
ok "$(python3 "${SIZE}" --root "${T}/nowhere" | sed 's/ \[.*//')" \
   "startup_size: UNKNOWN (cannot read the line: not one agent of the config works in this folder)" "no agent"

# no rollover start with a cut in the tier: only a record without one
row rollover 900000 tiers/Q false alpha "${TODAY}" none
ok "$(AGENT_TIER=tiers/Q size)" \
   "startup_size: none yet (no rollover start with a cut in 7 days) [7d: rollover starts 0 / new starts 0 / records without a cut 1, left out · line main 40% of 1000k, window not recorded: the client's default]" \
   "no rollover start with a cut"

# a forked tab starts from the copy of the conversation, so the sizes read at its start equal the original's while its
# session, time and tab differ: the same start is counted once. A start of the same size in another tier, and a start
# whose used tokens differ, are other conversations
fork_row() { # <context tokens> <used tokens> <session> <tab> [tier]
    printf '{"ts":"%sT00:00:00+0900","phase":"startup","session":"%s","agent_dir":"alpha","tier":"%s","tab":"%s","child":false,"kind":"rollover","answers":6,"context_tokens":%s,"used_tokens":%s,"used_weighted":%s,"cut":"reads"}\n' \
        "${TODAY}" "$3" "${5:-tiers/R}" "$4" "$1" "$2" "$2" >> "${LOG}"
}
fork_row 100000 700000 original ses_origin
fork_row 100000 700000 copy-1 ses_fork_1
fork_row 100000 700000 copy-2 ses_fork_2
fork_row 120000 800000 another ses_other
fork_row 100000 700000 elsewhere ses_origin tiers/S
ok "$(AGENT_TIER=tiers/R head_of)" \
   "startup_size: WARN 27.5% (a rollover start holds 110k of the 400k working line, target 25%)" "a fork's copy of a start is counted once"
ok "$(AGENT_TIER=tiers/R size | grep -o 'rollover starts [0-9]*, median [0-9]*k')" \
   "rollover starts 2, median 110k" "two conversations, not four rows"
ok "$(AGENT_TIER=tiers/S size | grep -o 'rollover starts [0-9]*, median [0-9]*k')" \
   "rollover starts 1, median 100k" "the same sizes in another tier are not a copy"

echo "startup-size: pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
