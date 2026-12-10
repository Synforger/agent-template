#!/bin/bash
# Tests lib/tier_paths.py, the grammar of a tier: the list of tiers, the tier that holds a file, the chain up to the
# root, the depth and the letter of a rule id. It reads the shared sample tree (tests/helpers/sample_tree.py).
#
#   bash .tooling/tests/test-tier-paths.sh   (called by the template's `task ci`)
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
probe() { python3 "${SRC}/tests/helpers/tier_paths_probe.py" "$@"; }
listed() { python3 "${SRC}/lib/tier_paths.py" --root "$@" | paste -sd' ' -; }
joined() { local IFS=' '; echo "$*"; }

# --- which folders are tiers -------------------------------------------------------------------------
L="${T}/names"
for tier in tiers/b tiers/a/tiers/s/tiers/t/tiers/u tiers/a/tiers/_x/tiers/hidden tiers/a/tiers/.git tiers/_tpl; do
    mkdir -p "${L}/${tier}"
done
got="$(listed "${L}")"
want="$(joined tiers/a tiers/a/tiers/s tiers/a/tiers/s/tiers/t tiers/a/tiers/s/tiers/t/tiers/u tiers/b)"
check "tiers come parent first at any depth, without _ and . folders, with or without a _README.md: ${got}" \
    [ "${got}" = "${want}" ]

# --- the sample tree ----------------------------------------------------------------------------------
S="${T}/sample"
python3 "${SRC}/tests/helpers/sample_tree.py" "${S}"
A="tiers/acme"
W="${A}/tiers/inhouse/tiers/widget"
got="$(listed "${S}")"
want="$(joined "${A}" "${A}/tiers/contract" "${A}/tiers/contract/tiers/client" "${A}/tiers/inhouse" "${W}" \
    "${W}/tiers/gear" tiers/solo tiers/solo/tiers/part tiers/vault tiers/vault/tiers/lab)"
check "every tier of the sample tree, ignored ones too: ${got}" [ "${got}" = "${want}" ]
got="$(listed "${S}" --with-templates | tr ' ' '\n' | grep -c '_template-' || true)"
check "the template is listed with --with-templates: ${got}" [ "${got}" = "1" ]
got="$(probe under "${S}" "${A}/tiers/inhouse")"
check "the tiers under a tier are the ones below it at any depth: ${got}" [ "${got}" = "${W} ${W}/tiers/gear" ]

# --- spelling: letters, depth, chain, the tier of a file ------------------------------------------------
got="$(probe letter "" "${A}" "${A}/tiers/inhouse" "${W}" "${W}/tiers/gear")"
check "the letter of a rule id follows the depth: ${got}" [ "${got}" = "R P S S2 S3" ]
got="$(probe letter normal tiers/solo/x a/tiers/b)"
check "a path off the grammar (a broken tier field of an old record) still reads by its depth: ${got}" [ "${got}" = "P P S" ]
got="$(probe depth "" tiers/tiers tiers/tiers/tiers/tiers "${W}")"
check "a tier named like its holder does not change the depth: ${got}" [ "${got}" = "0 1 2 3" ]

got="$(probe lineage "${W}/tiers/gear")"
check "the chain from a deep tier walks up to the root: ${got}" \
    [ "${got}" = "${W}/tiers/gear ${W} ${A}/tiers/inhouse ${A} -" ]

got="$(probe prefix "${A}/rules/always.md" "${A}/tiers/_README.md" "${W}/plans/x.md" "${A}/tiers/_template-tier/a.md" \
    tiers/x.md rules/always.md)"
want="$(joined "${A}" "${A}" "${W}" "${A}" - -)"
check "a file belongs to the deepest tier the grammar reaches: ${got}" [ "${got}" = "${want}" ]

got="$(probe is-tier "" "${A}" "${W}/tiers/gear" tiers "${A}/tiers" tiers/_template-tier orgs/acme)"
check "only pairs of tiers/ and a name are tiers: ${got}" [ "${got}" = "yes yes yes no no no no" ]

# --- other holder names ---------------------------------------------------------------------------------
O="${T}/old"
for tier in projects/p projects/p/subprojects/s tiers/a/subprojects/s; do
    mkdir -p "${O}/${tier}"
    touch "${O}/${tier}/_README.md"
done
got="$(listed "${O}") / $(probe is-tier projects/p projects/p/subprojects/s tiers/a/subprojects/s) / $(probe prefix \
    projects/p/rules/always.md tiers/a/subprojects/s/rules/always.md)"
check "a path in projects/ or subprojects/ is not read as a tier, even with a _README.md: ${got}" \
    [ "${got}" = "tiers/a / no no no / - tiers/a" ]

echo "test-tier-paths: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
