#!/bin/bash
# Tests startup/detect-stale-rules.sh: rule files with no commit in 7 days are counted and listed, however many levels
# of tiers hold them; a file changed lately, a `stable: true` file and a tier's _README.md are not candidates.
# On the shared sample tree (tests/helpers/sample_tree.py) the rules and skills of the tiers are
# counted like those at the root, and a tier git ignores is not.
#
#   bash .tooling/tests/test-stale-rules.sh   (called by the template's `task ci`)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
# no guard on this machine's side: the script asks the entry guard about the tiers (lib/tier_paths.py), and with no file
# there it falls back to boundary.txt, which no tree here holds
export AREA_GUARD_HOOK="${T}/no-guard.py"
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
DEEP="tiers/p/tiers/s/tiers/d"
mkdir -p "${R}/.tooling/startup" "${R}/.tooling/lib" "${R}/rules" "${R}/profile" "${R}/${DEEP}/rules"
cp "${SRC}/startup/detect-stale-rules.sh" "${R}/.tooling/startup/"
cp "${SRC}/lib/tier_paths.py" "${R}/.tooling/lib/"
tgit init -q

# committed long ago
printf 'old\n' > "${R}/rules/always.md"
printf 'old\n' > "${R}/rules/base.md"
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
check "the summary counts the three old rule files out of four" [ "${out}" = "stale_rules: total=4 stale(7d)=3" ]
out="$(run)"
check "the list names the old rule at the root" has "./rules/always.md (last commit: 2020-01-01)"
check "the list names the old shared rules" has "./rules/base.md (last commit: 2020-01-01)"
check "the list names the old rule at the third level" has "./${DEEP}/rules/always.md (last commit: 2020-01-01)"
check "a file changed lately is not listed" lacks "profile/profile.md"
check "a stable file is not listed" lacks "principles.md"
check "a tier's _README.md is not listed" lacks "${DEEP}/_README.md"

# --- the sample tree --------------------------------------------------------------------------------
R="${T}/tiers-agent"
python3 "${SRC}/tests/helpers/sample_tree.py" "${R}"
mkdir -p "${R}/.tooling/startup" "${R}/.tooling/lib"
cp "${SRC}/startup/detect-stale-rules.sh" "${R}/.tooling/startup/"
cp "${SRC}/lib/tier_paths.py" "${R}/.tooling/lib/"
printf -- '---\nstable: true\n---\n' > "${R}/tiers/_template-tier/rules/always.md"
tgit init -q
tgit add -A
GIT_AUTHOR_DATE="2020-01-01T00:00:00Z" GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" tgit commit -q -m old
printf 'new\n' >> "${R}/tiers/acme/tiers/inhouse/rules/always.md"
tgit commit -q -am new
out="$(run)"
check "sample tree: the old rule of a tier is named" has "./tiers/acme/rules/always.md (last commit: 2020-01-01)"
check "sample tree: the old skill of a tier is named" has "./tiers/acme/.claude/skills/acme-skill/SKILL.md (last commit: 2020-01-01)"
check "sample tree: the old rule of a deep tier is named" \
    has "./tiers/acme/tiers/inhouse/tiers/widget/tiers/gear/rules/always.md (last commit: 2020-01-01)"
check "sample tree: a rule changed lately is not listed" lacks "tiers/acme/tiers/inhouse/rules/always.md"
check "sample tree: the rules of a tier git ignores are not listed" lacks "tiers/vault/"
check "sample tree: the stable rule of the template is not listed" lacks "_template-tier"

echo "test-stale-rules: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
