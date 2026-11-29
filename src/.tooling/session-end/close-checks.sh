#!/usr/bin/env bash
# close-checks.sh - the machine steps of the session close (skill `session-end`, Step 2) in one call.
# Called by the agent that closes a session, after everything Step 2 writes is on disk.
#
#   bash <agent-repo-root>/.tooling/session-end/close-checks.sh <journal-dir>... --nn <NN> [--boundary]
#     <journal-dir>  every journal folder this session touched (from the agent root, or absolute)
#     --nn <NN>      the session number taken in Step 0
#     --boundary     the tab sits inside a guarded area: session-end-precheck.py runs too, where the agent has one
#
# Each step prints one line, and a red step its whole output under it. Every exit code is read on its own. The last
# line is `close-checks: OK` (exit 0) or `close-checks: RED (<steps>)` (exit 1). A wrong argument exits 2.
#
# The steps that read only the work tree (duplicates, docs-check, capacity) remember a green result in the repo's git
# folder and, while the tree is the same, print it again without running. The others read what is outside the tree
# (git log, GitHub, tmux, the remote) and run every time.
#
# startup-status.sh is not started from here: the agent entry guard reads the script a command line names, not what
# that script starts in turn, so it stays on the command line.
# The tree is read through git alone: the guard takes a `find` that hands its files to a command as a read of every
# area under the folder.
#
# This shell file branches on its own (skill `code-writing` § 5): it only runs commands in order and reads their exit
# codes, under the name its callers use.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
cd "$ROOT" || exit 2

# What the steps of this script write themselves, left out of the tree's value.
GENERATED=(':(exclude,glob)**/session-*-auto-index.jsonl' ':(exclude).tooling/_output')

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

# Everything git sees of one repo: HEAD, the index, each difference from HEAD, and the name and content of every
# untracked file it does not ignore.
repo_state() { # <repo>
    git -C "$1" rev-parse HEAD &&
        git -C "$1" ls-files --stage &&
        git -C "$1" diff --no-ext-diff --no-textconv --binary HEAD -- . "${GENERATED[@]}" &&
        git -C "$1" ls-files --others --exclude-standard -- . "${GENERATED[@]}" &&
        git -C "$1" ls-files --others --exclude-standard -z -- . "${GENERATED[@]}" |
        (cd "$1" && xargs -0 git hash-object --no-filters --)
}

# One value that changes when what the tree-reading steps see changes, over the agent repo and the repo of each
# journal folder (a tier may keep a repo of its own that the agent repo ignores). Fails when any part is unreadable.
tree_value() {
    {
        printf '%s\n' "$(date '+%Y-%m-%d')" "${AGENT_TIER:-}"
        repo_state "$ROOT" || return 1
        local journal top
        for journal in "${journals[@]}"; do
            top="$(git -C "$journal" rev-parse --show-toplevel)" || return 1
            [ "$top" = "$ROOT" ] || repo_state "$top" || return 1
        done
    } 2>/dev/null | git hash-object --stdin
}

last_line() { grep -v '^[[:space:]]*$' | tail -n 1; }
docs_counts() { grep -E '^(PASS|WARN|FAIL):' | tr '\n' ' '; }
whole_output() { echo; cat; }

red=()
summary=""

# Runs one step, reads its exit code alone and prints its line; a green step leaves its line's text in `summary`.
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
    summary="$("$summarise" <<<"$output")"
    echo "close-checks: $label: ok | $summary"
}

# A step that reads only the work tree: while the tree has the value of its last green run, that result is printed.
tree_step() { # <label> <summary function> <command...>
    local record="$records/$1"
    if [ -n "$value" ] && [ -f "$record" ] && [ "$(head -n 1 "$record")" = "$value" ]; then
        echo "close-checks: $1: ok, 前回の結果 (変更なし) | $(tail -n +2 "$record")"
        return 0
    fi
    run_step "$@" || return 1
    [ -n "$value" ] || return 0
    # a record that cannot be written only means the step runs again next time
    { mkdir -p "$records" && printf '%s\n%s\n' "$value" "$summary" >"$record.$$" && mv "$record.$$" "$record"; } || true
}

for journal in "${journals[@]}"; do
    run_step "artifact-index $journal" last_line \
        bash .tooling/session-end/extract-artifact-index.sh "$journal" --nn "$number"
done

records="$(git rev-parse --git-path close-checks)" || records=""
value=""
if [ -n "$records" ]; then value="$(tree_value)" || value=""; fi

tree_step duplicates last_line python3 .tooling/startup/detect-duplicates.py
run_step tab-health last_line python3 .tooling/startup/tab_health.py
tree_step docs-check docs_counts bash .tooling/docs-check/docs-check.sh
tree_step capacity last_line bash .tooling/startup/check-static-capacity.sh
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
