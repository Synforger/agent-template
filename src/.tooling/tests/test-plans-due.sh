#!/bin/bash
# Tests startup/plans_due.py, lib/plans_later.py and the `later` rule of startup/plans_stale.py: a plan with
# `status: not-started` and `start:` (or a row of plans/later.md) whose date is ahead is not counted anywhere, one whose
# date is today or past is named in `plans_due:`, and a date that cannot be read is named too, marked as unreadable.
# A not-started plan without `start:`, a plan of another status, `_` names and later.md itself stay what they were.
# A tab reads its own tier and the tiers below it; a lower tier's work comes as an `others:` line. On the shared sample
# tree (tests/helpers/sample_tree.py, both forms) every tier counts the same way, the ones git ignores too.
#
#   bash .tooling/tests/test-plans-due.sh
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <got> <want>
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  want: $3"; echo "  got:  $2"; fi
}

A="${T}/agent"
mkdir -p "${A}/.tooling/startup" "${A}/.tooling/lib" "${A}/plans/_archive" "${A}/projects/P/plans" \
    "${A}/projects/P/subprojects/S/plans" "${A}/projects/Q/plans"
for tier in projects/P projects/P/subprojects/S projects/Q; do
    echo '# tier' > "${A}/${tier}/_README.md"
done
cp "${TOOLING}/startup/plans_due.py" "${TOOLING}/startup/plans_stale.py" "${A}/.tooling/startup/"
cp "${TOOLING}/lib/plans_later.py" "${TOOLING}/lib/file_last_change.py" "${TOOLING}/lib/tier_paths.py" "${A}/.tooling/lib/"
TODAY=2026-12-10
due() { # <tier> [today]
    (cd "${T}" && AGENT_TIER="$1" python3 "${A}/.tooling/startup/plans_due.py" --root "${A}" --today "${2:-${TODAY}}" 2>&1)
}
stale() { (cd "${T}" && AGENT_TIER="$1" python3 "${A}/.tooling/startup/plans_stale.py" --root "${A}" 2>&1); }
plan() { # <file> <frontmatter lines...>: a plan whose file time is old
    local file="$1"
    shift
    { echo '---'; printf '%s\n' "$@"; echo '---'; echo; echo '# plan'; } >"${file}"
    touch -t 202001010000 "${file}"
}

check "no plans folder is 0" "$(due projects/Q)" "plans_due: 0"
rm -rf "${A}/projects/Q"

P="${A}/projects/P/plans"
plan "${P}/ahead.md" 'status: not-started' 'start: 2026-12-11'
plan "${P}/today.md" 'status: not-started' 'start: 2026-12-10'
plan "${P}/past.md" 'status: not-started' 'start: 2026-12-01'
plan "${P}/no-start.md" 'status: not-started'
plan "${P}/running.md" 'status: in-progress' 'start: 2026-12-01'
plan "${P}/broken-month.md" 'status: not-started' 'start: 2026-13-45'
plan "${P}/broken-word.md" 'status: not-started' 'start: soon'
plan "${P}/_template.md" 'status: not-started' 'start: 2026-12-01'
plan "${P}/_archive-note.md" 'status: not-started' 'start: 2026-12-01'
mkdir -p "${P}/_archive"
plan "${P}/_archive/old.md" 'status: not-started' 'start: 2026-12-01'
check "due plans: today and past, unreadable dates marked; ahead, other status, no start and _ names left out" \
    "$(due projects/P)" \
    "plans_due: 4 (日が来た先の事: broken-month.md (日付が読めない); broken-word.md (日付が読めない); past.md; today.md)"
check "stale leaves out every plan that carries start (ahead, due, unreadable); keeps the rest" \
    "$(stale projects/P)" "plans_stale: 2 (14 日以上変わっていない: no-start.md, running.md)"
check "the day before today.md and past.md are due" "$(due projects/P 2026-12-09)" \
    "plans_due: 3 (日が来た先の事: broken-month.md (日付が読めない); broken-word.md (日付が読めない); past.md)"

cat >"${P}/later.md" <<'LATER'
---
title: 先の事 (P)
description: 着手が先の仕事
tags:
  - looks | like a row
updated: "2026-12-07"
---

# 先の事 (P)

書き方は plans/_README.md。

- 2026-12-11 | ahead row | why | wait
- 2026-12-10 | today row | why | wait
- 2026-11-30 | past row | why | wait
- 2026-02-30 | calendar-less row | why | wait
- next week | word row | why | wait
- a note without separators
LATER
touch -t 202001010000 "${P}/later.md"
check "later.md rows (after a frontmatter and a heading): today and past named with line and what, unreadable dates marked, ahead, notes and a frontmatter list item that looks like a row left out" \
    "$(due projects/P)" \
    "plans_due: 8 (日が来た先の事: broken-month.md (日付が読めない); broken-word.md (日付が読めない); later.md:14 today row; later.md:15 past row; later.md:16 calendar-less row (日付が読めない); later.md:17 word row (日付が読めない); past.md; today.md)"
check "later.md itself is never counted as a long-unchanged plan" "$(stale projects/P)" \
    "plans_stale: 2 (14 日以上変わっていない: no-start.md, running.md)"

plan "${A}/projects/P/subprojects/S/plans/sub.md" 'status: not-started' 'start: 2026-12-01'
plan "${A}/plans/root.md" 'status: not-started' 'start: 2026-12-01'
check "a tier reads itself and what is below it: the lower tier's work comes as an others: line" \
    "$(due projects/P | tail -n 2)" \
    "plans_due: 8 (日が来た先の事: broken-month.md (日付が読めない); broken-word.md (日付が読めない); later.md:14 today row; later.md:15 past row; later.md:16 calendar-less row (日付が読めない); later.md:17 word row (日付が読めない); past.md; today.md)
others: plans_due 1 (owner projects/P/subprojects/S)"
check "the lowest tier reads only itself" "$(due projects/P/subprojects/S)" \
    "plans_due: 1 (日が来た先の事: sub.md)"
check "normal names its own and every lower tier, nearest first" "$(due normal)" \
    "plans_due: 1 (日が来た先の事: root.md)
others: plans_due 8 (owner projects/P)
others: plans_due 1 (owner projects/P/subprojects/S)"
check "a tier does not read the tiers above it" "$(due projects/P | grep -c 'root.md')" "0"

O="${T}/tiers-agent"
python3 "${TOOLING}/tests/helpers/sample_tree.py" "${O}" --form both
mkdir -p "${O}/.tooling/startup" "${O}/.tooling/lib"
cp -R "${A}/.tooling/." "${O}/.tooling/"
for tier in tiers/acme tiers/acme/tiers/inhouse tiers/acme/tiers/inhouse/tiers/widget tiers/vault/tiers/lab projects/solo; do
    plan "${O}/${tier}/plans/${tier##*/}.md" 'status: not-started' 'start: 2026-12-01'
done
odue() { (cd "${T}" && AGENT_TIER="$1" python3 "${O}/.tooling/startup/plans_due.py" --root "${O}" --today "${TODAY}" 2>&1); }
check "sample tree: normal names every tier of both forms, tiers/ first" "$(odue normal)" \
    "plans_due: 0
others: plans_due 1 (owner tiers/acme)
others: plans_due 1 (owner tiers/acme/tiers/inhouse)
others: plans_due 1 (owner tiers/acme/tiers/inhouse/tiers/widget)
others: plans_due 1 (owner tiers/vault/tiers/lab)
others: plans_due 1 (owner projects/solo)"
check "sample tree: a tier reads itself and what is below it, not the other branches" "$(odue tiers/acme)" \
    "plans_due: 1 (日が来た先の事: acme.md)
others: plans_due 1 (owner tiers/acme/tiers/inhouse)
others: plans_due 1 (owner tiers/acme/tiers/inhouse/tiers/widget)"
check "sample tree: a second tier reads itself and what is below it" "$(odue tiers/acme/tiers/inhouse)" \
    "plans_due: 1 (日が来た先の事: inhouse.md)
others: plans_due 1 (owner tiers/acme/tiers/inhouse/tiers/widget)"
check "sample tree: a tier git ignores reads the tier in it" "$(odue tiers/vault)" \
    "plans_due: 0
others: plans_due 1 (owner tiers/vault/tiers/lab)"

check "a today that is not a date is refused" "$(due projects/P 2026-13-01 | tail -n 1)" \
    "plans_due.py: error: --today は YYYY-MM-DD で書く"

policy() { # <status line>: the action policy that line brings up
    printf '%s\n' "$1" >"${T}/status"
    python3 "${TOOLING}/startup/action_policy.py" "${T}/status" "${A}"
}
check "plans_due >= 1 brings up the policy to start the work" "$(policy 'plans_due: 1 (日が来た先の事: x.md)' | grep -c 'plans_due >= 1')" "1"
check "plans_due: 0 brings up nothing" "$(policy 'plans_due: 0')" "action policy: nothing to act on (every line above is ok)"
check "a lower tier's others: plans_due line brings up the waking hand" \
    "$(policy 'others: plans_due 1 (owner projects/P)' | grep -c 'the AP tab wakes it')" "1"

echo "test-plans-due: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
