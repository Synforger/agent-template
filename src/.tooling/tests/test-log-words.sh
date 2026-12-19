#!/bin/bash
# Tests session-end/check_log_words.py: the lines of the `### 言われた事` of this session's entry in the tier's `log.md` must carry every
# number of the session's words file, once each. The entry is the one dated today with the line `- 回: <number>`. Red for a missing
# number, a number the words file does not have, a number twice, a list line of another shape, and an entry or section that is not
# there (also when only another session's entry is); green when the numbers match, and when there are no utterances.
#
#   bash .tooling/tests/test-log-words.sh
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
cp "${TOOLING}/session-end/check_log_words.py" "${A}/.tooling/session-end/"
cp "${TOOLING}/lib/operator_words.py" "${A}/.tooling/lib/"
WORDS="${A}/journal/${today}/session-03-operator-words.jsonl"
LOG="${A}/log.md"

run() {
    out="$(cd "${T}" && python3 "${A}/.tooling/session-end/check_log_words.py" journal --nn 3 2>&1)"
    code=$?
}
entry() { # <number> <line...>: today's entry of that session, with the lines under the section
    local number="$1"
    shift
    { printf '%s\n' "## ${today} 09:00" "- 回: ${number}" '- 起きた事: a' '- 決め: b' '### 言われた事'; printf '%s\n' "$@"; }
}
journal() { # <line...>: the log, one entry of session 3 with the lines under the section and one of session 2 before it
    { entry 2 '- 1. 09:00 「前」 → 済んだ'; entry 3 "$@"; } >"${LOG}"
    run
}
green() { [ "${code}" -eq 0 ]; }
red() { [ "${code}" -eq 1 ]; }

# --- no utterances
run
check "no words file is green" eval 'green && has "log-words: 0 utterances"'
: >"${WORDS}"
run
check "an empty words file is green" green

# --- two utterances
printf '%s\n' '{"ts": "2021-06-01T10:00:00Z", "text": "箱は白に"}' '{"ts": "2021-06-01T11:00:00Z", "text": "次の頼み"}' >"${WORDS}"
run
check "a log that does not exist is red" eval 'red && has "言われた事"'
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
{ entry 2 '- 1. 10:00 「箱は白に」 → 済んだ' '- 2. 11:00 「次の頼み」 → 済んだ'; } >"${LOG}"
run
check "only another session's entry is red" eval 'red && has "- 回: 3"'
{ printf '%s\n' "## ${today} 09:00" '- 回: 3' '- 起きた事: a'; } >"${LOG}"
run
check "an entry without the section is red" eval 'red && has "### 言われた事"'
{ printf '%s\n' "## 2001-01-01 09:00" '- 回: 3' '### 言われた事' '- 1. 10:00 「箱は白に」 → 済んだ' '- 2. 11:00 「次の頼み」 → 済んだ'; } >"${LOG}"
run
check "an entry of another day with the same number is red" red
{ printf '%s\n' "## ${today} 09:00" '- 回: 03' '### 言われた事 (= 機械が抜いた発話の全部)' '- 1. 10:00 「箱は白に」 → 済んだ' '- 2. 11:00 「次の頼み」 → 済んだ'; } >"${LOG}"
run
check "a heading with a note after it and a zero-padded number is read" green

# --- a number that is not a session number
out="$(cd "${T}" && python3 "${A}/.tooling/session-end/check_log_words.py" journal --nn x 2>&1)"
code=$?
check "a wrong session number is a usage error" [ "${code}" -eq 2 ]

echo "test-log-words: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
