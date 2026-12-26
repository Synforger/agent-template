#!/bin/bash
# test-test-time-gate.sh - hooks/test_time_gate.py と work/test-time.py が、 試験がいつもの時間を越えた時だけ鳴り、
# 縮めるか受け入れるまで閉じる手を止めるか。 作り物の HOME・状態の置き場・repo と、 差し替えた時計 (TEST_TIME_NOW) で確かめる。
# 命令の見分け・鍵・鳴る線・遅い所の行の読みなど lib/test_time.py の判定だけの見本は tests/test-test-time.sh が持つ。
#
#   bash .tooling/tests/test-test-time-gate.sh
set -u
TOOLING="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${TOOLING}/hooks/test_time_gate.py"
ACCEPT="${TOOLING}/work/test-time.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
T="$(cd -P "${T}" && pwd)"
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
export HOME="${T}/home"
export AGENT_PLATFORM_ROOT="${T}/root"
mkdir -p "${HOME}"
STATE="${AGENT_PLATFORM_ROOT}/state/test-times"
REPO="${T}/repo"
git init -q "${REPO}"
mkdir -p "${REPO}/sub" "${T}/plain"
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# hook を 1 回呼ぶ: <event> <session> <tool-use-id> <命令> <時刻> [background 1|0] [出力] [cwd] [会話の記録]
hook() {
    jq -cn --arg e "$1" --arg s "$2" --arg i "$3" --arg c "$4" --arg bg "${6:-0}" --arg out "${7:-}" --arg cwd "${8:-${REPO}}" --arg tp "${9:-}" \
        '{hook_event_name: $e, session_id: $s, tool_use_id: $i, tool_name: "Bash", cwd: $cwd, transcript_path: $tp,
          tool_input: {command: $c, run_in_background: ($bg == "1")}, tool_response: {stdout: $out, stderr: ""}}' \
        | TEST_TIME_NOW="$5" python3 "${HOOK}"
}
# 試験を 1 回流した事にする: <session> <id> <命令> <始まり> <終わり> [出力]。 標準出力は終わりの hook の出力
ran() {
    hook PreToolUse "$1" "$2" "$3" "$4" > /dev/null
    hook PostToolUse "$1" "$2" "$3" "$5" 0 "${6:-}"
}
# 会話の記録に background の終わりの知らせの行 (queue-operation / enqueue) を足す: <記録> <tool-use-id> <時刻> <状態> <output-file>
enqueue() {
    python3 -c 'import json,sys
from datetime import datetime, timezone
f,i,t,st,o=sys.argv[1:6]
at=datetime.fromtimestamp(float(t),timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
content="<task-notification>\n<task-id>b1</task-id>\n<tool-use-id>"+i+"</tool-use-id>\n<output-file>"+o+"</output-file>\n<status>"+st+"</status>\n</task-notification>"
open(f,"a").write(json.dumps({"type":"queue-operation","operation":"enqueue","timestamp":at,"sessionId":"x","content":content})+"\n")' "$1" "$2" "$3" "$4" "$5"
}
denied() { grep -q '"permissionDecision": "deny"'; }
silent() { [ -z "$(cat)" ]; }
mentions() { grep -q -- "$1"; }
base_value() { python3 -c 'import json,sys; print(list(json.load(open(sys.argv[1])).values())[0])' "${STATE}/baselines.json"; }
running_count() { find "${STATE}/running" -name '*.json' 2>/dev/null | wc -l | tr -d ' '; }
reset() { rm -rf "${STATE}"; }
CLOSING=("git commit -m x" "git -C ${REPO} commit -m x" "gh pr create --title t" "gh pr merge 5 --squash" "bash .tooling/work/pr-land.sh 5"
    "tabs report done f.md" "tabs deck done 3 --evidence x" "tabs rollover continue" "cd sub && git commit -m x")
OPEN=("git status" "git diff" "cat README.md" "git log -1" "tabs deck show 3" "gh pr view 5" "pytest -q tests")

# --- git の外の試験は記録しない (= 命令の見分けは tests/test-test-time.sh) ------------------------------------------
reset
hook PreToolUse sA id1 "pytest" 1000 0 "" "${T}/plain" > /dev/null
check "git の外は記録しない" [ "$(running_count)" = 0 ]

# --- 試験の外に軽い段 (= folder の移動と出力の絞り) 以外が在る命令は測らない (= 秒は命令の全体でしか測れない) -----------
no_base() { [ ! -e "${STATE}/baselines.json" ]; }
no_ring() { [ ! -e "${STATE}/ringing/sA.json" ]; }
HEAVY=("pytest -q && git merge topic" "pytest -q && git commit -m x -- f" "pytest -q; git push" "git fetch origin && pytest -q"
    "pytest -q && gh pr view 5" "pytest -q && bash .tooling/work/pr-land.sh 5" "sleep 30; pytest -q" "task build && pytest -q"
    "pytest -q && direnv exec /tools git push" "pytest -q && env FOO=1 make all" "out=\$(sleep 30); pytest -q")
for command in "${HEAVY[@]}"; do
    reset
    ran sA h1 "${command}" 1000 1100 > /dev/null
    check "ほかの重い段が在る命令は基準を書かない: ${command}" no_base
    reset
    ran sA h2 "pytest -q" 1000 1002 > /dev/null
    out="$(ran sA h3 "${command}" 2000 2100)"
    check "ほかの重い段が在る命令は鳴らない: ${command}" silent <<< "${out}"
    check "ほかの重い段が在る命令は鳴りを残さず、 基準も動かさない: ${command}" bash -c "[ ! -e '${STATE}/ringing/sA.json' ] && grep -q ': 2.0' '${STATE}/baselines.json'"
done
LIGHT=("pytest -q 2>&1 | tail -5" "pytest -q | head -3 | grep -c passed" "cd . && pytest -q" "pytest -q > a.log; echo \$?; cat a.log | wc -l"
    "export FOO=1; BAR=2; pytest -q | tee a.log" "date; printf x; true; :; pytest -q; test -f a.log; [ -f a.log ]"
    "pytest -q 2>&1 | sed -n 1p | awk '{print}' | sort" "/usr/bin/tail -1 a.log; pytest -q")
for command in "${LIGHT[@]}"; do
    reset
    ran sA l1 "pytest -q" 1000 1002 > /dev/null
    out="$(ran sA l2 "${command}" 2000 2100)"
    check "軽い段だけが前後に在る命令は今までどおり鳴る: ${command}" mentions "いつもの 2.0秒" <<< "${out}"
done
reset
ran sA l3 "cd sub && pytest -q | tail -5" 1000 1002 > /dev/null
check "cd と絞りの付いた命令は基準を書く" [ "$(base_value)" = "2.0" ]
# 測らない命令も試験は流れているので、 別の session の試験とはぶつかる
reset
hook PreToolUse sA h4 'pytest -q && git push' 1000 > /dev/null
out="$(hook PreToolUse sB h5 'pytest -q tests' 1100)"
check "測らない命令の試験も、 別の session の試験とぶつかる" denied <<< "${out}"
# background でも測らない
reset
: > "${T}/ts-h.jsonl"
hook PreToolUse sA h6 'pytest -q && git push' 1000 1 "" "${REPO}" "${T}/ts-h.jsonl" > /dev/null
enqueue "${T}/ts-h.jsonl" h6 1100 completed "${T}/no-output"
hook PreToolUse sA h7 'ls' 1200 0 "" "${REPO}" "${T}/ts-h.jsonl" > /dev/null
check "background の測らない命令は、 終わりの記録だけ消す" [ "$(running_count)" = 0 ]
check "background の測らない命令は基準を書かない" no_base
check "background の測らない命令は鳴りを残さない" no_ring

# --- 同じ時に終わった試験の基準が、 互いを消さない (= 全 session の hook が 1 つの file を読み書きする) -----------------
reset
for i in $(seq 1 20); do ran sA "p${i}" "pytest -q tests/t${i}.py" 1000 1002 > /dev/null & done
wait
check "同時に終わった 20 本の基準が全部残る" [ "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "${STATE}/baselines.json")" = 20 ]

# --- 初めて・線の内・下がる -----------------------------------------------------------------------------
reset
check "初めての試験は鳴らない" bash -c "$(declare -f ran hook silent); HOOK='${HOOK}' REPO='${REPO}'; ran sA a1 'pytest -q' 1000 1010 | silent"
check "線の内 (基準 10 → 12 秒) は黙る" bash -c "$(declare -f ran hook silent); HOOK='${HOOK}' REPO='${REPO}'; ran sA a2 'pytest -q' 2000 2012 | silent"
check "短くなった時も黙る" bash -c "$(declare -f ran hook silent); HOOK='${HOOK}' REPO='${REPO}'; ran sA a3 'pytest -q' 3000 3008 | silent"

# --- わざと鳴る見本 --------------------------------------------------------------------------------------
OUT="$(ran sA a5 'pytest -q' 5000 5020)"
check "線を越えたら鳴る (いつもの秒数と今回の秒数)" bash -c "echo '${OUT}' | grep -q '8.0秒' && echo '${OUT}' | grep -q '20.0秒'"
check "名前が出力に無ければ --durations=10 を勧める" mentions '--durations=10' <<< "${OUT}"
check "縮める道と受け入れの道の 2 つを書く" bash -c "echo '${OUT}' | grep -q '縮める' && echo '${OUT}' | grep -q 'test-time.py accept'"
check "鳴りの文は受け入れの命令を、 どの folder からでも打てる path で名指す" grep -qF "python3 ${ACCEPT} accept" <<< "${OUT}"
check "止める文も受け入れの命令を、 どの folder からでも打てる path で名指す" grep -qF "python3 ${ACCEPT} accept" <<< "$(hook PreToolUse sA x1 'git commit -m x' 5100)"
check "鳴った時は基準を動かさない" [ "$(base_value)" = "8.0" ]
for command in "${CLOSING[@]}"; do
    check "鳴っている間、 閉じる手を止める: ${command}" bash -c "$(declare -f hook denied); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA x1 '${command}' 5100 | denied"
done
for command in "${OPEN[@]}"; do
    check "鳴っている間も読む・直す・流し直す手は通す: ${command}" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA x2 '${command}' 5100 | silent"
done
check "別の session の閉じる手は止めない" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB x3 'git commit -m x' 5100 | silent"

# --- 直した見本 (= 流し直して線の内) で鳴りが消える ----------------------------------------------------------
hook PostToolUse sA x2 'pytest -q tests' 5110 > /dev/null
check "流し直して線の内に収まれば黙り、 閉じる手が通る" bash -c "$(declare -f ran hook silent); HOOK='${HOOK}' REPO='${REPO}'; ran sA a6 'pytest -q' 6000 6009 | silent"
check "鳴りが消えた後の commit は通る" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA x4 'git commit -m x' 6100 | silent"
check "同じ鍵でない試験の流し直しでは消えない" bash -c "$(declare -f ran hook silent); HOOK='${HOOK}' REPO='${REPO}'; ran sA a7 'pytest -q' 7000 7020 > /dev/null; ran sA a8 'pytest -q tests/other' 7100 7101 | silent; hook PreToolUse sA x5 'git commit -m x' 7200 | grep -q deny"

# --- 遅い所の名前は上から 10 本 ---------------------------------------------------------------------------
DURATIONS="$(printf '== slowest 10 durations ==\n'; for n in 1 2 3 4 5 6 7 8 9 10 11 12; do printf '%d.50s call     tests/x.py::test_n%d\n' $((20 - n)) "${n}"; done)"
reset
ran sA b1 'pytest -q' 1000 1010 > /dev/null
OUT="$(ran sA b2 'pytest -q' 2000 2030 "${DURATIONS}")"
check "名前がある時は --durations の勧めを出さない" bash -c "! echo '${OUT}' | grep -q -e '--durations=10'"

# --- 受け入れ -------------------------------------------------------------------------------------------
accept() { CLAUDE_CODE_SESSION_ID=sA TEST_TIME_NOW=3000 python3 "${ACCEPT}" accept "$@"; }
check "--tried が空なら断る" bash -c "$(declare -f accept); ACCEPT='${ACCEPT}'; ! accept --tried '' --before 10 --after 30 2>/dev/null"
check "--tried が空白だけでも断る" bash -c "$(declare -f accept); ACCEPT='${ACCEPT}'; ! accept --tried '  ' --before 10 --after 30 2>/dev/null"
check "--before が無ければ断る" bash -c "$(declare -f accept); ACCEPT='${ACCEPT}'; ! accept --tried 並列 --after 30 2>/dev/null"
check "--after が無ければ断る" bash -c "$(declare -f accept); ACCEPT='${ACCEPT}'; ! accept --tried 並列 --before 10 2>/dev/null"
check "断った後も閉じる手は止まったまま" bash -c "$(declare -f hook denied); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA y1 'git commit -m x' 3000 | denied"
check "受け入れの命令を打てる" bash -c "$(declare -f accept); ACCEPT='${ACCEPT}'; accept --tried '並列を試したが 1 本の時計待ちが残る' --before 10 --after 30 > /dev/null"
check "受け入れた後は閉じる手が通る" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA y2 'git commit -m x' 3000 | silent"
check "受け入れは基準を上げない" [ "$(base_value)" = "10.0" ]
check "受け入れを accepted.jsonl に 1 行書く" bash -c "[ \$(wc -l < '${STATE}/accepted.jsonl') = 1 ] && grep -q '時計待ち' '${STATE}/accepted.jsonl' && grep -q '\"before\": 10' '${STATE}/accepted.jsonl' && grep -q '\"session\": \"sA\"' '${STATE}/accepted.jsonl'"
check "鳴っていない時の受け入れは断る" bash -c "$(declare -f accept); ACCEPT='${ACCEPT}'; ! accept --tried x --before 1 --after 2 2>/dev/null"
check "受け入れの後も同じ遅さはまた鳴る" mentions 'test-time' <<< "$(ran sA b3 'pytest -q' 4000 4031)"

# --- 1 つの命令に試験が複数在れば、 秒は束の物 (= 1 本目の基準に付けない) -------------------------------------------
reset
ran sA m1 'pytest -q a.py' 1000 1012 > /dev/null
out="$(ran sA m2 'pytest -q a.py > a.log; echo a; pytest -q b.py' 2000 2050)"
check "束の秒で 1 本目の基準を鳴らさない" silent <<< "${out}"
check "束の秒は 1 本目の基準を動かさない" [ "$(base_value)" = "12.0" ]
out="$(ran sA m3 'pytest -q a.py; pytest -q b.py' 3000 3080)"
check "束は束の基準で鳴り、 全部の試験を名指す" mentions 'pytest -q a.py; pytest -q b.py' <<< "${out}"

# --- 受け入れは基準を上げない。 上げるのは試験が増えた時の --grown だけで、 測った秒と --after の短い方まで ---------
refused() { ! "$@" > /dev/null 2>&1; }
rung() { reset; ran sA o1 'pytest -q' 1000 1012 > /dev/null; ran sA o2 'pytest -q' 2000 2050 > /dev/null; }
rung
check "鳴りの文は --after を試した後の秒として訊く" mentions '--after <縮める手を試した後の秒>' <<< "$(ran sA o4 'pytest -q' 2100 2150)"
ran sA o3 'pytest -q --durations=10' 2200 2219.5 > /dev/null
accept --tried '旗を足して流し直した' --grown '旗の分の試験' --before 50 --after 19.5 > /dev/null
check "--grown で --after が短ければ基準は --after" [ "$(base_value)" = "19.5" ]
rung
accept --tried x --grown '試験を 3 本足した' --before 12 --after 900 > /dev/null
check "--grown でも基準は測った秒まで" [ "$(base_value)" = "50.0" ]
check "--grown に書いた物を accepted.jsonl に残す" grep -q '試験を 3 本足した' "${STATE}/accepted.jsonl"
rung
accept --tried x --before 12 --after 900 > /dev/null
check "--grown が無ければ --after が長くても基準は元のまま" [ "$(base_value)" = "12.0" ]
rung
accept --tried '縮めた' --before 12 --after 8 > /dev/null
check "--grown が無くても --after が基準より短ければ下げる" [ "$(base_value)" = "8.0" ]
rung
check "--grown が空白だけなら断る" refused accept --tried x --grown '  ' --before 12 --after 30
check "--grown を断った時は基準を動かさない" [ "$(base_value)" = "12.0" ]
check "鳴りの文は、 基準を上げる道が --grown だけだと書く" mentions '--grown' <<< "$(ran sA o5 'pytest -q' 2300 2350)"
for seconds in 0 -3 nan inf; do
    rung
    check "秒でない --after は断る: ${seconds}" refused accept --tried x --before 12 "--after=${seconds}"
    check "断った時は基準を動かさない: ${seconds}" [ "$(base_value)" = "12.0" ]
done

# --- background の命令は、 会話の記録に残る知らせの行で終わりにする -------------------------------------------------
# 知らせは UserPromptSubmit を通らず、 記録の `queue-operation` の行に残る。 次に呼ばれた hook (どの session でも) が行を見つけて終わりにする
TS_A="${T}/ts-a.jsonl"; TS_B="${T}/ts-b.jsonl"
: > "${TS_A}"; : > "${TS_B}"
printf 'noise {{{ not json\n{"type":"user"}\n' >> "${TS_A}"
reset
hook PreToolUse sA bg1 'pytest -q --bg' 1000 1 "" "${REPO}" "${TS_A}" > /dev/null
check "background の始まりを会話の記録の在処つきで記録する" bash -c "grep -q 'ts-a.jsonl' '${STATE}/running/bg1.json'"
hook PostToolUse sA bg1 'pytest -q --bg' 1001 1 "" "${REPO}" "${TS_A}" > /dev/null
check "PostToolUse (起動の直後) では終わりにしない" [ "$(running_count)" = 1 ]
check "知らせが無い間は終わりにしない" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA q1 'ls' 1005 0 '' '${REPO}' '${TS_A}' | silent" && check "知らせが無い間の記録" [ "$(running_count)" = 1 ]
echo "all passed" > "${T}/bg1.out"
enqueue "${TS_A}" bg1 1010 completed "${T}/bg1.out"
check "持ち主の次の hook が終わりにして、 初めてなので黙る" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA q2 'ls' 1100 0 '' '${REPO}' '${TS_A}' | silent"
check "記録が終わり、 基準が 10 秒 (= 知らせの行の時刻 - 始まり) になる" bash -c "[ \$(find '${STATE}/running' -name '*.json' | wc -l) = 0 ]" && check "background の基準" [ "$(base_value)" = "10.0" ]
# 線の内 (12 秒) は黙り、 基準は動かさない
hook PreToolUse sA bg2 'pytest -q --bg' 2000 1 "" "${REPO}" "${TS_A}" > /dev/null
enqueue "${TS_A}" bg2 2012 completed "${T}/bg1.out"
check "線の内の background は黙る" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PostToolUse sA q3 'ls' 2100 0 '' '${REPO}' '${TS_A}' | silent" && check "線の内なら基準は動かさない" [ "$(base_value)" = "10.0" ]
# 越えた (40 秒) 時は、 持ち主の hook の文脈に文を足す
hook PreToolUse sA bg3 'pytest -q --bg' 3000 1 "" "${REPO}" "${TS_A}" > /dev/null
printf '== slowest 10 durations ==\n9.99s call     tests/bg.py::test_slow\n' > "${T}/bg3.out"
enqueue "${TS_A}" bg3 3040 completed "${T}/bg3.out"
OUT="$(hook PostToolUse sA q4 'ls' 3100 0 '' "${REPO}" "${TS_A}")"
check "background の試験も線を越えたら、 持ち主の hook の文脈に鳴らす文を足す (遅い所は output-file から読む)" bash -c "echo '${OUT}' | grep -q 'additionalContext' && echo '${OUT}' | grep -q 'tests/bg.py::test_slow' && echo '${OUT}' | grep -q '40.0秒'"
check "background の鳴りも閉じる手を止める" bash -c "$(declare -f hook denied); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA z1 'tabs report done f.md' 3200 | denied"
# ほかの session の hook が終わりにした時は、 鳴りを持ち主に残すだけ
reset
ran sA bg4a 'pytest -q --bg2' 4000 4010 > /dev/null
hook PreToolUse sA bg4 'pytest -q --bg2' 4100 1 "" "${REPO}" "${TS_A}" > /dev/null
enqueue "${TS_A}" bg4 4140 completed "${T}/bg3.out"
check "別の session の hook が終わりにした時は、 その hook の文脈に何も足さない" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PostToolUse sB q5 'ls' 4200 | silent"
check "終わりにした記録は消える" [ "$(running_count)" = 0 ]
check "鳴りは持ち主の session に残り、 閉じる手を止める" bash -c "$(declare -f hook denied); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA z2 'git commit -m x' 4300 | denied"
check "ほかの session の閉じる手は止めない" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB z3 'git commit -m x' 4300 | silent"
# 失敗で終わった background は基準にも鳴りにもしない
reset
ran sA bg5a 'pytest -q --bg3' 5000 5010 > /dev/null
hook PreToolUse sA bg5 'pytest -q --bg3' 5100 1 "" "${REPO}" "${TS_A}" > /dev/null
enqueue "${TS_A}" bg5 5900 failed "${T}/bg1.out"
check "失敗で終わった background は黙る" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA q6 'ls' 6000 | silent"
check "失敗の記録は消え、 基準は動かず、 鳴りも無い" bash -c "[ \"\$(find '${STATE}/running' -name '*.json' | wc -l | tr -d ' ')\" = 0 ] && [ ! -e '${STATE}/ringing/sA.json' ] && grep -q '10.0' '${STATE}/baselines.json'"
# 知らせの行が無い間はぶつかり、 行が出たらぶつからない
reset
hook PreToolUse sA bg6 'pytest -q' 7000 1 "" "${REPO}" "${TS_B}" > /dev/null
check "知らせの行が無い間は、 別の session の試験とぶつかる" bash -c "$(declare -f hook denied); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB q7 'pytest -q tests' 7100 0 '' '${REPO}' '${TS_B}' | denied"
enqueue "${TS_B}" bg6 7050 completed "${T}/bg1.out"
check "行が出た後は、 数える前に終わりにするのでぶつからない" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB q8 'pytest -q tests' 7200 0 '' '${REPO}' '${TS_B}' | silent"
# 会話の記録が読めなくても通し、 30 分で捨てる
reset
hook PreToolUse sA bg7 'pytest -q' 8000 1 "" "${REPO}" "${T}/no-such-transcript.jsonl" > /dev/null
check "会話の記録が読めなくても hook は通す" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB q9 'git status' 8100 | silent"
check "読めない間はぶつかる" bash -c "$(declare -f hook denied); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB q10 'pytest -q' 8100 | denied"
check "読めなくても 30 分で捨てて通す" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB q11 'pytest -q' 9900 | silent"

# --- 同じ repo で別の session の試験がぶつかった時だけ止める ---------------------------------------------------
reset
hook PreToolUse sA c1 'pytest -q' 1000 > /dev/null
check "別の session が流している間は、 後から流す側を止めて経過を出す" bash -c "$(declare -f hook denied); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB c2 'pytest -q tests' 1200 | grep -q '3分20秒'"
check "止める文に repo の名前と別の session を書く" bash -c "$(declare -f hook); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB c2 'pytest -q tests' 1200 | grep -q 'repo の試験が' && hook PreToolUse sB c2 'pytest -q tests' 1200 | grep -q '別の session'"
check "同じ session は自分とぶつからない" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA c3 'pytest -q tests' 1200 | silent"
check "試験でない命令は止めない" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB c4 'git status' 1200 | silent"
hook PostToolUse sA c1 'pytest -q' 1210 > /dev/null
hook PostToolUseFailure sA c3 'pytest -q tests' 1210 > /dev/null
check "終わった後は別の session も流せる" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB c5 'pytest -q tests' 1300 | silent"
reset
hook PreToolUse sA d1 'pytest -q' 1000 > /dev/null
check "30 分を越えた記録は捨てて通す" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB d2 'pytest -q' 2900 | silent"
check "捨てた記録は消えている" bash -c "[ ! -e '${STATE}/running/d1.json' ]"
reset
hook PreToolUse sA e1 'pytest -q' 1000 > /dev/null
hook PostToolUseFailure sA e1 'pytest -q' 1005 > /dev/null
check "失敗した試験の記録は捨てて、 基準にもしない" bash -c "[ \$(find '${STATE}' -name '*.json' | wc -l) = 0 ]"
check "失敗の後は別の session も流せる" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sB e2 'pytest -q' 1010 | silent"

# --- ほかの hook が断った呼び出しは終わりの hook が来ない。 会話の記録の結果の行で、 ぶつかりに数えない -------------------
# 道具の結果の行を足す: <記録> <tool-use-id> <誤りなら 1>
result_row() {
    python3 -c 'import json,sys
f,i,e=sys.argv[1:4]
open(f,"a").write(json.dumps({"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":i,"is_error":e=="1","content":"x"}]}})+"\n")' "$1" "$2" "$3"
}
TS_D="${T}/ts-d.jsonl"
for background in 0 1; do
    reset
    : > "${TS_D}"
    hook PreToolUse sA h1 'pytest -q' 1000 "${background}" "" "${REPO}" "${TS_D}" > /dev/null
    result_row "${TS_D}" other 1
    out="$(hook PreToolUse sB h2 'pytest -q tests' 1100)"
    check "別の呼び出しの結果では、 ぶつかりを解かない (background=${background})" denied <<< "${out}"
    result_row "${TS_D}" h1 1
    out="$(hook PreToolUse sB h3 'pytest -q tests' 1200)"
    check "断られた呼び出しの記録とはぶつからない (background=${background})" silent <<< "${out}"
    check "断られた呼び出しの記録は消える (background=${background})" [ ! -e "${STATE}/running/h1.json" ]
done
reset
: > "${TS_D}"
hook PreToolUse sA h4 'pytest -q' 1000 1 "" "${REPO}" "${TS_D}" > /dev/null
result_row "${TS_D}" h4 0
out="$(hook PreToolUse sB h5 'pytest -q tests' 1100)"
check "background の起動の返りは終わりに数えない" denied <<< "${out}"

# --- claude の process が居なくなった記録は、 ぶつかりに数えない (= 閉じたタブは会話の記録に結果の行を書かない) -----------
# 記録に claude の process の欄を足す (空の値は欄を書かない): <tool-use-id> <pid> <始まりの時刻>
owned_by() {
    python3 -c 'import json,sys
path,pid,started=sys.argv[1:4]
record=json.load(open(path))
record.pop("claude_pid",None); record.pop("claude_started",None)
if pid: record["claude_pid"]=int(pid)
if started: record["claude_started"]=started
json.dump(record,open(path,"w"))' "${STATE}/running/$1.json" "$2" "$3"
}
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))' "${STATE}/running/$1.json" "$2"; }
started_of() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" | sed 's/^ *//; s/ *$//'; }
true &
dead=$!
wait "${dead}"
for background in 0 1; do
    reset
    hook PreToolUse sA o1 'pytest -q' 1000 "${background}" > /dev/null
    owned_by o1 "${dead}" "$(started_of $$)"
    out="$(hook PreToolUse sB o2 'pytest -q tests' 1100)"
    check "居ない pid の記録とはぶつからない (background=${background})" silent <<< "${out}"
    check "居ない pid の記録は捨てる (background=${background})" [ ! -e "${STATE}/running/o1.json" ]
done
reset
hook PreToolUse sA o3 'pytest -q' 1000 > /dev/null
owned_by o3 $$ "Thu Jan 1 00:00:00 1970"
out="$(hook PreToolUse sB o4 'pytest -q tests' 1100)"
check "同じ pid で始まりの時刻が違う記録とはぶつからない" silent <<< "${out}"
check "同じ pid で始まりの時刻が違う記録は捨てる" [ ! -e "${STATE}/running/o3.json" ]
reset
hook PreToolUse sA o5 'pytest -q' 1000 > /dev/null
owned_by o5 $$ "$(started_of $$)"
out="$(hook PreToolUse sB o6 'pytest -q tests' 1100)"
check "生きている pid の記録とはぶつかる" denied <<< "${out}"
check "生きている pid の記録は残る" [ -e "${STATE}/running/o5.json" ]
reset
hook PreToolUse sA o7 'pytest -q' 1000 > /dev/null
owned_by o7 "" ""
out="$(hook PreToolUse sB o8 'pytest -q tests' 1100)"
check "pid の欄の無い記録は今のままぶつかる" denied <<< "${out}"
# 記録する pid は hook から上へ辿った claude の process。 `ps` の出力を差し替え (= 本物の claude を起こさず)、
# 辿った先に名前が claude の process (= 生きている sleep の pid) が居る形を作って確かめる
mkdir -p "${T}/bin"
cat > "${T}/bin/ps" <<'SH'
#!/bin/bash
# ps の身代わり: FAKE_CLAUDE_PID の process を、 どの process の親を辿っても当たる claude の process にする。 ほかの問い合わせは本物の ps
pid="${*: -1}"
if [[ "$*" == *"-o ppid= -o comm="* ]]; then
    if [ "${pid}" = "${FAKE_CLAUDE_PID}" ]; then echo "1 claude"; else echo "${FAKE_CLAUDE_PID} bash"; fi
    exit 0
fi
if [[ "$*" == *"-o lstart="* && "${pid}" = "${FAKE_CLAUDE_PID}" ]]; then echo "Mon Jan  1 00:00:00 2024"; exit 0; fi
exec /bin/ps "$@"
SH
chmod +x "${T}/bin/ps"
FAKE_OWNER_PID=""
sleep 600 &
FAKE_OWNER_PID=$!
with_owner() { PATH="${T}/bin:${PATH}" FAKE_CLAUDE_PID="${FAKE_OWNER_PID}" "$@"; }
reset
with_owner hook PreToolUse sA o9 'pytest -q' 1000 > /dev/null
out="$(with_owner hook PreToolUse sB o10 'pytest -q tests' 1100)"
check "記録に claude の process の pid を書く" [ "$(field o9 claude_pid)" = "${FAKE_OWNER_PID}" ]
check "記録に claude の process の始まりの時刻を書く" [ "$(field o9 claude_started)" = "Mon Jan  1 00:00:00 2024" ]
check "claude の process が居る間は、 別の session の試験とぶつかる" denied <<< "${out}"
kill "${FAKE_OWNER_PID}"
wait "${FAKE_OWNER_PID}" 2>/dev/null
out="$(hook PreToolUse sB o11 'pytest -q tests' 1200)"
check "claude の process が終わった後は、 別の session の試験が通る" silent <<< "${out}"
check "終わった claude の記録は捨てる" [ ! -e "${STATE}/running/o9.json" ]

# --- 基準の鍵は (repo の根, 命令, 選んだ area の組)。 入口の 1 行 `test-select:` から取る --------------------------------
SEL_NONE=$'test-select: kind=none areas=- files=0\n'
SEL_ALL=$'test-select: kind=all areas=- files=40\n'
sel_part() { printf 'test-select: kind=part areas=%s files=3\n' "$1"; }
base_count() { python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "${STATE}/baselines.json"; }
reset
ran sA k1 "task ci" 1000 1002 "${SEL_NONE}" > /dev/null
check "kind=none の流しは基準を書かない" [ ! -e "${STATE}/baselines.json" ]
ran sA k2 "task ci" 2000 2002 "$(sel_part core)" > /dev/null
out="$(ran sA k3 "task ci" 3000 3300 "${SEL_ALL}")"
check "文だけの流し (2 秒) の後に全部の流し (300 秒) を流しても鳴らない" silent <<< "${out}"
check "area の組ごとに基準が別になる (part と all)" [ "$(base_count)" = 2 ]
out="$(hook PreToolUse sA k4 "git commit -m x" 3400)"
check "鳴っていないので閉じる手も止めない" silent <<< "${out}"
out="$(ran sA k5 "task ci" 4000 4002 "$(sel_part core)")"
check "文だけの流しの後ろに全部の流しが挟まっても、 part の基準は 2 秒のまま鳴らない" silent <<< "${out}"
reset
ran sA k6a "task ci" 1000 1010 "$(sel_part core)" > /dev/null
out="$(ran sA k6 "task ci" 5000 5035 "$(sel_part core)")"
check "同じ area の組の流しが 3.5 倍に伸びたら鳴る" mentions "いつもの 10.0秒" <<< "${out}"
check "鳴らす文に選んだ area の組を書く" mentions "areas=core" <<< "${out}"
out="$(hook PreToolUse sA k7 "git commit -m x" 5100)"
check "鳴ったら閉じる手を止める (area の組つき)" denied <<< "${out}"
out="$(ran sA k8 "task ci" 6000 6010 "$(sel_part core)")"
check "同じ area の組が線の内に収まれば鳴りが消える" silent <<< "${out}"
out="$(hook PreToolUse sA k9 "git commit -m x" 6100)"
check "鳴りが消えたら閉じる手を通す" silent <<< "${out}"
reset
ran sA k10 "task ci" 1000 1002 "$(sel_part core)" > /dev/null
out="$(ran sA k11 "task ci" 2000 2300 "$(sel_part docs)")"
check "別の area の組の流しは、 短い基準と比べない" silent <<< "${out}"
# 1 行の無い流しは今のまま
reset
ran sA k17 "task ci" 1000 1010 "all green" > /dev/null
out="$(ran sA k18 "task ci" 2000 2030 "all green")"
check "1 行の無い流しは今と同じ判定で鳴る" mentions "いつもの 10.0秒" <<< "${out}"
reset
mkdir -p "${STATE}"
python3 -c 'import json,sys; json.dump({sys.argv[1] + chr(9) + "task ci": 10.0}, open(sys.argv[2], "w"))' "${REPO}" "${STATE}/baselines.json"
out="$(ran sA k19 "task ci" 2000 2030 "all green")"
check "鍵が変わる前に書かれた基準は、 1 行の無い流しの基準として読み続ける" mentions "いつもの 10.0秒" <<< "${out}"
out="$(ran sA k20 "task ci" 3000 3300 "${SEL_ALL}")"
check "鍵が変わる前の基準は、 1 行の有る流しには使わない (別の組として初めての流し)" silent <<< "${out}"
# 受け入れは鳴った鍵 (= area の組つき) の基準を動かす
reset
ran sA k21 "task ci" 1000 1002 "$(sel_part core)" > /dev/null
ran sA k22 "task ci" 2000 2020 "$(sel_part core)" > /dev/null
CLAUDE_CODE_SESSION_ID=sA python3 "${ACCEPT}" accept --tried "並列" --before 2 --after 20 > /dev/null
check "受け入れは area の組つきの鍵に書く (鍵は増えない)" [ "$(base_count)" = 1 ]

# --- 別の session が流している間は後から流す試験を止める。 当てるのは kind=all どうしだけ -------------------------------
PROBE_LINE="${T}/probe-line"
mkdir -p "${REPO}/.tooling/repo"
echo "cat ${PROBE_LINE}" > "${REPO}/.tooling/repo/test-select-command"
probe() { printf '%s' "$1" > "${PROBE_LINE}"; }
reset
probe "${SEL_ALL}"
hook PreToolUse sA m1 "FULL_RUN_REASON=release task ci" 1000 > /dev/null
probe "${SEL_ALL}"
out="$(hook PreToolUse sB m2 "FULL_RUN_REASON=release task ci" 1100)"
check "all の流しが走る間、 後から流す all の流しは止める (理由つき)" denied <<< "${out}"
probe "$(sel_part core)"
out="$(hook PreToolUse sB m3 "task ci" 1100)"
check "all の流しが走る間も、 part の流しは止めない" silent <<< "${out}"
probe "${SEL_NONE}"
out="$(hook PreToolUse sB m4 "task ci" 1100)"
check "all の流しが走る間も、 none の流しは止めない" silent <<< "${out}"
reset
probe "$(sel_part core)"
hook PreToolUse sA m5 "task ci" 1000 > /dev/null
probe "${SEL_ALL}"
out="$(hook PreToolUse sB m6 "FULL_RUN_REASON=release task ci" 1100)"
check "part の流しが走る間は、 all の流しを止めない (= 止められない)" silent <<< "${out}"
reset
probe "${SEL_NONE}"
hook PreToolUse sA m7 "task ci" 1000 > /dev/null
probe "${SEL_ALL}"
out="$(hook PreToolUse sB m8 "FULL_RUN_REASON=release task ci" 1100)"
check "none の流しが走る間は、 all の流しを止めない" silent <<< "${out}"
reset
probe "bad line"
hook PreToolUse sA m9 "task ci" 1000 > /dev/null
out="$(hook PreToolUse sB m10 "task ci" 1100)"
check "種別の分からない流しどうしは今のまま止め合う" denied <<< "${out}"
probe "${SEL_ALL}"
out="$(hook PreToolUse sB m11 "FULL_RUN_REASON=release task ci" 1100)"
check "種別の分からない流しが走る間は、 all の流しも今のまま止める" denied <<< "${out}"
rm -f "${REPO}/.tooling/repo/test-select-command"
rmdir "${REPO}/.tooling/repo" "${REPO}/.tooling" 2>/dev/null

# --- 段 3 の門: kind=all の流しは、 理由 (夜・版の前・操作者の頼み) の無い時に断る ---------------------------------------
export TZ=UTC
NOON=43200; NIGHT=10800; LATE=84600; MORNING=25200
mkdir -p "${REPO}/.tooling/repo"
echo "cat ${PROBE_LINE}" > "${REPO}/.tooling/repo/test-select-command"
reset
probe "${SEL_ALL}"
out="$(hook PreToolUse sA f1 "task ci" ${NOON})"
check "理由の無い all の流しは断る" denied <<< "${out}"
check "断る文は触った所の試験を選ぶ口で流す次の手を書く" mentions '選ぶ口' <<< "${out}"
check "断る文は 3 つの理由を書く" bash -c "grep -q 'FULL_RUN_REASON=night' <<< \"\$1\" && grep -q 'FULL_RUN_REASON=release' <<< \"\$1\" && grep -q 'FULL_RUN_REASON=operator' <<< \"\$1\"" _ "${out}"
check "断った流しは始まりを記録しない" [ "$(running_count)" = 0 ]
out="$(hook PreToolUse sA f2 "FULL_RUN_REASON=night task ci" ${NOON})"
check "夜の外の night は断り、 その訳を書く" bash -c "grep -q '\"permissionDecision\": \"deny\"' <<< \"\$1\" && grep -q '時計の外' <<< \"\$1\"" _ "${out}"
out="$(hook PreToolUse sA f3 "FULL_RUN_REASON=night task ci" ${NIGHT})"
check "夜 (3 時) の night は通す" silent <<< "${out}"
check "通した理由は記録に残す" bash -c "grep -rq '\"full_run_reason\": \"night\"' '${STATE}/running'"
reset
out="$(hook PreToolUse sA f4 "FULL_RUN_REASON=night task ci" ${LATE})"
check "夜 (23 時 30 分) の night は通す" silent <<< "${out}"
reset
out="$(hook PreToolUse sA f5 "FULL_RUN_REASON=night task ci" ${MORNING})"
check "夜の窓の終わり (7 時) の night は断る" denied <<< "${out}"
reset
out="$(hook PreToolUse sA f6 "FULL_RUN_REASON=release task ci" ${NOON})"
check "版を切る前の release は昼でも通す" silent <<< "${out}"
reset
out="$(hook PreToolUse sA f7 "FULL_RUN_REASON=operator task ci" ${NOON})"
check "操作者の頼みの operator は昼でも通す" silent <<< "${out}"
reset
out="$(hook PreToolUse sA f8 "FULL_RUN_REASON=holiday task ci" ${NOON})"
check "知らない語の理由は理由に数えない" denied <<< "${out}"
out="$(hook PreToolUse sA f9 "echo 'FULL_RUN_REASON=release x' && task ci" ${NOON})"
check "引用の中の理由は読まない" denied <<< "${out}"
probe "$(sel_part core)"
out="$(hook PreToolUse sA f10 "task ci" ${NOON})"
check "part の流しは理由が無くても通す" silent <<< "${out}"
reset
probe "${SEL_NONE}"
out="$(hook PreToolUse sA f11 "task ci" ${NOON})"
check "none の流しは理由が無くても通す" silent <<< "${out}"
reset
probe "${SEL_ALL}"
out="$(hook PreToolUse sA f12 "git status" ${NOON})"
check "試験でない命令は all の門に当たらない" silent <<< "${out}"
reset
out="$(hook PreToolUse sA f16 "task test:select" ${NOON})"
check "選ぶだけの task は all の門に当たらない" silent <<< "${out}"
check "選ぶだけの task は流しの始まりを記録しない" [ "$(running_count)" = 0 ]
out="$(hook PreToolUse sA f17 "task test:changed" ${NOON})"
check "選んで流す task は、 理由の無い all なら断る" denied <<< "${out}"
out="$(hook PreToolUse sA f18 "task test:select test:changed" ${NOON})"
check "選ぶだけの task と一緒に打った流す task は断る" denied <<< "${out}"
# 名前を集めるだけの pytest (= --collect-only・--co) は流さないので、 全体の流しに数えない
for command in "pytest --collect-only" "pytest --co" "pytest -q --co -p no:cacheprovider" "pytest tests --collect-only -q | wc -l" \
    "python3 -m pytest --co -q" "uv run pytest --collect-only" "python3 .tooling/runners/heavy_run.py --label t -- pytest --co"; do
    reset
    out="$(hook PreToolUse sA c1 "${command}" ${NOON})"
    check "集めるだけの命令は通す: ${command}" silent <<< "${out}"
    check "集めるだけの命令は流しの始まりを記録しない: ${command}" [ "$(running_count)" = 0 ]
done
for command in "pytest --co -q && pytest -q" "pytest --collect-only; pytest" "pytest -- --co"; do
    reset
    out="$(hook PreToolUse sA c2 "${command}" ${NOON})"
    check "本物の全体の流しが在れば、 今まで通り断る: ${command}" denied <<< "${out}"
done
reset
out="$(hook PreToolUse sA f14 "python3 .tooling/runners/heavy_run.py --label t -- task ci" ${NOON})"
check "受付の命令で包んだ全体の流しも、 理由が無ければ断る" denied <<< "${out}"
check "断った包みの流しは始まりを記録しない" [ "$(running_count)" = 0 ]
out="$(hook PreToolUse sA f15 "FULL_RUN_REASON=release python3 .tooling/runners/heavy_run.py --label t -- task ci" ${NOON})"
check "受付の命令で包んだ全体の流しも、 理由があれば通す" silent <<< "${out}"
check "通した包みの流しは、 包んだ試験として記録する" [ "$(running_count)" = 1 ]
# 命令の頭の包み (nice・caffeinate・`( … ) &`・`bash -c '…'`) の中の全体の流しも、 理由が無ければ断る。 名指しの 1 本は通す (#437)
WRAPPED_WHOLE=(
    "task test:frontend -- --maxWorkers=2"
    "nice -n 10 task test:backend"
    "nice task test:backend"
    '(task test:backend > /tmp/a 2>&1; echo $?) &'
    "bash -c 'task test:backend'"
    "heavy-run --label x -- task test:backend"
    "python3 .tooling/runners/heavy_run.py --label x --where local -- bash -c 'nice -n 10 task test:backend'"
    "python3 .tooling/runners/heavy_run.py --label x -- nice -n 10 task test:backend"
    "caffeinate -i task test:backend"
    "sh -c 'pytest backend'"
)
WRAPPED_NAMED=(
    "vitest run src/a.test.ts --maxWorkers=2"
    "nice -n 10 pytest tests/test_a.py"
    "nice pytest tests/test_a.py::test_x"
    '(pytest tests/test_a.py > /tmp/a 2>&1; echo $?) &'
    "bash -c 'pytest tests/test_a.py'"
    "heavy-run --label x -- pytest tests/test_a.py"
    "python3 .tooling/runners/heavy_run.py --label x --where local -- bash -c 'nice -n 10 pytest tests/test_a.py'"
    "python3 .tooling/runners/heavy_run.py --label x -- nice -n 10 pytest tests/test_a.py"
    "caffeinate -i pytest tests/test_a.py"
    "sh -c 'pytest backend/test_a.py'"
)
for index in "${!WRAPPED_WHOLE[@]}"; do
    reset
    out="$(hook PreToolUse sA w1 "${WRAPPED_WHOLE[index]}" ${NOON})"
    check "包みの中の全体の流しは all なら断る: ${WRAPPED_WHOLE[index]}" denied <<< "${out}"
    check "断った包みの中の流しは始まりを記録しない: ${WRAPPED_WHOLE[index]}" [ "$(running_count)" = 0 ]
    reset
    out="$(hook PreToolUse sA w2 "${WRAPPED_NAMED[index]}" ${NOON})"
    check "包みの中の名指しの 1 本は all でも通す: ${WRAPPED_NAMED[index]}" silent <<< "${out}"
    check "包みの中の名指しの 1 本は始まりを記録する: ${WRAPPED_NAMED[index]}" [ "$(running_count)" = 1 ]
done
reset
out="$(hook PreToolUse sA w3 "FULL_RUN_REASON=release nice -n 10 task test:backend" ${NOON})"
check "包みの中の全体の流しも、 理由があれば通す" silent <<< "${out}"
reset
# 試験を名指す呼びは、 kind=all でも全体の流しとして断らない
reset
for named in \
    "bats -f 'close checks' tests/test-a.bats" \
    "bats tests/test-a.bats" \
    "bats --filter=name tests" \
    "pytest tests/test_a.py::test_x" \
    "pytest tests/test_a.py" \
    "pytest -k name tests" \
    "python3 -m pytest -q tests/test_a.py" \
    "uv run pytest -n 4 tests/test_a.py" \
    "vitest run src/a.test.ts" \
    "python3 .tooling/runners/heavy_run.py --label t -- bats -f 'name' tests/test-a.bats" \
    "heavy-run --label t -- pytest tests/test_a.py::test_x"; do
    reset
    out="$(hook PreToolUse sA n1 "${named}" ${NOON})"
    check "名指しの呼びは all でも通す: ${named}" silent <<< "${out}"
    check "名指しの呼びも始まりを記録する: ${named}" [ "$(running_count)" = 1 ]
done
for whole in \
    "bats tests/" \
    "bats -j 4 tests" \
    "bats -r tests" \
    "bats tests/*.bats" \
    "pytest" \
    "pytest -q tests" \
    "pytest --ignore tests/test_a.py tests" \
    "pytest -n 4 --durations 10 tests/" \
    "task test" \
    "task ci" \
    "npm test" \
    "bats -f 'name' tests/test-a.bats && task ci" \
    "heavy-run --label t -- bats tests/"; do
    reset
    out="$(hook PreToolUse sA n2 "${whole}" ${NOON})"
    check "名指しの無い呼びは all なら断る: ${whole}" denied <<< "${out}"
done
reset
out="$(hook PreToolUse sA n3 "pytest tests/test_a.py::test_x" ${NOON})"
out="$(hook PreToolUse sB n4 "FULL_RUN_REASON=release task ci" ${NOON})"
check "名指しの呼びは部分の流しとして数え、 全体の流しとぶつからない" silent <<< "${out}"
reset
probe "${SEL_ALL}"
rm -f "${REPO}/.tooling/repo/test-select-command"
out="$(hook PreToolUse sA f13 "task ci" ${NOON})"
check "入口の宣言が無い repo は今まで通り何も言わない" silent <<< "${out}"
rmdir "${REPO}/.tooling/repo" "${REPO}/.tooling" 2>/dev/null
reset

# --- 壊れた状態・入力は通す (= fail-open) --------------------------------------------------------------------
reset
mkdir -p "${STATE}/ringing" "${STATE}/running"
echo '{{{' > "${STATE}/baselines.json"
echo 'not json' > "${STATE}/ringing/sA.json"
echo '[1, "x"' > "${STATE}/running/broken.json"
check "壊れた状態でも閉じる手を通す" bash -c "$(declare -f hook silent); HOOK='${HOOK}' REPO='${REPO}'; hook PreToolUse sA f1 'git commit -m x' 1000 | silent"
check "壊れた状態でも試験は黙って記録する" bash -c "$(declare -f ran hook silent); HOOK='${HOOK}' REPO='${REPO}'; ran sA f2 'pytest -q' 1000 1010 | silent"
check "壊れた入力は黙って通す" bash -c "echo 'not json' | python3 '${HOOK}' | grep -c . | grep -q '^0$'"
check "壊れた入力でも exit 0" bash -c "echo 'not json' | python3 '${HOOK}'"
check "Bash 以外の道具は通す" bash -c "echo '{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Read\",\"tool_input\":{\"command\":\"git commit\"}}' | python3 '${HOOK}' | grep -c . | grep -q '^0$'"

# --- AGENT_PLATFORM_ROOT が無い時の置き場 ----------------------------------------------------------------------
check "AGENT_PLATFORM_ROOT が無ければ ~/.local/state/agent-test-times/ に書く" bash -c "
    unset AGENT_PLATFORM_ROOT; $(declare -f ran hook); HOOK='${HOOK}' REPO='${REPO}' HOME='${HOME}'
    ran sA g1 'pytest -q' 1000 1010 > /dev/null; [ -f '${HOME}/.local/state/agent-test-times/baselines.json' ]"

echo "test-test-time-gate: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
