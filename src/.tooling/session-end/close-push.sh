#!/usr/bin/env bash
# close-push.sh - Step 3 of the session close (skill `session-end`) for the agent repo in one call: add and commit
# the named paths, take in the remote, measure the capacity, push. Called by the agent that closes a session, from a
# folder of the agent repo (not from a repo a tier keeps for itself, which the skill commits with its own command).
#
#   bash <agent-repo-root>/.tooling/session-end/close-push.sh -m <message> [-m <paragraph>...] <path>...
#
# Which paths may be named is the caller's to keep (the skill says); git reads relative ones from where the call stands.
# A failed push gets one more fetch, rebase and push. The last line is `close-push: OK (...)` (exit 0), or
# `close-push: STOPPED at <stage>: <reason>` (exit 1) under the failed command's output. A wrong argument exits 2.
# The stages, in order: start (not called from the agent repo), lock, add, commit, fetch, rebase, capacity, push, verify.
# A repo whose branch has no upstream (a repo kept on one machine) is committed and left there: no intake, no push, and
# the last line is `close-push: OK (no upstream: ..., not pushed)`.
# Run again after a stop, it resumes: with nothing left to commit under the paths it goes on to the intake and push.
#
# Three things keep two closes on one checkout from losing a path (they share the index and the work tree):
#   - lock: one close-push runs at a time per repo, by a folder `close-push.lock` made with `mkdir` inside the git
#     common dir, holding the pid of its owner. A second call waits up to CLOSE_PUSH_LOCK_WAIT seconds (default 120)
#     and then stops at lock, naming the pid. A lock whose pid is no longer alive is taken over. The owner removes it
#     when the script ends, however it ends.
#   - add: when `git add` stops (a named path is ignored or missing) the paths it already staged are unstaged again,
#     so a stopped close leaves no half-staged paths for the next close to commit under the wrong message.
#   - verify: the last stage reads the named paths once more and stops if any still holds a change that no commit
#     took. This is the guard for what the lock cannot see: a `git rebase --autostash` typed by another tab sets
#     the work tree and the index aside for a moment, and a close that reads the index then sees nothing to commit.
#
# The git commands are written out here, and the script changes no folder: the agent entry guard reads them in this
# file as commands of the folder the call stands in, and judges the commit and the push. A git command handed to a
# helper as arguments, or run after a `cd` to a folder known only as the script runs, is one it does not see.
#
# This shell file branches on its own (skill `code-writing` § 5): it runs git and one check in order and reads their
# exit codes, under the name its callers use. The one loop in it, the wait for the lock, stays here with the git
# commands, since it is the part of the order that decides when they may run and the guard reads one file.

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

LOCK_WAIT="${CLOSE_PUSH_LOCK_WAIT:-120}"
holding=0

release_lock() {
    if [ "$holding" -eq 1 ]; then rm -rf -- "$LOCK"; fi
}

# Waits for the lock a second a time. A folder whose pid is dead is renamed away first (of two callers that find it,
# one rename succeeds), then the make is tried again at once. A folder with no pid yet is a lock being made: it is waited for.
take_lock() {
    local waited=0 holder
    until mkdir "$LOCK" 2>/dev/null; do
        holder="$(cat "$LOCK/pid" 2>/dev/null)"
        if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
            mv "$LOCK" "$LOCK.stale.$$" 2>/dev/null && rm -rf -- "$LOCK.stale.$$"
            continue
        fi
        if [ "$waited" -ge "$LOCK_WAIT" ]; then
            echo "close-push: STOPPED at lock: ${holder:-unknown} holds the lock"
            exit 1
        fi
        sleep 1
        waited=$((waited + 1))
    done
    holding=1
    echo "$$" >"$LOCK/pid"
}

# The last word on every path the script returns OK from: nothing under the named paths may be left uncommitted.
verify_paths_clean() {
    local left
    left="$(git status --porcelain -- "${paths[@]}")"
    [ -z "$left" ] && return 0
    printf '%s\n' "$left"
    echo "close-push: STOPPED at verify: the named paths still hold changes not committed (run it again)"
    exit 1
}

here="$(git rev-parse --show-toplevel 2>/dev/null)"
if [ "$here" != "$ROOT" ]; then
    echo "close-push: STOPPED at start: call it from a folder of the agent repo $ROOT (here: ${here:-no repo})"
    exit 1
fi

case "$LOCK_WAIT" in
    '' | *[!0-9]*) echo "close-push: STOPPED at start: CLOSE_PUSH_LOCK_WAIT must be a number of seconds (is: $LOCK_WAIT)"; exit 1 ;;
esac
LOCK="$(git rev-parse --path-format=absolute --git-common-dir)/close-push.lock"
trap release_lock EXIT
trap 'exit 130' INT TERM
take_lock

# `git add` stages the paths it can before it stops at one it cannot: unstage them again (nothing is committed yet)
if ! output="$(git add -A -- "${paths[@]}" 2>&1)"; then
    git reset -q -- "${paths[@]}" >/dev/null 2>&1
    stop add
fi
if git diff --cached --quiet -- "${paths[@]}"; then
    committed="nothing new to commit under the named paths"
else
    output="$(git commit "${messages[@]}" -- "${paths[@]}" 2>&1)" || stop commit
    committed="committed"
fi

if ! git rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
    verify_paths_clean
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
verify_paths_clean
echo "close-push: OK ($committed, pushed $(git rev-parse --short HEAD))"
