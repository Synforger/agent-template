#!/bin/bash
# Tests that the walk of the tiers (lib/tier_paths.py) asks the entry guard `may-read` before it goes into a tier and
# leaves out the tiers the guard refuses. A fake guard stands in through AREA_GUARD_HOOK, the one place the guard's
# location is swapped, and answers in the four ways the real one does: exit 0, exit 1 naming one tier, exit 1 naming
# none, and exit 2 (a guard without `may-read`). The cases without an answer fall back to `boundary.txt`.
#
#   bash .tooling/tests/test-tier-readable.sh   (called by the template's `task ci`)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# The tree: a (with a/c), b (with b/d, and a boundary.txt), e.
ROOT="${T}/agent"
for tier in tiers/a/tiers/c tiers/b/tiers/d tiers/e; do
    mkdir -p "${ROOT}/${tier}"
done
echo "b" > "${ROOT}/tiers/b/boundary.txt"

# The fake guard: FAKE_MODE picks the answer, FAKE_LOG gets the folders of each question on a line.
cat > "${T}/fake-guard.py" <<'PY'
import os
import sys

with open(os.environ["FAKE_LOG"], "a", encoding="utf-8") as log:
    log.write(" ".join(sys.argv[2:]) + "\n")
mode = os.environ["FAKE_MODE"]
if mode == "old":
    sys.exit(2)
if mode == "refuse-b":
    for path in sys.argv[2:]:
        if path.endswith("/tiers/b"):
            print(path, file=sys.stderr)
            sys.exit(1)
if mode == "refuse-none":
    print("area-guard: the areas cannot be read", file=sys.stderr)
    sys.exit(1)
PY

listed() { # <mode> <hook>: the tiers the walk reaches, from the root, on one line
    FAKE_MODE="$1" FAKE_LOG="${T}/log" AREA_GUARD_HOOK="$2" python3 "${SRC}/lib/tier_paths.py" --root "${ROOT}" \
        | paste -sd' ' -
}
HOOK="${T}/fake-guard.py"
refused() { # <mode> <hook>: the tiers the guard refuses (the topmost folder of each), from the root, on one line
    FAKE_MODE="$1" FAKE_LOG="${T}/log" AREA_GUARD_HOOK="$2" python3 "${SRC}/lib/tier_paths.py" --root "${ROOT}" --refused \
        | paste -sd' ' -
}

: > "${T}/log"
got="$(listed ok "${HOOK}")"
check "a guard that answers 0 leaves every tier in: ${got}" \
    [ "${got}" = "tiers/a tiers/a/tiers/c tiers/b tiers/b/tiers/d tiers/e" ]
check "the guard is asked once for each depth, with every tier of it: $(paste -sd'|' "${T}/log")" \
    [ "$(wc -l < "${T}/log" | tr -d ' ')" = "2" ]

: > "${T}/log"
got="$(listed refuse-b "${HOOK}")"
check "a tier the guard names is left out with what is under it: ${got}" [ "${got}" = "tiers/a tiers/a/tiers/c tiers/e" ]
check "the guard is not asked about a tier under a refused one" [ "$(grep -c "tiers/b/tiers/d" "${T}/log")" = "0" ]

got="$(listed refuse-none "${HOOK}")"
check "a refusal that names no tier reads none: ${got:-(none)}" [ -z "${got}" ]

got="$(listed old "${HOOK}")"
check "a guard without the question (exit 2) leaves out the tier that holds boundary.txt: ${got}" \
    [ "${got}" = "tiers/a tiers/a/tiers/c tiers/e" ]

got="$(listed ok "${T}/no-such-guard.py")"
check "no guard file leaves out the tier that holds boundary.txt: ${got}" [ "${got}" = "tiers/a tiers/a/tiers/c tiers/e" ]

got="$(refused ok "${HOOK}")"
check "a guard that answers 0 refuses no tier: ${got:-(none)}" [ -z "${got}" ]
: > "${T}/log"
got="$(refused refuse-b "${HOOK}")"
check "a tier the guard names is refused, and what is under it is not listed: ${got}" [ "${got}" = "tiers/b" ]
check "refused tiers are asked once for each depth" [ "$(wc -l < "${T}/log" | tr -d ' ')" = "2" ]
check "what is under a refused tier is not asked about" [ "$(grep -c "tiers/b/tiers/d" "${T}/log")" = "0" ]
got="$(refused refuse-none "${HOOK}")"
check "a refusal that names no tier refuses every tier right under the root: ${got}" [ "${got}" = "tiers/a tiers/b tiers/e" ]
got="$(refused old "${HOOK}")"
check "a guard without the question refuses the tier that holds boundary.txt: ${got}" [ "${got}" = "tiers/b" ]
: > "${T}/log"
got="$(FAKE_MODE=refuse-b FAKE_LOG="${T}/log" AREA_GUARD_HOOK="${HOOK}" PYTHONPATH="${SRC}/lib" python3 -c '
import sys
from pathlib import Path
from tier_paths import refused_tiers, tier_folders
root = Path(sys.argv[1])
print(len(tier_folders(root)), len(refused_tiers(root)), len(tier_folders(root)))' "${ROOT}")"
check "the folders and the refused tiers are the same walk: ${got}" [ "${got}" = "3 1 3" ]
check "the folders and the refused tiers come from one question for each depth, not two" \
    [ "$(wc -l < "${T}/log" | tr -d ' ')" = "2" ]

rm "${ROOT}/tiers/b/boundary.txt"
got="$(listed old "${HOOK}")"
check "without boundary.txt and without an answer every tier is read: ${got}" \
    [ "${got}" = "tiers/a tiers/a/tiers/c tiers/b tiers/b/tiers/d tiers/e" ]

echo "test-tier-readable: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
