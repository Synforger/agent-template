#!/bin/bash
# Tests the commit hook a derived agent gets (.githooks/pre-commit) in a throwaway agent, called on what is staged as git
# calls it: the agent's own steps in .githooks/pre-commit.repo run when the file exists and a failing one stops the
# commit, the hook passes without the file, a file over the capacity it declares stops the commit, and an md the commit
# names that docs-check would turn red (no frontmatter, a rule statement in the negative) stops it too, while a red md the
# commit does not name does not.
#
#   bash .tooling/tests/test-derived-pre-commit.sh   (called by the template's `task ci`)
set -uo pipefail

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="${TOOLING}/../.githooks/pre-commit"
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
lacks() { ! grep -qF -- "$1" "${T}/out"; }

R="${T}/agent"
mkdir -p "${R}/.githooks" "${R}/.tooling/commit" "${R}/.tooling/startup" "${R}/.tooling/docs-check"
cp "${HOOK}" "${R}/.githooks/pre-commit"
cp "${TOOLING}/commit/check-conflict-markers.sh" "${TOOLING}/commit/check_staged_docs.py" "${R}/.tooling/commit/"
cp -R "${TOOLING}/lib" "${R}/.tooling/lib"
cp "${TOOLING}"/docs-check/*.py "${R}/.tooling/docs-check/"
# the steps that need the whole agent are stand-ins that pass
printf '#!/usr/bin/env bash\nexit 0\n' > "${R}/.tooling/startup/check-static-capacity.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "${R}/.tooling/commit/precommit-conflict-check.sh"
chmod +x "${R}/.tooling/startup/check-static-capacity.sh" "${R}/.tooling/commit/precommit-conflict-check.sh"
git -C "${R}" init -q -b work

hook() { # <path>: stage the path and run the hook as git does, from the repository's root
    git -C "${R}" add -- "$1"
    (cd "${R}" && bash .githooks/pre-commit) > "${T}/out" 2>&1
}

# --- no pre-commit.repo
echo one > "${R}/note.txt"
hook note.txt
check "the hook passes without pre-commit.repo" [ $? -eq 0 ]

# --- pre-commit.repo
cat > "${R}/.githooks/pre-commit.repo" <<'SH'
#!/bin/bash
echo "repo step ran" >> "${PWD}/repo-step.log"
[ ! -f "${PWD}/refuse" ]
SH
hook note.txt
check "the hook passes when the repo step passes" [ $? -eq 0 ]
check "the repo step ran once, in the repository's root" [ "$(grep -c 'repo step ran' "${R}/repo-step.log")" -eq 1 ]

touch "${R}/refuse"
hook note.txt
check "a failing repo step stops the commit" [ $? -ne 0 ]
check "the repo step ran before the shared steps each time" [ "$(grep -c 'repo step ran' "${R}/repo-step.log")" -eq 2 ]
rm "${R}/refuse"
hook note.txt
check "the hook passes again once the repo step passes" [ $? -eq 0 ]

# --- the capacity a file declares
{ printf -- '---\ntitle: big\ncapacity: 1KB\n---\n'; head -c 2000 /dev/zero | tr '\0' x; echo; } > "${R}/big.md"
hook big.md
check "a file over its declared capacity stops the commit" [ $? -ne 0 ]
check "it names the file" has "big.md"
check "and says the declared capacity is exceeded" has "declared capacity exceeded"
printf -- '---\ntitle: small\ncapacity: 1KB\n---\nshort\n' > "${R}/big.md"
hook big.md
check "a file within its declared capacity passes" [ $? -eq 0 ]

# --- the docs-check reds of the md a commit names
git -C "${R}" reset -q
mkdir -p "${R}/rules"
good() { printf -- '---\ntitle: %s\ndescription: a doc\n---\n\nbody\n' "$1" > "${R}/$2"; }

good good good.md
hook good.md
check "a correct md passes" [ $? -eq 0 ]
check "and says how many it checked" has "1 md named, no red"
git -C "${R}" reset -q

printf 'no frontmatter here\n' > "${R}/headless.md"
hook headless.md
check "an md with no frontmatter stops the commit" [ $? -ne 0 ]
check "it names the file" has "docs-check: headless.md"
check "and the reason" has "no frontmatter"
git -C "${R}" reset -q

printf -- '---\ntitle: rules\ndescription: rules\n---\n\n### 落ちた段だけ直して投げ直さない\n' > "${R}/rules/always.md"
hook rules/always.md
check "a rule statement in the negative stops the commit" [ $? -ne 0 ]
check "it names the file and the line" has "docs-check: rules/always.md:6"
check "and the reason" has "主文が否定形"
git -C "${R}" reset -q

# the reds above are still in the tree: a commit that names other files is not stopped by them
hook good.md
check "a red md the commit does not name does not stop it" [ $? -eq 0 ]
git -C "${R}" reset -q
hook note.txt
check "a commit with no md passes" [ $? -eq 0 ]
check "and does not run the md check" lacks "docs-check:"
git -C "${R}" reset -q

echo "test-derived-pre-commit: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
