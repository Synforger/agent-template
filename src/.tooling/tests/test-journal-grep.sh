#!/bin/bash
# Tests startup/journal_index.py --grep: the word is looked up in the 決めた事 sections of every journal (both the old
# `## 決めた事` and the new `## 決まった設計と決めた事` heading) and in the whole body of plans/ and plans/_archive/ of the
# tier and its parents, as `path:line: text`. The same word in another section, under a look-alike heading, in a
# sibling tier, or in a file that is no journal is not a hit. Over 40 lines of a source, the rest is only counted.
#
#   bash .tooling/tests/test-journal-grep.sh
set -uo pipefail

TOOL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/startup/journal_index.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <got> <want>
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  want: $3"; echo "  got:  $2"; fi
}

ROOT="${T}/agent"
grep_in() { # <tier> <word>: the output without the elapsed line
    (cd "${ROOT}" && python3 "${TOOL}" --tier "$1" --grep "$2" 2>&1 | grep -v '^elapsed:')
}
write() { # <path from the root> <line>...
    local file="${ROOT}/$1"
    shift
    mkdir -p "$(dirname "${file}")"
    printf '%s\n' "$@" >"${file}"
}

# the old heading, the new heading, the same word in other sections, a look-alike heading, and a file that is no journal
write journal/2026-12-01/session-01.md '---' 'type: journal' '---' '## 経緯' 'ledger in the history' '## 決めた事' '- ledger is old-style' 'unrelated'
write journal/2026-12-05/session-01.md '## 決まった設計と決めた事' '- Ledger is new-style' '## 次の 1 手' '- ledger next'
write journal/2026-12-06/session-01.md '## 決めた事の候補' '- ledger candidate'
write journal/2026-12-06/session-01-auto-index.jsonl '{"x": "ledger"}'
write projects/P/journal/2026-12-07/session-01.md '## 決めた事' '- P ledger'
write projects/P/subprojects/S/journal/2026-12-08/session-01.md '## 決めた事' '- S ledger'
write projects/P/subprojects/T/journal/2026-12-09/session-01.md '## 決めた事' '- T ledger sibling'
write projects/Q/journal/2026-12-09/session-01.md '## 決めた事' '- Q ledger other project'
write orgs/O/journal/2026-12-10/session-01.md '## 決めた事' '- O ledger org'
write orgs/O/projects/R/journal/2026-12-11/session-01.md '## 決めた事' '- R ledger project in org'
write orgs/O/projects/R/subprojects/U/journal/2026-12-12/session-01.md '## 決めた事' '- U ledger sub in org'
write orgs/O/plans/o.md 'O plan ledger'
write plans/a.md '# a' 'plan ledger' 'nothing'
write plans/_archive/b.md 'archived ledger'
write projects/P/plans/p.md 'P plan ledger'
write projects/Q/plans/q.md 'Q plan ledger'

check "normal: both headings hit (newest first), other sections, look-alike heading and jsonl do not; plans and _archive hit" \
    "$(grep_in normal ledger)" \
    "grep: 「ledger」 見た階層: normal
journal 決めた事: 2 行
- journal/2026-12-05/session-01.md:2: Ledger is new-style
- journal/2026-12-01/session-01.md:7: ledger is old-style
plans: 2 行
- plans/_archive/b.md:1: archived ledger
- plans/a.md:2: plan ledger"
check "a sub-project reads itself and its parents, not a sibling or another project" \
    "$(grep_in projects/P/subprojects/S ledger | grep -c 'T ledger\|Q ledger\|Q plan')" "0"
check "a sub-project: its own and every parent's journals come newest first; each parent's plans follow" \
    "$(grep_in projects/P/subprojects/S ledger)" \
    "grep: 「ledger」 見た階層: projects/P/subprojects/S, projects/P, normal
journal 決めた事: 4 行
- projects/P/subprojects/S/journal/2026-12-08/session-01.md:2: S ledger
- projects/P/journal/2026-12-07/session-01.md:2: P ledger
- journal/2026-12-05/session-01.md:2: Ledger is new-style
- journal/2026-12-01/session-01.md:7: ledger is old-style
plans: 3 行
- projects/P/plans/p.md:1: P plan ledger
- plans/_archive/b.md:1: archived ledger
- plans/a.md:2: plan ledger"
check "a sub-project in an org reads its project, the org and normal, newest first; each parent's plans follow" \
    "$(grep_in orgs/O/projects/R/subprojects/U ledger)" \
    "grep: 「ledger」 見た階層: orgs/O/projects/R/subprojects/U, orgs/O/projects/R, orgs/O, normal
journal 決めた事: 5 行
- orgs/O/projects/R/subprojects/U/journal/2026-12-12/session-01.md:2: U ledger sub in org
- orgs/O/projects/R/journal/2026-12-11/session-01.md:2: R ledger project in org
- orgs/O/journal/2026-12-10/session-01.md:2: O ledger org
- journal/2026-12-05/session-01.md:2: Ledger is new-style
- journal/2026-12-01/session-01.md:7: ledger is old-style
plans: 3 行
- orgs/O/plans/o.md:1: O plan ledger
- plans/_archive/b.md:1: archived ledger
- plans/a.md:2: plan ledger"
check "an org reads itself and normal, not the projects under it" \
    "$(grep_in orgs/O ledger | sed -n 1p)" "grep: 「ledger」 見た階層: orgs/O, normal"
check "a word that is nowhere gives 0 lines" "$(grep_in normal zzzz)" \
    "grep: 「zzzz」 見た階層: normal
journal 決めた事: 0 行
plans: 0 行"
check "the word in a section that is not 決めた事 only (経緯) is no hit" "$(grep_in normal 'in the history' | sed -n 2p)" \
    "journal 決めた事: 0 行"

# over 40 lines of a source, the rest is only counted
many=()
for i in $(seq 1 45); do many+=("- many $i"); done
write journal/2026-12-10/session-01.md '## 決めた事' "${many[@]}"
long="$(printf 'x%.0s' $(seq 1 130))"
write plans/long.md "many ${long}"
out="$(grep_in normal many)"
check "40 journal lines are shown and the rest is counted" "$(echo "${out}" | grep -c '^- journal/')" "40"
check "the cut says how many were left out" "$(echo "${out}" | grep -F '残り')" "  … 残り 5 行は省いた (語を絞って打ち直す)"
check "a long line is cut at 120 characters" "$(echo "${out}" | grep 'plans/long.md' | sed 's/^.*: //' | wc -m | tr -d ' ')" "122"

check "a tier folder that does not exist stops with 2" \
    "$(cd "${ROOT}" && python3 "${TOOL}" --tier projects/Z --grep ledger >/dev/null 2>&1; echo $?)" "2"

echo "test-journal-grep: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
