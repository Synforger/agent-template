#!/bin/bash
# Tests startup/detect-duplicates.py: a passage that two rule files share, in a section of each, is reported as that
# pair, by its two files in the summary and by its two sections in the report file; sections that share nothing, or only a
# path written without quotes, are not reported.
#
#   bash .tooling/tests/test-detect-duplicates.sh   (called by the template's `task ci`)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; echo "${out:-}"; fi
}
has() { grep -qF -- "$1" <<< "${out}"; }

R="${T}/agent"
DEEP="tiers/p/tiers/s"
mkdir -p "${R}/.tooling/startup" "${R}/.tooling/lib" "${R}/.claude/skills/one" "${R}/${DEEP}/.claude/skills/two"
echo '# tier' > "${R}/tiers/p/_README.md"
echo '# tier' > "${R}/${DEEP}/_README.md"
cp "${SRC}/startup/detect-duplicates.py" "${R}/.tooling/startup/"
cp "${SRC}/lib/tier_paths.py" "${R}/.tooling/lib/"
SHARED="Read the whole record from its first line to its last before saying that a step was never run by anyone."
OTHER="Measure the thing itself on the machine that runs it, and write down the number together with its unit."
skill() { # <path> <heading> <body>
    printf -- '---\ntitle: t\n---\n\n## %s\n\n%s\n' "$2" "$3" > "$1"
}
run() { (cd "${R}" && python3 .tooling/startup/detect-duplicates.py "$@" 2>&1); }

skill "${R}/.claude/skills/one/SKILL.md" "first" "${SHARED}"
skill "${R}/${DEEP}/.claude/skills/two/SKILL.md" "second" "${OTHER}"
out="$(run --summary)"
check "sections that share nothing are no pair" has "dup_pairs=0"

skill "${R}/${DEEP}/.claude/skills/two/SKILL.md" "second" "${SHARED}"
PAIR=".claude/skills/one/SKILL.md#first  vs  ${DEEP}/.claude/skills/two/SKILL.md#second"
out="$(run --summary)"
check "a shared passage is counted as one pair" has "dup_pairs=1"
check "the summary names the two files of the pair on its own line" has "  pair: .claude/skills/one/SKILL.md ${DEEP}/.claude/skills/two/SKILL.md"
run > /dev/null
out="$(cat "${R}/.tooling/_output/duplicates.md" 2>&1)"
check "the report file names the pair" has "## ${PAIR}"
check "the report file quotes the shared passage" has "${SHARED}"

LONG_PATH="tiers/company/tiers/department/tiers/product-line/tiers/one-product/work/12-setup/notes.md"
skill "${R}/.claude/skills/one/SKILL.md" "first" "Each tab writes its own notes under ${LONG_PATH} and nowhere else."
skill "${R}/${DEEP}/.claude/skills/two/SKILL.md" "second" "Name the files by their date; the place is ${LONG_PATH} for this tier."
out="$(run --summary)"
check "two sections that only name the same unquoted path are no pair" has "dup_pairs=0"

skill "${R}/.claude/skills/one/SKILL.md" "first" "${SHARED} See ${LONG_PATH}."
skill "${R}/${DEEP}/.claude/skills/two/SKILL.md" "second" "${SHARED} See ${LONG_PATH}."
out="$(run --summary)"
check "a shared passage next to a shared path is still a pair" has "dup_pairs=1"

rm "${R}/.claude/skills/one/SKILL.md" "${R}/${DEEP}/.claude/skills/two/SKILL.md"
mkdir -p "${R}/rules"
skill "${R}/rules/base.md" "shared" "${SHARED}"
skill "${R}/rules/always.md" "own" "${SHARED}"
out="$(run --summary)"
check "a passage written in both rules/base.md and rules/always.md is a pair" has "  pair: rules/base.md rules/always.md"

echo "test-detect-duplicates: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
