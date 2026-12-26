#!/bin/bash
# Tests session-end/extract-touched-tasks.py (and touched_tasks.py): from a made-up conversation record it lists the Deck rows the
# session touched, tells the ones it wrote from the ones it only read or mentioned, and goes red for a written row with no entry in
# its `log.md` (a `tabs deck log`, or a `done` whose answer says it wrote the closing entry). A number printed inside a tool's answer
# and a PR's `#` are not rows. `--except` lets a row go; no record is an exit 1.
#
#   bash .tooling/tests/test-touched-tasks.sh
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd -P "$(mktemp -d)" && pwd)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; echo "${out:-}" | sed 's/^/    /'; fi
}
has() { grep -qF -- "$1" <<<"${out}"; }
lacks() { ! grep -qF -- "$1" <<<"${out}"; }
row_has() { grep -E -- "^$1" <<<"${out}" | grep -qF -- "$2"; }

A="${T}/agent"
mkdir -p "${A}/.tooling/session-end" "${A}/.tooling/lib"
cp "${TOOLING}/session-end/extract-touched-tasks.py" "${TOOLING}/session-end/touched_tasks.py" "${A}/.tooling/session-end/"
cp "${TOOLING}/lib/client_openings.py" "${TOOLING}/lib/operator_words.py" "${TOOLING}/lib/session_transcript.py" "${TOOLING}/lib/shell_segments.py" "${A}/.tooling/lib/"
cat >"${T}/order.py" <<'PY'
print(">Message from another session, relayed by the client")
PY
export CLIENT_OPENINGS_PY="${T}/order.py"

RECORD="${T}/record.jsonl"
python3 - "${RECORD}" <<'PY'
import json, sys

rows = []
def stamp(minute): return f"2026-12-20T01:{minute:02d}:00.000Z"
def operator(minute, text): rows.append({"type": "user", "timestamp": stamp(minute), "message": {"role": "user", "content": text}})
def assistant(minute, *blocks): rows.append({"type": "assistant", "timestamp": stamp(minute), "message": {"role": "assistant", "content": list(blocks)}})
def bash(identifier, command): return {"type": "tool_use", "id": identifier, "name": "Bash", "input": {"command": command}}
def text(words): return {"type": "text", "text": words}
def answer(identifier, words): rows.append({"type": "user", "timestamp": stamp(59), "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": identifier, "content": words}]}})

operator(1, "personal#275 の続きをお願い")
assistant(2, text("personal#274 を読みました。 PR #632 と PR#633 は別の物です"), bash("t1", "tabs deck mine"))
answer("t1", "personal#999  サブタスク  未着手  一覧に出ただけの行")
assistant(3, bash("t2", "tabs deck start 268 --estimate-hours 1 && tabs deck log 268 --what 'did it'"))
assistant(4, bash("t3", "tabs deck set personal#270 --next-step x"))
assistant(5, bash("t4", "tabs deck done 271 --evidence 'commit abc'"))
answer("t4", "完了: personal#271  (置き場の log.md に「済」の 1 件を足しました)")
assistant(6, bash("t5", "tabs deck done 272 --evidence 'commit def'"))
answer("t5", "完了: personal#272")
assistant(7, bash("t6", "tabs deck show 273 --book personal"))
assistant(8, bash("t7", "tabs deck link 276 depends 277"))
assistant(9, bash("t8", "tabs deck log --book personal 278 --what 'option before the number'"))
assistant(11, bash("t10", "cd /x && DECK_TABS=y tabs deck set 279 --next-step z"))
assistant(13, bash("t12", "nice -n 19 tabs deck set 281 --next-step z"))
assistant(14, bash("t13", "cat <<'EOF' > /tmp/x\ntabs deck set 282 --next-step z\nEOF"))
assistant(15, bash("t14", "tabs deck work 283 --name made-only"))
assistant(12, bash("t11", "python3 -c 'print(\"tabs deck set 280 --next-step z\")'"))
assistant(10, bash("t9", "python3 -c 'print(1)'  # `tabs deck log` で 1 件足す、 tabs deck done の 2 つ目 3 件"))
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    handle.writelines(json.dumps(row, ensure_ascii=False) + "\n" for row in rows)
PY

run() {
    out="$(cd "${T}" && python3 "${A}/.tooling/session-end/extract-touched-tasks.py" --root "${A}" --transcript "${RECORD}" "$@" 2>&1)"
    code=$?
}

run
check "a started row with a log entry is written and logged" row_has "#268" "書いた"
check "a row whose log was added is marked done" row_has "#268" "経緯: 済"
check "the verbs typed are listed" row_has "#268" "命令: start,log"
check "a written row with no entry is marked not yet" row_has "personal#270" "経緯: 未"
check "a done whose answer says the entry was written counts as logged" row_has "#271" "経緯: 済"
check "a done whose answer says nothing is not logged" row_has "#272" "経緯: 未"
check "a row only shown is read, not written" row_has "personal#273" "読んだ"
check "a read row needs no entry" row_has "personal#273" "経緯: -"
check "a row the assistant only wrote about is read, with its mentions" row_has "personal#274" "言及 1"
check "a row the operator named is listed" row_has "personal#275" "読んだ"
check "both rows of a link are touched" has "#277"
check "the second row of a link is written" row_has "#277" "書いた"
check "a row number after an option and its value is read" row_has "personal#278" "書いた"
check "numbers in a sentence after a deck word are not rows" eval '! grep -qE "^#[123]  " <<<"${out}"'
check "a command after && with a variable in front is read" row_has "#279" "書いた"
check "a row only given its folder with work needs no entry" row_has "#283" "経緯: -"
check "a command behind nice -n is read" row_has "#281" "書いた"
check "a line inside a heredoc is not a command" eval '! grep -qE "^#282  " <<<"${out}"'
check "a command quoted inside another is not read" eval '! grep -qE "^#280  " <<<"${out}"'
check "a PR's number is not a row" lacks "#632"
check "a PR with no space is not a row" lacks "#633"
check "a number in a tool's answer is not a row" lacks "#999"
check "the last line is red and names the rows without an entry" has "touched-tasks: RED (経緯が未の書いた行 6 本: 270 272 276 277 279 281)"
check "red exits 1" [ "${code}" -eq 1 ]

run --except 270 272 276 277 279 281
check "with the rows excepted it is green" has "touched-tasks: OK"
check "green exits 0" [ "${code}" -eq 0 ]

out="$(cd "${T}" && python3 "${A}/.tooling/session-end/extract-touched-tasks.py" --root "${A}" --transcript "${T}/none.jsonl" 2>&1)"
code=$?
check "no record is exit 1 with a reason" has "会話の記録が見つからない"
check "no record exits 1" [ "${code}" -eq 1 ]

echo "test-touched-tasks: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
