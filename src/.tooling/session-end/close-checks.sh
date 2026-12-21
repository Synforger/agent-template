#!/usr/bin/env bash
# close-checks.sh - the machine steps of the session close (skill `session-end`, Step 2) in one call: the check of what the close wrote, after the logs (the check of the work's leftovers is startup/close-checks.sh, before it).
# Called by the agent that closes a session, after the destinations of Step 1 and everything Step 2 writes (the entry of the tier's `log.md` with its `### 言われた事`, and an entry in the `log.md` of every task touched) are on disk.
#
#   bash <agent-repo-root>/.tooling/session-end/close-checks.sh <journal-dir>... --nn <NN> [--boundary] [--except <row number>...]
#     <journal-dir>  the folder of the machine's files of every tier this session touched (from the agent root, or absolute): `<tier>/journal`; the tier's `log.md` is the file one level up. Only a folder whose last name is `journal` is taken: any other word stops the call before a step runs (a row number typed after `--except` is not read as a folder)
#     --nn <NN>      the session number taken in Step 0
#     --boundary     the tab sits inside a guarded area: session-end-precheck.py runs too, where the agent has one
#     --except <n>...  Deck rows that need no entry in a `log.md` (a goal; a subtask whose parent is no task): the numbers that follow, up to the next word that is no number; `--except 12 --except 15` is the same as `--except 12 15`
#
# Each step prints one line, and a red step its whole output under it. Every exit code is read on its own. The last
# line is `close-checks: OK` (exit 0) or `close-checks: RED (<steps>)` (exit 1). A wrong argument exits 2, before any step runs.
#
# For each tier the operator's utterances are taken again right before its log is checked, so that a log entry that
# left one out, or one the operator typed in since, cannot pass: the numbers of the lines of its `### 言われた事` must be
# the numbers of the utterances (no language model is called). Once for the whole session, the Deck rows the conversation
# touched are listed, and one written with no entry in its `log.md` is red. Then, for each tier, a line of its `### 言われた事` whose
# utterance holds a word of complaint (`complaint-words.txt`) is red when its destination is no opinion row and no fix.
#
# The checks of the work (leftovers, duplicates, docs-check, capacity, pages, plans) are not run here: they run before the
# logs are written, by startup/close-checks.sh (the first bullet of skill `session-end` Step 2). This file checks what
# was written: the machine steps after the logs.
#
# This shell file branches on its own (skill `code-writing` § 5): it only runs commands in order and reads their exit
# codes, under the name its callers use.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
cd "$ROOT" || exit 2

usage() {
    echo "usage: close-checks.sh <journal-dir>... --nn <NN> [--boundary] [--except <row number>...]" >&2
    echo "  <journal-dir> is a folder named journal (<tier>/journal); --except takes the row numbers that follow it" >&2
    exit 2
}

journals=()
number=""
boundary=0
excepted=()
while [ $# -gt 0 ]; do
    case "$1" in
        --nn) [ $# -ge 2 ] || usage; number="$2"; shift 2 ;;
        --boundary) boundary=1; shift ;;
        --except)
            shift
            taken=0
            while [ $# -gt 0 ] && [[ "$1" =~ ^[0-9]+$ ]]; do excepted+=("$1"); taken=$((taken + 1)); shift; done
            [ "$taken" -gt 0 ] || usage ;;
        -*) usage ;;
        *) journals+=("$1"); shift ;;
    esac
done
{ [ "${#journals[@]}" -gt 0 ] && [ -n "$number" ]; } || usage
for journal in "${journals[@]}"; do
    if [ "$(basename "$journal")" != journal ] || [ ! -d "$journal" ]; then
        echo "close-checks: not a journal folder: $journal (a folder named journal that exists)" >&2
        usage
    fi
done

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
    run_step "log-words $journal" last_line \
        python3 .tooling/session-end/check_log_words.py "$journal" --nn "$number"
    run_step "complaint-destinations $journal" last_line \
        python3 .tooling/session-end/check_complaint_destinations.py "$journal" --nn "$number"
done
run_step touched-tasks last_line \
    python3 .tooling/session-end/extract-touched-tasks.py ${excepted[@]+--except "${excepted[@]}"}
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
