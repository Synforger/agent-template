#!/bin/bash
# Tests lib/tier_paths.py, the grammar of a tier: the list of tiers, the tier that holds a file, the chain up to the
# root, the depth and the letter of a rule id. It reads the shared sample tree (tests/helpers/sample_tree.py) in its
# three forms: every tier in `tiers/`, every tier in `projects/` and `subprojects/`, and both with folders left behind.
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

O="${T}/readme"
mkdir -p "${O}/projects/real/subprojects/sub" "${O}/projects/left/_scratch" "${O}/projects/gone/subprojects/kept" \
    "${O}/projects/real/subprojects/left-sub/pages"
for tier in projects/real projects/real/subprojects/sub projects/gone/subprojects/kept; do
    touch "${O}/${tier}/_README.md"
done
got="$(listed "${O}")"
want="$(joined projects/gone/subprojects/kept projects/real projects/real/subprojects/sub)"
check "in projects/ and subprojects/ only a folder with a _README.md is a tier, and a tier below one without is found: ${got}" \
    [ "${got}" = "${want}" ]

# --- the sample tree in each form ---------------------------------------------------------------------
for form in new old both; do
    python3 "${SRC}/tests/helpers/sample_tree.py" "${T}/${form}" --form "${form}"
done
A="tiers/acme"
W="${A}/tiers/inhouse/tiers/widget"
got="$(listed "${T}/new")"
want="$(joined "${A}" "${A}/tiers/contract" "${A}/tiers/contract/tiers/client" "${A}/tiers/inhouse" "${W}" \
    "${W}/tiers/gear" tiers/solo tiers/solo/tiers/part tiers/vault tiers/vault/tiers/lab)"
check "new form: every tier, ignored ones too: ${got}" [ "${got}" = "${want}" ]

P="projects/acme"
PW="${P}/subprojects/inhouse/subprojects/widget"
got="$(listed "${T}/old")"
want="$(joined "${P}" "${P}/subprojects/contract" "${P}/subprojects/contract/subprojects/client" "${P}/subprojects/inhouse" \
    "${PW}" "${PW}/subprojects/gear" projects/solo projects/solo/subprojects/part projects/vault projects/vault/subprojects/lab)"
check "old form: the same ten tiers: ${got}" [ "${got}" = "${want}" ]

got="$(listed "${T}/both")"
want="$(joined "${A}" "${A}/tiers/contract" "${A}/tiers/contract/tiers/client" "${A}/tiers/inhouse" "${W}" \
    "${W}/tiers/gear" tiers/vault tiers/vault/tiers/lab projects/solo projects/solo/subprojects/part)"
check "both forms: tiers/ comes first and the folders left behind are no tiers: ${got}" [ "${got}" = "${want}" ]

got="$(listed "${T}/both" --with-templates | tr ' ' '\n' | grep -c '_template-' || true)"
check "the templates of both forms are listed with --with-templates: ${got}" [ "${got}" = "2" ]
got="$(probe under "${T}/new" "${A}/tiers/inhouse")"
check "the tiers under a tier are the ones below it at any depth: ${got}" [ "${got}" = "${W} ${W}/tiers/gear" ]
got="$(probe under "${T}/old" projects/vault)"
check "the tiers under a tier of the old form: ${got}" [ "${got}" = "projects/vault/subprojects/lab" ]

# --- spelling: letters, depth, chain, the tier of a file ------------------------------------------------
got="$(probe letter "" "${A}" "${A}/tiers/inhouse" "${W}" "${W}/tiers/gear")"
check "the letter of a rule id follows the depth: ${got}" [ "${got}" = "R P S S2 S3" ]
got="$(probe letter "" "${P}" "${P}/subprojects/inhouse" "${PW}" "${PW}/subprojects/gear")"
check "the old form has the same letters: ${got}" [ "${got}" = "R P S S2 S3" ]
got="$(probe letter normal projects/solo/x a/subprojects/b)"
check "a path off the grammar (a broken tier field of an old record) reads by its depth as before: ${got}" [ "${got}" = "P P S" ]
got="$(probe depth "" tiers/tiers tiers/tiers/tiers/tiers "${W}")"
check "a tier named like a holder does not change the depth: ${got}" [ "${got}" = "0 1 2 3" ]

got="$(probe lineage "${W}/tiers/gear")"
check "the chain from a deep tier walks up to the root: ${got}" \
    [ "${got}" = "${W}/tiers/gear ${W} ${A}/tiers/inhouse ${A} -" ]
got="$(probe lineage projects/solo/subprojects/part)"
check "the chain in the old form: ${got}" [ "${got}" = "projects/solo/subprojects/part projects/solo -" ]

got="$(probe prefix "${A}/rules/always.md" "${A}/tiers/_README.md" "${W}/plans/x.md" "${A}/tiers/_template-tier/a.md" \
    "${A}/subprojects/x/a.md" tiers/x.md projects/solo/a.md projects/solo/projects/x/a.md rules/always.md)"
want="$(joined "${A}" "${A}" "${W}" "${A}" "${A}/subprojects/x" - projects/solo projects/solo -)"
check "a file belongs to the deepest tier the grammar reaches: ${got}" [ "${got}" = "${want}" ]

got="$(probe is-tier "" "${A}" "${W}/tiers/gear" projects/solo projects/solo/subprojects/part \
    tiers "${A}/tiers" projects/solo/projects/x subprojects/x tiers/_template-tier orgs/acme)"
check "only tiers/ or projects/ at the top, then tiers/ or subprojects/, are tiers: ${got}" \
    [ "${got}" = "yes yes yes yes yes no no no no no no" ]

echo "test-tier-paths: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
