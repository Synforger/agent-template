#!/bin/bash
# Tests session-end/check_complaint_destinations.py (and its part complaint_destinations.py): in the `### 言われた事` of this session's entry in
# the tier's `log.md`, a line whose utterance holds a word of complaint (the words file, one word a line) is red when its destination holds
# none of `意見 <帳面>#<番号>`, `直した <something>` and `苦言でない: <reason>`; a line without such a word is left alone, whatever its destination.
# 「なんで」 that asks no why, or means "so", is no word of complaint. A missing words
# file, an entry or section that is not there, and a words file with no words are green (the entry itself is the log-words check's).
#
#   bash .tooling/tests/test-complaint-destinations.sh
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
hasnt() { ! grep -qF -- "$1" <<<"${out}"; }

A="${T}/agent"
today="$(date '+%Y-%m-%d')"
mkdir -p "${A}/.tooling/session-end" "${A}/.tooling/lib" "${A}/journal"
cp "${TOOLING}/session-end/check_complaint_destinations.py" "${TOOLING}/session-end/complaint_destinations.py" \
    "${TOOLING}/session-end/check_log_words.py" "${TOOLING}/session-end/complaint-words.txt" "${A}/.tooling/session-end/"
cp "${TOOLING}/lib/operator_words.py" "${A}/.tooling/lib/"
LOG="${A}/log.md"

run() { # <argument...>
    out="$(cd "${T}" && python3 "${A}/.tooling/session-end/check_complaint_destinations.py" journal --nn 3 "$@" 2>&1)"
    code=$?
}
journal() { # <line...>: the log, one entry of session 3 with the lines under the section, then run
    { printf '%s\n' "## ${today} 09:00" '- 回: 3' '- 起きた事: a' '### 言われた事'; printf '%s\n' "$@"; } >"${LOG}"
    run
}
green() { [ "${code}" -eq 0 ]; }
red() { [ "${code}" -eq 1 ]; }

# --- the first words of the shipped list each catch their line
for word in 何度 言ってる 言ったよね なんで ふざけ イライラ ありえない 意味わかんない 勝手に やめろ; do
    journal "- 1. 10:00 「それ${word}」 → 済んだ (謝った)"
    check "the shipped word '${word}' with only 済んだ is red" red
done

# --- the destinations that close a complaint
journal '- 1. 10:00 「何度も言ってる」 → 意見 personal#431 (苦言の行を作った)'
check "an opinion row closes it" green
check "and the summary counts it" has "1 complaint rows, all with a destination"
journal '- 1. 10:00 「勝手にやるな」 → 直した src/rules/base.md:12'
check "a fix with a file and a line closes it" green
journal '- 1. 10:00 「勝手にやるな」 → 直した 1a2b3c4d'
check "a fix with a commit closes it" green
journal '- 1. 10:00 「なんで消した」 → 済んだ (直した 1a2b3c4d)'
check "a fix named inside 済んだ closes it too" green

# --- the destinations that do not
journal '- 1. 10:00 「何度も言ってる」 → 意見'
check "the word 意見 with no row number is red" red
journal '- 1. 10:00 「何度も言ってる」 → 意見 の行を作る'
check "意見 followed by words and no number is red" red
journal '- 1. 10:00 「何度も言ってる」 → 直した'
check "the word 直した with nothing after it is red" red
journal '- 1. 10:00 「何度も言ってる」 → personal#431'
check "a bare Deck row id is red (it is no opinion row)" red
journal '- 1. 10:00 「何度も言ってる」 → まだ: 表を直す'
check "まだ is red" red

# --- what the red says
journal '- 1. 10:00 「ただの確認」 → 済んだ' '- 2. 10:01 「ふざけるな」 → 済んだ (謝った)' '- 3. 10:02 「何度言えば」 → 意見 personal#431'
check "one red line of three complaints and one plain line" red
check "the red line is named with its number and its words" has "行き先が無い苦言: 2. 10:01 「ふざけるな」"
check "the green lines are not named" hasnt "行き先が無い苦言: 3."
check "the last line counts the red lines of the complaint lines" has "complaint-destinations: 1 of 2 complaint rows have no destination"
check "the fix says to make an opinion row, with its command" has "tabs deck add task <題> --parent <箱のテーマ> --label 苦言"
check "the fix says where the box theme is kept" has ".tooling/session-end/opinion-box.txt"
check "the fix says to name a fix with 直した" has "直した <file:行 か commit>"
check "the fix names the file to change" has "${LOG}"

# --- 「なんで」 that asks no why, or means "so", is no complaint
for quote in この型の名前はなんですか 明日の天気はなんでしょう 次の番はなんでしょ なんでかと言うと容量が足りない なんでかというと順番の都合 \
    色はなんでもいい 午後は会議なんで、先に出します 今日の昼はさかななんで、白い皿にします 残りは三件だけなんで、後で見ます; do
    journal "- 1. 10:00 「${quote}」 → 済んだ (答えた)"
    check "no complaint: ${quote}" green
    check "and is not counted: ${quote}" has "0 complaint rows"
done
# --- and these still are: a question often comes with no question mark (voice), so "so" is read only before a comma
for quote in なんで直らないの なんでこうなるの これなんで直らないの 画面なんで直らないの 画面なんで消した 午後は会議なんで先に出します '設定なんで消したの？' 'それなんで、直らないの' \
    なんでもう消したの なんでもっと早く出さないの なんでしょっちゅう止まるの '午後は会議なんで、と言ったのになんで入れたの'; do
    journal "- 1. 10:00 「${quote}」 → 済んだ (答えた)"
    check "still a complaint: ${quote}" red
done

# --- a line that is no complaint can say so, with its reason
journal '- 1. 10:00 「なんで青なの」 → 苦言でない: 色の由来を訊いた問い'
check "苦言でない with a reason closes the line" green
journal '- 1. 10:00 「なんで青なの」 → 済んだ (苦言でない： 色の由来を訊いた問い)'
check "also with a full-width colon inside 済んだ" green
for target in '苦言でない' '苦言でない:' '苦言でない:   ' '済んだ (苦言でない: )' '苦言でない （問い）'; do
    journal "- 1. 10:00 「なんで青なの」 → ${target}"
    check "苦言でない with no reason stays red: ${target}" red
done

# --- the red line names the words it was counted by
journal '- 1. 10:00 「なんで勝手に消したの」 → 済んだ'
check "the red line names its words" has "(語: なんで・勝手に)"
check "the fix offers the third destination" has "苦言でない: <理由>"

# --- lines without a word of complaint are left alone
journal '- 1. 10:00 「箱は白にして」 → 済んだ' '- 2. 10:01 「次の頼み」 → まだ: 表を直す' '- 3. 10:02 「x」 → plans/x.md'
check "lines with no word of complaint stay green with any destination" green
check "and none is counted" has "0 complaint rows"
journal '- 1. 10:00 (1 の途中の形) → 済んだ (1 と同じ)'
check "a line of a form that is cut short is left alone" green
journal '- 1. 10:00 「勝手に」 → 済んだ' '  - 続きの説明'
check "an indented line under a red line changes nothing" red

# --- the word is read in the utterance, not in the destination
journal '- 1. 10:00 「箱は白に」 → 済んだ (何度も聞かれた所を答えた)'
check "a word of complaint only in the destination is not a complaint" green

# --- a words file of the agent's own
printf '%s\n' '# 派生の語' '' '  悔しい  ' >"${A}/mine.txt"
journal '- 1. 10:00 「悔しい」 → 済んだ'
run --words "${A}/mine.txt"
check "a word of another list is read, comments and blanks left out" red
journal '- 1. 10:00 「何度も言ってる」 → 済んだ'
run --words "${A}/mine.txt"
check "the shipped words are not read when another list is named" green
: >"${A}/empty.txt"
run --words "${A}/empty.txt"
check "a list with no words checks nothing" green

# --- nothing to read is green and says why
run --words "${A}/none.txt"
check "a missing words file is green" green
check "and says it did not look" has "語の一覧 (none.txt) が無いので見ていない"
rm "${LOG}"
run
check "no log is green (the log-words check is the one that is red)" green
check "and says it did not look" has "見ていない"
{ printf '%s\n' "## ${today} 09:00" '- 回: 2' '### 言われた事' '- 1. 10:00 「何度も言ってる」 → 済んだ'; } >"${LOG}"
run
check "an entry of another session is not read" green
{ printf '%s\n' "## ${today} 09:00" '- 回: 3' '- 起きた事: a'; } >"${LOG}"
run
check "an entry with no section is green" green
{ printf '%s\n' "## 2001-01-01 09:00" '- 回: 3' '### 言われた事' '- 1. 10:00 「何度も言ってる」 → 済んだ'; } >"${LOG}"
run
check "an entry of another day is not read" green
run --day 2001-01-01
check "and is read when its day is named" red

# --- wrong arguments
run --day today
check "a day that is no date is a usage error" [ "${code}" -eq 2 ]
out="$(cd "${T}" && python3 "${A}/.tooling/session-end/check_complaint_destinations.py" journal --nn x 2>&1)"
code=$?
check "a wrong session number is a usage error" [ "${code}" -eq 2 ]

echo "test-complaint-destinations: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
