#!/bin/bash
# .tooling/session-end/extract-operator-words.py の test。 作り物の会話の記録で、 操作者が打った発話だけが拾われ、
# 連絡・封筒・通知・道具の返りが除かれ、 直前の作った物の path が添い、 2 度流しても増えず、
# 書き出し先 (= journal の session の番号つきの file / 渡した file) と過去の分を拾う口が決まりどおりに働くことを確かめる。
# 境界になる段のうち git に載せない物の名前が、 git に載る書き出し先でだけ伏せられること (= 境界は段の `boundary.txt` と番人の
# 境界の設定の両方から読む) も確かめる。
#
#   bash .tooling/tests/test-extract-operator-words.sh
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd -P "$(mktemp -d)" && pwd)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# 作り物のエージェントの repo (= script と、 それが読む部品だけを写す)
AGENT="${T}/agent"
mkdir -p "${AGENT}/.tooling/session-end" "${AGENT}/.tooling/lib" "${T}/home/.claude/projects/-p" "${T}/home/.claude-work/projects/-w"
cp "${TOOLING}/session-end/extract-operator-words.py" "${AGENT}/.tooling/session-end/"
cp "${TOOLING}/lib/file_last_change.py" "${AGENT}/.tooling/lib/"
cp "${TOOLING}/lib/client_openings.py" "${TOOLING}/lib/operator_words.py" "${TOOLING}/lib/session_transcript.py" "${TOOLING}/lib/session_scope.py" "${TOOLING}/lib/tier_paths.py" "${AGENT}/.tooling/lib/"
cp "${TOOLING}/lib/local_tier_names.py" "${TOOLING}/lib/peer_terms.py" "${AGENT}/.tooling/lib/"
cp "${TOOLING}/lib/guard_areas.py" "${TOOLING}/lib/guard-place.sh" "${AGENT}/.tooling/lib/"
# 番人の境界の設定は試験の中の folder を読む (= この機械の本物の設定に触らない)
export GUARD_CONFIG_DIR="${T}/guard"
mkdir -p "${GUARD_CONFIG_DIR}"
HOME="${T}/home" git init -q "${AGENT}"
today="$(date '+%Y-%m-%d')"
# 番人の口の作り物 (= client が打つ発話の 1 行目の表。 真値は番人)
cat > "${T}/order.py" <<'PY'
print(">Message from another session, relayed by the client")
print(">>Message from a session on another machine, relayed by the client")
print(">Automatic session rollover, sent by the client")
print(">Tab opened by the client for its tier")
print(">Sent by the client (the operator did not type this):")
PY
export GUARD_ORDER_PY="${T}/order.py"

# 作り物の会話の記録 (= 1 行 1 JSON)。 操作者の発話は 2 件 (user の行 1 件と、 作業中に積まれた発話 1 件)、 残りは除かれる行
RECORD="${T}/home/.claude/projects/-p/sess-a.jsonl"
python3 - "${RECORD}" "${AGENT}" <<'PY'
import json, sys
rows = []
cwd = sys.argv[2]
def user(ts, content, **extra):
    rows.append({"type": "user", "timestamp": ts, "cwd": cwd, "message": {"role": "user", "content": content}, **extra})
def queued(ts, prompt, mode="prompt"):
    rows.append({"type": "attachment", "timestamp": ts, "cwd": cwd, "attachment": {"type": "queued_command", "prompt": prompt, "commandMode": mode}})
def assistant(ts, blocks):
    rows.append({"type": "assistant", "timestamp": ts, "cwd": cwd, "message": {"role": "assistant", "content": blocks}})
user("2026-11-05T01:00:00Z", "この図は白い箱でいい")
assistant("2026-11-05T01:01:00Z", [
    {"type": "text", "text": "作りました `~/agent/pages/ses_1/flow.html` を開いてください。 参考 https://example.org/ref/doc.html と pages/ses_1/notes.md"},
    {"type": "tool_use", "name": "Write", "input": {"file_path": f"{cwd}/pages/ses_1/deck/slide-3.pptx", "content": "x"}},
    {"type": "tool_use", "name": "Bash", "input": {"command": f"cp {cwd}/out/chart.png {cwd}/pages/ses_1/chart.png; ls {cwd}/pages/*.html {cwd}/pages/$f.html"}},
])
# 起点の違う相対の書き方 (= 根・階層の pages/・タブの folder・その 1 つ上) と、 どこにも無い path
assistant("2026-11-05T01:01:30Z", [
    {"type": "text", "text": "pages/ses_1/rel-tier.html と ses_1/rel-pages.html と 説明/rel-tab.html と ../index.html、 消えた gone/missing.html と /nowhere/x.png"},
])
user("2026-11-05T01:02:00Z", [{"type": "tool_result", "tool_use_id": "t1", "content": "/agent/pages/ses_1/tool-result-only.html"}])
user("2026-11-05T01:03:00Z", "Message from another session, relayed by the client (the operator did not type this):\n<agent-message>x</agent-message>")
user("2026-11-05T01:03:30Z", [{"type": "text", "text": "<pasted_content id=\"4e23\">\nMessage from another session, relayed by the client\n</pasted_content>"}])
user("2026-11-05T01:04:00Z", "Automatic session rollover, sent by the client (the operator did not type this): <session-rollover phase=\"close\">")
user("2026-11-05T01:05:00Z", "<task-notification><task-id>b1</task-id></task-notification>")
user("2026-11-05T01:06:00Z", "<child-start>\ntier=normal\n</child-start>\n\nあなたは sub-agent です")
user("2026-11-05T01:07:00Z", "Tab opened by the client for its tier (the operator did not type this):")
user("2026-11-05T01:08:00Z", "<command-name>/clear</command-name>")
user("2026-11-05T01:09:00Z", [{"type": "text", "text": "[Request interrupted by user]"}])
user("2026-11-05T01:10:00Z", "Base directory for this skill: /x/skill", isMeta=True)
user("2026-11-05T01:10:30Z", "Sent by the client (the operator did not type this):\n<child-stopped child=\"ses_c\" reason=\"idle\">\nThe child stopped.\n</child-stopped>")
queued("2026-11-05T01:11:00Z", "表に名前が無いとわからない")
queued("2026-11-05T01:11:30Z", "Sent by the client (the operator did not type this):\n<limit-resume account=\"personal\">\ngo on")
queued("2026-11-05T01:12:00Z", "<task-notification>done</task-notification>", mode="task-notification")
queued("2026-11-05T01:13:00Z", "<pasted_content id=\"9\">\nMessage from a session on another machine, relayed by the client\n</pasted_content>")
user("2026-11-05T01:14:00Z", "Sent by the client (the operator did not type this):\n<ticket-answer ticket=\"T-1\">\n<operator-said>\nA で進めて\n</operator-said>\n票 T-1 への操作者の答えです。\n</ticket-answer>")
user("2026-11-05T01:14:30Z", "Message from another session, relayed by the client (the operator did not type this):\n<agent-message from=\"x\" session=\"ses_x\">\n<ticket-answer ticket=\"T-1\">\n<operator-said>\n引用した答え\n</operator-said>\n</agent-message>")
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    handle.writelines(json.dumps(row, ensure_ascii=False) + "\n" for row in rows)
PY

# 1 発話だけの session の記録 (= 作業 folder の列を渡す)
session_file() { # <記録の file> <発話> <ts> <作業 folder...>
    local file="$1" text="$2" ts="$3"
    shift 3
    mkdir -p "$(dirname "${file}")"
    python3 - "${file}" "${text}" "${ts}" "$@" <<'PY'
import json, sys
file, text, ts, *folders = sys.argv[1:]
rows = [{"type": "user", "timestamp": ts, "cwd": folder, "message": {"role": "user", "content": text if index == 0 else "(続き)"}}
        for index, folder in enumerate(folders)]
rows = [rows[0]] + [dict(row, type="assistant", message={"role": "assistant", "content": [{"type": "text", "text": "x"}]}) for row in rows[1:]]
open(file, "w").write("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows))
PY
}
HOMEP="${T}/home/.claude/projects"
# 同じ時刻 ts の発話が別の session にも在る (= 重なりを見るのは session と ts の組)
session_file "${HOMEP}/-p/sess-b.jsonl" "別の session の同じ時刻の発話" "2026-11-05T01:00:00Z" "${AGENT}"
# 別の口座 (`~/.claude-work`) の記録
session_file "${T}/home/.claude-work/projects/-w/sess-w.jsonl" "別の口座の発話" "2026-11-05T02:00:00Z" "${AGENT}"
# 階層のタブの session (= 途中でその階層の folder に入る)
session_file "${HOMEP}/-p/sess-project.jsonl" "プロジェクトの発話" "2026-11-05T03:00:00Z" "${AGENT}" "${AGENT}/projects/P"
session_file "${HOMEP}/-p/sess-sub.jsonl" "サブの発話" "2026-11-05T03:10:00Z" "${AGENT}" "${AGENT}/projects/P/subprojects/S/_wt/x"
session_file "${HOMEP}/-p/sess-mixed.jsonl" "二つの階層を通った発話" "2026-11-05T03:20:00Z" "${AGENT}/projects/P" "${AGENT}/projects/Q"
# tiers/ の段のタブの session (= 段の folder と、 その下の段の folder)
session_file "${HOMEP}/-p/sess-org.jsonl" "上の段の発話" "2026-11-05T03:40:00Z" "${AGENT}" "${AGENT}/tiers/O"
session_file "${HOMEP}/-p/sess-org-project.jsonl" "下の段の発話" "2026-11-05T03:50:00Z" "${AGENT}/tiers/O" "${AGENT}/tiers/O/tiers/Q"
session_file "${HOMEP}/-p/sess-away.jsonl" "エージェントの外の発話" "2026-11-05T03:30:00Z" "/somewhere/else"

# 作った物の実物 (= 拾う時に、 在る file に当たる path だけを絶対の path にして残す)
mkdir -p "${T}/home/agent/pages/ses_1" "${AGENT}/pages/ses_1/deck" "${AGENT}/pages/ses_1/説明" "${AGENT}/out"
touch "${T}/home/agent/pages/ses_1/flow.html" "${AGENT}/pages/ses_1/deck/slide-3.pptx" "${AGENT}/out/chart.png" \
    "${AGENT}/pages/ses_1/chart.png" "${AGENT}/pages/ses_1/rel-tier.html" "${AGENT}/pages/ses_1/rel-pages.html" \
    "${AGENT}/pages/ses_1/説明/rel-tab.html" "${AGENT}/pages/index.html"

run() { # <引数...> (= 作り物の repo と作り物の HOME で、 タブ ses_1 の session sess-a として走らせる)
    (cd "${AGENT}" && HOME="${T}/home" PWA_SID=ses_1 CLAUDE_CODE_SESSION_ID="${SID:-sess-a}" CLAUDE_CONFIG_DIR="${CONFIG:-}" \
        python3 .tooling/session-end/extract-operator-words.py "$@")
}
rows_of() { python3 -c 'import json,sys; print(len([l for l in open(sys.argv[1]) if l.strip()]))' "$1"; }
field() { # <file> <行番号> <式 (= r が行)>
    python3 -c 'import json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[int(sys.argv[2])]); print(eval(sys.argv[3]))' "$1" "$2" "$3"
}

# --- 1 session の記録から、 渡した番号の file へ ---
mkdir -p "${AGENT}/journal/${today}"
: > "${AGENT}/journal/${today}/session-01.md"
OUT="${AGENT}/journal/${today}/session-05-operator-words.jsonl"
listed="$(run journal --nn 5 2>/dev/null)"
check "the rows are listed with a number from 1, the time and the head of the words" \
    grep -qx '1 2026-11-05T01:00:00Z この図は白い箱でいい' <<<"${listed}"
check "every row of the file is listed" [ "$(grep -cE '^[0-9]+ 2026-' <<<"${listed}")" = 3 ]
check "listed again, the numbers are the same" [ "$(run journal --nn 5 2>/dev/null | tail -n +2)" = "$(tail -n +2 <<<"${listed}")" ]
check "the number given names the file beside the journal" [ -f "${OUT}" ]
check "only the three utterances the operator typed are kept (reply rows, relays, envelopes, notifications and tool results are not)" [ "$(rows_of "${OUT}")" = 3 ]
check "an answer typed on the client's ticket screen keeps only the words inside <operator-said>" [ "$(field "${OUT}" 2 'r["text"]')" = "A で進めて" ]
check "a ticket answer quoted in another tab's message is not the operator's" bash -c '! grep -q "引用した答え" "$1"' _ "${OUT}"
check "the first utterance keeps its words" [ "$(field "${OUT}" 0 'r["text"]')" = "この図は白い箱でいい" ]
check "a queued utterance (typed mid-turn) is kept" [ "$(field "${OUT}" 1 'r["text"]')" = "表に名前が無いとわからない" ]
check "the first utterance has no artifact before it" [ "$(field "${OUT}" 0 'r["artifacts"]')" = "[]" ]
check "the artifacts between the two utterances are the paths in the reply text and the tool inputs, in order, as absolute paths" \
    [ "$(field "${OUT}" 1 'r["artifacts"][:4]')" = "['${T}/home/agent/pages/ses_1/flow.html', '${AGENT}/pages/ses_1/deck/slide-3.pptx', '${AGENT}/out/chart.png', '${AGENT}/pages/ses_1/chart.png']" ]
check "a relative path is solved from the root, the tier's pages/, the tab's folder and the one above it" \
    [ "$(field "${OUT}" 1 'r["artifacts"][4:]')" = "['${AGENT}/pages/ses_1/rel-tier.html', '${AGENT}/pages/ses_1/rel-pages.html', '${AGENT}/pages/ses_1/説明/rel-tab.html', '${AGENT}/pages/index.html']" ]
check "a path that meets no file from any start is dropped" bash -c '! grep -q "missing.html\|nowhere" "$1"' _ "${OUT}"
check "a tool result's path, a URL, a non-artifact path and a shell wildcard or variable are not artifacts" \
    bash -c '! grep -q "tool-result-only\|example.org\|notes.md\|\*\.html\|\$f" "$1"' _ "${OUT}"
check "each row names its session, tier and time" \
    [ "$(field "${OUT}" 1 'r["session"] + "|" + r["tier"] + "|" + r["ts"]')" = "sess-a|normal|2026-11-05T01:11:00Z" ]

run journal --nn 5 >/dev/null 2>&1
check "running again adds nothing" [ "$(rows_of "${OUT}")" = 3 ]
# 番人が 1 行目を返さない時は、 黙って数えずに 1 行で知らせる
warned="$(GUARD_ORDER_PY="${T}/missing.py" run journal --nn 9 2>&1 >/dev/null)"
check "without the guard's opening lines, it says so on stderr" grep -q "gave no opening lines" <<< "${warned}"

# --- 番号を渡さない時と、 誤った番号 ---
run journal >/dev/null 2>&1
check "without a number, the next one after the day's journals" [ -f "${AGENT}/journal/${today}/session-02-operator-words.jsonl" ]
for bad in 0 100 x; do
    out="$(run journal --nn "${bad}" 2>&1)"
    code=$?
    check "--nn '${bad}' stops with a usage error" [ "${code}" -eq 2 ]
    check "--nn '${bad}' says what --nn takes" grep -q -- "--nn takes" <<<"${out}"
done

# --- 階層の名前は journal の場所で決まる ---
mkdir -p "${AGENT}/projects/P/subprojects/S/journal"
run projects/P/subprojects/S/journal --nn 1 >/dev/null 2>&1
check "a subproject's journal gets its own file" [ -f "${AGENT}/projects/P/subprojects/S/journal/${today}/session-01-operator-words.jsonl" ]
check "the tier of a subproject's rows is its path" \
    [ "$(field "${AGENT}/projects/P/subprojects/S/journal/${today}/session-01-operator-words.jsonl" 0 'r["tier"]')" = "projects/P/subprojects/S" ]
out="$(run notjournal 2>&1)"
code=$?
check "a folder that is not a journal stops with a usage error" [ "${code}" -eq 2 ]
check "a folder that is not a journal says so" grep -q "journal" <<<"${out}"

# --- 読むのは自分の session の記録だけ ---
cp "${RECORD}" "${HOMEP}/-p/sid-123.jsonl"
SID=sid-123 run journal --nn 6 >/dev/null 2>&1
check "the session id names the transcript" [ "$(rows_of "${AGENT}/journal/${today}/session-06-operator-words.jsonl")" = 3 ]
check "the rows carry the session id" [ "$(field "${AGENT}/journal/${today}/session-06-operator-words.jsonl" 0 'r["session"]')" = "sid-123" ]
check "no other session's words come with it" bash -c '! grep -q "別の session\|プロジェクトの発話\|別の口座" "$1"' _ "${AGENT}/journal/${today}/session-06-operator-words.jsonl"
out="$(SID=no-such-session run journal --nn 7 2>&1)"
check "a session whose record is not found says so and writes nothing" bash -c '[ ! -e "$1" ]' _ "${AGENT}/journal/${today}/session-07-operator-words.jsonl"
check "a missing record is reported" grep -q "no transcript found" <<<"${out}"
out="$(run journal --transcript "${RECORD}" 2>&1)"
code=$?
check "there is no way to name another record (--transcript is refused)" [ "${code}" -eq 2 ]

# --- 過去の分を拾う口: 機械の全口座の記録のうち、 その階層の持ち物の session だけを、 渡した file へ ---
# 口座の記録の folder が別の口座の folder への link になった形 (= 同じ実体が 2 つの綴りで見える)
mkdir -p "${T}/home/.claude-linked" && ln -s "${T}/home/.claude/projects" "${T}/home/.claude-linked/projects"
ALL="${T}/all.jsonl"
out="$(run journal --all-sessions 2>&1)"
code=$?
check "--all-sessions without --out stops with a usage error" [ "${code}" -eq 2 ]
run journal --all-sessions --out "${ALL}" >/dev/null 2>&1
check "normal reads the sessions that stayed in the agent folder, once each across the link (sess-a 3, sess-b 1, sid-123 3, sess-w 1)" [ "$(rows_of "${ALL}")" = 8 ]
check "a session of this agent on another account is read" grep -q "別の口座の発話" "${ALL}"
listed() { (cd "${AGENT}/.tooling/lib" && python3 -c 'import sys; from pathlib import Path; from session_transcript import machine_transcripts; print(len(machine_transcripts(Path(sys.argv[1]))))' "${T}/home"); }
real_count="$(find "${T}/home/.claude/projects" "${T}/home/.claude-work/projects" -name '*.jsonl' | wc -l | tr -d ' ')"
seen_count="$(find -L "${T}/home" -path '*/projects/*/*.jsonl' | wc -l | tr -d ' ')"
check "the link shows the same records under a second spelling" [ "${seen_count}" -gt "${real_count}" ]
check "a record seen through the link is listed once" [ "$(listed)" = "${real_count}" ]
check "normal does not read a session that entered a tier" bash -c '! grep -q "プロジェクトの発話\|サブの発話\|二つの階層" "$1"' _ "${ALL}"
check "normal does not read a session outside the agent folder" bash -c '! grep -q "エージェントの外" "$1"' _ "${ALL}"
check "two sessions' rows with the same time are both kept" grep -q "別の session の同じ時刻の発話" "${ALL}"
run journal --all-sessions --out "${ALL}" >/dev/null 2>&1
check "--all-sessions run again adds nothing" [ "$(rows_of "${ALL}")" = 8 ]

mkdir -p "${AGENT}/projects/P/journal" "${AGENT}/projects/P/subprojects/S/journal"
ALL_PROJECT="${T}/all-project.jsonl"
run projects/P/journal --all-sessions --out "${ALL_PROJECT}" >/dev/null 2>&1
check "a project reads only the sessions that entered it and stayed at or above it" [ "$(rows_of "${ALL_PROJECT}")" = 1 ]
check "the project's row is its own session" grep -q "プロジェクトの発話" "${ALL_PROJECT}"
check "the project's rows carry its tier" [ "$(field "${ALL_PROJECT}" 0 'r["tier"]')" = "projects/P" ]
ALL_SUB="${T}/all-sub.jsonl"
run projects/P/subprojects/S/journal --all-sessions --out "${ALL_SUB}" >/dev/null 2>&1
check "a subproject reads only the sessions that entered it" [ "$(rows_of "${ALL_SUB}")" = 1 ]
check "the subproject's row is its own session" grep -q "サブの発話" "${ALL_SUB}"
mkdir -p "${AGENT}/tiers/O/journal" "${AGENT}/tiers/O/tiers/Q/journal"
ALL_ORG="${T}/all-org.jsonl"
run tiers/O/journal --all-sessions --out "${ALL_ORG}" >/dev/null 2>&1
check "a tier in tiers/ reads the session that stayed in it" grep -q "上の段の発話" "${ALL_ORG}"
check "a tier does not read a session that went down into the tier below it" [ "$(rows_of "${ALL_ORG}")" = 1 ]
ALL_ORG_PROJECT="${T}/all-org-project.jsonl"
run tiers/O/tiers/Q/journal --all-sessions --out "${ALL_ORG_PROJECT}" >/dev/null 2>&1
check "a lower tier reads the session that went through the upper one into it" grep -q "下の段の発話" "${ALL_ORG_PROJECT}"
check "a lower tier reads only its own session" [ "$(rows_of "${ALL_ORG_PROJECT}")" = 1 ]
check "the rows of a lower tier carry its path" [ "$(field "${ALL_ORG_PROJECT}" 0 'r["tier"]')" = "tiers/O/tiers/Q" ]
check "a session that went through two tiers is read by neither" bash -c '! grep -q "二つの階層" "$1" "$2" "$3"' _ "${ALL}" "${ALL_PROJECT}" "${ALL_SUB}"

# どの口座で走らせても、 読む記録は同じ
ALL_WORK="${T}/all-work.jsonl"
CONFIG="${T}/home/.claude-work" run journal --all-sessions --out "${ALL_WORK}" >/dev/null 2>&1
check "the running account does not change what is read" [ "$(rows_of "${ALL_WORK}")" = 8 ]

# --- PowerPoint の直しの取り込みの記録 (資料の folder の .pptx-agent-maker/reviews.jsonl) ---
DECK="${AGENT}/decks/w1"
mkdir -p "${DECK}/.pptx-agent-maker"
touch "${DECK}/w1.pptx"
python3 - "${HOMEP}/-p/sess-r.jsonl" "${AGENT}" "${DECK}" <<'PY'
import json, sys
file, cwd, deck = sys.argv[1:]
rows = [
    {"type": "user", "timestamp": "2026-11-05T09:00:00Z", "cwd": cwd, "message": {"role": "user", "content": "資料を作って"}},
    {"type": "assistant", "timestamp": "2026-11-05T09:01:00Z", "cwd": cwd, "message": {"role": "assistant", "content": [
        {"type": "text", "text": f"焼きました {deck}/w1.pptx"}]}},
    {"type": "user", "timestamp": "2026-11-05T09:30:00Z", "cwd": cwd, "message": {"role": "user", "content": "PowerPoint で直したので取り込んで"}},
]
open(file, "w").write("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows))
PY
python3 - "${DECK}/.pptx-agent-maker/reviews.jsonl" <<'PY'
import json, sys
rows = [
    {"at": "2026-11-05T17:00:00+09:00", "deck": "w1.pptx", "how": "words", "page": 1, "printed": 1, "words": [["前の日の直し", "x"]]},
    {"at": "2026-11-05T18:10:00+09:00", "deck": "w1.pptx", "how": "words", "page": 2, "printed": 2,
     "words": [["手法 A の結果", "手法 A の結果 (改)"]], "before": "_edits/w1-built.pptx", "after": "_edits/w1.pptx"},
]
open(sys.argv[1], "w").write("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows))
PY
REVIEW_OUT="${AGENT}/journal/${today}/session-07-operator-words.jsonl"
SID=sess-r run journal --nn 07 >/dev/null 2>&1
check "the review log of a deck this session made adds its rows after the utterances" [ "$(rows_of "${REVIEW_OUT}")" = 3 ]
check "a review taken in before this session started is not read" bash -c '! grep -q "前の日の直し" "$1"' _ "${REVIEW_OUT}"
check "the review row names how, the deck, the printed page and each change" \
    [ "$(field "${REVIEW_OUT}" 2 'r["text"]')" = "PowerPoint で直した (words) w1.pptx の 2 頁: 「手法 A の結果」→「手法 A の結果 (改)」" ]
check "the review row carries the versions before and after, and its source" \
    [ "$(field "${REVIEW_OUT}" 2 'r["artifacts"], r["source"]')" = "(['_edits/w1-built.pptx', '_edits/w1.pptx'], 'review')" ]
SID=sess-r run journal --nn 07 >/dev/null 2>&1
check "running again adds no review row" [ "$(rows_of "${REVIEW_OUT}")" = 3 ]

# --- 境界になる段のうち git に載せない物の名前を伏せる ---
# 作り物の階層: git が無視する zorblax (= boundary.txt を持つ)。 その下の quibble-unit (= 番人の設定が名指す) と、 境界でない
# plainteam と、 quibble-unit の下の普通の語の「作業場」 (= boundary.txt を持つ)。 載せる open-tool も boundary.txt を持つ
HIDDEN="projects/zorblax"
HIDDEN_SUB="${HIDDEN}/subprojects/quibble-unit"
mkdir -p "${AGENT}/${HIDDEN_SUB}/subprojects/作業場/journal" "${AGENT}/${HIDDEN_SUB}/journal" "${AGENT}/${HIDDEN}/journal" \
    "${AGENT}/${HIDDEN}/subprojects/_archive" "${AGENT}/${HIDDEN}/subprojects/plainteam" "${AGENT}/projects/open-tool"
for drawn in "${HIDDEN}" "${HIDDEN_SUB}/subprojects/作業場" projects/open-tool; do
    printf 'client-x\n' > "${AGENT}/${drawn}/boundary.txt"
done
printf '# machine\nclient-quibble "%s" host:other:/srv/x\n' "${AGENT}/${HIDDEN_SUB}" > "${GUARD_CONFIG_DIR}/areas.txt"
printf '%s/\n' "${HIDDEN}" > "${AGENT}/.gitignore"
# 普通の語の一覧 (= 仕事のやり方を表す段の名前は伏せない)
printf '作業場\n' > "${AGENT}/.tooling/ordinary-tier-names.txt"
touch "${AGENT}/${HIDDEN_SUB}/plan.html"
said="Zorblax の QUIBBLE-UNIT の件。作業場と plainteam と open-tool と _archive はそのままで、zorblax も直して"
masked="<会社の階層> の <会社の階層> の件。作業場と plainteam と open-tool と _archive はそのままで、<会社の階層> も直して"
python3 - "${HOMEP}/-p/sess-mask.jsonl" "${AGENT}" "${HIDDEN_SUB}" "${said}" <<'PY'
import json, sys
file, cwd, sub, said = sys.argv[1:]
rows = [
    {"type": "assistant", "timestamp": "2026-11-05T10:00:00Z", "cwd": cwd, "message": {"role": "assistant", "content": [
        {"type": "text", "text": f"書きました {cwd}/{sub}/plan.html"}]}},
    {"type": "user", "timestamp": "2026-11-05T10:01:00Z", "cwd": cwd, "message": {"role": "user", "content": said}},
]
open(file, "w").write("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows))
PY
TRACKED_OUT="${AGENT}/journal/${today}/session-11-operator-words.jsonl"
SID=sess-mask run journal --nn 11 >/dev/null 2>&1
check "in a journal git tracks, the names of a boundary tier kept out of git are masked in any case; a tier that is no boundary, ordinary words and a tracked tier's name stay" \
    [ "$(field "${TRACKED_OUT}" 0 'r["text"]')" = "${masked}" ]
check "the names in an artifact's path are masked too" \
    [ "$(field "${TRACKED_OUT}" 0 'r["artifacts"]')" = "['${AGENT}/projects/<会社の階層>/subprojects/<会社の階層>/plan.html']" ]
SID=sess-mask run journal --nn 11 >/dev/null 2>&1
check "running again over masked rows adds nothing" [ "$(rows_of "${TRACKED_OUT}")" = 1 ]
for hidden_journal in "${HIDDEN}/journal" "${HIDDEN_SUB}/journal" "${HIDDEN_SUB}/subprojects/作業場/journal"; do
    SID=sess-mask run "${hidden_journal}" --nn 11 >/dev/null 2>&1
    kept="${AGENT}/${hidden_journal}/${today}/session-11-operator-words.jsonl"
    check "in a journal git ignores (${hidden_journal}), the words are written as typed" [ "$(field "${kept}" 0 'r["text"]')" = "${said}" ]
    check "in a journal git ignores (${hidden_journal}), the paths are written as they are" \
        [ "$(field "${kept}" 0 'r["artifacts"]')" = "['${AGENT}/${HIDDEN_SUB}/plan.html']" ]
done
SID=sess-mask run "${HIDDEN}/journal" --out "${AGENT}/journal/from-hidden.jsonl" >/dev/null 2>&1
check "a hidden tier's rows written to a file git tracks are masked, the tier's name included" \
    [ "$(field "${AGENT}/journal/from-hidden.jsonl" 0 'r["tier"] + "|" + r["text"]')" = "projects/<会社の階層>|${masked}" ]
SID=sess-mask run journal --out "${T}/outside.jsonl" >/dev/null 2>&1
check "a file outside the agent folder is masked" [ "$(field "${T}/outside.jsonl" 0 'r["text"]')" = "${masked}" ]
names() { HOME="${T}/home" python3 "${AGENT}/.tooling/lib/local_tier_names.py" --root "${AGENT}" 2>/dev/null | paste -sd' ' -; }
got="$(names)"
check "only the tiers with a boundary.txt or named by the guard's settings are listed: ${got}" [ "${got}" = "quibble-unit zorblax" ]
rm "${AGENT}/${HIDDEN}/boundary.txt"
got="$(names)"
check "a tier git ignores with no boundary.txt is not listed: ${got}" [ "${got}" = "quibble-unit" ]
mkdir -p "${GUARD_CONFIG_DIR}/areas/company"
printf '_outside "%s"\ncompany "%s/*"\n' "${AGENT}/${HIDDEN}/subprojects/plainteam" "${AGENT}/${HIDDEN}/subprojects" \
    > "${GUARD_CONFIG_DIR}/areas/company/areas.txt"
got="$(names)"
check "a line starting with _ draws no boundary, and a joined /* names the folder itself, no tier below: ${got}" [ "${got}" = "quibble-unit" ]
printf 'deal-* "%s/*"\n' "${AGENT}/${HIDDEN}/subprojects" > "${GUARD_CONFIG_DIR}/areas/company/areas.txt"
got="$(names)"
check "an area's own file counts, and a line named with * makes each folder below a boundary: ${got}" [ "${got}" = "plainteam quibble-unit" ]
printf 'client "unclosed\n' > "${GUARD_CONFIG_DIR}/areas/company/areas.txt"
out="$(SID=sess-mask run journal --nn 14 2>&1)"
code=$?
check "when the guard's settings cannot be read, it stops" [ "${code}" -eq 1 ]
check "when the guard's settings cannot be read, it says why" grep -q "boundary settings are unreadable" <<<"${out}"
check "when the guard's settings cannot be read, nothing is written" [ ! -e "${AGENT}/journal/${today}/session-14-operator-words.jsonl" ]
rm -r "${GUARD_CONFIG_DIR}/areas"
printf 'client-x\n' > "${AGENT}/${HIDDEN}/boundary.txt"
out="$(GIT_DIR="${T}/no-repository" SID=sess-mask run journal --nn 13 2>&1)"
code=$?
check "when git cannot answer, it stops" [ "${code}" -eq 1 ]
check "when git cannot answer, it says why" grep -q "git cannot say" <<<"${out}"
check "when git cannot answer, nothing is written" [ ! -e "${AGENT}/journal/${today}/session-13-operator-words.jsonl" ]

# --- もう 1 台の機械だけが知る名前 (= rules/local-terms/ の hash の一覧) も、 写す時に伏せる ---
(cd "${AGENT}" && python3 -c 'import sys; sys.path.insert(0, ".tooling/lib"); from pathlib import Path; import peer_terms; peer_terms.export(["Zqxpeername", "架空客先"], Path("rules/local-terms/other-machine.txt"))')
session_file "${HOMEP}/-p/sess-peer.jsonl" "zqxpeername と架空客先の件は zqxpeernameish と別" "2026-11-05T05:00:00Z" "${AGENT}"
SID=sess-peer PEER_TERMS_HOST=this-machine run journal --out "${T}/peer.jsonl" >/dev/null 2>&1
check "a name only the other machine's hashed list knows is masked, and a longer word that holds it is kept" \
    [ "$(field "${T}/peer.jsonl" 0 'r["text"]')" = "<会社の階層> と<会社の階層>の件は zqxpeernameish と別" ]
check "the hashed list holds neither name" bash -c '! grep -qiE "zqxpeername|架空客先" "$1"' _ "${AGENT}/rules/local-terms/other-machine.txt"

# --- 次の番号は、もう 1 台が push した journal も数える ---
# 作り物の origin (bare) と、その clone 2 本 (= 2 台の機械)。 利用者の git の設定は読まない
sandbox_git() { HOME="${T}/home" GIT_CONFIG_NOSYSTEM=1 git -c user.name=t -c user.email=t@example.invalid -c init.defaultBranch=main "$@"; }
push_journal() { # <clone> <file 名>
    mkdir -p "$1/journal/${today}"
    : > "$1/journal/${today}/$2"
    sandbox_git -C "$1" add journal && sandbox_git -C "$1" commit -qm "$2" && sandbox_git -C "$1" push -q
}
print_nn() { # <エージェントの folder>
    HOME="${T}/home" GIT_CONFIG_NOSYSTEM=1 python3 "${AGENT}/.tooling/session-end/extract-operator-words.py" journal --root "$1" --print-nn
}
MAC_A="${T}/mac-a"
MAC_B="${T}/mac-b"
sandbox_git init -q --bare "${T}/origin.git"
sandbox_git clone -q "${T}/origin.git" "${MAC_A}" 2>/dev/null
sandbox_git -C "${MAC_A}" commit -q --allow-empty -m init
sandbox_git -C "${MAC_A}" push -q -u origin HEAD
sandbox_git clone -q "${T}/origin.git" "${MAC_B}"
push_journal "${MAC_A}" session-01.md
check "a journal the other machine pushed is counted before it is pulled" [ "$(print_nn "${MAC_B}")" = 02 ]
check "counting leaves the work tree as it was" [ ! -e "${MAC_B}/journal/${today}" ]
(cd "${MAC_B}" && SID=sess-a HOME="${T}/home" CLAUDE_CODE_SESSION_ID=sess-a \
    python3 "${AGENT}/.tooling/session-end/extract-operator-words.py" journal --root "${MAC_B}" >/dev/null 2>&1)
check "without --nn, the rows go to the same next number" [ -f "${MAC_B}/journal/${today}/session-02-operator-words.jsonl" ]
push_journal "${MAC_A}" session-07-operator-words.jsonl
check "only journals (.md) are counted on the other machine's side too" [ "$(print_nn "${MAC_B}")" = 02 ]
: > "${MAC_B}/journal/${today}/session-04.md"
check "a higher number on this machine wins" [ "$(print_nn "${MAC_B}")" = 05 ]
mv "${T}/origin.git" "${T}/origin.gone"
unreachable="$(print_nn "${MAC_B}" 2>"${T}/unreachable.err")"
check "when the fetch fails, this machine's journals alone give the number" [ "${unreachable}" = 05 ]
check "when the fetch fails, it says so on stderr" grep -q "git fetch failed" "${T}/unreachable.err"

LONE="${T}/no-upstream"
sandbox_git init -q "${LONE}"
mkdir -p "${LONE}/journal/${today}"
: > "${LONE}/journal/${today}/session-03.md"
check "in a repository with no upstream, this machine's highest + 1" [ "$(print_nn "${LONE}" 2>&1)" = 04 ]
PLAIN="${T}/plain"
mkdir -p "${PLAIN}/journal/${today}"
: > "${PLAIN}/journal/${today}/session-08.md"
check "outside a repository, this machine's highest + 1" [ "$(print_nn "${PLAIN}" 2>&1)" = 09 ]

echo "test-extract-operator-words: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
