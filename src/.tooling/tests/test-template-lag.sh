#!/bin/bash
# Test of startup/template_lag.py (with template_lag_verdict.py). A stand-in platform holds a clone of the repo template
# and two repositories made from it, one placed by the product's repo list and one by the machine's own list. Checks the
# line for each state (current, behind with the number of files, nothing to compare, unreadable), what counts as a file
# behind, that only the template's develop is read and nothing is fetched, and that the lines which need action get the
# startup check's rule.
#
#   bash .tooling/tests/test-template-lag.sh
set -uo pipefail

STARTUP="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/startup"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0


# a stand-in git that records every call, then runs the real one
REAL_GIT="$(command -v git)"
mkdir -p "${T}/bin"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> %q\nexec %q "$@"\n' "${T}/git-calls" "${REAL_GIT}" > "${T}/bin/git"
chmod +x "${T}/bin/git"

ROOT="${T}/platform"
TEMPLATE="${ROOT}/tools/personal-template"
ALPHA="${ROOT}/tools/alpha"
BETA="${ROOT}/agents/beta"
LOCK=".tooling/repo/template-lock.txt"

run() { PATH="${T}/bin:${PATH}" AGENT_PLATFORM_ROOT="${ROOT}" python3 "${STARTUP}/template_lag.py"; }
expect() { # <what> <the whole output wanted>  (the exit code is 0 in every state)
    local out code
    out="$(run 2>&1)"; code=$?
    if [ "${out}" = "$2" ] && [ "${code}" -eq 0 ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL: %s\n  want: %s\n  got (exit %s): %s\n' "$1" "${2//$'\n'/ | }" "${code}" "${out//$'\n'/ | }"
    fi
}
verify() { # <what> <command...>
    local what="$1"; shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

put() { # <repo> <path> <content>
    mkdir -p "$(dirname "$1/$2")"
    printf '%s\n' "$3" > "$1/$2"
}
commit() { git -C "${TEMPLATE}" add -A && git -C "${TEMPLATE}" commit -qm "$1"; }
tip() { git -C "${TEMPLATE}" rev-parse develop | cut -c1-7; }
ship_list() { # <path...> : the template's list, with one path it never copies and one it only adds
    put "${TEMPLATE}" _core/.tooling/template/paths.base.txt \
        "$(printf '%s\n' '# the list' "$@" '.tooling/template/paths.base.txt' '!README.md  # copied once' \
            '?docs/verify.md  # added where missing')"
}
sync_lock() { # <repo> : write the lock a sync from the template's develop would write
    local path
    mkdir -p "$1/.tooling/repo"
    {
        echo "# template: $(tip)"
        git -C "${TEMPLATE}" cat-file blob develop:_core/.tooling/template/paths.base.txt | grep -v '^[#!?]' |
            while read -r path; do
                git -C "${TEMPLATE}" ls-tree develop -- "_core/${path}" |
                    awk -v p="${path}" '{ print $1, $3, p }'
            done
    } > "$1/${LOCK}"
}

# --- a machine without a platform ---------------------------------------------------------------
expect "no repo list under the root: nothing is printed" ""

# --- a platform without the repo template ---------------------------------------------------------
put "${ROOT}" manifest/repos.toml '[[repo]]
name = "personal-template"
path = "tools/personal-template"

[[repo]]
name = "alpha"
path = "tools/alpha"

[[repo]]
name = "not-cloned"
path = "tools/not-cloned"'
# the machine's list adds a repository of its own, and adds a key to a product entry without repeating its path
put "${ROOT}" config/platform/repos.toml '[[repo]]
name = "alpha"
extras = ["x"]

[[repo]]
name = "beta"
path = "agents/beta"'
expect "no clone of the repo template: UNKNOWN" "template_lag: UNKNOWN (no repo template clone at ${TEMPLATE})"

# --- no repository holds a lock ---------------------------------------------------------------------
for repo in "${TEMPLATE}" "${ALPHA}" "${BETA}"; do mkdir -p "${repo}" && git -C "${repo}" init -q -b develop; done
# The fixture commits go through the machine's own git hooks, so the identity is one an identity check accepts: GitHub's
# generic address. It also serves a machine that has no identity at all.
git -C "${TEMPLATE}" config user.name fixture
git -C "${TEMPLATE}" config user.email noreply@github.com
put "${TEMPLATE}" _core/.tooling/a.sh 'a 1'
put "${TEMPLATE}" _core/.tooling/b.sh 'b 1'
put "${TEMPLATE}" _core/README.md 'readme 1'
put "${TEMPLATE}" _core/docs/verify.md 'verify 1'
ship_list .tooling/a.sh .tooling/b.sh
commit first
expect "no lock anywhere: not checked, with the number of clones looked at (a missing clone is not one)" \
    "template_lag: not checked (none of the 3 clone(s) in the platform's repo list holds ${LOCK})"

# --- every lock is current --------------------------------------------------------------------------
sync_lock "${ALPHA}"
sync_lock "${BETA}"
expect "both locks current: one ok line" \
    "template_lag: ok (2 repo(s) with a lock hold what develop $(tip) of the repo template ships)"

# --- one repository is behind (a changed file, a new one, one no longer shipped, and the list itself) ---------
put "${TEMPLATE}" _core/.tooling/a.sh 'a 2'
put "${TEMPLATE}" _core/.tooling/c.sh 'c 1'
rm "${TEMPLATE}/_core/.tooling/b.sh"
ship_list .tooling/a.sh .tooling/c.sh
commit second
sync_lock "${ALPHA}"
expect "only the repository behind is named, with the number of files" \
    "template_lag(beta): BEHIND 4 file(s) vs develop $(tip) of the repo template"

# --- paths the repository leaves out are not counted -------------------------------------------------
put "${BETA}" .tooling/repo/template-paths.txt '# own
!.tooling/a.sh  # keeps its own copy'
expect "a left-out path is not counted" "template_lag(beta): BEHIND 3 file(s) vs develop $(tip) of the repo template"
rm "${BETA}/.tooling/repo/template-paths.txt"
sync_lock "${BETA}"

# --- files the template never copies or only adds are not counted --------------------------------------
put "${TEMPLATE}" _core/README.md 'readme 2'
put "${TEMPLATE}" _core/docs/verify.md 'verify 2'
commit third
expect "a change to a '!' or '?' path leaves every lock current" \
    "template_lag: ok (2 repo(s) with a lock hold what develop $(tip) of the repo template ships)"

# --- a file the sync writes for the repository (the choices in ci.yml) is locked as written ------------------
written_lock() { # <repo> <path> : the lock of a sync that wrote <path> for the repository, so its blob is another
    local blob
    blob="$(printf 'as written\n' | git hash-object --stdin)"
    sed -i.bak -E "s|^([0-9]+) [0-9a-f]+ ${2}\$|\1 ${blob} ${2}|" "$1/${LOCK}" && rm "$1/${LOCK}.bak"
}
written_lock "${ALPHA}" .tooling/c.sh
expect "a file written for the repository is current while the template's file is as at the commit the lock names" \
    "template_lag: ok (2 repo(s) with a lock hold what develop $(tip) of the repo template ships)"
grep -v '^# template:' "${ALPHA}/${LOCK}" > "${ALPHA}/${LOCK}.new" && mv "${ALPHA}/${LOCK}.new" "${ALPHA}/${LOCK}"
expect "a lock that names no commit is compared blob by blob, so the written file counts" \
    "template_lag(alpha): BEHIND 1 file(s) vs develop $(tip) of the repo template"
sync_lock "${ALPHA}"
written_lock "${ALPHA}" .tooling/c.sh
put "${TEMPLATE}" _core/.tooling/c.sh 'c 2'
commit fourth
sync_lock "${BETA}"
expect "a file written for the repository is behind once the template's file changes" \
    "template_lag(alpha): BEHIND 1 file(s) vs develop $(tip) of the repo template"
sync_lock "${ALPHA}"

# --- a change of mode alone is behind ------------------------------------------------------------------
git -C "${TEMPLATE}" update-index --chmod=+x _core/.tooling/a.sh
chmod +x "${TEMPLATE}/_core/.tooling/a.sh"
git -C "${TEMPLATE}" commit -qm executable
sync_lock "${ALPHA}"
expect "a file that only became executable counts" \
    "template_lag(beta): BEHIND 1 file(s) vs develop $(tip) of the repo template"
sync_lock "${BETA}"

# --- only develop is read: neither the checked out branch nor the working tree ---------------------------
current="$(tip)"
git -C "${TEMPLATE}" switch -qc feature/next
put "${TEMPLATE}" _core/.tooling/a.sh 'a 3'
commit "not on develop"
put "${TEMPLATE}" _core/.tooling/c.sh 'not committed'
expect "another branch and uncommitted edits in the template clone change nothing" \
    "template_lag: ok (2 repo(s) with a lock hold what develop ${current} of the repo template ships)"

# --- a lock that cannot be read ----------------------------------------------------------------------
put "${ALPHA}" "${LOCK}" 'not a lock'
put "${BETA}" "${LOCK}" '# template: 0000000'
expect "a lock with another shape or with no file is UNKNOWN for that repository" \
    "template_lag(alpha): UNKNOWN (${LOCK} is not lines of '<mode> <blob> <path>')
template_lag(beta): UNKNOWN (${LOCK} is not lines of '<mode> <blob> <path>')"
printf '\377\376\n' > "${ALPHA}/${LOCK}"
sync_lock "${BETA}"
expect "a lock that is not text is UNKNOWN, and the other repository is still judged" \
    "template_lag(alpha): UNKNOWN (could not read its lock or left-out paths: UnicodeDecodeError)"
sync_lock "${ALPHA}"

# --- the startup check's rule: only for the lines that need action ----------------------------------------
policy() { printf '%s\n' "$1" > "${T}/status"; python3 "${STARTUP}/action_policy.py" start "${T}/status" "${T}/agent"; }
shows_rule() { policy "$1" | grep -qF 'template_lag(<repo>) BEHIND ->'; }
lacks_rule() { ! shows_rule "$1"; }
verify "a BEHIND line shows the rule" shows_rule "template_lag(beta): BEHIND 1 file(s) vs develop 0000000 of the repo template"
verify "an UNKNOWN line shows the rule" shows_rule "template_lag: UNKNOWN (no repo template clone at /x)"
verify "an ok line shows no rule" lacks_rule "$(run)"
verify "a not-checked line shows no rule" lacks_rule "template_lag: not checked (none of the 1 clone(s) holds a lock)"

# --- nothing is fetched ------------------------------------------------------------------------------
verify "the calls to git were recorded" grep -q 'ls-tree' "${T}/git-calls"
no_network() { ! grep -E -- "-C ${ROOT}[^ ]* (fetch|pull|clone|ls-remote|remote)( |$)" "${T}/git-calls" | grep -q .; }
verify "no command that reaches a remote is run" no_network

# --- the template's side cannot be read ----------------------------------------------------------------
git -C "${TEMPLATE}" switch -q develop
rm "${TEMPLATE}/_core/.tooling/template/paths.base.txt"
commit "no list"
expect "no list on develop: UNKNOWN" \
    "template_lag: UNKNOWN (no _core/.tooling/template/paths.base.txt on develop of ${TEMPLATE})"
git -C "${TEMPLATE}" branch -qm develop gone
expect "no develop branch: UNKNOWN" "template_lag: UNKNOWN (no develop branch in ${TEMPLATE})"

# --- a repo list that cannot be read ---------------------------------------------------------------------
put "${ROOT}" config/platform/repos.toml 'not toml ['
verify "a broken repo list is UNKNOWN and names the file" bash -c \
    '[[ "$1" == "template_lag: UNKNOWN (could not read $2: "* ]]' _ "$(run)" "${ROOT}/config/platform/repos.toml"

echo "test-template-lag: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
