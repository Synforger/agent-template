#!/bin/bash
# Tests startup/tree_checks.py: in a throwaway agent repo whose three checks are stand-ins, only red is printed, in the
# order duplicates, capacity, docs-check; a green check is not run again while the work tree is the same, and is after
# any change; red is not remembered; with a tier git cannot see into, the checks run every time.
#
#   bash .tooling/tests/test-tree-checks.sh
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# every folder a commit runs in is spelled from this one, so that the agent entry guard can read where it commits
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; echo "${out:-}" | sed 's/^/    /'; fi
}

A="${T}/agent"
mkdir -p "${A}/.tooling/startup" "${A}/.tooling/lib" "${A}/.tooling/docs-check"
cp "${TOOLING}/startup/tree_checks.py" "${A}/.tooling/startup/"
cp "${TOOLING}/lib/tier_paths.py" "${A}/.tooling/lib/"
printf '__pycache__/\n' >"${A}/.gitignore"
# each stand-in notes that it ran (outside the tree) and answers what its file says
export STUB="${T}/stub"
mkdir -p "${STUB}"
cat >"${A}/.tooling/startup/detect-duplicates.py" <<'PY'
import os, pathlib
stub = pathlib.Path(os.environ["STUB"])
with open(stub / "ran", "a") as ran:
    ran.write("duplicates\n")
pairs = stub / "pairs"
print("duplicates: files=1 chunks=1 dup_pairs=" + (pairs.read_text().strip() if pairs.exists() else "0"))
PY
cat >"${A}/.tooling/startup/check-static-capacity.sh" <<'SH'
echo capacity >>"${STUB}/ran"
[ -f "${STUB}/over" ] || { echo "static_capacity: OK (stand-in)"; exit 0; }
echo "static_capacity: 1 tier(s) over limit"
echo "  - agent parent: 2 B > 1 B"
exit 1
SH
cat >"${A}/.tooling/docs-check/docs-check.sh" <<'SH'
echo docs >>"${STUB}/ran"
[ -f "${STUB}/broken" ] || { echo "PASS: 3"; echo "WARN: 1"; echo "FAIL: 0"; exit 0; }
echo "  FAIL: stand-in breakage"
printf 'PASS: 3\nWARN: 0\n\033[31mFAIL: 1\033[0m\n'
exit 1
SH
git -C "${T}/agent" init -q
git -C "${T}/agent" config user.name t
git -C "${T}/agent" config user.email noreply@github.com
git -C "${T}/agent" add -- .tooling .gitignore
git -C "${T}/agent" commit -qm first

run() {
    : >"${STUB}/ran"
    out="$(cd "${T}" && python3 "${A}/.tooling/startup/tree_checks.py" 2>&1)"
}
ran() { [ "$(sort "${STUB}/ran" | tr '\n' ' ')" = "$1" ]; }
ALL="capacity docs duplicates "
silent() { [ -z "${out}" ]; }

run
check "green checks print nothing" silent
check "and each ran" ran "${ALL}"
run
check "the same tree is not checked again" ran ""
echo note >"${A}/note.md"
run
check "a new file runs them again" ran "${ALL}"
echo more >>"${A}/note.md"
run
check "so does an edit of it" ran "${ALL}"
echo note >"${A}/下書き の 1.md"
run
run
check "a tree with a file whose name git quotes is still remembered" ran ""

echo 2 >"${STUB}/pairs"
: >"${STUB}/over"
: >"${STUB}/broken"
echo again >>"${A}/note.md"
run
check "red checks print their lines in order, without colour" [ "${out}" = "duplicates: files=1 chunks=1 dup_pairs=2
static_capacity: 1 tier(s) over limit
  - agent parent: 2 B > 1 B
docs-check: PASS: 3 WARN: 0 FAIL: 1
  fail: stand-in breakage" ]
run
check "red is not remembered" ran "${ALL}"
rm "${STUB}/pairs" "${STUB}/over"
run
run
check "only the check still red runs again" ran "docs "
rm "${STUB}/broken"

# a tier git cannot see into: a change there would not change the value
mkdir -p "${A}/projects/hidden"
echo '# tier' >"${A}/projects/hidden/_README.md"
echo 'projects/' >>"${A}/.gitignore"
run
run
check "with a tier git does not see, the checks run every time" ran "${ALL}"
rm -rf "${A}/projects"

rm "${A}/.tooling/docs-check/docs-check.sh" "${A}/.tooling/startup/check-static-capacity.sh" "${A}/.tooling/startup/detect-duplicates.py"
run
check "missing scripts are named" [ "${out}" = "duplicates: (skipped, script not found)
docs-check: (script not found)" ]

echo "test-tree-checks: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
