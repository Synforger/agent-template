#!/bin/bash
# Tests startup/startup-status.sh: the steps come out as one block between the header and the closing rule, in the
# script's own order (not in the order they finish), and the action policy below the block shows only the rules whose
# line is not ok. The steps run in a throwaway agent where most step scripts are stand-ins.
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
mkdir -p "${R}/.tooling/startup" "${R}/.tooling/lib" "${R}/.tooling/docs-check" "${H}" "${T}/bin"
for f in startup-status.sh route_by_owner.py owner_routing.py owner_table.py audit_findings.py action_policy.py \
    action-policy.txt unresolved.py deck_lines.py; do
    cp "${SRC}/startup/${f}" "${R}/.tooling/startup/"
done
cp "${SRC}/lib/tier_paths.py" "${SRC}/lib/guard-place.sh" "${SRC}/lib/file_last_change.py" "${SRC}/lib/unresolved_streaks.py" \
    "${SRC}/lib/unresolved_store.py" "${SRC}/lib/deck_settle.py" "${SRC}/lib/operator_deck.py" "${R}/.tooling/lib/"
cp "${SRC}/startup/plans_stale.py" "${SRC}/startup/tree_checks.py" "${R}/.tooling/startup/"
cp "${SRC}/lib/plans_later.py" "${R}/.tooling/lib/"

stub() { # <path under .tooling> <body>
    printf '#!/bin/bash\n%s\n' "$2" > "${R}/.tooling/$1"
    chmod +x "${R}/.tooling/$1"
}
# the first step in the block finishes last, so a block in finishing order would show it late
stub startup/detect-stale-rules.sh 'sleep 0.5; echo "stale_rules: total=0 stale(7d)=0"'
stub startup/check-static-capacity.sh 'echo "static_capacity: OK (stand-in)"'
stub startup/audit-known.sh 'echo "weekly_audit: ok (stand-in)"'
mkdir -p "${R}/.tooling/commit"
stub commit/detect-company-terms.sh 'echo "company_terms: 0"'
printf 'print("model_pin: ok (stand-in)")\n' > "${R}/.tooling/startup/check-launch-pins.py"
docs_check_says() { # <FAIL count>
    if [ "$1" -eq 0 ]; then
        stub docs-check/docs-check.sh 'echo "PASS: 3"; echo "WARN: 0"; echo "FAIL: 0"'
    else
        stub docs-check/docs-check.sh 'echo "  FAIL: stand-in breakage"; echo "PASS: 3"; echo "WARN: 0"; echo "FAIL: 1"; exit 1'
    fi
}
# a stand-in for the client's command (a real `tabs` also exists on most systems)
printf '#!/bin/bash\n[ "$1" = deck ] && echo '"'"'{"ok": true, "items": []}'"'"'\n[ "$1" = children ] && echo "children: 0"\nexit 0\n' \
    > "${T}/bin/tabs"
chmod +x "${T}/bin/tabs"

run_status() { # [<VAR=value>...]
    env -i "$@" HOME="${H}" PATH="${T}/bin:$(dirname "$(command -v python3)"):/usr/bin:/bin" TMPDIR="${T}" \
        GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1 \
        bash "${R}/.tooling/startup/startup-status.sh" > "${T}/out" 2> "${T}/err"
}

RULE='^============================================$'

# an agent's own step: a script in startup/local.d prints a line that stands in the block
mkdir -p "${R}/.tooling/startup/local.d"
printf 'echo "local_watch: ok (stand-in)"\n' > "${R}/.tooling/startup/local.d/watch.sh"

# --- one step is red, and the machine has no global hooks --------------------------------------
: > "${T}/gitconfig"
docs_check_says 1
run_status
check "exits 0" [ $? -eq 0 ]
check "one header, on the first line" bash -c "head -1 '${T}/out' | grep -q '^===== agent startup status ('"
check "one closing rule" count "${RULE}" 1
check "the elapsed time closes the block" before '^elapsed: ' "${RULE}"
for line in '^remote_sync: ' '^stale_rules: ' '^docs-check: ' '^model_pin: ' '^children: ' '^deck: 0' '^operator_deck: 0' \
    '^plans_stale: 0' '^local_watch: ok'; do
    check "the step line is inside the block: ${line}" before "${line}" "${RULE}"
done
check "steps keep the script's order: remote_sync, stale_rules" before '^remote_sync: ' '^stale_rules: '
check "steps keep the script's order: stale_rules, docs-check" before '^stale_rules: ' '^docs-check: '
check "steps keep the script's order: docs-check, git_guard" before '^docs-check: ' '^git_guard: '
check "the action policy comes after the block" before "${RULE}" '^action policy:'
check "the rule for the red docs-check is shown" grep -qF "docs-check FAIL >= 1" "${T}/out"
check "the rule for the disarmed guard is shown" grep -qF "git_guard not 'armed'" "${T}/out"
check "a green capacity check prints no line" count '^static_capacity:' 0
check "the rule for the ok capacity line is not shown" lacks "static_capacity over limit"
check "the rule for the ok remote line is not shown" lacks "remote_sync BEHIND ->"

# --- every line is ok ---------------------------------------------------------------------------
printf '[core]\n\thooksPath = %s/hooks\n' "${T}" > "${T}/gitconfig"
mkdir -p "${H}/.git-hooks/agent-hooks/claude-code"
: > "${H}/.git-hooks/agent-hooks/claude-code/area-guard.py"
docs_check_says 0
run_status
check "with nothing red, the policy says there is nothing to act on" \
    grep -qxF "action policy: nothing to act on (every line above is ok)" "${T}/out"
check "no rule body is shown" lacks "docs-check FAIL >= 1"

# --- the page list of the tier the session started in: rewritten without a line, one line when it fails ----------
mkdir -p "${R}/.claude/skills/explainer-pages/scripts" "${R}/pages/ses_a" "${R}/tiers/p/pages/ses_b"
cp "${SRC}/../.claude/skills/explainer-pages/scripts/"*.py "${R}/.claude/skills/explainer-pages/scripts/"
cp "${SRC}/startup/pages_orphans.py" "${R}/.tooling/startup/"
echo '<title>t</title>' > "${R}/pages/ses_a/index.html"
echo '<title>t</title>' > "${R}/tiers/p/pages/ses_b/index.html"
run_status
check "the list of the root's pages is written" grep -q 'ses_a/index.html' "${R}/pages/_toc.json"
check "a written list prints no line" count '^page_list:' 0
check "the list of another tier is left alone" [ ! -e "${R}/tiers/p/pages/_toc.json" ]
run_status AGENT_TIER=tiers/p
check "the list of the tier the session started in is written" grep -q 'ses_b/index.html' "${R}/tiers/p/pages/_toc.json"
mkdir -p "${R}/tiers/o/tiers/q/pages/ses_c"
echo '<title>t</title>' > "${R}/tiers/o/tiers/q/pages/ses_c/index.html"
run_status AGENT_TIER=tiers/o/tiers/q
check "the list of a tier below a tier in tiers/ is written in its own pages/" grep -q 'ses_c/index.html' "${R}/tiers/o/tiers/q/pages/_toc.json"
rm "${R}/pages/_toc.json" && mkdir "${R}/pages/_toc.json"
run_status
check "a list that cannot be written is one line" count '^page_list: FAILED (' 1
check "the rule for the failed page list is shown" grep -qF "page_list FAILED ->" "${T}/out"

# --- the startup checks of the tier chain, and a red line that comes back on the next start ------------------------
# The record of earlier starts goes to a throwaway platform folder, never to the real one.
tier_script() { # <tier> <name> <body>
    mkdir -p "${R}/$1/.tooling/startup/local.d"
    echo '# tier' > "${R}/$1/_README.md"
    printf '%s\n' "$3" > "${R}/$1/.tooling/startup/local.d/$2"
}
tier_script tiers/p watch.sh 'echo "tier_watch: ok (stand-in)"'
tier_script tiers/p ledger.sh 'echo "first error" >&2; echo "the ledger does not match" >&2; echo >&2; exit 3'
tier_script tiers/p/tiers/s watch.sh 'echo "sub_watch: ok (stand-in)"'
tier_script tiers/other watch.sh 'echo "other_watch: ok (stand-in)"'
tier_script tiers/p/tiers/s2 watch.sh 'echo "sibling_watch: ok (stand-in)"'
P="${T}/platform"
run_status AGENT_TIER=tiers/p/tiers/s AGENT_PLATFORM_ROOT="${P}"
check "exits 0 with a failing tier check" [ $? -eq 0 ]
for line in '^tier_watch: ok' '^sub_watch: ok' '^tier_check: '; do
    check "the tier's line is inside the block: ${line}" before "${line}" "${RULE}"
done
check "a failing tier script is one line with its exit code and last error line" \
    count '^tier_check: tiers/p/ledger.sh failed (exit 3: the ledger does not match)$' 1
check "the rule for the failed tier check is shown" grep -qF "tier_check <tier>/<script> failed ->" "${T}/out"
check "a tier outside the chain does not run" lacks "other_watch"
check "a sibling of the started tier does not run" lacks "sibling_watch"
check "the first start names nothing as unresolved" count '^unresolved:' 0
run_status AGENT_TIER=tiers/p/tiers/s AGENT_PLATFORM_ROOT="${P}"
check "a line red on two starts in a row is named inside the block" before '^unresolved: tier_check 2 回の起動で続く' "${RULE}"
check "the rule for an unresolved line is shown" grep -qF "unresolved <key> N 回 ->" "${T}/out"
check "the record of starts is in the throwaway platform folder" \
    bash -c 'ls "$1"/state/startup-unresolved/agent/*/tiers--p--tiers--s.jsonl > /dev/null' _ "${P}"
tier_script tiers/o watch.sh 'echo "upper_watch: ok (stand-in)"'
tier_script tiers/o/tiers/q watch.sh 'echo "lower_watch: ok (stand-in)"'
run_status AGENT_TIER=tiers/o/tiers/q AGENT_PLATFORM_ROOT="${P}"
for line in '^upper_watch: ok' '^lower_watch: ok'; do
    check "a start in a tier of tiers/ runs the checks of its chain: ${line}" before "${line}" "${RULE}"
done
check "a start in tiers/ runs no checks of another chain" lacks "tier_watch"
run_status AGENT_PLATFORM_ROOT="${P}"
check "a start in normal runs no tier's checks" bash -c '! grep -q "tier_watch\|sub_watch\|tier_check" "$1"' _ "${T}/out"

echo "test-startup-status: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
