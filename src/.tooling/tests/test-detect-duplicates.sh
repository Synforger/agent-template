#!/bin/bash
# Tests startup/detect-duplicates.py: a passage that two rule files share, in a section of each, is reported as that
# pair, by its two files in the summary and by its two sections in the report file; sections that share nothing are not reported.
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
DEEP="projects/p/subprojects/s"
mkdir -p "${R}/.tooling/startup" "${R}/.tooling/lib" "${R}/.claude/skills/one" "${R}/${DEEP}/.claude/skills/two"
echo '# tier' > "${R}/projects/p/_README.md"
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

echo "test-detect-duplicates: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
