#!/bin/bash
# Tests startup/startup-status.sh, the entry the start hook reads: the steps it runs come out as one block between the header
# and the closing rule, in the entry's own order (not in the order they finish), and a machine's own name leads the block.
# Which steps the entry runs (and that the other two entries' steps stay out) is tests/test-startup-entries.sh.
# The steps run in a throwaway agent where the step scripts are stand-ins.
#
#   bash .tooling/tests/test-startup-status.sh   (called by the template's `task ci`)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; sed 's/^/    /' "${T}/out"; fi
}
count() { [ "$(grep -c -- "$1" "${T}/out")" -eq "$2" ]; }
line_of() { grep -n -- "$1" "${T}/out" | head -1 | cut -d: -f1; }
before() { # <earlier pattern> <later pattern>
    local a b
    a="$(line_of "$1")"
    b="$(line_of "$2")"
    [ -n "${a}" ] && [ -n "${b}" ] && [ "${a}" -lt "${b}" ]
}
lacks() { ! grep -qF -- "$1" "${T}/out"; }

R="${T}/agent"
H="${T}/home"
mkdir -p "${R}/.tooling/startup" "${R}/.tooling/lib" "${H}" "${T}/bin" "${T}/pybin"
# python3 only, as a link in a folder of its own: the real folder of python3 may hold a link to the client's `tabs`, which the steps would call
ln -s "$(command -v python3)" "${T}/pybin/python3"
for f in steps.sh startup-status.sh route_by_owner.py owner_routing.py owner_table.py audit_findings.py; do
    cp "${SRC}/startup/${f}" "${R}/.tooling/startup/"
done
cp "${SRC}/lib/tier_paths.py" "${SRC}/lib/guard-place.sh" "${SRC}/lib/load_list.py" "${R}/.tooling/lib/"
# the first step of the block finishes last, so a block in finishing order would show it late
printf 'import sys, time\nif sys.argv[1:2] == ["--only"]:\n    time.sleep(0.5)\n    print("load: under 1m=1.0 cores=8")\n' \
    > "${R}/.tooling/startup/client_capacity.py"
printf 'import sys\nprint("" if "--own-repos" in sys.argv else "pending_approval: none")\n' > "${R}/.tooling/startup/pending_approvals.py"
printf 'machine-one  home\n' > "${R}/.tooling/startup/pc-labels.txt"

run_status() { # [<VAR=value>...]
    env -i "$@" HOME="${H}" PATH="${T}/bin:${T}/pybin:/usr/bin:/bin" TMPDIR="${T}" \
        GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1 \
        bash "${R}/.tooling/startup/startup-status.sh" > "${T}/out" 2> "${T}/err"
}
RULE='^============================================$'

# --- the block ------------------------------------------------------------------------------------
run_status
check "exits 0" [ $? -eq 0 ]
check "one header, on the first line" bash -c "head -1 '${T}/out' | grep -q '^===== agent startup status ('"
check "one closing rule" count "${RULE}" 1
check "the elapsed time closes the block" before '^elapsed: ' "${RULE}"
for line in '^PC: ' '^load: ' '^remote_sync: ' '^pending_approval: '; do
    check "the step line is inside the block: ${line}" before "${line}" "${RULE}"
done
check "steps keep the entry's order: PC, load" before '^PC: ' '^load: '
check "steps keep the entry's order: load, remote_sync" before '^load: ' '^remote_sync: '
check "steps keep the entry's order: remote_sync, pending_approval" before '^remote_sync: ' '^pending_approval: '
check "a machine without a stated name is named as unknown" grep -q '^PC: unknown (' "${T}/out"
check "the entry prints no reaction rule" lacks "action policy:"
check "the entry prints no line of the recurrence record" lacks "unresolved:"

# --- the machine is named from the list the agent keeps ---------------------------------------------------
LOCAL_NAME="$(scutil --get LocalHostName 2>/dev/null || hostname -s)"
printf '%s  home\n' "${LOCAL_NAME}" > "${R}/.tooling/startup/pc-labels.txt"
run_status
check "a machine in the list is named by its label" grep -qF "PC: home (${LOCAL_NAME})" "${T}/out"

echo "test-startup-status: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
