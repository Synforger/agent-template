#!/bin/bash
# Tests session-end/check_journal_words.py: the lines of a journal's `## 言われた事` must carry every number of the
# session's words file, once each. Red for a missing number, a number the words file does not have, a number twice,
# a list line of another shape, and a journal with no such section; green when the numbers match, and when there are
# no utterances.
#
#   bash .tooling/tests/test-journal-words.sh
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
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
mkdir -p "${A}/.tooling/session-end" "${A}/.tooling/lib" "${A}/journal/${today}"
cp "${TOOLING}/session-end/check_journal_words.py" "${A}/.tooling/session-end/"
cp "${TOOLING}/lib/operator_words.py" "${A}/.tooling/lib/"
WORDS="${A}/journal/${today}/session-03-operator-words.jsonl"
JOURNAL="${A}/journal/${today}/session-03.md"

run() {
    out="$(cd "${T}" && python3 "${A}/.tooling/session-end/check_journal_words.py" journal --nn 3 2>&1)"
    code=$?
}
journal() { # <line...>: the journal, with the lines under the section
    { printf '%s\n' '# j' '' '## やった事' '- a' '' '## 言われた事'; printf '%s\n' "$@"; printf '%s\n' '' '## 決まった設計と決めた事' '- b'; } >"${JOURNAL}"
    run
}
green() { [ "${code}" -eq 0 ]; }
red() { [ "${code}" -eq 1 ]; }

# --- no utterances
run
check "no words file is green" eval 'green && has "journal-words: 0 utterances"'
: >"${WORDS}"
run
check "an empty words file is green" green

# --- two utterances
printf '%s\n' '{"ts": "2021-06-01T10:00:00Z", "text": "箱は白に"}' '{"ts": "2021-06-01T11:00:00Z", "text": "次の頼み"}' >"${WORDS}"
run
check "a journal that does not exist is red" eval 'red && has "言われた事"'
journal '- 1. 10:00 「箱は白に」 → 済んだ' '- 2. 11:00 「次の頼み」 → まだ: 表を直す'
check "every number once is green" green
check "the line counts done and pending" has "2 utterances, all in 言われた事 (済んだ 1, まだ 1, 行き先 0)"
journal '- 1. 10:00 「箱は白に」 → 済んだ' '- 2. 11:00 「次の頼み」 → plans/x.md'
check "a destination is counted as one" has "行き先 1"
journal '- 1. 10:00 「箱は白に」 → 済んだ'
check "a missing number is red" red
check "the missing number is named" has "足りない番号: 2"
journal '- 1. 10:00 「箱は白に」 → 済んだ' '- 2. 11:00 「次の頼み」 → 済んだ' '- 3. 12:00 「無い」 → 済んだ'
check "a number the words file does not have is red" red
check "the extra number is named" has "余る番号 (発話は 2 本): 3"
journal '- 1. 10:00 「箱は白に」 → 済んだ' '- 1. 10:00 「箱は白に」 → 済んだ' '- 2. 11:00 「次の頼み」 → 済んだ'
check "a number twice is red and named" eval 'red && has "同じ番号の行が 2 本ある: 1"'
journal '- 1. 10:00 「箱は白に」 → 済んだ' '- 2. 11:00 「次の頼み」 → 済んだ' '- 箱は白に、と言われた'
check "a list line without a number is red and named" eval 'red && has "形の誤り: - 箱は白に、と言われた"'
journal '- 1. 10:00 「箱は白に」 → 済んだ' '  - 続きの説明' '- 2. 11:00 「次の頼み」 → 済んだ'
check "an indented line under an entry is left alone" green
printf '%s\n' '# j' '' '## 決まった設計と決めた事' '- b' >"${JOURNAL}"
run
check "a journal without the section is red" eval 'red && has "`## 言われた事` の節が無い"'
printf '%s\n' '# j' '' '## 言われた事 (= 機械が抜いた発話の全部)' '- 1. 10:00 「箱は白に」 → 済んだ' '- 2. 11:00 「次の頼み」 → 済んだ' >"${JOURNAL}"
run
check "a heading with a note after it is read" green

# --- a number that is not a session number
out="$(cd "${T}" && python3 "${A}/.tooling/session-end/check_journal_words.py" journal --nn x 2>&1)"
code=$?
check "a wrong session number is a usage error" [ "${code}" -eq 2 ]

echo "test-journal-words: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
