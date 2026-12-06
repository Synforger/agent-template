#!/usr/bin/env bash
# close-push.sh - Step 2 of the session close (skill `session-end`) for the agent repo in one call: add and commit
# the named paths, take in the remote, measure the capacity, push. Called by the agent that closes a session, from a
# folder of the agent repo (not from a repo a tier keeps for itself, which the skill commits with its own command).
#
#   bash <agent-repo-root>/.tooling/session-end/close-push.sh -m <message> [-m <paragraph>...] <path>...
#
# Which paths may be named is the caller's to keep (the skill says); git reads relative ones from where the call stands.
# A failed push gets one more fetch, rebase and push. The last line is `close-push: OK (...)` (exit 0), or
# `close-push: STOPPED at <stage>: <reason>` (exit 1) under the failed command's output. A wrong argument exits 2.
# A repo whose branch has no upstream (a repo kept on one machine) is committed and left there: no intake, no push, and
# the last line is `close-push: OK (no upstream: ..., not pushed)`.
# Run again after a stop, it resumes: with nothing left to commit under the paths it goes on to the intake and push.
#
# The git commands are written out here, and the script changes no folder: the agent entry guard reads them in this
# file as commands of the folder the call stands in, and judges the commit and the push. A git command handed to a
# helper as arguments, or run after a `cd` to a folder known only as the script runs, is one it does not see.
#
# This shell file branches on its own (skill `code-writing` § 5): it only runs git and one check in order and reads
# their exit codes, under the name its callers use.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"

usage() {
    echo "usage: close-push.sh -m <message> [-m <paragraph>...] <path>..." >&2
    exit 2
}

messages=()
paths=()
while [ $# -gt 0 ]; do
    case "$1" in
        -m) { [ $# -ge 2 ] && [ -n "$2" ]; } || usage; messages+=(-m "$2"); shift 2 ;;
        --) shift; [ $# -eq 0 ] || paths+=("$@"); break ;;
        -*) usage ;;
        *) paths+=("$1"); shift ;;
    esac
done
{ [ "${#messages[@]}" -gt 0 ] && [ "${#paths[@]}" -gt 0 ]; } || usage

output=""

# Ends the script at the stage whose command has just failed: its output, then one line with the stage and the reason.
stop() { # <stage>
    local code=$? reason
    printf '%s\n' "$output"
    reason="$(grep -m 1 -E '^(CONFLICT|error:|fatal:| ! |static_capacity:)' <<<"$output")" ||
        reason="$(grep -v '^[[:space:]]*$' <<<"$output" | tail -n 1)"
    echo "close-push: STOPPED at $1: ${reason:-exit $code}"
    exit 1
}

# Fetch and rebase are two commands: a rebase reads no FETCH_HEAD, which every tab on this checkout shares.
take_in_remote() {
    local unmerged
    output="$(git fetch 2>&1)" || stop fetch
    output="$(git rebase --autostash '@{u}' 2>&1)" || stop rebase
    # git exits 0 even when putting the autostashed changes back leaves conflicts
    unmerged="$(git diff --name-only --diff-filter=U | tr '\n' ' ')"
    [ -z "$unmerged" ] || echo "close-push: WARN conflict markers left after the rebase in: $unmerged"
}

here="$(git rev-parse --show-toplevel 2>/dev/null)"
if [ "$here" != "$ROOT" ]; then
    echo "close-push: STOPPED at start: call it from a folder of the agent repo $ROOT (here: ${here:-no repo})"
    exit 1
fi

output="$(git add -A -- "${paths[@]}" 2>&1)" || stop add
if git diff --cached --quiet -- "${paths[@]}"; then
    committed="nothing new to commit under the named paths"
else
    output="$(git commit "${messages[@]}" -- "${paths[@]}" 2>&1)" || stop commit
    committed="committed"
fi

if ! git rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
    echo "close-push: OK (no upstream: $committed, not pushed)"
    exit 0
fi

take_in_remote
# measured after the intake: two commits that each fit can be over the cap together. A tier outside this repo's git
# stops only the tab that closes it: the other tabs cannot fix it, and stopping them all halts every close on the machine
output="$(bash "$ROOT/.tooling/startup/check-static-capacity.sh" --commit --tier "${AGENT_TIER:-normal}" 2>&1)" || stop capacity
if ! output="$(git push 2>&1)"; then
    printf '%s\n' "$output"
    echo "close-push: push failed, taking in the remote and pushing once more"
    take_in_remote
    output="$(git push 2>&1)" || stop push
fi
echo "close-push: OK ($committed, pushed $(git rev-parse --short HEAD))"
