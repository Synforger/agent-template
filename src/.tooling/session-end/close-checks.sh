#!/usr/bin/env bash
# close-checks.sh - the machine steps of the session close (skill `session-end`, Step 2) in one call: the check of what the close wrote, after the journal (the check of the work's leftovers is startup/close-checks.sh, before it).
# Called by the agent that closes a session, after the destinations of Step 1 and everything Step 2 writes (the journal with its `## 言われた事`) are on disk.
#
#   bash <agent-repo-root>/.tooling/session-end/close-checks.sh <journal-dir>... --nn <NN> [--boundary]
#     <journal-dir>  every journal folder this session touched (from the agent root, or absolute)
#     --nn <NN>      the session number taken in Step 0
#     --boundary     the tab sits inside a guarded area: session-end-precheck.py runs too, where the agent has one
#
# Each step prints one line, and a red step its whole output under it. Every exit code is read on its own. The last
# line is `close-checks: OK` (exit 0) or `close-checks: RED (<steps>)` (exit 1). A wrong argument exits 2.
#
# For each journal folder the operator's utterances are taken again right before the journal is checked, so that a
# journal that left one out, or one the operator typed in since, cannot pass: the numbers of the lines of its
# `## 言われた事` must be the numbers of the utterances (no language model is called).
#
# The checks of the work (leftovers, duplicates, docs-check, capacity, pages, plans) are not run here: they run before the
# journal is written, by startup/close-checks.sh (the first bullet of skill `session-end` Step 2). This file checks what
# was written: the machine steps after the journal.
#
# This shell file branches on its own (skill `code-writing` § 5): it only runs commands in order and reads their exit
# codes, under the name its callers use.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
cd "$ROOT" || exit 2

usage() {
    echo "usage: close-checks.sh <journal-dir>... --nn <NN> [--boundary]" >&2
    exit 2
}

journals=()
number=""
boundary=0
while [ $# -gt 0 ]; do
    case "$1" in
        --nn) [ $# -ge 2 ] || usage; number="$2"; shift 2 ;;
        --boundary) boundary=1; shift ;;
        -*) usage ;;
        *) journals+=("$1"); shift ;;
    esac
done
{ [ "${#journals[@]}" -gt 0 ] && [ -n "$number" ]; } || usage

last_line() { grep -v '^[[:space:]]*$' | tail -n 1; }
words_line() { grep '^operator-words:' | tail -n 1; }
whole_output() { echo; cat; }

red=()

# Runs one step, reads its exit code alone and prints its line.
run_step() { # <label> <summary function> <command...>
    local label="$1" summarise="$2" output code
    shift 2
    output="$("$@" 2>&1)"
    code=$?
    output="$(sed $'s/\033\\[[0-9;]*m//g' <<<"$output")"
    if [ "$code" -ne 0 ]; then
        echo "close-checks: $label: RED (exit $code)"
        printf '%s\n' "$output"
        red+=("$label")
        return 1
    fi
    echo "close-checks: $label: ok | $("$summarise" <<<"$output")"
}

for journal in "${journals[@]}"; do
    run_step "artifact-index $journal" last_line \
        bash .tooling/session-end/extract-artifact-index.sh "$journal" --nn "$number"
done

run_step tab-health last_line python3 .tooling/startup/tab_health.py
for journal in "${journals[@]}"; do
    run_step "operator-words $journal" words_line \
        python3 .tooling/session-end/extract-operator-words.py "$journal" --nn "$number"
    run_step "journal-words $journal" last_line \
        python3 .tooling/session-end/check_journal_words.py "$journal" --nn "$number"
done
if [ "$boundary" -eq 1 ]; then
    if [ -f .tooling/session-end/session-end-precheck.py ]; then
        run_step precheck whole_output python3 .tooling/session-end/session-end-precheck.py "${journals[@]}"
    else
        echo "close-checks: precheck: skipped (this agent has no session-end-precheck.py)"
    fi
fi

if [ "${#red[@]}" -gt 0 ]; then
    names="$(printf '%s, ' "${red[@]}")"
    echo "close-checks: RED (${names%, })"
    exit 1
fi
echo "close-checks: OK"
