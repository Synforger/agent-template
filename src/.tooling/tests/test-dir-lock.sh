#!/bin/bash
# Tests lib/dir_lock.py (the lock folder that session-end/close-push.sh and the startup checks take before they commit):
# a lock folder with no pid is waited for while it is young and removed once it is older than 30 seconds; a lock whose
# pid is dead is removed and one whose pid lives is waited for, naming it; a take killed at its rename leaves no folder
# under the lock's name; release removes only the lock of the pid that asks.
#
#   bash .tooling/tests/test-dir-lock.sh   (called by the template's `task ci`)
set -uo pipefail

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIR_LOCK="${TOOLING}/lib/dir_lock.py"
T="$(mktemp -d)"
LIVE_HOLDER=""
trap '[ -z "${LIVE_HOLDER}" ] || kill "${LIVE_HOLDER}" 2>/dev/null; rm -rf "${T}"' EXIT
LOCK="${T}/close-push.lock"
OLD_STAMP="202001010000"
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
take() { # <pid> [<wait>]: sets out and code
    out="$(python3 "${DIR_LOCK}" take "${LOCK}" --pid "$1" --wait "${2:-0}" 2>&1)"
    code=$?
}
dead_pid() { # a pid that has ended
    # ends by itself, not by a signal: a child killed before it execs runs this shell's EXIT trap and removes ${T}
    sleep 0 &
    local pid=$!
    wait "${pid}" 2>/dev/null
    echo "${pid}"
}
leftovers() { ls -d "${LOCK}".new.* "${LOCK}".stale.* 2>/dev/null | wc -l | tr -d ' '; }

# a folder with no pid that is older than 30 seconds is a leftover: taken over
mkdir "${LOCK}"
touch -t "${OLD_STAMP}" "${LOCK}"
take 4242
check "an empty folder older than 30 seconds is taken over" [ "${code}" -eq 0 ]
check "and the lock then holds the taker's pid" [ "$(cat "${LOCK}/pid")" = "4242" ]
python3 "${DIR_LOCK}" release "${LOCK}" --pid 4242

# a young folder with no pid is a lock being made by a taker that has not written its pid yet: waited for, left alone
mkdir "${LOCK}"
take 4242
check "a young empty folder is waited for" [ "${code}" -eq 1 ]
check "it names the holder as unknown" [ "${out}" = "unknown" ]
check "and the folder is left where it was" [ -d "${LOCK}" ]
rmdir "${LOCK}"

# a folder that holds something but no readable pid, older than 30 seconds, goes too
mkdir "${LOCK}"
echo partial >"${LOCK}/other"
touch -t "${OLD_STAMP}" "${LOCK}"
take 4242
check "an old folder with no readable pid is taken over" [ "${code}" -eq 0 ]
python3 "${DIR_LOCK}" release "${LOCK}" --pid 4242

# a pid that has ended is taken over at once, however young the folder; a pid that lives is waited for and named
mkdir "${LOCK}"
dead_pid >"${T}/dead"
echo "$(cat "${T}/dead")" >"${LOCK}/pid"
take 4242
check "a lock whose pid has ended is taken over" [ "${code}" -eq 0 ]
python3 "${DIR_LOCK}" release "${LOCK}" --pid 4242
sleep 60 &
LIVE_HOLDER=$!
mkdir "${LOCK}"
echo "${LIVE_HOLDER}" >"${LOCK}/pid"
take 4242 1
check "a lock whose pid lives is waited for, then named" eval '[ "${code}" -eq 1 ] && [ "${out}" = "${LIVE_HOLDER}" ]'
check "and left alone" [ "$(cat "${LOCK}/pid")" = "${LIVE_HOLDER}" ]
python3 "${DIR_LOCK}" release "${LOCK}" --pid 4242
check "a release by another pid leaves the lock" [ "$(cat "${LOCK}/pid")" = "${LIVE_HOLDER}" ]
kill "${LIVE_HOLDER}"
wait "${LIVE_HOLDER}" 2>/dev/null
LIVE_HOLDER=""
rm -rf "${LOCK}"

# a take killed at the rename leaves nothing under the lock's name; its own folder goes with the next take
killed="$(python3 "${TOOLING}/tests/helpers/dir_lock_killed_probe.py" "${LOCK}")"
check "a take killed at its rename leaves no lock folder" [ ! -e "${LOCK}" ]
check "only its own half-made folder is left" [ -f "${LOCK}.new.${killed}/pid" ]
take 4242
check "the next take is not held up by it" [ "${code}" -eq 0 ]
check "and clears that folder" [ "$(leftovers)" = "0" ]
python3 "${DIR_LOCK}" release "${LOCK}" --pid 4242
check "release removes the lock of the pid that asks" [ ! -e "${LOCK}" ]

echo "test-dir-lock: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
