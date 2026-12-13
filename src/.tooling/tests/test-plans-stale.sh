#!/bin/bash
# Tests startup/plans_stale.py (and lib/file_last_change.py): the living plans of the tab's tier that have not changed
# for 14 days are counted and named; a committed, unchanged file is as old as its last commit, whatever its file time,
# and every other file as old as its file time; `_` names are not plans; a plan whose frontmatter says
# `status: not-started` is not counted, with or without `start:`, while every other status is.
#
#   bash .tooling/tests/test-plans-stale.sh
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# every folder a commit runs in is spelled from this one, so that the agent entry guard can read where it commits
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <got> <want>
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  want: $3"; echo "  got:  $2"; fi
}

A="${T}/agent"
mkdir -p "${A}/.tooling/startup" "${A}/.tooling/lib" "${A}/plans/_archive" "${A}/plans/sub" "${A}/tiers/P/plans"
cp "${TOOLING}/startup/plans_stale.py" "${A}/.tooling/startup/"
cp "${TOOLING}/lib/file_last_change.py" "${A}/.tooling/lib/"
git -C "${T}/agent" init -q
git -C "${T}/agent" config user.name t
git -C "${T}/agent" config user.email noreply@github.com
run() { (cd "${T}" && env -u AGENT_TIER python3 "${A}/.tooling/startup/plans_stale.py" 2>&1); }

check "no plan is 0" "$(run)" "plans_stale: 0"
for f in committed-old.md committed-new.md edited.md _README.md _template.md _archive/done.md sub/untracked-old.md; do
    echo plan >"${A}/plans/${f}"
done
git -C "${T}/agent" add -- plans/committed-old.md plans/edited.md plans/_README.md
GIT_COMMITTER_DATE='2020-01-01T00:00:00Z' git -C "${T}/agent" commit -qm old
git -C "${T}/agent" add -- plans/committed-new.md
git -C "${T}/agent" commit -qm new -- plans/committed-new.md
echo more >>"${A}/plans/edited.md"
for f in committed-new.md _template.md _archive/done.md sub/untracked-old.md; do
    touch -t 202001010000 "${A}/plans/${f}"
done
check "a committed file is as old as its commit, others as their file time; _ names are left out" "$(run)" \
    "plans_stale: 2 (14 日以上変わっていない: committed-old.md, sub/untracked-old.md)"
echo plan >"${A}/tiers/P/plans/tier.md"
touch -t 202001010000 "${A}/tiers/P/plans/tier.md"
check "a tier reads its own plans only" \
    "$( cd "${T}" && AGENT_TIER=tiers/P python3 "${A}/.tooling/startup/plans_stale.py")" \
    "plans_stale: 1 (14 日以上変わっていない: tier.md)"

plan() { # <file> <frontmatter lines...>: a plan whose file time is old
    local file="$1"
    shift
    { echo '---'; printf '%s\n' "$@"; echo '---'; echo; echo '# plan'; } >"${file}"
    touch -t 202001010000 "${file}"
}
P="${A}/tiers/P/plans"
rm "${P}/tier.md"
plan "${P}/waiting.md" 'status: not-started'
plan "${P}/waiting-with-start.md" 'status: not-started' 'start: 2026-12-01'
plan "${P}/waiting-quoted.md" 'status: "not-started"'
plan "${P}/running.md" 'status: in-progress'
plan "${P}/running-with-start.md" 'status: in-progress' 'start: 2026-12-01'
plan "${P}/done.md" 'status: completed'
plan "${P}/no-status.md" 'title: x'
printf '# no frontmatter\n' >"${P}/bare.md"
touch -t 202001010000 "${P}/bare.md"
printf -- '---\nstatus: not-started\n' >"${P}/unclosed.md"
touch -t 202001010000 "${P}/unclosed.md"
printf -- '---\ntitle: x\n---\n\nstatus: not-started\n' >"${P}/in-body.md"
touch -t 202001010000 "${P}/in-body.md"
check "not-started is not counted with or without start; every other status, a missing or unclosed frontmatter and a status line in the body are" \
    "$( cd "${T}" && AGENT_TIER=tiers/P python3 "${A}/.tooling/startup/plans_stale.py")" \
    "plans_stale: 7 (14 日以上変わっていない: bare.md, done.md, in-body.md, no-status.md, running-with-start.md, running.md, unclosed.md)"

echo "test-plans-stale: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
