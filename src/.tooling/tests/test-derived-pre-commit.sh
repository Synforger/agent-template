#!/bin/bash
# Tests the commit hook a derived agent gets (.githooks/pre-commit) in a throwaway agent, called on what is staged as git
# calls it: the agent's own steps in .githooks/pre-commit.repo run when the file exists and a failing one stops the
# commit, the hook passes without the file, a file over the capacity it declares stops the commit (a file the commit
# leaves out only warns), and an md the commit
# names that docs-check would turn red (no frontmatter, a rule statement in the negative) stops it too, while a red md the
# commit does not name does not. A commit that stages .tooling runs only the tests the contract table names for it, side
# by side: a red one stops the commit, one that has not finished within the gate's minute is deferred (the commit goes on,
# and a line in the state folder says why), and staged files that are all the template version the last sync copied run
# nothing.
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
cp "${TOOLING}/commit/select_tests.py" "${TOOLING}/commit/run_gate_tests.py" "${TOOLING}/commit/synced_copy.py" "${R}/.tooling/commit/"
# the hook's records and the template clone live in a throwaway platform, never the machine's
PLATFORM="${T}/platform"
export AGENT_PLATFORM_ROOT="${PLATFORM}"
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
git -C "${R}" -c user.name=test -c user.email=test@example.invalid commit -q --no-verify -m "small big.md" -- big.md note.txt || echo "FAIL: the setup commit"
{ printf -- '---\ntitle: big\ncapacity: 1KB\n---\n'; head -c 2000 /dev/zero | tr '\0' x; echo; } > "${R}/big.md"
echo two > "${R}/note.txt"
hook note.txt
check "an unstaged edit over its capacity in another file does not stop this commit" [ $? -eq 0 ]
check "it is named as a warning" has "WARN"
printf -- '---\ntitle: small\ncapacity: 1KB\n---\nshort\n' > "${R}/big.md"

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

# --- the tests a .tooling change selects ------------------------------------------------------------------------------
mkdir -p "${R}/.tooling/tests"
for name in ok ok2; do printf 'exit 0\n' > "${R}/.tooling/tests/test-${name}.sh"; done
printf 'exit 3\n' > "${R}/.tooling/tests/test-red.sh"
printf 'sleep 300 &\nwait\n' > "${R}/.tooling/tests/test-slow.sh"
cat > "${R}/.tooling/contracts.base.txt" <<'EOF'
tool-a.sh | tests/test-ok.sh   | a runs its test
tool-b.sh | tests/test-slow.sh | b runs a test that does not finish
tool-c.sh | tests/test-red.sh  | c runs a red test
tool-d.sh | tests/test-ok2.sh  | d runs its test
EOF
for name in a b c d; do printf '# tool %s\n' "${name}" > "${R}/.tooling/tool-${name}.sh"; done
tooling_hook() { # <path>...: stage the paths and run the hook as git does
    git -C "${R}" reset -q
    git -C "${R}" add -- "$@"
    (cd "${R}" && bash .githooks/pre-commit) > "${T}/out" 2>&1
}
gate_over_rows() { cat "${PLATFORM}/state/test-times/commit-gate-over.jsonl" 2>/dev/null; }

tooling_hook .tooling/tool-a.sh
check "a .tooling file selects the tests its contract row names, and they pass" [ $? -eq 0 ]
check "it says how many of the agent's tests it ran" has "tooling tests: 1 of 4 passed in"
check "it does not run the other tests" lacks "tooling test failed"
check "a gate within its minute records nothing" [ -z "$(gate_over_rows)" ]

tooling_hook .tooling/tool-c.sh
check "a red selected test stops the commit" [ $? -ne 0 ]
check "it names the test" has "tooling test failed: .tooling/tests/test-red.sh (run it to see why)"

# the gate budget: a test that has not finished within it is deferred, not red
git -C "${R}" reset -q
git -C "${R}" add -- .tooling/tool-a.sh .tooling/tool-b.sh
(cd "${R}" && python3 .tooling/commit/run_gate_tests.py --root "${R}" --budget 2) > "${T}/out" 2>&1
check "a test that does not finish within the budget does not stop the commit" [ $? -eq 0 ]
check "the finished test counts as passed and the other is named as deferred" has "tooling tests: 1 of 4 passed in"
check "the deferred test is named with the budget" has "1 deferred past the 2s budget: .tooling/tests/test-slow.sh"
check "the gate says it went over and where the record is" has "commit gate:"
check "the record names the state folder file" has "${PLATFORM}/state/test-times/commit-gate-over.jsonl"
check "one row is written" [ "$(gate_over_rows | wc -l | tr -d ' ')" -eq 1 ]
check "the row has the tests that ran and the deferred one" bash -c 'python3 -I -c "
import json, sys
row = json.loads(sys.stdin.read())
assert row[\"ran\"] == [\".tooling/tests/test-ok.sh\"], row
assert row[\"deferred\"] == [\".tooling/tests/test-slow.sh\"], row
assert row[\"budget_seconds\"] == 2, row
assert 1.5 <= row[\"gate_seconds\"] < 20, row
" <<< "$1"' _ "$(gate_over_rows)"
check "the row says which staged file chose each test" bash -c 'python3 -I -c "
import json, sys
row = json.loads(sys.stdin.read())
assert row[\"selected_by\"] == {\".tooling/tests/test-ok.sh\": [\".tooling/tool-a.sh\"], \".tooling/tests/test-slow.sh\": [\".tooling/tool-b.sh\"]}, row
assert \"did not finish within the 2s budget\" in row[\"reason\"], row
assert row[\"at\"].endswith(\"+00:00\"), row
" <<< "$1"' _ "$(gate_over_rows)"

# a code file no contract row names selects nothing: the gate does not fall back to every test, it names the file
printf '# tool e, in no contract row\n' > "${R}/.tooling/tool-e.sh"
tooling_hook .tooling/tool-a.sh .tooling/tool-e.sh
check "a code file no contract row names does not stop the commit" [ $? -eq 0 ]
check "it is named, with what to do" has "no test is selected for .tooling/tool-e.sh (no contract row names them; add a row to .tooling/contracts.txt"
check "and only the tests the other files select run, not every test" has "tooling tests: 1 of 4 passed in"

# the sync's form: the paths it copied come in a file, nothing needs to be staged, and its record names it
git -C "${R}" reset -q
printf '%s\n' .tooling/tool-a.sh .tooling/tool-d.sh .tooling/tool-b.sh rules/always.md > "${T}/copied.txt"
(cd "${R}" && python3 .tooling/commit/run_gate_tests.py --root "${R}" --paths-file "${T}/copied.txt" --budget 2 --source sync) > "${T}/out" 2>&1
check "the paths a sync copied select their tests and run them without staging anything" [ $? -eq 0 ]
check "the tests those paths select ran and the one that did not finish is deferred" has "tooling tests: 2 of 4 passed in"
check "the line about going over names the sync" has "sync: "
check "the record row names the sync" bash -c 'tail -n 1 "$1" | grep -qF "\"source\": \"sync\""' _ "${PLATFORM}/state/test-times/commit-gate-over.jsonl"
check "a path outside .tooling selects nothing" lacks "rules/always.md"

# a gate that began long ago has no minute left: nothing starts, everything is deferred
git -C "${R}" reset -q
git -C "${R}" add -- .tooling/tool-a.sh
(cd "${R}" && python3 .tooling/commit/run_gate_tests.py --root "${R}" --gate-started "$(( $(date +%s) - 100 ))") > "${T}/out" 2>&1
check "a gate already past its minute defers every selected test and still passes" [ $? -eq 0 ]
check "it names the test it did not start" has "deferred past the 60s budget: .tooling/tests/test-ok.sh"

# --- staged files that are all the template version the last sync copied run nothing -----------------------------------
TEMPLATE="${PLATFORM}/tools/agent-template"
mkdir -p "${TEMPLATE}/src/.tooling"
git -C "${TEMPLATE}" init -q -b develop
printf '# tool a\n' > "${TEMPLATE}/src/.tooling/tool-a.sh"
printf '# a tool the template changed\n' > "${TEMPLATE}/src/.tooling/tool-d.sh"
git -C "${TEMPLATE}" add -A
git -C "${TEMPLATE}" -c core.hooksPath=/dev/null -c user.name=t -c user.email=t@example.invalid commit -q -m template
SYNCED="$(git -C "${TEMPLATE}" rev-parse HEAD)"
printf '# synced from base: %s\n' "${SYNCED}" > "${R}/.synced-paths.txt"
skipped_line="tooling tests: skipped, the staged files are the template's ${SYNCED:0:7} that its CI tested"

tooling_hook .tooling/tool-a.sh
check "files that are the template's recorded version are not tested" [ $? -eq 0 ]
check "it says so, with the short version" has "${skipped_line}"
check "and runs no test" lacks "passed in"

printf '# a tool the template changed\n' > "${R}/.tooling/tool-d.sh"
tooling_hook .tooling/tool-a.sh .tooling/tool-d.sh
check "two files that are both the template's version are not tested" has "${skipped_line}"

printf '# tool d, edited in this agent\n' > "${R}/.tooling/tool-d.sh"
tooling_hook .tooling/tool-a.sh .tooling/tool-d.sh
check "one file that differs from the template makes the commit run its tests as before" [ $? -eq 0 ]
check "it does not say skipped" lacks "skipped"
check "and runs the tests both files select" has "tooling tests: 2 of 4 passed in"

tooling_hook .tooling/tool-a.sh .tooling/tool-c.sh
check "a file the template does not have is tested (a red one still stops the commit)" [ $? -ne 0 ]
check "it does not say skipped for it" lacks "skipped"

printf '# synced from base: %s\n' "$(printf 'f%.0s' $(seq 1 40))" > "${R}/.synced-paths.txt"
tooling_hook .tooling/tool-a.sh
check "a recorded version the template clone does not hold is tested" has "tooling tests: 1 of 4 passed in"
check "and not skipped" lacks "skipped"

printf '# no record here\n' > "${R}/.synced-paths.txt"
tooling_hook .tooling/tool-a.sh
check "a .synced-paths.txt with no record line is tested" has "tooling tests: 1 of 4 passed in"

printf '# synced from base: %s\n' "${SYNCED}" > "${R}/.synced-paths.txt"
AGENT_PLATFORM_ROOT="${T}/no-platform" tooling_hook .tooling/tool-a.sh
check "a machine with no template clone tests (it leans on running them)" has "tooling tests: 1 of 4 passed in"
check "and does not say skipped" lacks "skipped"

# the judgement itself: a deletion, a changed mode and nothing staged are never a copy of the template
judge_copy() { # <python expression using Change and is_template_copy>
    python3 -I -c '
import sys
sys.path.insert(0, sys.argv[1])
from select_tests import Change
from synced_copy import is_template_copy
blob = "a" * 40
sys.exit(0 if eval(sys.argv[2]) else 1)' "${R}/.tooling/commit" "$1"
}
check "a staged file with the template's mode and blob is a copy" judge_copy 'is_template_copy([Change(".tooling/x.sh", False, "100644", blob)], {"src/.tooling/x.sh": ("100644", blob)})'
check "a changed mode is not" judge_copy 'not is_template_copy([Change(".tooling/x.sh", True, "100755", blob)], {"src/.tooling/x.sh": ("100644", blob)})'
check "a deletion is not, even where the template has no such file" judge_copy 'not is_template_copy([Change(".tooling/x.sh", False, "000000", "0" * 40)], {})'
check "nothing staged under .tooling is not" judge_copy 'not is_template_copy([Change("rules/always.md", False, "100644", blob)], {})'
check "a staged file outside .tooling does not count against the copy" judge_copy 'is_template_copy([Change(".tooling/x.sh", False, "100644", blob), Change("rules/always.md", False, "100644", "b" * 40)], {"src/.tooling/x.sh": ("100644", blob)})'

echo "test-derived-pre-commit: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
