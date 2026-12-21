#!/bin/bash
# Tests session-end/close-checks.sh and session-end/close-push.sh: in a throwaway agent repo whose steps are stand-ins
# (each notes that it ran and exits with the code it is given), the checks all run and one red step turns the whole
# call red; the operator's words are taken again before the journal's words are checked, once per journal folder, and the
# checks of the work tree are not run; the push script commits only the named paths, tries a refused push once more,
# and names the stage it stops at.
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
import os, pathlib, sys
stub = pathlib.Path(os.environ["STUB"])
with open(stub / "calls", "a") as calls:
    calls.write("$2 " + " ".join(sys.argv[1:]) + "\n")
print("detail of $2")
if "$2" == "words":  # like the real one: its count line first, the numbered utterances after it
    print("operator-words: 1 new rows -> out")
    print("1 2026-01-01T00:00:00Z an utterance")
    sys.exit(0)
print("$2 summary")
code = stub / "code-$2"
sys.exit(int(code.read_text()) if code.exists() else 0)
PY
}

# the repo every throwaway agent is copied from
SEED="${T}/seed"
mkdir -p "${SEED}/.tooling/session-end" "${SEED}/.tooling/startup" "${SEED}/.tooling/lib" "${SEED}/journal"
cp "${TOOLING}/session-end/close-checks.sh" "${TOOLING}/session-end/close-push.sh" "${SEED}/.tooling/session-end/"
cp "${TOOLING}/lib/dir_lock.py" "${TOOLING}/lib/dir_lock_judge.py" "${SEED}/.tooling/lib/"
shell_stub "${SEED}/.tooling/session-end/extract-artifact-index.sh" extract 'wrote: index'
# like the real one, it writes an index that differs every time
sed -i.bak '2a\
date +%s%N >>"$1/session-01-auto-index.jsonl"
' "${SEED}/.tooling/session-end/extract-artifact-index.sh" && rm "${SEED}/.tooling/session-end/extract-artifact-index.sh.bak"
shell_stub "${SEED}/.tooling/startup/check-static-capacity.sh" capacity 'static_capacity: stand-in'
python_stub "${SEED}/.tooling/startup/detect-duplicates.py" duplicates
python_stub "${SEED}/.tooling/session-end/extract-operator-words.py" words
python_stub "${SEED}/.tooling/session-end/check_log_words.py" words-check
python_stub "${SEED}/.tooling/session-end/check_complaint_destinations.py" complaints
python_stub "${SEED}/.tooling/session-end/extract-touched-tasks.py" touched
python_stub "${SEED}/.tooling/startup/tab_health.py" tabs
python_stub "${SEED}/.tooling/session-end/session-end-precheck.py" precheck
printf 'tier/\n' >"${SEED}/.gitignore"
echo one >"${SEED}/note.md"
echo journal >"${SEED}/journal/session-01.md"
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
last() { [ "$(tail -n 1 <<<"${out}")" = "$1" ]; }
order() { cut -d' ' -f1 "${STUB}/calls" | tr '\n' ' '; }

# --- every step green
checks journal --nn 01
check "all green exits 0" [ "${code}" -eq 0 ]
check "all green says so on the last line" last "close-checks: OK"
check "the steps run in order, the words before the log check and the complaint check, the touched rows last" [ "$(order)" = "extract tabs words words-check complaints touched " ]
check "the complaint step gets the folder and the number" grep -qx 'complaints journal --nn 01' "${STUB}/calls"
check "the index step gets the folder and the number" grep -qx 'extract journal --nn 01' "${STUB}/calls"
check "the words step gets the folder and the number" grep -qx 'words journal --nn 01' "${STUB}/calls"
check "the log-words step gets the folder and the number" grep -qx 'words-check journal --nn 01' "${STUB}/calls"
check "a green step prints its summary line" has "close-checks: log-words journal: ok | words-check summary"
check "the words step's line is its count, not an utterance" \
    has "close-checks: operator-words journal: ok | operator-words: 1 new rows -> out"
check "a green step's whole output is not printed" hasnt "detail of words-check"
check "without --boundary the precheck does not run" eval '! ran precheck'
check "the checks of the work tree are not run" eval '! ran duplicates && ! ran capacity'

# --- one red step
echo 1 >"${STUB}/code-words-check"
checks journal --nn 01
check "one red step exits 1" [ "${code}" -eq 1 ]
check "the last line names the red step" last "close-checks: RED (log-words journal)"
check "the red step shows its exit code" has "close-checks: log-words journal: RED (exit 1)"
check "the red step prints its whole output" has "detail of words-check"
rm "${STUB}/code-words-check"
echo 1 >"${STUB}/code-complaints"
checks journal --nn 01
check "a red complaint step is named on the last line" last "close-checks: RED (complaint-destinations journal)"
check "and the steps after it still run" ran touched
rm "${STUB}/code-complaints"
echo 2 >"${STUB}/code-tabs"
echo 1 >"${STUB}/code-extract"
checks journal --nn 01
check "the red steps are counted" last "close-checks: RED (artifact-index journal, tab-health)"
check "the steps after a red one still run" ran words-check
rm "${STUB}/code-tabs" "${STUB}/code-extract"

# --- two folders, and a boundary tab
mkdir -p "${A}/tier/journal"
checks journal tier/journal --nn 02 --boundary
check "the index runs once per folder" [ "$(grep -c '^extract ' "${STUB}/calls")" -eq 2 ]
check "the log words are checked once per folder" grep -qx 'words-check tier/journal --nn 02' "${STUB}/calls"
check "the complaint destinations are checked once per folder" grep -qx 'complaints tier/journal --nn 02' "${STUB}/calls"
check "--boundary runs the precheck with the folders" grep -qx 'precheck journal tier/journal' "${STUB}/calls"
check "the precheck's whole report is printed" has "detail of precheck"
rm "${A}/.tooling/session-end/session-end-precheck.py"
checks journal --nn 02 --boundary
check "an agent without a precheck is told it was skipped" has "close-checks: precheck: skipped"
check "and stays green" [ "${code}" -eq 0 ]

# --- the touched rows are listed once, and the rows that need no entry are handed on
check "the touched rows are checked once for the whole session" [ "$(grep -c '^touched ' "${STUB}/calls")" -eq 1 ]
checks journal --nn 02 --except 12 --except 15
check "the rows that need no entry go to the touched-rows step" grep -qx 'touched --except 12 15' "${STUB}/calls"
checks journal --nn 02 --except 241 260 268
check "rows typed one after the other are all handed on" grep -qx 'touched --except 241 260 268' "${STUB}/calls"
check "and none of them is read as a journal folder" eval '[ "$(grep -c "^extract " "${STUB}/calls")" -eq 1 ] && grep -qx "extract journal --nn 02" "${STUB}/calls"'
check "a list of rows after the folders stays green" eval '[ "${code}" -eq 0 ] && last "close-checks: OK"'
checks journal --except 241 260 --nn 02 --boundary
check "a list of rows ends at the next option" grep -qx 'touched --except 241 260' "${STUB}/calls"
check "and the options after it still count" grep -qx 'words-check journal --nn 02' "${STUB}/calls"
checks --except 241 260 journal --nn 02
check "a list of rows ends at the first word that is no number, and that word is the folder" eval '[ "${code}" -eq 0 ] && grep -qx "extract journal --nn 02" "${STUB}/calls" && grep -qx "touched --except 241 260" "${STUB}/calls"'
checks journal --nn 02 --except 241 --except 260 268
check "a list and a repeated option are put together" grep -qx 'touched --except 241 260 268' "${STUB}/calls"
echo 1 >"${STUB}/code-touched"
checks journal --nn 02
check "a written row with no entry is a red step" last "close-checks: RED (touched-tasks)"
rm "${STUB}/code-touched"

# --- wrong arguments
for bad in "" "journal" "--nn 01" "journal --nn" "journal --nn 01 --other" "journal --nn 01 --except" \
    "journal --nn 01 --except abc" "260 --nn 01" "journal 260 --nn 01" "no/journal --nn 01" "tier --nn 01"; do
    # shellcheck disable=SC2086
    checks ${bad}
    check "'${bad}' is a usage error" [ "${code}" -eq 2 ]
    check "'${bad}' runs nothing" [ ! -s "${STUB}/calls" ]
done

# --- a word that is no journal folder is told why, before anything runs
checks journal 260 --nn 03
check "a row number read as a folder says it is no journal folder" has "close-checks: not a journal folder: 260"
check "and prints the usage" has "usage: close-checks.sh"
check "and writes nothing" eval '[ ! -e "${A}/260" ]'
checks no/journal --nn 03
check "a folder named journal that does not exist is refused too" has "close-checks: not a journal folder: no/journal"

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

# a repo with no upstream: committed, and neither taken in nor pushed
N="${T}/no-upstream"
agent "${N}"
git -C "${N}" branch -q --unset-upstream
refuse 0
echo local >"${N}/mine.md"
push "${N}" -m "close: local" mine.md
check "a repo with no upstream exits 0" [ "${code}" -eq 0 ]
check "it says it committed and did not push" last "close-push: OK (no upstream: committed, not pushed)"
check "the commit is made" [ "$(git -C "${N}" show --name-only --format= HEAD)" = "mine.md" ]
check "nothing is pushed" eval 'received 0 && [ "$(remote_head "${N}")" != "$(git -C "${N}" rev-parse HEAD)" ]'
check "the capacity is not measured either" eval '! grep -q "^capacity " "${STUB}/calls"'
push "${N}" -m "close: local again" mine.md
check "with nothing new to commit it still exits 0 and says so" eval '[ "${code}" -eq 0 ] && has "no upstream: nothing new to commit"'

# a stop at add leaves nothing staged of what it named: `tier/` is ignored, so `git add` stops after it staged mine.md
S="${T}/add-stop"
agent "${S}"
mkdir "${S}/tier"
echo ignored >"${S}/tier/file.md"
echo mine >"${S}/mine.md"
echo other >"${S}/other.md"
git -C "${S}" add -- other.md
push "${S}" -m "close: ignored" mine.md tier
check "naming an ignored folder stops at add" eval '[ "${code}" -eq 1 ] && has "close-push: STOPPED at add: "'
check "the other named path is not left staged" [ "$(git -C "${S}" diff --cached --name-only)" = "other.md" ]
check "the stop made no commit" [ "$(git -C "${S}" log --format=%s -1)" = "first" ]
check "a stop at add left the lock free" [ ! -e "${S}/.git/close-push.lock" ]

# the lock: a live holder makes the call wait, then stop naming the holder; a dead holder is taken over
L="${T}/lock"
agent "${L}"
echo lock >"${L}/mine.md"
sleep 60 &
holder=$!
mkdir "${L}/.git/close-push.lock"
echo "${holder}" >"${L}/.git/close-push.lock/pid"
CLOSE_PUSH_LOCK_WAIT=1 push "${L}" -m "close: locked" mine.md
check "a live holder stops the call at lock" eval '[ "${code}" -eq 1 ] && last "close-push: STOPPED at lock: ${holder} holds the lock"'
check "and nothing was committed" [ "$(git -C "${L}" log --format=%s -1)" = "first" ]
check "the holder's lock is left alone" [ "$(cat "${L}/.git/close-push.lock/pid")" = "${holder}" ]
kill "${holder}"
wait "${holder}" 2>/dev/null
CLOSE_PUSH_LOCK_WAIT=abc push "${L}" -m "close: wrong wait" mine.md
check "a wait that is not a number stops at start" has "close-push: STOPPED at start: CLOSE_PUSH_LOCK_WAIT must be a number"
push "${L}" -m "close: stale" mine.md
check "a lock whose holder has ended is taken over" eval '[ "${code}" -eq 0 ] && at_remote "${L}"'
check "the lock is released at the end" [ ! -e "${L}/.git/close-push.lock" ]

# a lock folder with no pid (a take that was killed between its `mkdir` and its pid): a young one is waited for and named
# unknown, one older than 30 seconds is taken over
mkdir "${L}/.git/close-push.lock"
echo lock again >"${L}/mine.md"
CLOSE_PUSH_LOCK_WAIT=1 push "${L}" -m "close: young empty lock" mine.md
check "a young folder with no pid stops the call at lock, holder unknown" eval '[ "${code}" -eq 1 ] && last "close-push: STOPPED at lock: unknown holds the lock"'
touch -t 202001010000 "${L}/.git/close-push.lock"
push "${L}" -m "close: old empty lock" mine.md
check "a folder with no pid older than 30 seconds is taken over" eval '[ "${code}" -eq 0 ] && at_remote "${L}"'
check "and the lock is released at the end" [ ! -e "${L}/.git/close-push.lock" ]

# a change that lands under the named paths while the script runs is named, not passed over: the capacity stand-in
# writes a file there, as a tab setting the work tree aside and putting it back would
V="${T}/verify"
agent "${V}"
mkdir "${V}/late"
echo first >"${V}/late/a.md"
sed -i.bak '2a\
[ -e "$(dirname "$0")/../../late/b.md" ] || echo late >"$(dirname "$0")/../../late/b.md"
' "${V}/.tooling/startup/check-static-capacity.sh" && rm "${V}/.tooling/startup/check-static-capacity.sh.bak"
push "${V}" -m "close: late file" late
check "a file added under the named paths while it runs stops at verify" eval '[ "${code}" -eq 1 ] && last "close-push: STOPPED at verify: the named paths still hold changes not committed (run it again)"'
check "it lists the file" has "?? late/b.md"
check "and does not say OK" hasnt "close-push: OK"
check "the lock is released after a stop at verify" [ ! -e "${V}/.git/close-push.lock" ]
push "${V}" -m "close: late file again" late
check "run again, the file is committed and pushed" eval '[ "${code}" -eq 0 ] && at_remote "${V}" && [ -z "$(git -C "${V}" status --porcelain -- late)" ]'

echo "test-close-checks: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
