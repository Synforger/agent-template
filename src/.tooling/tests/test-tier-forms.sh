#!/bin/bash
# The five tools that read the tree of tiers, on the sample tree in its three forms (tests/helpers/sample_tree.py):
# every tier in `tiers/`, every tier in `projects/` and `subprojects/`, and both with folders left behind. On each form
# the launcher picks the tier the first message names, lib/tier_paths.py lists the same ten tiers, lib/local_tier_names.py
# gives the names of the boundary tiers git ignores, check-static-capacity.sh names the tier over its limit, and
# route_by_owner.py shows that line to the tab of that tier only.
#
#   bash .tooling/tests/test-tier-forms.sh   (called by the template's `task ci`)
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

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
has() { grep -qE -- "$2" <<<"$1"; }
lacks() { ! grep -qE -- "$2" <<<"$1"; }

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
# no guard of this machine is read: its settings are an empty folder, and its answers come from a stand-in
export GUARD_CONFIG_DIR="${T}/guard" AREA_GUARD_HOOK="${T}/area-guard.py"
export ROW_OWNERS_FILE="${T}/no-row-owners" DEPLOYED_CLONES_FILE="${T}/no-clones" AGENT_PLATFORM_ROOT=
mkdir -p "${GUARD_CONFIG_DIR}" "${T}/home/.claude" "${T}/out"
: >"${AREA_GUARD_HOOK}"
printf '#!/bin/sh\nprintf "%%s\\n" "${AGENT_TIER-unset}" > "${OUT}/tier"\n' >"${T}/claude"
chmod +x "${T}/claude"

picked() { # <tree> <first message> : the tier the launcher starts in
    printf '%s' "$2" >"${T}/msg"
    env -u CLAUDE_CONFIG_DIR -u PWA_SID -u AGENT_TIER -u GUARD_WORK_FOLDER -u AGENT_CHILD HOME="${T}/home" \
        AGENT_CLAUDE_BIN="${T}/claude" OUT="${T}/out" python3 "$1/.tooling/lib/claude-launch.py" \
        --child --first-message-file "${T}/msg" >/dev/null 2>&1
    cat "${T}/out/tier"
}

for form in new old both; do
    R="${T}/${form}"
    python3 "${SRC}/tests/helpers/sample_tree.py" "${R}" --git --form "${form}"
    mkdir -p "${R}/.tooling" "${R}/profile"
    cp -R "${SRC}/lib" "${SRC}/startup" "${R}/.tooling/"
    echo who >"${R}/profile/profile.md"
    case "${form}" in
        new) W=tiers/acme/tiers/inhouse/tiers/widget PART=tiers/solo/tiers/part CLIENT=tiers/acme/tiers/contract/tiers/client VAULT=tiers/vault ;;
        old) W=projects/acme/subprojects/inhouse/subprojects/widget PART=projects/solo/subprojects/part
             CLIENT=projects/acme/subprojects/contract/subprojects/client VAULT=projects/vault ;;
        both) W=tiers/acme/tiers/inhouse/tiers/widget PART=projects/solo/subprojects/part
              CLIENT=tiers/acme/tiers/contract/tiers/client VAULT=tiers/vault ;;
    esac

    # 1. the launcher
    got="$(picked "${R}" 'widget を直す')"
    check "${form}: the launcher reaches a deep tier by its name alone: ${got}" [ "${got}" = "${W}" ]
    got="$(picked "${R}" 'solo の part')"
    check "${form}: the launcher follows the names from the top: ${got}" [ "${got}" = "${PART}" ]

    # 2. the list of tiers
    listed="$(python3 "${R}/.tooling/lib/tier_paths.py" --root "${R}")"
    check "${form}: ten tiers are listed" [ "$(grep -c . <<<"${listed}")" -eq 10 ]
    check "${form}: the deep tiers are among them" bash -c 'grep -qx "$2" <<<"$1" && grep -qx "$3" <<<"$1"' _ "${listed}" "${W}" "${PART}"

    # 3. the names to mask: the boundary tiers git ignores (the vault's lab is ignored too, and draws no boundary)
    echo client-x >"${R}/${CLIENT}/boundary.txt"
    echo vault-x >"${R}/${VAULT}/boundary.txt"
    echo open-x >"${R}/${PART}/boundary.txt"
    got="$(HOME="${T}/home" python3 "${R}/.tooling/lib/local_tier_names.py" --root "${R}" | paste -sd' ' -)"
    check "${form}: the names of the boundary tiers git ignores, and no others: ${got}" [ "${got}" = "client vault" ]

    # 4. the capacity check
    limit="$(sed -n 's/^SUBPROJECT_LIMIT=\([0-9]*\)$/\1/p' "${R}/.tooling/startup/check-static-capacity.sh")"
    head -c "$((limit + 1000))" /dev/zero | tr '\0' 'a' >"${R}/${PART}/rules/always.md"
    (cd "${R}" && bash .tooling/startup/check-static-capacity.sh 2>/dev/null) >"${T}/capacity"
    got="$(cat "${T}/capacity")"
    check "${form}: one tier is over its limit" has "${got}" '^static_capacity: 1 tier\(s\) over limit$'
    check "${form}: it is named by its path" has "${got}" "^  - ${PART}: [0-9]+ B > ${limit} B$"

    # 5. the line goes to the tab of that tier
    own="$(AGENT_TIER="${PART}" HOME="${T}/home" python3 "${R}/.tooling/startup/route_by_owner.py" --root "${R}" "${T}/capacity")"
    check "${form}: the tab of that tier sees the line" has "${own}" "^  - ${PART}: "
    other="$(AGENT_TIER=normal HOME="${T}/home" python3 "${R}/.tooling/startup/route_by_owner.py" --root "${R}" "${T}/capacity")"
    check "${form}: another tab gets it as others" has "${other}" "^others: static_capacity 1 \\(owner ${PART}\\)$"
    check "${form}: and not the line itself" lacks "${other}" "^  - ${PART}: "
done

echo "test-tier-forms: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
