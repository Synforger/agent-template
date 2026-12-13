#!/bin/bash
# Tests the synced-paths step of this repository's commit steps (.githooks/pre-commit.repo) in a throwaway repository, run as git
# runs it, from the root: a commit that adds a file under src/ without listing it in .synced-paths.txt, or deletes a listed file
# and leaves its line, is stopped and the file is named; a listed file, a changed file and a commit with nothing under src/ pass.
# The steps beside it (the docs check, the conflict markers, the capacity) are stand-ins that pass.
#
#   bash .tooling/local-ci/test-pre-commit-repo.sh   (called by `task ci`)
set -uo pipefail

LOCAL_CI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STEPS="${LOCAL_CI}/../../.githooks/pre-commit.repo"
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

R="${T}/repo"
mkdir -p "${R}/.githooks" "${R}/.tooling/local-ci" "${R}/src/.tooling/commit"
cp "${STEPS}" "${R}/.githooks/pre-commit.repo"
cp "${LOCAL_CI}/synced-paths-check.sh" "${LOCAL_CI}/machine_wide_deps.py" "${LOCAL_CI}/machine_wide_uses.py" "${LOCAL_CI}/shipped_tree.py" \
    "${R}/.tooling/local-ci/"
for stand_in in .tooling/local-ci/docs-check.sh src/.tooling/commit/check-conflict-markers.sh .tooling/local-ci/test-shipped-capacity.sh; do
    printf '#!/bin/bash\nexit 0\n' > "${R}/${stand_in}"
done
git -C "${R}" init -q -b work
STAND_IN_LIST='.tooling/commit/check-conflict-markers.sh'
printf '%s\n.tooling/listed.sh\n' "${STAND_IN_LIST}" > "${R}/.synced-paths.txt"
printf '#!/bin/bash\n' > "${R}/src/.tooling/listed.sh"
git -C "${R}" add -A
git -C "${R}" -c user.name=fixture -c user.email=fixture@example.com commit -q --no-verify -m base

stage() { git -C "${R}" add -- "$@"; }
unstage() { git -C "${R}" reset -q; }
steps() { (cd "${R}" && bash .githooks/pre-commit.repo) > "${T}/out" 2>&1; }

printf '#!/bin/bash\n' > "${R}/src/.tooling/new.sh"
stage src/.tooling/new.sh
steps
check "a file added under src/ and not listed stops the commit" [ $? -ne 0 ]
check "the check names the file" has "new.sh"
check "and the step says how to fix it" has "list the file in .synced-paths.txt"

printf '.tooling/new.sh\n' >> "${R}/.synced-paths.txt"
stage .synced-paths.txt
steps
check "the same file once listed passes" [ $? -eq 0 ]
unstage

# the unlisted file is gone from the list again: only a commit that adds or deletes under src/ runs the check
printf '%s\n.tooling/listed.sh\n' "${STAND_IN_LIST}" > "${R}/.synced-paths.txt"
echo "# changed" >> "${R}/src/.tooling/listed.sh"
stage src/.tooling/listed.sh
steps
check "a changed file under src/ passes while another is unlisted (the check did not run)" [ $? -eq 0 ]
unstage
echo readme > "${R}/README.md"
stage README.md
steps
check "a commit with nothing under src/ passes while another is unlisted (the check did not run)" [ $? -eq 0 ]
unstage

rm "${R}/src/.tooling/new.sh"
git -C "${R}" rm -q --cached -f src/.tooling/listed.sh
rm -f "${R}/src/.tooling/listed.sh"
steps
check "deleting a listed file and leaving its line stops the commit" [ $? -ne 0 ]
check "the check names the dead line" has "listed.sh"

printf '%s\n' "${STAND_IN_LIST}" > "${R}/.synced-paths.txt"
stage .synced-paths.txt
steps
check "deleting the file and its line together passes" [ $? -eq 0 ]

echo "test-pre-commit-repo: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
