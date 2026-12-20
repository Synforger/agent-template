#!/bin/bash
# test-load-gate.sh - hooks/test_time_gate.py の負荷の前段が、 器の状態の file (B) の state で新しい重い流しを止める・通すか。
# 作り物の器の根 (= 設定の file A・状態の file B・止めた記録 C)・repo と、 差し替えた時計 (TEST_TIME_NOW) と機械の CPU
# (LOAD_LINE_CPU) で確かめる。 親のタブが子のタブへ許可を渡す命令 work/load-pass.py の give も、 hook と組で確かめる。
# 判定だけの見本は tests/test-load-line.sh、 重い流しの見分けの見本は tests/test-test-time.sh が持つ。
#
#   bash .tooling/tests/test-load-gate.sh
set -u
TOOLING="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${TOOLING}/hooks/test_time_gate.py"
GIVE="${TOOLING}/work/load-pass.py"
BYPASS="${TOOLING}/hooks/bypass_prompt_gate.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
T="$(cd -P "${T}" && pwd)"
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE LOAD_LINE_CPU PWA_PARENT_SID
export HOME="${T}/home"
export AGENT_PLATFORM_ROOT="${T}/root"
export PWA_SID="ses_tab1"
mkdir -p "${HOME}" "${AGENT_PLATFORM_ROOT}/manifest" "${AGENT_PLATFORM_ROOT}/state/platform"
SNAPSHOT="${AGENT_PLATFORM_ROOT}/state/platform/load-line.json"
BLOCKED="${AGENT_PLATFORM_ROOT}/state/platform/load-blocked.jsonl"
RUNNING="${AGENT_PLATFORM_ROOT}/state/test-times/running"
MANIFEST="${AGENT_PLATFORM_ROOT}/manifest/load-line.toml"
REPO="${T}/repo"
git init -q "${REPO}"
NOW=1800000000
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

printf '[line]\nratio = 1.5\nexit_ratio = 1.2\npressure_stop = 4\n[hook]\nnote_minutes = 10\nstale_minutes = 3\n' > "${MANIFEST}"
# 状態の file を書く: <state> [tab_heavy_bundles] [B の時刻の何秒前]。 負荷の値は SNAP_LOAD1・SNAP_TAB_LOAD・
# SNAP_OUTSIDE_LOAD で差し替える
snapshot() {
    python3 -c 'import json, os, sys
from datetime import datetime
load1, tab_load, outside_load = (float(os.environ.get(name) or default) for name, default in
                                 (("SNAP_LOAD1", 13.2), ("SNAP_TAB_LOAD", 12.1), ("SNAP_OUTSIDE_LOAD", 1.1)))
state, bundles, now, age =sys.argv[1], int(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4])
top = [{"outside": False, "name": "build tab", "tier": "tiers/AP", "tab": "ses_other", "parent": None, "cwd": "/w",
        "command": "cmake --build out -j8", "processes": 9, "cpu_percent": 640.0, "age_seconds": 900, "orphaned": True},
       {"outside": True, "name": "VM", "tier": None, "tab": None, "parent": None, "cwd": None, "command": "qemu",
        "processes": 1, "cpu_percent": 110.0, "age_seconds": 9000, "orphaned": False}]
at = datetime.fromtimestamp(now - age).astimezone().isoformat(timespec="seconds")
json.dump({"at": at, "cores": 8, "load1": load1, "load5": 9.8, "pressure": 1, "outside_load": outside_load, "tab_load": tab_load,
           "state": state, "tab_heavy_bundles": bundles, "top": top}, open(sys.argv[5], "w"))' "$1" "${2:-0}" "${NOW}" "${3:-0}" "${SNAPSHOT}"
}
# hook を 1 回呼ぶ: <event> <session> <tool-use-id> <命令> [時刻] [道具] [prompt-id]
hook() {
    jq -cn --arg e "$1" --arg s "$2" --arg i "$3" --arg c "$4" --arg tool "${6:-Bash}" --arg p "${7-p1}" --arg cwd "${REPO}" \
        '{hook_event_name: $e, session_id: $s, tool_use_id: $i, prompt_id: $p, tool_name: $tool, cwd: $cwd, transcript_path: "",
          tool_input: {command: $c, description: "d"}, tool_response: {stdout: "", stderr: ""}}
         | if $p == "" then del(.prompt_id) else . end' \
        | TEST_TIME_NOW="${5:-${NOW}}" python3 "${HOOK}"
}
decision() { python3 -c 'import json, sys
text = sys.stdin.read().strip()
print(json.loads(text)["hookSpecificOutput"].get("permissionDecision", "pass") if text else "silent")'; }
context() { python3 -c 'import json, sys
text = sys.stdin.read().strip()
print(json.loads(text)["hookSpecificOutput"].get("additionalContext", "") if text else "")'; }
reason() { python3 -c 'import json, sys
text = sys.stdin.read().strip()
print(json.loads(text)["hookSpecificOutput"].get("permissionDecisionReason", "") if text else "")'; }
blocked_count() { [ -f "${BLOCKED}" ] && wc -l < "${BLOCKED}" | tr -d ' ' || echo 0; }
running_count() { find "${RUNNING}" -name '*.json' 2>/dev/null | wc -l | tr -d ' '; }
reset() { rm -rf "${AGENT_PLATFORM_ROOT}/state"; mkdir -p "${AGENT_PLATFORM_ROOT}/state/platform"; }

# --- stop: 試験と build は止まり、 C に 1 行足し、 試験の始まりは記録しない -----------------------------------------
reset; snapshot stop
out="$(hook PreToolUse sA s1 "pytest -q")"
check "stop で試験は止まる" [ "$(decision <<< "${out}")" = deny ]
check "止めた文に上位の束と何が下がれば通るか" bash -c "grep -q 'タブ ses_other' <<< '$(reason <<< "${out}")' && grep -q '下回り' <<< '$(reason <<< "${out}")'"
check "止めた文はほかのタブの束の名前・階層・命令を出さない" bash -c "! grep -qE 'build tab|tiers/AP|cmake|qemu' <<< '$(reason <<< "${out}")'"
check "止めた時は C に 1 行" [ "$(blocked_count)" = 1 ]
check "C の行は会話・タブ・cwd・命令を持つ" python3 -c 'import json, sys
row = json.loads(open(sys.argv[1]).readline())
sys.exit(0 if (row["session_id"], row["tab"], row["cwd"], row["command"]) == ("sA", "ses_tab1", sys.argv[2], "pytest -q") and row["at"] else 1)' "${BLOCKED}" "${REPO}"
check "止めた試験は始まりを記録しない" [ "$(running_count)" = 0 ]
out="$(hook PreToolUse sA s2 "cmake --build build -j3")"
check "stop で build は止まる" [ "$(decision <<< "${out}")" = deny ]
check "build も C に 1 行" [ "$(blocked_count)" = 2 ]
out="$(hook PreToolUse sA s3 "make -j8" "${NOW}" Monitor)"
check "Monitor の道具の build も止まる" [ "$(decision <<< "${out}")" = deny ]
out="$(hook PreToolUse sA s4 "git commit -m x")"
check "commit は通る (= commit の hook が選んだ試験は hook の外で流れる)" [ "$(decision <<< "${out}")" = pass ]
out_own="$(PWA_SID=ses_other hook PreToolUse sA2 s1b "pytest -q")"
check "束の持ち主のタブには自分の束の命令を出す" bash -c "grep -qF 'このタブの束 (ses_other) \`cmake --build out -j8\`' <<< '$(reason <<< "${out_own}")'"

# --- 止めた文は、 CPU の線とその今の値を言う (8 コアの出る線は 4.8) ------------------------------------------------
reset; SNAP_TAB_LOAD=5.0 SNAP_OUTSIDE_LOAD=0.5 snapshot stop
text="$(hook PreToolUse sT t1 "pytest -q" | reason)"
check "stop の文はタブの CPU の今の値 5.0 と線 4.8 (コア数 × 0.6)" grep -qF 'タブの CPU (tab_load、今 5.0) が 4.8 (コア数 × 0.6) を下回り' <<< "${text}"
SNAP_TAB_LOAD=5.0 SNAP_OUTSIDE_LOAD=1.5 snapshot narrow 1
text="$(hook PreToolUse sT t2 "pytest -q" | reason)"
check "narrow の文は機械の CPU の今の値 6.5 と線 4.8" grep -qF '機械の CPU (tab_load + outside_load、今 6.5) が 4.8 (コア数 × 0.6) を下回れば通る' <<< "${text}"

# --- 事故の 4 件の命令の形 (= 試験と build の形だけが止まり、 ほかは見張りが拾う) -------------------------------------
reset; snapshot stop
for command in "bash tools/run_heavy.sh python3 tools/repeat_test.py --count 40" "python3 scripts/declarations.py --workers 8" \
    "python3 tests/guard_driver.py --cases all"; do
    check "事故の形のうち試験と build でない物は通る: ${command}" [ "$(hook PreToolUse sX x1 "${command}" | decision)" != deny ]
done
for command in "cmake --build build -j3" "while ! pytest -x tests/test_flaky.py; do :; done"; do
    check "事故の形のうち試験と build は止まる: ${command}" [ "$(hook PreToolUse sX x2 "${command}" | decision)" = deny ]
done

# --- 受付の命令で包んだ重い流しは線で止めず、 受付の待ちに任せる (= 包んでいない物は今まで通り止める) --------------------------
reset; snapshot stop
for command in "python3 .tooling/runners/heavy_run.py --label t -- pytest -q" "FOO=1 python3 /abs/heavy_run.py --label t --where sub -- pnpm build" \
    "cd sub && python3 .tooling/runners/heavy_run.py --label t -- task test | tail -3" "heavy-run --label t -- pytest -q" \
    "cd sub && heavy-run --label t --where sub -- pnpm build | tail -3"; do
    check "stop でも受付の命令で包んだ重い流しは通る: ${command}" [ "$(hook PreToolUse sW w1 "${command}" | decision)" != deny ]
done
check "stop では包んでいない重い流しは今まで通り止まる" [ "$(hook PreToolUse sW w2 "pytest -q" | decision)" = deny ]
check "stop では nice で包んだ重い流しも止まる" [ "$(hook PreToolUse sW w2n "nice -n 10 task test:backend" | decision)" = deny ]
check "stop では bash -c の中の重い流しも止まる" [ "$(hook PreToolUse sW w2b "bash -c 'task test:backend'" | decision)" = deny ]
check "stop では ( … ) & の中の重い流しも止まる" [ "$(hook PreToolUse sW w2s "(task test:backend > /tmp/a 2>&1; echo \$?) &" | decision)" = deny ]
check "stop でも受付の命令の中の bash -c と nice は通る" [ "$(hook PreToolUse sW w2h "python3 .tooling/runners/heavy_run.py --label t -- bash -c 'nice -n 10 task test:backend'" | decision)" != deny ]
check "包んだ流しと包んでいない流しが混ざれば止まる" [ "$(hook PreToolUse sW w3 "python3 .tooling/runners/heavy_run.py --label t -- pytest -q && make" | decision)" = deny ]
text="$(hook PreToolUse sW w4 "pytest -q" | reason)"
check "止めた文は、 重い命令を受付の命令で包む手を書く" grep -qF -- 'heavy-run --label <名> -- <命令>' <<< "${text}"
reset; snapshot narrow 1
check "narrow でタブの重い束が在る時も、 包んだ重い流しは通る" [ "$(hook PreToolUse sW w5 "python3 .tooling/runners/heavy_run.py --label t -- pytest -q" | decision)" != deny ]
check "narrow でタブの重い束が在る時、 包んでいない重い流しは止まる" [ "$(hook PreToolUse sW w6 "pytest -q" | decision)" = deny ]

# --- 読むだけの命令は通り、 [load] は同じ会話に 10 分に 1 回 --------------------------------------------------------
reset; snapshot stop
out="$(hook PreToolUse sB r1 "git status")"
check "stop でも読むだけの命令は通る" [ "$(decision <<< "${out}")" = pass ]
check "[load] の 1 行が付く (状態と上位の束)" bash -c "grep -q '^\[load\].*state=stop.*タブ ses_other' <<< '$(context <<< "${out}")'"
check "[load] の行は、 待つのが重い実行だけと同じ行に書く" bash -c "grep -q '^\[load\].*重い実行 (試験・build・e2e) だけが待つ。 読む・書く・渡すは止めない。' <<< '$(context <<< "${out}")'"
snapshot stop 0 -300
out="$(hook PreToolUse sB r2 "ls" $((NOW + 300)))"
check "10 分の中は [load] を出さない" [ "$(decision <<< "${out}")" = silent ]
out="$(hook PreToolUse sC r3 "ls" $((NOW + 300)))"
check "別の会話には [load] を出す" bash -c "grep -q '^\[load\]' <<< '$(context <<< "${out}")'"
snapshot stop 0 -600
out="$(hook PreToolUse sB r4 "ls" $((NOW + 600)))"
check "10 分が過ぎれば [load] をまた出す" bash -c "grep -q '^\[load\]' <<< '$(context <<< "${out}")'"

# --- narrow: タブの重い束が 0 本なら通して 1 行、 1 本以上なら止める -----------------------------------------------
reset; snapshot narrow 0
out="$(hook PreToolUse sD n1 "pytest -q")"
check "narrow で束が 0 本なら試験は通る" [ "$(decision <<< "${out}")" = pass ]
check "通す時は「機械で 1 本・並列 1」の 1 行" bash -c "grep -q '並列 1' <<< '$(context <<< "${out}")'"
check "通した試験は始まりを記録する" [ "$(running_count)" = 1 ]
check "通した時は C に足さない" [ "$(blocked_count)" = 0 ]
snapshot narrow 1
out="$(hook PreToolUse sD n2 "pytest -q")"
check "narrow で束が 1 本以上なら止まる" [ "$(decision <<< "${out}")" = deny ]
check "narrow の止めた文は束が 0 本になれば通ると言う" bash -c "grep -q '0 本になるか' <<< '$(reason <<< "${out}")'"
check "narrow で止めた時も C に 1 行" [ "$(blocked_count)" = 1 ]

# --- under: 出力は 0 行 ---------------------------------------------------------------------------------------------
reset; snapshot under
check "under の試験は出力 0 行" [ -z "$(hook PreToolUse sE u1 "pytest -q")" ]
check "under の読むだけの命令は出力 0 行" [ -z "$(hook PreToolUse sE u2 "git status")" ]
check "under は C に足さない" [ "$(blocked_count)" = 0 ]

# --- B が古い: hook が自分で機械の CPU を読み、 線 (8 コアで 6.0) の上なら narrow -------------------------------------
reset; SNAP_LOAD1=20 snapshot under 0 240
out="$(LOAD_LINE_CPU=7.0 hook PreToolUse sF o1 "pytest -q")"
check "B が 4 分古く機械の CPU が 7.0 なら止まる" [ "$(decision <<< "${out}")" = deny ]
text="$(reason <<< "${out}")"
check "古い時は narrow になり、 stop にはならない" bash -c 'grep -qF "state=narrow" <<< "$1" && ! grep -qF "state=stop" <<< "$1"' _ "${text}"
check "古い時の止めた文は状態の file が古いと、 下回る線を言う" grep -qF '状態の file が古い。 機械の CPU が 6.0 (コア数 × 0.75) を下回れば通る' <<< "${text}"
check "B が古く 1 分の load が 20 でも、 機械の CPU が 1.0 なら重い流しは出力 0 行で通る" [ -z "$(LOAD_LINE_CPU=1.0 hook PreToolUse sF o2 "pytest -q")" ]
SNAP_LOAD1=20 snapshot stop 0 240
check "B が古い時は B の stop でなく今の機械の CPU で決める" [ -z "$(LOAD_LINE_CPU=1.0 hook PreToolUse sF o3 "pytest -q")" ]
snapshot under 0 120
check "B が 2 分前なら B の state を信じる" [ -z "$(LOAD_LINE_CPU=99 hook PreToolUse sF o4 "pytest -q")" ]

# --- B か A が無い・壊れている: 何もしない ----------------------------------------------------------------------------
reset
check "B が無ければ何もしない (= 機械の CPU が線の上でも)" [ -z "$(LOAD_LINE_CPU=99 hook PreToolUse sG a1 "pytest -q")" ]
echo '{{{' > "${SNAPSHOT}"
check "壊れた B は無い物として何もしない" [ -z "$(LOAD_LINE_CPU=99 hook PreToolUse sG a2 "pytest -q")" ]
snapshot stop
mv "${MANIFEST}" "${MANIFEST}.off"
check "A が無ければ止めない" [ -z "$(hook PreToolUse sG a3 "pytest -q")" ]
mv "${MANIFEST}.off" "${MANIFEST}"
check "器の根が無ければ何もしない" [ -z "$(env -u AGENT_PLATFORM_ROOT TEST_TIME_NOW="${NOW}" python3 "${HOOK}" <<< '{"hook_event_name":"PreToolUse","session_id":"sG","tool_use_id":"a4","tool_name":"Monitor","tool_input":{"command":"pytest"}}')" ]

# --- 通す口: 命令の頭の LOAD_GATE_ASK=1 で許可の窓、 走ればその会話の 30 分を通す -------------------------------------
reset; snapshot stop
INPUT='{"command":"LOAD_GATE_ASK=1 pytest -q","description":"d"}'
out="$(hook PreToolUse sH k1 "LOAD_GATE_ASK=1 pytest -q")"
check "印の付いた重い流しは許可の窓を出す" [ "$(decision <<< "${out}")" = ask ]
MARK="${AGENT_PLATFORM_ROOT}/state/guard/asks/$(python3 "${BYPASS}" --mark-name sH p1 "${INPUT}")"
check "窓の前に番人の印を残す (= bypass_prompt_gate の名前)" [ -e "${MARK}" ]
check "窓を出した時は C に足さない" [ "$(blocked_count)" = 0 ]
permission="$(jq -cn --argjson input "${INPUT}" '{hook_event_name: "PermissionRequest", permission_mode: "bypassPermissions",
    tool_name: "Bash", session_id: "sH", prompt_id: "p1", tool_input: $input}' | python3 "${BYPASS}")"
check "番人の hook は印の付いた窓を操作者に上げる (= 断らない)" [ -z "${permission}" ]
check "まだ走っていない間は、 同じ会話の次の試験も止まる" [ "$(hook PreToolUse sH k2 "pytest -q" | decision)" = deny ]
hook PostToolUse sH k1 "LOAD_GATE_ASK=1 pytest -q" $((NOW + 60)) > /dev/null
check "走った後は、 同じ会話の試験が線の上でも通る" [ "$(hook PreToolUse sH k3 "pytest -q" $((NOW + 120)) | decision)" != deny ]
snapshot stop 0 $((-(60 + 29 * 60)))
check "29 分後も通る" [ "$(hook PreToolUse sH k4 "make" $((NOW + 60 + 29 * 60)) | decision)" != deny ]
snapshot stop 0 $((-(60 + 30 * 60)))
check "30 分を過ぎると止まる" [ "$(hook PreToolUse sH k5 "make" $((NOW + 60 + 30 * 60)) | decision)" = deny ]
snapshot stop
check "別の会話は通らない" [ "$(hook PreToolUse sI k6 "pytest -q" $((NOW + 120)) | decision)" = deny ]
GATE="${AGENT_PLATFORM_ROOT}/state/platform/load-gate"
printf '%s\nsOld\n' "$((NOW - 31 * 60))" > "${GATE}/asks/left-by-no"
echo "$((NOW - 8 * 86400))" > "${GATE}/passes/sOld"
hook PreToolUse sL k11 "LOAD_GATE_ASK=1 make" > /dev/null
check "窓を出す時に「いいえ」で残った 30 分より古い窓の印を消す" [ ! -e "${GATE}/asks/left-by-no" ]
check "窓を出す時に 7 日より前の許可の印を消す" [ ! -e "${GATE}/passes/sOld" ]
check "消すのは古い印だけ (= 今の許可と今の窓は残る)" bash -c "[ -e '${GATE}/passes/sH' ] && [ -e '${GATE}/asks/k11' ]"
out="$(hook PreToolUse sJ k7 "LOAD_GATE_ASK=1 pytest -q" "${NOW}" Bash "")"
check "prompt の id が無ければ窓を出さずに止める" [ "$(decision <<< "${out}")" = deny ]
out="$(hook PreToolUse sJ k8 "LOAD_GATE_ASK=1 make" "${NOW}" Monitor)"
check "Monitor の道具は窓を出さずに止める" [ "$(decision <<< "${out}")" = deny ]
rm -rf "${RUNNING}"  # 上の会話が流した試験の記録 (= 試験の時間の hook のぶつかり) を外す
hook PreToolUse sK k9 "LOAD_GATE_ASK=1 pytest -q" > /dev/null
hook PostToolUseFailure sK k9 "LOAD_GATE_ASK=1 pytest -q" > /dev/null
check "失敗で終わった時も走った物として通し始める" [ "$(hook PreToolUse sK k10 "pytest -q" | decision)" != deny ]

# --- 許可を子のタブへ渡す: 親が運ぶと決めた子にだけ、 親の許可の残りの時間を渡す -------------------------------------
reset; snapshot stop
# 子のタブとして hook を呼ぶ: <子のタブの id> <親のタブの id> <hook の引数...>
child_hook() { local tab="$1" parent="$2"; shift 2; PWA_SID="${tab}" PWA_PARENT_SID="${parent}" hook "$@"; }
give() { TEST_TIME_NOW="${2:-${NOW}}" python3 "${GIVE}" give "$1"; }
# 負荷の前段が止めたか (= 試験の時間の hook のぶつかりで止まった物は数えない)
load_denied() { local out; out="$(cat)"; [ "$(decision <<< "${out}")" = deny ] && reason <<< "${out}" | grep -q '^\[load\]'; }
TABS="${AGENT_PLATFORM_ROOT}/state/platform/load-gate/passes-tab"
out="$(child_hook ses_c1 ses_tab1 PreToolUse sC1 g1 "pytest -q")"
check "子のタブの止めた文に、 親に渡してもらう命令の 1 行" bash -c "grep -qF '親に \`python3 ${GIVE} give ses_c1\` を頼む' <<< '$(reason <<< "${out}")'"
check "子でないタブの止めた文には渡す命令が出ない" bash -c "! grep -q 'load-pass.py' <<< '$(hook PreToolUse sP g2 "pytest -q" | reason)'"
check "許可の窓の文に、 子のタブへ渡す命令" bash -c "grep -qF '子のタブにも流させる時は \`python3 ${GIVE} give <子のタブの id>\`' <<< '$(hook PreToolUse sP g3 "LOAD_GATE_ASK=1 pytest -q" | reason)'"
give ses_c1 > /dev/null 2> "${T}/err"; code=$?
check "親に許可が無い時の give は 1 で終わり、 子の印を書かない" bash -c "[ ${code} = 1 ] && [ ! -e '${TABS}/ses_c1' ] && grep -q 'LOAD_GATE_ASK=1' '${T}/err'"
hook PostToolUse sP g3 "LOAD_GATE_ASK=1 pytest -q" > /dev/null
check "窓が走ると、 タブの許可を自分で得た物 (= 2 行目が空) として書く" [ "$(cat "${TABS}/ses_tab1")" = "${NOW}.0" ]
given="$(give ses_c1)"; code=$?
check "親が許可を持つ時の give は終わる時刻を 1 行出して 0" bash -c "[ ${code} = 0 ] && grep -q '^渡しました: タブ ses_c1 は .* まで' <<< '${given}'"
check "子の印は親の始まりの時刻と親のタブの id" [ "$(cat "${TABS}/ses_c1")" = "${NOW}.0
ses_tab1" ]
check "親が渡すと子の hook が試験を通す (= 子の会話は窓を出していない)" [ "$(child_hook ses_c1 ses_tab1 PreToolUse sC1 g4 "pytest -q" | decision)" != deny ]
check "渡す印は親の会話でなくタブで効く (= 親のタブの別の会話も通す)" [ "$(hook PreToolUse sP2 g5 "make" | decision)" != deny ]
snapshot stop 0 $((-29 * 60))
check "親の始まりから 29 分の子は通る" [ "$(child_hook ses_c1 ses_tab1 PreToolUse sC1 g6 "make" $((NOW + 29 * 60)) | decision)" != deny ]
snapshot stop 0 $((-30 * 60))
check "親の許可が切れた時刻に子も止まる" load_denied <<< "$(child_hook ses_c1 ses_tab1 PreToolUse sC1 g7 "make" $((NOW + 30 * 60)))"
check "親の許可が切れた後の give は 1 で終わる" bash -c "! TEST_TIME_NOW=$((NOW + 30 * 60)) python3 '${GIVE}' give ses_c2 2> /dev/null && [ ! -e '${TABS}/ses_c2' ]"
snapshot stop
printf '%s\nses_other\n' "${NOW}" > "${TABS}/ses_c3"
check "2 行目が子の親と違う印では子は止まる" load_denied <<< "$(child_hook ses_c3 ses_tab1 PreToolUse sC3 g8 "pytest -q")"
check "渡された印は親の無いタブでは効かない" load_denied <<< "$(PWA_SID=ses_c1 hook PreToolUse sC4 g9 "pytest -q")"
check "タブの id が無い時の give は 1 で終わる" bash -c "! env -u PWA_SID TEST_TIME_NOW=${NOW} python3 '${GIVE}' give ses_c4 2> /dev/null && [ ! -e '${TABS}/ses_c4' ]"
check "器の根が無い時の give は 1 で終わる" bash -c "! env -u AGENT_PLATFORM_ROOT TEST_TIME_NOW=${NOW} python3 '${GIVE}' give ses_c4 2> /dev/null"
check "自分へ渡す give は 1 で終わり、 自分の許可を書き換えない" bash -c "! TEST_TIME_NOW=${NOW} python3 '${GIVE}' give ses_tab1 2> /dev/null && [ \"\$(cat '${TABS}/ses_tab1')\" = '${NOW}.0' ]"
echo "$((NOW - 8 * 86400))" > "${TABS}/ses_old"
PWA_SID=ses_none hook PreToolUse sQ g10 "LOAD_GATE_ASK=1 make" > /dev/null  # 許可の無いタブ (= 窓が出て片付けが走る)
check "窓を出す時に 7 日より前のタブの許可の印を消す" bash -c "[ ! -e '${TABS}/ses_old' ] && [ -e '${TABS}/ses_tab1' ]"

echo "test-load-gate: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
