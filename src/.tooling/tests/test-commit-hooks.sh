#!/bin/bash
# Tests commit/precommit-conflict-check.sh and commit/setup-hooks.sh in a throwaway agent: a staged rule file that
# repeats a section another rule file already has is warned about and not stopped, the same holds for an md split
# out of a skill next to its SKILL.md while an md in a folder with no SKILL.md is not a rule file, a staged change to
# the capacity table of rules/always.md names the skills of the tiers staged with it (a tier's in tiers/ and one below
# it, as the sample tree in tests/helpers/sample_tree.py lays them out, and another one at the root), and installing the
# hook a second time leaves the hooks folder as the first install did.
#
#   bash .tooling/tests/test-commit-hooks.sh   (called by the template's `task ci`)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; cat "${T}/out" 2>/dev/null; fi
}
has() { grep -qF -- "$1" "${T}/out"; }

export GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "${GIT_CONFIG_GLOBAL}"
tgit() { git -C "${R}" -c user.name=t -c user.email=t@example.invalid "$@"; }

R="${T}/agent"
mkdir -p "${R}/.tooling/commit" "${R}/.tooling/lib" "${R}/rules" "${R}/.claude/skills/other" "${R}/.claude/skills/notes"
cp "${SRC}/commit/precommit-conflict-check.sh" "${SRC}/commit/setup-hooks.sh" "${R}/.tooling/commit/"
cp "${SRC}/lib/skill_files.py" "${R}/.tooling/lib/"
tgit init -q
printf '# rules\n\n## Keep what you find\n\ntext\n' > "${R}/rules/always.md"
tgit add -A
tgit commit -q -m first

# --- the warning ---------------------------------------------------------------------------------
warn_check() {
    (cd "${R}" && bash .tooling/commit/precommit-conflict-check.sh) > "${T}/out" 2>&1
}
printf '# other\n\n## A section of its own\n\ntext\n' > "${R}/.claude/skills/other/SKILL.md"
tgit add .claude/skills/other/SKILL.md
warn_check
check "a new section of its own exits 0" [ $? -eq 0 ]
check "a new section of its own says nothing" [ ! -s "${T}/out" ]

printf '# other\n\n## Keep what you find\n\ntext\n' > "${R}/.claude/skills/other/SKILL.md"
tgit add .claude/skills/other/SKILL.md
warn_check
check "a repeated section does not stop the commit" [ $? -eq 0 ]
check "the repeated section is named" has '"## Keep what you find" appears in multiple files'
check "the file that already had it is named" has "./rules/always.md"
check "the file that repeats it is named" has "./.claude/skills/other/SKILL.md"

tgit commit -q -m "a skill"
printf '# other, the part read later\n\n## Keep what you find\n\ntext\n' > "${R}/.claude/skills/other/second.md"
tgit add .claude/skills/other/second.md
warn_check
check "a section repeated in an md split out of a skill is named" has '"## Keep what you find" appears in multiple files'
check "the split md that repeats it is named" has "./.claude/skills/other/second.md"

tgit commit -q -m "a split skill"
printf '# notes\n\n## Keep what you find\n\ntext\n' > "${R}/.claude/skills/notes/draft.md"
tgit add .claude/skills/notes/draft.md
warn_check
check "an md in a folder with no SKILL.md is not a rule file" [ ! -s "${T}/out" ]
tgit commit -q -m "notes"

# --- the capacity-relaxation warning -------------------------------------------------------------
for skill in tiers/acme/.claude/skills/acme-skill tiers/acme/tiers/inhouse/.claude/skills/inhouse-skill \
             tiers/solo/.claude/skills/solo-skill; do
    mkdir -p "${R}/${skill}"
    printf '# skill\n\n## Its own\n\ntext\n' > "${R}/${skill}/SKILL.md"
    tgit add "${skill}/SKILL.md"
done
printf '| tier | 20 KB |\n' >> "${R}/rules/always.md"
tgit add rules/always.md
warn_check
check "a capacity change with other rule files does not stop the commit" [ $? -eq 0 ]
check "a capacity change with other rule files is warned about" has "capacity-relaxation reflex warning"
check "the skill of a tier in tiers/ staged with it is named" has "tiers/acme/.claude/skills/acme-skill/SKILL.md"
check "the skill of a tier below it staged with it is named" has "tiers/acme/tiers/inhouse/.claude/skills/inhouse-skill/SKILL.md"
check "the skill of another tier at the root staged with it is named" has "tiers/solo/.claude/skills/solo-skill/SKILL.md"
tgit commit -q -m "capacity"

printf '# shared\n\n| tier | 20 KB |\n' > "${R}/rules/base.md"
printf 'more\n' >> "${R}/tiers/solo/.claude/skills/solo-skill/SKILL.md"
tgit add rules/base.md tiers/solo/.claude/skills/solo-skill/SKILL.md
warn_check
check "a capacity change in rules/base.md with other rule files is warned about" has "capacity-relaxation reflex warning"
tgit commit -q -m "shared capacity"

mkdir -p "${R}/tiers/solo/rules"
printf '| tier | 21 KB |\n' >> "${R}/rules/always.md"
printf '# the tier\n' > "${R}/tiers/solo/rules/always.md"
tgit add rules/always.md tiers/solo/rules/always.md
warn_check
check "the rules of a tier staged with a capacity change are named" has "    tiers/solo/rules/always.md"
tgit commit -q -m "tier rules with a capacity change"

# --- installing the hook -------------------------------------------------------------------------
install_hooks() { bash "${R}/.tooling/commit/setup-hooks.sh" > "${T}/out" 2>&1; }
snapshot() { (cd "${R}/.git/hooks" && ls -l | awk 'NR > 1 { print $1, $NF }' && cat pre-commit); }

install_hooks
check "the first install exits 0" [ $? -eq 0 ]
check "the hook is installed and can run" [ -x "${R}/.git/hooks/pre-commit" ]
check "the hook calls the conflict check" grep -qF "precommit-conflict-check.sh" "${R}/.git/hooks/pre-commit"
snapshot > "${T}/first"
install_hooks
check "the second install exits 0" [ $? -eq 0 ]
snapshot > "${T}/second"
check "the second install leaves the hooks folder as it was" cmp -s "${T}/first" "${T}/second"

echo "test-commit-hooks: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
