#!/bin/bash
# Tests startup/detect-stale-rules.sh: rule files with no commit in 7 days are counted and listed, however many levels
# of subprojects hold them; a file changed lately, a `stable: true` file and a tier's _README.md are not candidates.
# On the shared sample tree (tests/helpers/sample_tree.py) the rules and skills of the orgs and of the projects in them are
# counted like those of a project at the root, and a tier git ignores is not.
#
#   bash .tooling/tests/test-stale-rules.sh   (called by the template's `task ci`)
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
lacks() { ! grep -qF -- "$1" <<< "${out}"; }

export GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "${GIT_CONFIG_GLOBAL}"
tgit() { git -C "${R}" -c user.name=t -c user.email=t@example.invalid "$@"; }

R="${T}/agent"
DEEP="projects/p/subprojects/s/subprojects/d"
mkdir -p "${R}/.tooling/startup" "${R}/rules" "${R}/profile" "${R}/${DEEP}/rules"
cp "${SRC}/startup/detect-stale-rules.sh" "${R}/.tooling/startup/"
tgit init -q

# committed long ago
printf 'old\n' > "${R}/rules/always.md"
printf 'old\n' > "${R}/${DEEP}/rules/always.md"
printf 'old\n' > "${R}/${DEEP}/_README.md"
printf -- '---\nstable: true\n---\nold\n' > "${R}/profile/principles.md"
tgit add -A
GIT_AUTHOR_DATE="2020-01-01T00:00:00Z" GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" tgit commit -q -m old
# committed now
printf 'new\n' > "${R}/profile/profile.md"
tgit add -A
tgit commit -q -m new

run() { (cd "${R}" && bash .tooling/startup/detect-stale-rules.sh "$@" 2>&1); }

out="$(run --summary)"
check "the summary counts the two old rule files out of three" [ "${out}" = "stale_rules: total=3 stale(7d)=2" ]
out="$(run)"
check "the list names the old rule at the root" has "./rules/always.md (last commit: 2020-01-01)"
check "the list names the old rule at the third level" has "./${DEEP}/rules/always.md (last commit: 2020-01-01)"
check "a file changed lately is not listed" lacks "profile/profile.md"
check "a stable file is not listed" lacks "principles.md"
check "a tier's _README.md is not listed" lacks "${DEEP}/_README.md"

# --- the sample tree with orgs ----------------------------------------------------------------------
R="${T}/orgs-agent"
python3 "${SRC}/tests/helpers/sample_tree.py" "${R}"
mkdir -p "${R}/.tooling/startup"
cp "${SRC}/startup/detect-stale-rules.sh" "${R}/.tooling/startup/"
printf -- '---\nstable: true\n---\n' > "${R}/orgs/_template-org/rules/always.md"
tgit init -q
tgit add -A
GIT_AUTHOR_DATE="2020-01-01T00:00:00Z" GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" tgit commit -q -m old
printf 'new\n' >> "${R}/orgs/acme/projects/inhouse/rules/always.md"
tgit commit -q -am new
out="$(run)"
check "sample tree: the old rule of an org is named" has "./orgs/acme/rules/always.md (last commit: 2020-01-01)"
check "sample tree: the old skill of an org is named" has "./orgs/acme/.claude/skills/acme-skill/SKILL.md (last commit: 2020-01-01)"
check "sample tree: the old rule of the second level under a project of an org is named" \
    has "./orgs/acme/projects/inhouse/subprojects/widget/subprojects/gear/rules/always.md (last commit: 2020-01-01)"
check "sample tree: the old rule of a project at the root is named as before" has "./projects/solo/rules/always.md (last commit: 2020-01-01)"
check "sample tree: a rule of a project in an org changed lately is not listed" lacks "orgs/acme/projects/inhouse/rules/always.md"
check "sample tree: the rules of an org git ignores are not listed" lacks "orgs/vault/"
check "sample tree: the stable rule of the org template is not listed" lacks "_template-org"

echo "test-stale-rules: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
