#!/bin/bash
# Tests session-end/close-checks.sh and session-end/close-push.sh: in a throwaway agent repo whose steps are stand-ins
# (each notes that it ran and exits with the code it is given), the checks all run and one red step turns the whole
# call red; the steps that read the tree are not run again while it is the same, and are after any change; the push
# script commits only the named paths, tries a refused push once more, and names the stage it stops at.
#
#   bash .tooling/tests/test-close-checks.sh   (called by the template's `task ci`)
set -uo pipefail

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# every folder a commit runs in is spelled from this one, so that the agent entry guard can read where it commits
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
has() { grep -qF -- "$1" <<<"${out}"; }
hasnt() { ! has "$1"; }

# the throwaway repos sign with a name of their own; this machine's git hooks scan their commits and pushes as any other
named() { git -C "$1" config user.name t && git -C "$1" config user.email noreply@github.com; }
export STUB="${T}/stub" CLAUDE_CODE_SESSION_ID="" AGENT_TIER=""
mkdir -p "${STUB}"

shell_stub() { # <path> <name> <line...>
    local path="$1" name="$2" line
    shift 2
    {
        echo '#!/usr/bin/env bash'
        echo "echo \"${name} \$*\" >>\"\${STUB}/calls\""
        for line in "$@"; do printf 'printf "%%b\\n" %q\n' "${line}"; done
        echo "exit \"\$(cat \"\${STUB}/code-${name}\" 2>/dev/null || echo 0)\""
    } >"${path}"
}
python_stub() { # <path> <name>
    cat >"$1" <<PY
import os, pathlib, sys, time
stub = pathlib.Path(os.environ["STUB"])
with open(stub / "calls", "a") as calls:
    calls.write("$2 " + " ".join(sys.argv[1:]) + "\n")
if "$2" == "duplicates":  # like the real one, it writes a file that differs every time
    pathlib.Path(".tooling/_output").mkdir(parents=True, exist_ok=True)
    pathlib.Path(".tooling/_output/duplicates.md").write_text(str(time.time_ns()))
print("detail of $2")
print("$2 summary")
code = stub / "code-$2"
sys.exit(int(code.read_text()) if code.exists() else 0)
PY
}

# the repo every throwaway agent is copied from
SEED="${T}/seed"
mkdir -p "${SEED}/.tooling/session-end" "${SEED}/.tooling/startup" "${SEED}/.tooling/docs-check" "${SEED}/journal/day"
cp "${TOOLING}/session-end/close-checks.sh" "${TOOLING}/session-end/close-push.sh" "${SEED}/.tooling/session-end/"
shell_stub "${SEED}/.tooling/session-end/extract-artifact-index.sh" extract 'wrote: index'
# like the real one, it writes an index that differs every time
sed -i.bak '2a\
date +%s%N >>"$1/session-01-auto-index.jsonl"
' "${SEED}/.tooling/session-end/extract-artifact-index.sh" && rm "${SEED}/.tooling/session-end/extract-artifact-index.sh.bak"
shell_stub "${SEED}/.tooling/docs-check/docs-check.sh" docs 'detail of docs' '\033[32mPASS: 3\033[0m' 'WARN: 0' \
    '\033[32mFAIL: 0\033[0m' 'elapsed: 0.1s'
shell_stub "${SEED}/.tooling/startup/check-static-capacity.sh" capacity 'static_capacity: stand-in'
python_stub "${SEED}/.tooling/startup/detect-duplicates.py" duplicates
python_stub "${SEED}/.tooling/startup/tab_health.py" tabs
python_stub "${SEED}/.tooling/session-end/session-end-precheck.py" precheck
printf 'tier/\n' >"${SEED}/.gitignore"
echo one >"${SEED}/note.md"
echo journal >"${SEED}/journal/day/session-01.md"
git -C "${T}/seed" init -q -b main
named "${SEED}"
git -C "${T}/seed" add -A -- .
git -C "${T}/seed" commit -qm first

agent() { # <folder>: a copy of the seed with a bare remote beside it
    cp -R "${SEED}" "$1"
    git clone -q --bare "$1" "$1.git"
    git -C "$1" remote add origin "$1.git"
    git -C "$1" fetch -q origin
    git -C "$1" branch -q --set-upstream-to=origin/main
}
other_machine() { # <agent> <folder> <file> <text>: another machine's clone with the file staged, to be committed
    git clone -q "$1.git" "$2"
    named "$2"
    echo "$4" >"$2/$3"
    git -C "$2" add -- "$3"
}
arrive() { # <agent> <folder>: that clone's commit arrives at the agent's remote
    git -C "$1.git" fetch -q "$2" main:main
}

A="${T}/agent"
agent "${A}"
checks() { # <argument...>
    : >"${STUB}/calls"
    out="$(cd "${T}" && bash "${A}/.tooling/session-end/close-checks.sh" "$@" 2>&1)"
    code=$?
}
ran() { grep -q "^$1 " "${STUB}/calls"; }
tree_steps_ran() { ran duplicates && ran docs && ran capacity; }
no_tree_step_ran() { ! ran duplicates && ! ran docs && ! ran capacity; }
last() { [ "$(tail -n 1 <<<"${out}")" = "$1" ]; }

# --- every step green
checks journal/day --nn 01
check "all green exits 0" [ "${code}" -eq 0 ]
check "all green says so on the last line" last "close-checks: OK"
check "every step ran" eval 'tree_steps_ran && ran extract && ran tabs'
check "the index step gets the folder and the number" grep -qx 'extract journal/day --nn 01' "${STUB}/calls"
check "a green step prints its summary line" has "close-checks: duplicates: ok | duplicates summary"
check "the counts of the docs check stand in its line, without colour" \
    has "close-checks: docs-check: ok | PASS: 3 WARN: 0 FAIL: 0"
check "a green step's whole output is not printed" hasnt "detail of docs"
check "without --boundary the precheck does not run" eval '! ran precheck'

# --- the same tree again
checks journal/day --nn 01
check "a second run exits 0" [ "${code}" -eq 0 ]
check "an unchanged tree runs no tree step" no_tree_step_ran
check "the earlier result is printed and marked" \
    has "close-checks: docs-check: ok, 前回の結果 (変更なし) | PASS: 3 WARN: 0 FAIL: 0"
check "the steps that read outside the tree run every time" eval 'ran extract && ran tabs'

# --- every kind of change runs them again
changed() { # <what>
    checks journal/day --nn 01
    check "$1: the tree steps run again" tree_steps_ran
    checks journal/day --nn 01
    check "$1: and are remembered afterwards" no_tree_step_ran
}
echo two >>"${A}/note.md"
changed "an edited tracked file"
git -C "${A}" add -- note.md
changed "a staged file"
git -C "${A}" commit -qm second -- note.md
changed "a commit"
echo new >"${A}/draft.md"
changed "a new untracked file"
echo more >>"${A}/draft.md"
changed "an edit of an untracked file"
rm "${A}/draft.md"
changed "a removed file"

# --- a tier that keeps a repo of its own, ignored by the agent repo
mkdir -p "${A}/tier/journal/day"
git -C "${A}/tier" init -q -b main
named "${A}/tier"
echo tier >"${A}/tier/note.md"
git -C "${A}/tier" add -- note.md
git -C "${A}/tier" commit -qm first -- note.md
checks tier/journal/day --nn 01
checks tier/journal/day --nn 01
check "a tier repo unchanged is remembered" no_tree_step_ran
echo edit >>"${A}/tier/note.md"
checks tier/journal/day --nn 01
check "an edit inside the tier's own repo runs the tree steps again" tree_steps_ran

# --- one red step
echo change >>"${A}/note.md"
echo 1 >"${STUB}/code-docs"
checks journal/day --nn 01
check "one red step exits 1" [ "${code}" -eq 1 ]
check "the last line names the red step" last "close-checks: RED (docs-check)"
check "the red step shows its exit code" has "close-checks: docs-check: RED (exit 1)"
check "the red step prints its whole output" has "detail of docs"
check "the steps after a red one still run" ran capacity
checks journal/day --nn 01
check "a red result is not remembered" ran docs
check "the green steps beside it are" eval '! ran duplicates && ! ran capacity'
rm "${STUB}/code-docs"
echo 2 >"${STUB}/code-tabs"
echo 1 >"${STUB}/code-extract"
checks journal/day --nn 01
check "red steps that always run are counted" last "close-checks: RED (artifact-index journal/day, tab-health)"
rm "${STUB}/code-tabs" "${STUB}/code-extract"

# --- two folders, and a boundary tab
checks journal/day tier/journal/day --nn 02 --boundary
check "the index runs once per folder" [ "$(grep -c '^extract ' "${STUB}/calls")" -eq 2 ]
check "--boundary runs the precheck with the folders" grep -qx 'precheck journal/day tier/journal/day' "${STUB}/calls"
check "the precheck's whole report is printed" has "detail of precheck"
rm "${A}/.tooling/session-end/session-end-precheck.py"
checks journal/day --nn 02 --boundary
check "an agent without a precheck is told it was skipped" has "close-checks: precheck: skipped"
check "and stays green" [ "${code}" -eq 0 ]

# --- wrong arguments
for bad in "" "journal/day" "--nn 01" "journal/day --nn" "journal/day --nn 01 --other"; do
    # shellcheck disable=SC2086
    checks ${bad}
    check "'${bad}' is a usage error" [ "${code}" -eq 2 ]
    check "'${bad}' runs nothing" [ ! -s "${STUB}/calls" ]
done

# --- close-push
# A stand-in `git` ahead of the real one: it counts the pushes the script sends and fails as many as it is told to,
# without sending them. Every other call is the real git's.
mkdir -p "${T}/bin"
REAL_GIT="$(command -v git)"
export REAL_GIT
cat >"${T}/bin/git" <<'SH'
#!/bin/sh
if [ "$1" = push ]; then
    echo push >>"${STUB}/received"
    left="$(cat "${STUB}/refuse")"
    if [ "${left}" -gt 0 ]; then
        echo "$((left - 1))" >"${STUB}/refuse"
        echo "error: stand-in refusal" >&2
        exit 1
    fi
fi
exec "${REAL_GIT}" "$@"
SH
chmod +x "${T}/bin/git"
refuse() { # <times>: that many of the next pushes fail, and the count of the pushes sent starts again
    echo "$1" >"${STUB}/refuse"
    : >"${STUB}/received"
}
refuse 0
push() { # <agent> <argument...>
    local dir="$1"
    shift
    : >"${STUB}/calls"
    out="$(cd "${from:-${dir}}" && PATH="${T}/bin:${PATH}" bash "${dir}/.tooling/session-end/close-push.sh" "$@" 2>&1)"
    code=$?
}
remote_head() { git -C "$1.git" rev-parse main; }
at_remote() { [ "$(git -C "$1" rev-parse HEAD)" = "$(remote_head "$1")" ]; }
received() { [ "$(grep -c push "${STUB}/received")" -eq "$1" ]; }

P="${T}/push"
agent "${P}"
echo mine >"${P}/mine.md"
echo other >"${P}/other.md"
git -C "${P}" add -- other.md
push "${P}" -m "close: mine" -m "second paragraph" mine.md
check "a close push exits 0" [ "${code}" -eq 0 ]
check "it ends with OK" grep -q '^close-push: OK (committed, pushed ' <<<"$(tail -n 1 <<<"${out}")"
check "the remote has the commit" at_remote "${P}"
check "only the named path is committed" [ "$(git -C "${P}" show --name-only --format= HEAD)" = "mine.md" ]
check "what another tab staged stays staged" [ "$(git -C "${P}" diff --cached --name-only)" = "other.md" ]
check "both paragraphs are in the message" [ "$(git -C "${P}" log -1 --format=%B | grep -c .)" -eq 2 ]
check "the capacity is measured" ran capacity

# the remote moved on
other_machine "${P}" "${T}/second" theirs.md theirs
git -C "${T}/second" commit -qm theirs -- theirs.md
arrive "${P}" "${T}/second"
echo again >>"${P}/mine.md"
push "${P}" -m "close: again" -- mine.md
check "a remote that moved on is taken in and pushed over" eval '[ "${code}" -eq 0 ] && at_remote "${P}"'
check "their file is here" [ -f "${P}/theirs.md" ]

refuse 1
echo three >>"${P}/mine.md"
push "${P}" -m "close: refused once" mine.md
check "a push refused once goes through on the second try" eval '[ "${code}" -eq 0 ] && at_remote "${P}"'
check "it says it pushes once more" has "pushing once more"
check "two pushes were sent" received 2

refuse 9
echo four >>"${P}/mine.md"
push "${P}" -m "close: refused twice" mine.md
check "a push refused twice exits 1" [ "${code}" -eq 1 ]
check "it names the push as the stage" grep -q '^close-push: STOPPED at push: ' <<<"$(tail -n 1 <<<"${out}")"
check "it tries once more and no further" received 2
check "the reason git gave is on the last line" last "close-push: STOPPED at push: error: stand-in refusal"

refuse 0
echo 1 >"${STUB}/code-capacity"
push "${P}" -m "close: resumed" mine.md
check "a capacity over the cap stops before the push" eval '[ "${code}" -eq 1 ] && received 0'
check "it names the capacity as the stage" last "close-push: STOPPED at capacity: static_capacity: stand-in"
rm "${STUB}/code-capacity"
push "${P}" -m "close: resumed" mine.md
check "run again, it goes on to push what was committed" eval '[ "${code}" -eq 0 ] && at_remote "${P}"'
check "and says there was nothing new to commit" has "nothing new to commit"

push "${P}" -m "close: nothing" no-such-file.md
check "a path that does not exist stops at add" eval '[ "${code}" -eq 1 ] && has "close-push: STOPPED at add: "'

for bad in "mine.md" "-m msg" "-m" "-x -m msg mine.md"; do
    # shellcheck disable=SC2086
    push "${P}" ${bad}
    check "close-push '${bad}' is a usage error" [ "${code}" -eq 2 ]
done

# called from outside the agent repo: nothing is touched
echo outside >>"${P}/mine.md"
from="${T}" push "${P}" -m "close: from outside" mine.md
check "a call from outside the repo stops at the start" has "close-push: STOPPED at start: "
git init -q "${P}/own"
from="${P}/own" push "${P}" -m "close: from a tier repo" "${P}/mine.md"
check "so does a call from a repo inside it" has "close-push: STOPPED at start: "
check "and commits nothing" [ "$(git -C "${P}" status --porcelain -- mine.md)" = " M mine.md" ]
rm -rf "${P}/own"
git -C "${P}" commit -qm "outside" -- mine.md

# the two git commands that publish stand in the script as commands, where the agent entry guard reads them
check "the commit is written out" grep -qE '^ *output="\$\(git commit ' "${TOOLING}/session-end/close-push.sh"
check "the push is written out" grep -qE 'output="\$\(git push 2>&1\)"' "${TOOLING}/session-end/close-push.sh"
check "the script changes no folder" eval '! grep -qE "^[[:space:]]*(cd|pushd) " "${TOOLING}/session-end/close-push.sh"'

# an edit nobody committed, over a line the remote changed
other_machine "${P}" "${T}/third" theirs.md "theirs now"
git -C "${T}/third" commit -qm theirs-2 -- theirs.md
arrive "${P}" "${T}/third"
echo "unfinished" >"${P}/theirs.md"
echo five >>"${P}/mine.md"
push "${P}" -m "close: beside a draft" mine.md
check "conflict markers from the autostash are named" has "conflict markers left after the rebase in: theirs.md"
check "and the commit is still pushed" eval '[ "${code}" -eq 0 ] && at_remote "${P}"'

# a conflict between commits
C="${T}/conflict"
agent "${C}"
other_machine "${C}" "${T}/fourth" note.md theirs
git -C "${T}/fourth" commit -qm theirs -- note.md
arrive "${C}" "${T}/fourth"
before="$(remote_head "${C}")"
echo ours >"${C}/note.md"
push "${C}" -m "close: conflicting" note.md
check "a conflicting rebase exits 1" [ "${code}" -eq 1 ]
check "it names the rebase as the stage" grep -q '^close-push: STOPPED at rebase: ' <<<"$(tail -n 1 <<<"${out}")"
check "nothing was pushed" [ "$(remote_head "${C}")" = "${before}" ]

echo "test-close-checks: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
