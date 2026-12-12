#!/bin/bash
# The five tools that read the tree of tiers point at the same tiers of the sample tree (tests/helpers/sample_tree.py):
# the launcher picks the tier the first message names, lib/tier_paths.py lists the ten tiers, lib/local_tier_names.py
# gives the names of every tier git ignores, check-static-capacity.sh names the tier over its limit, and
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
# no guard of this machine is asked: its answers come from a stand-in
export AREA_GUARD_HOOK="${T}/area-guard.py"
export ROW_OWNERS_FILE="${T}/no-row-owners" DEPLOYED_CLONES_FILE="${T}/no-clones" AGENT_PLATFORM_ROOT=
mkdir -p "${T}/home/.claude" "${T}/out"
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

R="${T}/agent"
python3 "${SRC}/tests/helpers/sample_tree.py" "${R}" --git
mkdir -p "${R}/.tooling" "${R}/profile"
cp -R "${SRC}/lib" "${SRC}/startup" "${R}/.tooling/"
echo who >"${R}/profile/profile.md"
W=tiers/acme/tiers/inhouse/tiers/widget
PART=tiers/solo/tiers/part

# 1. the launcher
got="$(picked "${R}" 'widget を直す')"
check "the launcher reaches a deep tier by its name alone: ${got}" [ "${got}" = "${W}" ]
got="$(picked "${R}" 'solo の part')"
check "the launcher follows the names from the top: ${got}" [ "${got}" = "${PART}" ]

# 2. the list of tiers
listed="$(python3 "${R}/.tooling/lib/tier_paths.py" --root "${R}")"
check "ten tiers are listed" [ "$(grep -c . <<<"${listed}")" -eq 10 ]
check "the deep tiers are among them" bash -c 'grep -qx "$2" <<<"$1" && grep -qx "$3" <<<"$1"' _ "${listed}" "${W}" "${PART}"

# 3. the names to mask: every tier git ignores, at any depth (the vault, the tier under it, and a third-depth one)
got="$(python3 "${R}/.tooling/lib/local_tier_names.py" --root "${R}" | paste -sd' ' -)"
check "the names of every tier git ignores, and of no tracked one: ${got}" [ "${got}" = "client lab vault" ]
# the call names a tier keeps in its names.txt are masked like its folder name when git ignores the tier (and are not when it is tracked)
printf '# comment\n金庫\n\n普通語\n' >"${R}/tiers/vault/names.txt"
printf '公開名\n' >"${R}/tiers/acme/names.txt"
printf '普通語\n' >"${R}/.tooling/ordinary-tier-names.txt"
got="$(python3 "${R}/.tooling/lib/local_tier_names.py" --root "${R}" | paste -sd' ' -)"
check "the call names of an ignored tier are listed, the ordinary ones and a tracked tier's are not: ${got}" \
    [ "${got}" = "client lab vault 金庫" ]
rm "${R}/tiers/vault/names.txt" "${R}/tiers/acme/names.txt" "${R}/.tooling/ordinary-tier-names.txt"

# 4. the capacity check
limit="$(sed -n 's/^SUBPROJECT_LIMIT=\([0-9]*\)$/\1/p' "${R}/.tooling/startup/check-static-capacity.sh")"
head -c "$((limit + 1000))" /dev/zero | tr '\0' 'a' >"${R}/${PART}/rules/always.md"
(cd "${R}" && bash .tooling/startup/check-static-capacity.sh 2>/dev/null) >"${T}/capacity"
got="$(cat "${T}/capacity")"
check "one tier is over its limit" has "${got}" '^static_capacity: 1 tier\(s\) over limit$'
check "it is named by its path" has "${got}" "^  - ${PART}: [0-9]+ B > ${limit} B$"

# 5. the line goes to the tab of that tier
own="$(AGENT_TIER="${PART}" HOME="${T}/home" python3 "${R}/.tooling/startup/route_by_owner.py" --root "${R}" "${T}/capacity")"
check "the tab of that tier sees the line" has "${own}" "^  - ${PART}: "
other="$(AGENT_TIER=normal HOME="${T}/home" python3 "${R}/.tooling/startup/route_by_owner.py" --root "${R}" "${T}/capacity")"
check "another tab gets it as others" has "${other}" "^others: static_capacity 1 \\(owner ${PART}\\)$"
check "and not the line itself" lacks "${other}" "^  - ${PART}: "

echo "test-tier-forms: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
