#!/bin/bash
# Tests startup/tier_load.py, which prints what a tab reads when it starts: the order and the files of each tier, what a
# child tab does not get, what is cut from a file (its frontmatter, the auto-index, a handed task), the total against
# what the parts hold, the cut into parts, the SessionStart sources, and the lines for what could not be read.
# It reads the shared sample tree (tests/helpers/sample_tree.py), from the root down to a tier below a tier.
#
#   bash .tooling/tests/test-tier-load.sh   (called by the template's `task ci`)
set -uo pipefail
unset AGENT_TIER AGENT_CHILD PWA_NOTE PWA_SID GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE DECK_TABS

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T}"' EXIT
# the throwaway repos read none of this machine's git settings
export GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1
: >"${GIT_CONFIG_GLOBAL}"
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
has() { grep -qF -- "$2" <<<"$1"; }
lacks() { ! grep -qF -- "$2" <<<"$1"; }
load() { python3 "${SRC}/startup/tier_load.py" --agent-dir "$@" </dev/null; }
headings() { sed -n 's/^=== \(.*\):[0-9]*- ===$/\1/p' <<<"$1"; }
chars() { python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode()))' <<<"$1"; }
lines_of() { # <file> <count> <word>: lines of about 80 characters
    python3 -c 'import sys; print("\n".join(f"{sys.argv[2]} {n:04d} " + "x" * 70 for n in range(int(sys.argv[1]))))' \
        "$2" "$3" >"$1"
}

S="${T}/sample"
python3 "${SRC}/tests/helpers/sample_tree.py" "${S}"
P="tiers/solo"
D="${P}/tiers/part"
cp "${SRC}/../load.txt" "${S}/load.txt"
mkdir -p "${S}/profile" "${S}/${D}/journal/2026-01-05" "${S}/${D}/pages/ses_me" "${S}/plans/_archive"
echo "who the operator is" >"${S}/profile/profile.md"
printf -- '---\ncapacity: 22KB\n---\n\nthe rules every agent shares\n' >"${S}/rules/base.md"
printf -- '---\ntab: ses_me\ndescription: the last session\n---\nbody of the last journal\n' \
    >"${S}/${D}/journal/2026-01-05/session-01.md"
echo '{"tool":"the auto index line"}' >"${S}/${D}/journal/2026-01-05/session-01-auto-index.jsonl"
echo "memo of the tab" >"${S}/${D}/pages/ses_me/memo.md"
echo "a plan" >"${S}/plans/root-plan.md"
echo "a plan" >"${S}/${D}/plans/part-plan.md"
echo "old" >"${S}/plans/_archive/old-plan.md"

# a repo that the list of the middle tier names (its one commit is "sample tree"), next to a file it adds
python3 "${SRC}/tests/helpers/sample_tree.py" "${T}/code" --git
echo "only this tier reads this" >"${S}/${P}/extra.md"
printf '# added by this tier\nextra.md\nrepo %s\n' "${T}/code" >"${S}/${P}/load.txt"

# the client of this machine is not asked for the rows of the tasks in progress
# a stand-in `tabs`: `deck mine --json` answers the rows in ${T}/rows.json (no row at first), and it counts its calls
printf '{"items": []}\n' >"${T}/rows.json"
cat >"${T}/tabs" <<'SH'
#!/bin/bash
echo call >>"$(dirname "$0")/tabs-calls"
[ "$1 $2 $3" = "deck mine --json" ] || exit 1
cat "$(dirname "$0")/rows.json"
SH
chmod +x "${T}/tabs"
export DECK_TABS="${T}/tabs"

export PWA_SID=ses_me PWA_NOTE="${S}/${D}/pages/ses_me/memo.md"

# --- the order and the files of each tier -----------------------------------------------------------
all="$(AGENT_TIER="${D}" load "${S}")"
got="$(headings "${all}" | paste -sd'|' -)"
want="今の日時|profile/profile.md|rules/base.md|_README.md|vision.md|rules/always.md"
want="${want}|${P}/_README.md|${P}/vision.md|${P}/rules/always.md|${P}/extra.md"
want="${want}|${D}/_README.md|${D}/vision.md|${D}/rules/always.md"
want="${want}|journal の索引|${D}/journal/2026-01-05/session-01.md"
want="${want}|${D}/pages/ses_me/memo.md|plans の file|repo の最後の commit|読んだ量"
check "the sections come in order, each tier from the root down: ${got}" [ "${got}" = "${want}" ]
check "the whole journal the index names is printed" has "${all}" "body of the last journal"
check "the plans of the chain are named" has "${all}" "${D}/plans/part-plan.md"
check "the root's plans are named" has "${all}" "plans/root-plan.md"
check "the archive of plans is not named" lacks "${all}" "_archive"
check "the added file of a tier is printed" has "${all}" "only this tier reads this"
check "the last commit of the repo a tier names is printed" grep -qE "^${T}/code: [0-9a-f]+ sample tree$" <<<"${all}"
check "the size of a file read is listed" has "${all}" "- profile/profile.md: 20 字"
check "the total is shown against what the parts hold" \
    grep -qE '^合計 [0-9,]+ 字 \(90,000 字 = 9,000 字 × 10 本 の [0-9.]+%\)$' <<<"${all}"
check "the parts used are shown" has "${all}" "使った本 1 / 10 本"
check "nothing is reported unreadable in a whole tree" lacks "${all}" "読めなかった"
check "the last line is the time taken" grep -qE '^elapsed: [0-9]+\.[0-9]s$' <<<"$(tail -1 <<<"${all}")"
got="$(AGENT_TIER="${D}" load "${S}" --tier "${P}")"
check "--tier wins over AGENT_TIER" lacks "${got}" "=== ${D}/vision.md"
got="$(headings "$(load "${S}")" | paste -sd'|' -)"
check "with no tier only the root is read: ${got}" lacks "${got}" "${P}/_README.md"

# --- what is cut from what is read -----------------------------------------------------------------
shown="$(sed -n 's/^合計 \([0-9,]*\) 字.*/\1/p' <<<"${all}")"
check "the total counts every character printed, the index and the plans too: ${shown}" \
    [ "${shown//,/}" -eq "$(($(chars "$(sed '$d' <<<"${all}")") - 1))" ]
check "the auto-index is not printed" lacks "${all}" "the auto index line"
check "the journal index says how many records the auto-index has and where it is" \
    has "${all}" "auto-index: 1 件 (${D}/journal/2026-01-05/session-01-auto-index.jsonl)"
mv "${S}/${D}/journal/2026-01-05/session-01-auto-index.jsonl" "${T}/auto-index.jsonl"
check "a journal with no auto-index has no line for it" lacks "$(AGENT_TIER="${D}" load "${S}")" "auto-index:"
mv "${T}/auto-index.jsonl" "${S}/${D}/journal/2026-01-05/session-01-auto-index.jsonl"
check "the journal keeps its frontmatter: its description is the handover" has "${all}" "description: the last session"
printf -- '---\ncapacity: 99KB\nupdated: today\n---\n\nthe body\n' >"${S}/${P}/extra.md"
got="$(AGENT_TIER="${D}" load "${S}")"
check "the frontmatter of a file is not printed" lacks "${got}" "capacity: 99KB"
check "the body of a file starts at its own line number" has "${got}" $'=== tiers/solo/extra.md:6- ===\nthe body'
printf -- '---\nno end to this head\nthe body\n' >"${S}/${P}/extra.md"
check "a head that never closes is printed as it is" has "$(AGENT_TIER="${D}" load "${S}")" "no end to this head"
echo "only this tier reads this" >"${S}/${P}/extra.md"

# --- the logs of the tier and of the tasks in progress ----------------------------------------------
log_with() { # <file> <how many entries> <marker>: that many entries `## 2026-01-NN 09:00`, each with the line `- 起きた事: <marker>-N`
    : >"$1"
    for n in $(seq 1 "$2"); do printf '## 2026-01-%02d 09:00\n- 起きた事: %s-%s\n' "${n}" "$3" "${n}" >>"$1"; done
}
log_with "${S}/${D}/log.md" 4 tier
mkdir -p "${S}/${D}/work/1-first" "${S}/${D}/work/2-second" "${S}/${D}/work/3-quiet" "${T}/outside"
log_with "${S}/${D}/work/1-first/log.md" 3 first
log_with "${S}/${D}/work/2-second/log.md" 1 second
log_with "${S}/${D}/work/3-quiet/log.md" 3 quiet
log_with "${T}/outside/log.md" 3 outside
cat >"${T}/rows.json" <<JSON
{"items": [
 {"id": 1, "state": "doing", "work_path": "${D}/work/1-first/"},
 {"id": 2, "state": "doing", "work_path": "${D}/work/2-second/"},
 {"id": 3, "state": "todo", "work_path": "${D}/work/3-quiet/"},
 {"id": 4, "state": "doing", "work_path": null},
 {"id": 5, "state": "doing", "work_path": "../../../../../outside/"},
 {"id": 6, "state": "doing", "work_path": "${D}/work/9-gone/"},
 {"id": 7, "state": "doing", "work_path": "${D}/work/1-first/"}
]}
JSON
: >"${T}/tabs-calls"
logs="$(AGENT_TIER="${D}" load "${S}")"
check "the end of the tier's log is printed: its last two entries" \
    has "${logs}" $'=== tiers/solo/tiers/part/log.md:7- ===\n## 2026-01-03 09:00\n- 起きた事: tier-3\n## 2026-01-04 09:00\n- 起きた事: tier-4'
check "an older entry of the tier's log is not printed" lacks "${logs}" "- 起きた事: tier-2"
check "the end of the log of a task in progress is printed from its own line" \
    has "${logs}" $'=== tiers/solo/tiers/part/work/1-first/log.md:3- ===\n## 2026-01-02 09:00'
check "a task log with fewer entries than the limit is printed whole" has "${logs}" $'work/2-second/log.md:1- ===\n## 2026-01-01 09:00'
check "the log of a task that is not in progress is not printed" lacks "${logs}" "work/3-quiet"
check "two rows with one folder print it once" [ "$(grep -c '^=== .*work/1-first/log.md:' <<<"${logs}")" -eq 1 ]
check "a folder outside the agent's is not read" lacks "${logs}" "outside-"
check "a folder with no log.md is passed over without a word" lacks "${logs}" "9-gone"
check "the logs come after the journal and before the memo" \
    [ "$(headings "${logs}" | grep -E 'session-01.md|log.md|memo.md' | paste -sd'|' -)" = "${D}/journal/2026-01-05/session-01.md|${D}/log.md|${D}/work/1-first/log.md|${D}/work/2-second/log.md|${D}/pages/ses_me/memo.md" ]
check "the sizes of the logs are listed" has "${logs}" "- ${D}/work/2-second/log.md: "
check "the journal is still read" has "${logs}" "body of the last journal"
check "a child gets no log" lacks "$(AGENT_CHILD=1 AGENT_TIER="${D}" load "${S}")" "log.md"
check "nothing is reported unreadable" lacks "${logs}" "読めなかった"
: >"${T}/tabs-calls"
for part in 1 2 3; do
    printf '{"hook_event_name":"SessionStart","source":"startup","session_id":"sess-logs"}' |
        AGENT_TIER="${D}" python3 "${SRC}/startup/tier_load.py" --agent-dir "${S}" --part "${part}" >/dev/null
done
check "the parts of one start ask for the rows once" [ "$(wc -l <"${T}/tabs-calls" | tr -d ' ')" -eq 1 ]
rm -f "${T}"/tier-load-start-sess-logs-work-logs* "${TMPDIR:-/tmp}"/tier-load-start-sess-logs-work-logs*
printf 'not json\n' >"${T}/rows.json"
got="$(AGENT_TIER="${D}" load "${S}")"
check "rows that cannot be read are named, and the tier's log is still printed" \
    has "${got}" "読めなかった: 進行中のタスクの log.md (tabs deck mine --json が読めない (JSONDecodeError))"
check "the tier's log is still printed then" has "${got}" "- 起きた事: tier-4"
: >"${S}/${D}/log.md"
check "an empty log prints no section" lacks "$(AGENT_TIER="${D}" load "${S}")" "${D}/log.md:"
rm "${S}/${D}/log.md"
check "a tier with no log is not an error" lacks "$(AGENT_TIER="${D}" load "${S}")" "読めなかった: ${D}/log.md"
printf '{"items": []}\n' >"${T}/rows.json"
big="${S}/${D}/log.md"
{ printf '## 2026-01-01 09:00\n- 起きた事: tier-old\n## 2026-01-02 09:00\n- 起きた事: '; python3 -c 'print("x" * 2500)'; } >"${big}"
check "an entry over the limit is kept whole and the older one is dropped" \
    eval 'got="$(AGENT_TIER="${D}" load "${S}")"; has "${got}" "## 2026-01-02 09:00" && lacks "${got}" "tier-old"'
printf 'a line with no entry\n%.0s' $(seq 1 60) >"${big}"
check "a log with no entry is cut to its last lines" \
    eval 'got="$(AGENT_TIER="${D}" load "${S}")"; has "${got}" "log.md:21- ==="'
rm "${big}"
rm -rf "${S}/${D}/work"

# --- a tier log newer than the journal: the index says so and the journal is not read ----------------
printf '## 2026-01-06 09:00\n- 回: 02\n- 起きた事: newer than the journal\n' >>"${S}/${D}/log.md"
newer="$(AGENT_TIER="${D}" load "${S}")"
check "a log newer than the journal: the index section is printed with the reason" \
    has "${newer}" "journal_full: -  (段の log.md の最後の 1 件 (2026-01-06 回 02) が journal より新しいので読まない)"
check "a log newer than the journal: the journal is not read" lacks "${newer}" "body of the last journal"
check "a log newer than the journal: the log's end is still read" has "${newer}" "- 起きた事: newer than the journal"
check "a log newer than the journal: nothing is reported unreadable" lacks "${newer}" "読めなかった"
rm "${S}/${D}/log.md"

# --- a child tab ------------------------------------------------------------------------------------
child="$(AGENT_CHILD=1 AGENT_TIER="${D}" load "${S}")"
check "a child gets the rules of its tier" has "${child}" "=== ${D}/rules/always.md"
check "a child gets no vision of any tier" lacks "${child}" "vision.md"
check "a child gets no journal index" lacks "${child}" "journal の索引"
check "a child gets no journal and no auto-index" lacks "${child}" "session-01"
printf '# C\n\n- 状態: 作業中\n\n## 渡された仕事\n\nthe words of the task\n\n## 引き継ぎ\n\n(まだ無し)\n' >"${T}/child-memo.md"
got="$(PWA_NOTE="${T}/child-memo.md" AGENT_CHILD=1 AGENT_TIER="${D}" load "${S}")"
check "a child whose handover is empty does not get the task: its first message holds it" \
    lacks "${got}" "the words of the task"
check "it is told that the task was left out, and still gets the headings" \
    has "${got}" $'## 渡された仕事\n\n(最初の発話と同じ本文なので省いた'
check "it still gets the handover heading and its empty mark" has "${got}" $'## 引き継ぎ\n\n(まだ無し)'
printf '# C\n\n- 状態: 作業中\n\n## 渡された仕事\n\nthe words of the task\n\n## 引き継ぎ\n\n- carry on from step 3\n' >"${T}/child-memo.md"
got="$(PWA_NOTE="${T}/child-memo.md" AGENT_CHILD=1 AGENT_TIER="${D}" load "${S}")"
check "a child that restarts gets the task and the handover: its first message holds neither" \
    has "${got}" "the words of the task"
check "the handover is printed" has "${got}" "carry on from step 3"
printf '# C\n\n## 渡された仕事\n\nthe words of the task\n\n## 引き継ぎ\n\n(まだ無し)\n' >"${T}/child-memo.md"
check "a tab that is not a child gets its whole memo" \
    has "$(PWA_NOTE="${T}/child-memo.md" AGENT_TIER="${D}" load "${S}")" "the words of the task"

# --- the length of the memo -------------------------------------------------------------------------
lines_of "${T}/long-memo.md" 200 memo
memo_chars="$(wc -c <"${T}/long-memo.md" | tr -d ' ')"
got="$(PWA_NOTE="${T}/long-memo.md" AGENT_TIER="${D}" load "${S}")"
check "a memo over the limit is read from its head" has "${got}" "memo 0000 "
check "a memo over the limit is cut: its last line is not printed" lacks "${got}" "memo 0199 "
check "a memo over the limit ends with its lines, its characters and the limit" \
    has "${got}" "memo: 200 行 / ${memo_chars} 字、先頭 8000 字だけ読んだ。削る"
check "the memo is the only thing the notice is added to" \
    [ "$(grep -c '字だけ読んだ。削る' <<<"${got}")" -eq 1 ]
check "a memo within the limit has no notice" \
    lacks "$(PWA_NOTE="${S}/${D}/pages/ses_me/memo.md" AGENT_TIER="${D}" load "${S}")" "字だけ読んだ"
{ printf '# C\n\n## 渡された仕事\n\n'; head -c 20000 "${T}/long-memo.md"; printf '\n## 引き継ぎ\n\n- carry on from step 9\n'; } >"${T}/child-memo.md"
got="$(PWA_NOTE="${T}/child-memo.md" AGENT_CHILD=1 AGENT_TIER="${D}" load "${S}")"
check "a child's memo is not cut: its handover is at the end" has "${got}" "carry on from step 9"
check "a child's memo has no notice" lacks "${got}" "字だけ読んだ"

# --- parts ------------------------------------------------------------------------------------------
lines_of "${S}/${P}/extra.md" 150 long
total="$(AGENT_TIER="${D}" load "${S}" --part 1 | sed -n '1s/^\[tier-load 1\/\([0-9]*\)\].*/\1/p')"
check "the first part says how many parts there are: ${total}" [ "${total:-0}" -ge 2 ]
joined=""
holding=0
bad=""
for k in $(seq 1 "${total:-1}"); do
    part="$(AGENT_TIER="${D}" load "${S}" --part "${k}")"
    [ "$(chars "${part}")" -le 9000 ] || bad="${bad} ${k}:long"
    grep -qE "^\[tier-load ${k}/${total}\] .+:[0-9]+-$" <<<"$(head -1 <<<"${part}")" || bad="${bad} ${k}:header"
    if grep -q "^=== ${P}/extra.md:" <<<"${part}"; then holding=$((holding + 1)); fi
    joined="${joined}${part}"$'\n'
done
check "every part is at most 9,000 characters under a header of the set form:${bad}" [ -z "${bad}" ]
check "a file over 9,000 characters is in two parts: ${holding}" [ "${holding}" -eq 2 ]
check "it is cut between lines, so every line is whole and printed once" \
    [ "$(grep -E '^long [0-9]{4} x{70}$' <<<"${joined}")" = "$(cat "${S}/${P}/extra.md")" ]
second="$(grep -E "^=== ${P}/extra.md:[0-9]+- ===$" <<<"${joined}" | tail -1 | sed 's/.*:\([0-9]*\)- ===/\1/')"
got="$(grep -A1 "^=== ${P}/extra.md:${second}- ===$" <<<"${joined}" | tail -1)"
check "the second half says the line it goes on from: ${second}" \
    [ "${second:-1}" -gt 1 -a "${got}" = "$(sed -n "${second}p" "${S}/${P}/extra.md")" ]
check "the last part says how many parts are used" has "${joined}" "使った本 ${total} / 10 本"
check "only the last part has the time taken" [ "$(grep -c '^elapsed: ' <<<"${joined}")" -eq 1 ]
got="$(AGENT_TIER="${D}" load "${S}" --part $((total + 1)))"
check "a part past the last one prints nothing" [ -z "${got}" ]

# --- more than ten parts ----------------------------------------------------------------------------
lines_of "${S}/${P}/extra.md" 700 first
lines_of "${S}/${D}/big.md" 700 second
echo "big.md" >"${S}/${D}/load.txt"
total="$(AGENT_TIER="${D}" load "${S}" --part 1 | sed -n '1s/^\[tier-load 1\/\([0-9]*\)\].*/\1/p')"
tenth="$(AGENT_TIER="${D}" load "${S}" --part 10)"
check "there are more than ten parts: ${total}" [ "${total:-0}" -gt 10 ]
check "the tenth part says that not all fit" has "${tenth}" "10 本に入らなかった物 (全部で ${total} 本)"
size="$(python3 -c 'import sys; print(f"{len(open(sys.argv[1], encoding="utf-8").read()):,}")' "${S}/${D}/big.md")"
check "it names a file left out with its size" grep -qE "^- ${D}/big.md: ${size} 字 \([0-9]+ 行目から\)$" <<<"${tenth}"
check "the whole output says how many parts it needs and how many do not fit" \
    has "$(AGENT_TIER="${D}" load "${S}")" "使った本 10 / 10 本 (全部で ${total} 本。$((total - 10)) 本分は入らない)"
check "the tenth part with its list stays within 9,000 characters: $(chars "${tenth}")" [ "$(chars "${tenth}")" -le 9000 ]
rm "${S}/${D}/load.txt" "${S}/${D}/big.md"
echo "only this tier reads this" >"${S}/${P}/extra.md"

# --- the SessionStart sources -----------------------------------------------------------------------
from_hook() { printf '{"hook_event_name":"SessionStart","source":"%s"}' "$1" |
    AGENT_TIER="${D}" python3 "${SRC}/startup/tier_load.py" --agent-dir "${S}" --part 1; }
check "resume prints nothing" [ -z "$(from_hook resume)" ]
for source in startup clear compact; do
    check "${source} prints the load" has "$(from_hook "${source}")" "[tier-load 1/"
done

# --- what cannot be read ----------------------------------------------------------------------------
printf 'extra.md\nmissing.md\nrepo %s\n' "${T}/no-repo" >"${S}/${P}/load.txt"
printf '\xff\xfe\n' >"${S}/${D}/rules/always.md"
got="$(AGENT_TIER="${D}" load "${S}")"
code=$?
check "unreadable files do not fail the run" [ "${code}" -eq 0 ]
check "a missing file is named with the reason" has "${got}" "読めなかった: ${P}/missing.md (file が無い)"
check "a file that is not text is named" has "${got}" "読めなかった: ${D}/rules/always.md (UTF-8 でない)"
check "a repo with no log is named" has "${got}" "読めなかった: repo ${T}/no-repo (git log が取れない)"
after="$(sed -n '/^合計 /,$p' <<<"${got}")"
check "the lines come after the total" has "${after}" "読めなかった: ${P}/missing.md"
check "the other files are still printed" has "${got}" "only this tier reads this"
got="$(load "${S}" --tier tiers/nothing)"
check "a tier with no folder is named and the root is read" has "${got}" "読めなかった: tiers/nothing"
load "${S}" --part 99 >/dev/null 2>&1
code=$?
check "a wrong argument still exits 0" [ "${code}" -eq 0 ]

# --- another agent's copy of this script, run by a session whose tier is in its own agent ----------------
# two agents side by side: the script lives in `first` (no --agent-dir), the tier `tiers/only` is in `second`
AGENTS="${T}/agents"
F="${AGENTS}/first"
N="${AGENTS}/second"
for agent in "${F}" "${N}"; do
    python3 "${SRC}/tests/helpers/sample_tree.py" "${agent}"
    cp "${SRC}/../load.txt" "${agent}/load.txt"
done
mkdir -p "${F}/.tooling/startup" "${N}/tiers/only/rules" "${T}/elsewhere/tiers/only"
cp -R "${SRC}/lib" "${F}/.tooling/"
cp "${SRC}"/startup/*.py "${F}/.tooling/startup/"
echo "the root rules of the first agent" >"${F}/rules/always.md"
echo "the root rules of the second agent" >"${N}/rules/always.md"
echo "the rules of the tier only the second has" >"${N}/tiers/only/rules/always.md"
from_first() { # <cwd> [VAR=value ...]
    local where="$1"
    shift
    (cd "${where}" && env -u PWA_NOTE -u AGENT_ROOT -u GUARD_WORK_FOLDER AGENT_TIER=tiers/only "$@" \
        python3 "${F}/.tooling/startup/tier_load.py" </dev/null)
}
second_is_read() {
    has "$1" "the rules of the tier only the second has" && has "$1" "the root rules of the second agent" \
        && lacks "$1" "the root rules of the first agent" && lacks "$1" "段の folder が無い"
}
got="$(from_first "${N}")"
check "a session working in the second agent reads it, not the root of the script's agent" second_is_read "${got}"
check "and it is told that the hook ran another agent's script" has "${got}" "読めなかった: ${F}/tiers/only"
check "the launcher's work folder names the agent too" second_is_read "$(from_first "${T}" GUARD_WORK_FOLDER="${N}/tiers/only")"
check "so does AGENT_ROOT" second_is_read "$(from_first "${T}" AGENT_ROOT="${N}")"
got="$(from_first "${F}")"
check "with no sign of another agent the root of the script's agent is read and the tier is named" \
    has "${got}" "読めなかった: tiers/only (段の folder が無いので根だけを読む)"
check "a folder that is not beside the script's agent is not taken for an agent" \
    has "$(from_first "${T}/elsewhere")" "the root rules of the first agent"
got="$(cd "${N}" && AGENT_TIER=tiers/only load "${F}")"
check "--agent-dir is followed as given" has "${got}" "the root rules of the first agent"
got="$(AGENT_TIER=$' tiers/solo\n' load "${F}")"
check "blanks around the tier do not make its folder missing" lacks "${got}" "段の folder が無い"

# --- the files that introduce the operator ----------------------------------------------------------
printf 'extra.md\n' >"${S}/${P}/load.txt"
got="$(headings "$(load "${S}")" | sed -n 2p)"
check "with no profile line, profile/profile.md is read first: ${got}" [ "${got}" = "profile/profile.md" ]
mv "${S}/profile/profile.md" "${T}/profile.md"
got="$(load "${S}")"
check "with no profile line and no profile/profile.md, none is read" lacks "${got}" "=== profile/"
check "and nothing is said about it" lacks "${got}" "読めなかった"
mv "${T}/profile.md" "${S}/profile/profile.md"
cp "${S}/load.txt" "${T}/root-load.txt"
mkdir -p "${S}/who"
echo "second by name" >"${S}/who/b.md"
echo "first by name" >"${S}/who/a.md"
printf 'profile who/b.md\nprofile who/a.md\n' >>"${S}/load.txt"
got="$(AGENT_TIER="${D}" load "${S}")"
named="$(headings "${got}" | sed -n '2,3p' | paste -sd'|' -)"
check "the files of the profile lines are read in the order written: ${named}" [ "${named}" = "who/b.md|who/a.md" ]
check "profile/profile.md is not read beside them" lacks "${got}" "=== profile/profile.md"
check "both are listed with their size" [ "$(grep -cE '^- who/[ab]\.md: [0-9]+ 字$' <<<"${got}")" -eq 2 ]
check "they are read from the agent folder, not from a tier" lacks "${got}" "読めなかった: who/"
rm "${S}/who/a.md"
got="$(load "${S}")"
check "a file a profile line names but the agent lacks is reported" has "${got}" "読めなかった: who/a.md (file が無い)"
cp "${T}/root-load.txt" "${S}/load.txt"
printf 'profile who/b.md\nextra.md\n' >"${S}/${P}/load.txt"
got="$(AGENT_TIER="${D}" load "${S}")"
check "a profile line in a tier's list is said to belong to the root's" has "${got}" \
    "読めなかった: ${P}/load.txt の profile who/b.md (profile の行は根の load.txt にだけ書ける)"
check "it is not read as a file name" lacks "${got}" "${P}/profile who/b.md"
check "and the file it names is not read" lacks "${got}" "second by name"
check "the other lines of that list still count" has "${got}" "only this tier reads this"
rm -rf "${S}/who" "${S}/${P}/load.txt"

# --- the files every agent shares ---------------------------------------------------------------------
got="$(AGENT_TIER="${D}" load "${S}")"
check "a shared file is read once, however deep the tier" [ "$(grep -c '^=== rules/base.md:' <<<"${got}")" -eq 1 ]
check "a child reads it too" has "$(AGENT_CHILD=1 AGENT_TIER="${D}" load "${S}")" "the rules every agent shares"
printf 'shared rules/base.md\nextra.md\n' >"${S}/${P}/load.txt"
got="$(AGENT_TIER="${D}" load "${S}")"
check "a shared line in a tier's list is said to belong to the root's" has "${got}" \
    "読めなかった: ${P}/load.txt の shared rules/base.md (shared の行は根の load.txt にだけ書ける)"
check "it is not read a second time" [ "$(grep -c '^=== rules/base.md:' <<<"${got}")" -eq 1 ]
rm "${S}/${P}/load.txt"
mv "${S}/rules/base.md" "${T}/base.md"
got="$(load "${S}")"
check "a missing shared file is reported" has "${got}" "読めなかった: rules/base.md (file が無い)"
printf '!rules/base.md\n' >"${S}/.synced-paths.txt"
check "a ! line with no reason keeps nothing out" has "$(load "${S}")" "読めなかった: rules/base.md (file が無い)"
printf '!rules/base.md   # until this agent moves\n' >"${S}/.synced-paths.txt"
got="$(load "${S}")"
check "a shared file kept out with a reason is skipped without a word" lacks "${got}" "rules/base.md"
mv "${T}/base.md" "${S}/rules/base.md"
check "a shared file that is there is read, kept out or not" has "$(load "${S}")" "the rules every agent shares"
rm "${S}/.synced-paths.txt"
grep -v '^shared ' "${T}/root-load.txt" >"${S}/load.txt"
got="$(load "${S}")"
check "with no shared line the file is not read" lacks "${got}" "rules/base.md"
check "and nothing is said about it" lacks "${got}" "読めなかった"
cp "${T}/root-load.txt" "${S}/load.txt"

# --- the skills of the tiers git ignores ------------------------------------------------------------
G="${T}/ignored"
python3 "${SRC}/tests/helpers/sample_tree.py" "${G}" --git
for tier in tiers/vault tiers/vault/tiers/lab; do
    name="own-$(basename "${tier}")"
    mkdir -p "${G}/${tier}/.claude/skills/${name}"
    printf -- '---\nname: %s\ndescription: what %s does\nwhen_to_use: at its moment\n---\n' "${name}" "${name}" \
        >"${G}/${tier}/.claude/skills/${name}/SKILL.md"
done
got="$(load "${G}" --tier tiers/vault/tiers/lab)"
check "the skills of an ignored tier are listed with their path and when to use them" has "${got}" \
    '- own-vault (`tiers/vault/.claude/skills/own-vault/SKILL.md`): what own-vault does - at its moment'
check "every ignored tier of the chain is listed" has "${got}" "- own-lab (\`tiers/vault/tiers/lab/.claude/skills/own-lab/SKILL.md\`)"
check "they come in one section, after the files of the tiers" \
    [ "$(headings "${got}" | grep -A1 '^tiers/vault/tiers/lab/rules/always.md$' | tail -1)" = "git の外の段の skill" ]
check "there is only that one section" [ "$(grep -c '^=== git の外の段の skill:' <<<"${got}")" -eq 1 ]
check "a child gets them too" has "$(AGENT_CHILD=1 load "${G}" --tier tiers/vault/tiers/lab)" "- own-vault ("
got="$(load "${G}" --tier tiers/acme/tiers/inhouse)"
check "a tier git tracks is not listed: the harness finds its skills" lacks "${got}" "git の外の段の skill"
got="$(load "${G}" --tier tiers/acme/tiers/contract/tiers/client)"
check "an ignored tier with no skill adds nothing" lacks "${got}" "git の外の段の skill"

# --- a pull that left a conflict --------------------------------------------------------------------
C="${T}/conflict"
python3 "${SRC}/tests/helpers/sample_tree.py" "${C}" --git
check "a clean repo has no conflict section" lacks "$(load "${C}")" "取り込みの衝突"
# what a stopped rebase leaves: the three versions of a file in the index, and its state folder
blob="$(git -C "${C}" hash-object -w "${C}/vision.md")"
{
    printf '0 %040d\tvision.md\n' 0
    for stage in 1 2 3; do printf '100644 %s %s\tvision.md\n' "${blob}" "${stage}"; done
} | git -C "${C}" update-index --index-info
mkdir "${C}/.git/rebase-merge"
got="$(load "${C}")"
check "a file in conflict is named" has "${got}" "衝突の印が付いた file: vision.md"
check "a stopped rebase is said" has "${got}" "rebase が止まったまま"

echo "test-tier-load: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
