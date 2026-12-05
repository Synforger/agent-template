#!/bin/bash
# Tests session-end/check_operator_routes.py: each utterance of the session's words file needs a destination in the
# routes file beside it. Red for a number without one, a line of another shape, `ledger` while the tier's
# operator-words.md has not changed since the words were said, and a `rule:` file that does not exist; green when all
# are in order, and when there are no utterances.
#
#   bash .tooling/tests/test-operator-routes.sh
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# every folder a commit runs in is spelled from this one, so that the agent entry guard can read where it commits
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; echo "${out:-}" | sed 's/^/    /'; fi
}
has() { grep -qF -- "$1" <<<"${out}"; }

A="${T}/agent"
today="$(date '+%Y-%m-%d')"
mkdir -p "${A}/.tooling/session-end" "${A}/.tooling/lib" "${A}/journal/${today}" "${A}/rules" "${A}/projects/P/journal/${today}"
cp "${TOOLING}/session-end/check_operator_routes.py" "${A}/.tooling/session-end/"
cp "${TOOLING}/lib/file_last_change.py" "${TOOLING}/lib/operator_words.py" "${A}/.tooling/lib/"
echo rule >"${A}/rules/always.md"
echo ledger >"${A}/operator-words.md"
git -C "${T}/agent" init -q
git -C "${T}/agent" config user.name t
git -C "${T}/agent" config user.email noreply@github.com
git -C "${T}/agent" add -- operator-words.md rules/always.md
# committed long before the words were said
GIT_AUTHOR_DATE='2020-01-01T00:00:00Z' GIT_COMMITTER_DATE='2020-01-01T00:00:00Z' git -C "${T}/agent" commit -qm first

WORDS="${A}/journal/${today}/session-03-operator-words.jsonl"
ROUTES="${A}/journal/${today}/session-03-operator-routes.txt"
words() { # <file>: two utterances said at a fixed time after the first commit
    printf '%s\n' '{"ts": "2021-06-01T10:00:00.500Z", "text": "箱は白に\nする"}' \
        '{"ts": "2021-06-01T11:00:00Z", "text": "次の頼み"}' >"$1"
}
run() { # <argument...>
    out="$(cd "${T}" && python3 "${A}/.tooling/session-end/check_operator_routes.py" "$@" 2>&1)"
    code=$?
}
routes() { # <line...>
    printf '%s\n' "$@" >"${ROUTES}"
    run journal --nn 3
}
green() { [ "${code}" -eq 0 ]; }
red() { [ "${code}" -eq 1 ]; }

# --- no utterances
run journal --nn 3
check "no words file is green" eval 'green && has "operator-routes: 0 utterances"'
: >"${WORDS}"
run journal --nn 3
check "an empty words file is green" green

# --- the four red shapes
words "${WORDS}"
run journal --nn 3
check "without a routes file every number is named" eval 'red && has "行き先が無い: 1 " && has "行き先が無い: 2 "'
check "the utterance is shown with its number, on one line" has "1 2021-06-01T10:00:00.500Z 箱は白に する"
check "the routes file to write is named" has "/agent/journal/${today}/session-03-operator-routes.txt"
routes '1 done'
check "a number without a destination is red" eval 'red && has "行き先が無い: 2 " && ! has "行き先が無い: 1 "'
routes '1 done' '2 later'
check "another shape is red" eval 'red && has "形の誤り (2 行目): 2 later"'
for bad in '2 ticket:' '2 rule:' '2 done extra' '0 done' 'done'; do
    routes '1 done' "${bad}"
    check "'${bad}' is another shape" eval 'red && has "形の誤り"'
done
routes '1 done' '2 done' '3 done'
check "a number with no utterance is red" eval 'red && has "発話に無い番号 (3 行目): 3"'
routes '1 ledger' '2 done'
check "ledger while the ledger is unchanged is red" eval 'red && has "台帳が変わっていない"'
routes '1 done' '2 rule:rules/none.md'
check "a rule file that does not exist is red" eval 'red && has "rule の file が無い: rules/none.md (番号 2)"'

# --- all in order
routes '1 done' '' '2 ticket:home-261205-02' '2 rule:rules/always.md'
check "every number with a destination is green" green
check "and the line counts them" has "operator-routes: 2 utterances, all routed (done 1, ticket 1, rule 1)"
routes "1 rule:${A}/rules/always.md" '2 done'
check "an absolute rule path is green" green

# --- the ledger has changed
echo '- new' >>"${A}/operator-words.md"
routes '1 ledger' '2 done'
check "an uncommitted edit of the ledger is green" green
git -C "${T}/agent" commit -qm ledger -- operator-words.md
run journal --nn 3
check "an edit committed after the words is green" green
GIT_COMMITTER_DATE='2020-02-01T00:00:00Z' git -C "${T}/agent" commit -q --amend --no-edit
run journal --nn 3
check "a ledger last committed before the words is red" red
touch -t 202001010000 "${A}/operator-words.md"
echo '- stale' >>"${A}/operator-words.md"
touch -t 202001010000 "${A}/operator-words.md"
run journal --nn 3
check "an edit left over from before the words is red" red

# --- a tier's own ledger, new and not yet tracked
words "${A}/projects/P/journal/${today}/session-03-operator-words.jsonl"
printf '1 ledger\n2 done\n' >"${A}/projects/P/journal/${today}/session-03-operator-routes.txt"
run projects/P/journal --nn 03
check "a tier without a ledger is red" eval 'red && has "projects/P/operator-words.md"'
echo '- new' >"${A}/projects/P/operator-words.md"
run projects/P/journal --nn 03
check "a ledger made in this session is green" green

# --- wrong arguments
run journal
check "no number is a usage error" [ "${code}" -eq 2 ]
run journal --nn x
check "a number of another shape is a usage error" [ "${code}" -eq 2 ]

echo "test-operator-routes: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
