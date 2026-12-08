#!/bin/bash
# Tests lib/tier_paths.py, the grammar of a tier: the list of tiers, the tier that holds a file, the chain up to the
# root, the kind and the letter of a rule id. It reads the shared sample tree (tests/helpers/sample_tree.py: two orgs,
# one ignored, projects at the root, subprojects at two depths) and a tree with projects at the root only, the shape
# of an agent that has no org.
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

# --- an agent with projects at the root only (no org) ---------------------------------------------
L="${T}/no-org"
mkdir -p "${L}/projects/b" "${L}/projects/a/subprojects/s/subprojects/t/subprojects/u" \
    "${L}/projects/a/subprojects/_x/subprojects/hidden" "${L}/projects/a/subprojects/.git" "${L}/projects/_tpl"
got="$(listed "${L}")"
want="projects/a projects/a/subprojects/s projects/a/subprojects/s/subprojects/t"
want="${want} projects/a/subprojects/s/subprojects/t/subprojects/u projects/b"
check "tiers come parent first at any depth, without _ and . folders: ${got}" [ "${got}" = "${want}" ]
deep="projects/a/subprojects/s"
got="$(probe letter "" projects/a "${deep}" "${deep}/subprojects/t" "${deep}/subprojects/t/subprojects/u")"
check "the letter of a rule id follows the depth: ${got}" [ "${got}" = "R P S S2 S3" ]

# --- the sample tree: two orgs and projects at the root ---------------------------------------------
S="${T}/sample"
python3 "${SRC}/tests/helpers/sample_tree.py" "${S}"
got="$(listed "${S}")"
want="projects/solo projects/solo/subprojects/part orgs/acme orgs/acme/projects/contract"
want="${want} orgs/acme/projects/contract/subprojects/client orgs/acme/projects/inhouse"
want="${want} orgs/acme/projects/inhouse/subprojects/widget orgs/acme/projects/inhouse/subprojects/widget/subprojects/gear"
want="${want} orgs/vault orgs/vault/projects/lab"
check "root projects come first, then each org before its projects, ignored ones too: ${got}" [ "${got}" = "${want}" ]
got="$(listed "${S}" --with-templates | tr ' ' '\n' | grep -c '_template-' || true)"
check "the templates of a project and of an org are listed with --with-templates: ${got}" [ "${got}" = "2" ]
got="$(probe under "${S}" orgs/acme/projects/inhouse)"
want="orgs/acme/projects/inhouse/subprojects/widget orgs/acme/projects/inhouse/subprojects/widget/subprojects/gear"
check "the tiers under a project are its subprojects at any depth: ${got}" [ "${got}" = "${want}" ]
got="$(probe under "${S}" orgs/vault)"
check "the tiers under an org are its projects: ${got}" [ "${got}" = "orgs/vault/projects/lab" ]

W="orgs/acme/projects/inhouse/subprojects/widget"
got="$(probe letter orgs/acme orgs/acme/projects/inhouse "${W}" "${W}/subprojects/gear" projects/solo/subprojects/part)"
check "an org has O, a project in an org P and its subprojects keep their letters: ${got}" [ "${got}" = "O P S S2 S" ]
got="$(probe letter normal projects/solo/x a/subprojects/b)"
check "a path off the grammar (a broken tier field of an old record) reads by its depth as before: ${got}" [ "${got}" = "P P S" ]
got="$(probe kind "" orgs/acme orgs/acme/projects/inhouse "${W}" projects/solo)"
check "the kind of each head: ${got}" [ "${got}" = "root org project subproject project" ]

got="$(probe lineage "${W}/subprojects/gear")"
check "the chain from a deep subproject walks through the project and the org to the root: ${got}" \
    [ "${got}" = "${W}/subprojects/gear ${W} orgs/acme/projects/inhouse orgs/acme -" ]
got="$(probe lineage projects/solo/subprojects/part)"
check "the chain from a root project's subproject has no org: ${got}" [ "${got}" = "projects/solo/subprojects/part projects/solo -" ]

got="$(probe prefix orgs/acme/rules/always.md orgs/acme/projects/_README.md "${W}/plans/x.md" \
    orgs/acme/projects/_template-project/a.md orgs/acme/subprojects/x/a.md orgs/x.md projects/solo/a.md \
    projects/solo/projects/x/a.md rules/always.md)"
want="orgs/acme orgs/acme ${W} orgs/acme orgs/acme - projects/solo projects/solo -"
check "a file belongs to the deepest tier the grammar reaches: ${got}" [ "${got}" = "${want}" ]

got="$(probe is-tier "" orgs/acme orgs/acme/projects/inhouse "${W}/subprojects/gear" projects/solo \
    orgs orgs/acme/subprojects/x projects/solo/projects/x orgs/_template-org orgs/acme/projects)"
check "only the two heads, in their order, are tiers: ${got}" [ "${got}" = "yes yes yes yes yes no no no no no" ]

echo "test-tier-paths: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
