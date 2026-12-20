#!/bin/bash
# test-e2e-gate.sh - hooks/test_time_gate.py の手元の e2e の関所が、 e2e を打つ命令を条件が揃った時だけ通し、 欠けた条件を名指して止め、
# 記録に 1 行足し、 子のタブが打って止まった時は親へ知らせるか。 作り物の HOME・器の根 (= claim・記録・知らせの本文) と、 偽の `tabs`、
# 生きている claim を持つ偽の process で確かめる。 e2e を打つ段の見分けだけの見本は tests/test-test-time.sh が持つ。
#
#   bash .tooling/tests/test-e2e-gate.sh
set -u
TOOLING="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${TOOLING}/hooks/test_time_gate.py"
T="$(mktemp -d)"
FAKE_PIDS=""
cleanup() {
    local pid
    for pid in ${FAKE_PIDS}; do kill "${pid}" 2> /dev/null; done
    rm -rf "${T}"
}
trap cleanup EXIT
T="$(cd -P "${T}" && pwd)"
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE CI AGENT_CHILD PWA_PARENT_SID TABS_FAIL
PY="$(command -v python3)"
export HOME="${T}/home"
export AGENT_PLATFORM_ROOT="${T}/root"
export PWA_SID="ses_head"
export AGENT_TIER="tiers/AP"
export TABS_LOG="${T}/tabs.log"
export PATH="${T}/bin:${PATH}"
REPO="${T}/repo"
CLAIMS="${AGENT_PLATFORM_ROOT}/state/platform/heavy-claims"
LOG="${AGENT_PLATFORM_ROOT}/state/platform/e2e-gate.jsonl"
mkdir -p "${HOME}" "${CLAIMS}" "${REPO}" "${T}/bin" "${T}/pybin"
ln -s "${PY}" "${T}/pybin/python3"
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# 偽の tabs: 引数と本文の file の中身を TABS_LOG に書く。 TABS_FAIL が立っていれば失敗で終わる
cat > "${T}/bin/tabs" << 'EOF'
#!/bin/bash
{ echo "ARGS: $*"; cat "$3"; } > "${TABS_LOG}"
[ -z "${TABS_FAIL:-}" ]
EOF
chmod +x "${T}/bin/tabs"

# hook を 1 回呼ぶ: <命令> [道具] [event]。 XENV (= `名前=値` を空白でつないだ物) をその呼びだけの環境に足す。 出力は ${T}/out
XENV=""
hook() {
    jq -cn --arg c "$1" --arg tool "${2:-Bash}" --arg e "${3:-PreToolUse}" --arg cwd "${REPO}" \
        '{hook_event_name: $e, session_id: "s1", tool_use_id: "t1", tool_name: $tool, cwd: $cwd, transcript_path: "",
          tool_input: {command: $c}, tool_response: {stdout: "", stderr: ""}}' \
        | env ${XENV} TEST_TIME_NOW=1800000000 "${PY}" "${HOOK}" > "${T}/out"
}
denied() { grep -q '"permissionDecision": "deny"' "${T}/out"; }
silent() { [ ! -s "${T}/out" ]; }
mentions() { grep -q -- "$1" "${T}/out"; }
lacks() { ! grep -q -- "$1" "${T}/out"; }
equals() { [ "$1" = "$2" ]; }
reset() { rm -rf "${LOG}" "${TABS_LOG}" "${CLAIMS}"/*.json "${AGENT_PLATFORM_ROOT}/state/platform/e2e-gate-notices"; XENV=""; }
row_count() { if [ -f "${LOG}" ]; then wc -l < "${LOG}" | tr -d ' '; else echo 0; fi; }
last_row() { tail -n 1 "${LOG}" | jq -r "$1"; }
wait_for_tabs() { local n=0; while [ ! -s "${TABS_LOG}" ] && [ "${n}" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done; [ -s "${TABS_LOG}" ]; }
tabs_stays_silent() { sleep 1; [ ! -e "${TABS_LOG}" ]; }
tabs_log_has() { grep -q -- "$1" "${TABS_LOG}"; }

# 生きている process を claim にする: <名前> <命令...> を走らせ、 その pid を `command_pid` に持つ claim を書く (= claim の持ち主の pid も同じ)。
# 持ち主の pid を変える時は OWNER_PID に入れる。 走らせた pid は FAKE_PIDS に残して終わりに止める
OWNER_PID=""
claim_live() { # <名前> <命令...>
    local name="$1" pid
    shift
    "$@" > /dev/null 2>&1 &
    pid=$!
    FAKE_PIDS="${FAKE_PIDS} ${pid}"
    printf '{"pid": %s, "parallel": 1, "started": "x", "cwd": "/w", "label": "%s", "sid": "ses_other", "command_pid": %s}\n' \
        "${OWNER_PID:-${pid}}" "${name}" "${pid}" > "${CLAIMS}/${OWNER_PID:-${pid}}.json"
}
printf 'sleep 300\n' > "${T}/e2e-sleeper.sh"
printf '#!/bin/bash\nsleep 300\n' > "${T}/fake-playwright-run.sh"
# python でなく bash で立てる (= macOS の python は本体を起動し直し、 命令行から link の名が消える)
ln -s /bin/bash "${T}/bin/pnpm"

PROJECT_WORKERS="--project=chromium --workers=1"

# --- 止める: e2e を打つ全部の形 (= 包みも project も workers も無い) ---------------------------------------------------
for command in "npx playwright test" "pnpm exec playwright test" "pnpm dlx playwright test" "yarn playwright test" "bunx playwright test" \
    "node_modules/.bin/playwright test" "pnpm e2e" "pnpm run e2e" "pnpm test:e2e" "npm run e2e" "npm run test:e2e" "yarn e2e" "task e2e" \
    "task test:e2e" "make e2e" "pnpm -C web e2e" "pnpm --filter web e2e" "env CI_X=1 nice -n 5 timeout 99 pnpm e2e" "bash -c 'pnpm e2e'"; do
    reset
    hook "${command}"
    check "止める: ${command}" denied
    check "欠けた条件を名指す (包み): ${command}" mentions 'heavy-run の包み'
    check "欠けた条件を名指す (project): ${command}" mentions '--project がちょうど 1 つでない'
    check "欠けた条件を名指す (workers): ${command}" mentions '--workers (-j) が明示の 1 でない'
done
reset
hook "pnpm e2e"
check "止める文は版を切る時の CI と、 手元の例外 (頭のタブの 1 本) と、 子は打たない事を言う" mentions 'main 向けの PR'
check "止める文は頭のタブの 1 本の形を言う" mentions '頭のタブが当たる 1 本だけ (heavy-run・--project 1 つ・--workers 1・機械で 1 本)'
check "止める文は子と画面の確かめの手を言う" mentions '子は打たない。 画面の確かめは画面なしの Chrome で絵を 1 枚 (skill browser-use)'
check "止める文は版を切る時の 1 回の通し方を言う" mentions 'FULL_RUN_REASON=release heavy-run … --workers 1 で通る'

# --- 止める: 条件が 1 つずつ欠ける ------------------------------------------------------------------------------------
reset
XENV="AGENT_CHILD=1"
hook "heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}"
check "子のタブが打つと、 ほかの条件が揃っていても止める" denied
check "子のタブの条件を名指す" mentions '打ったタブが子のタブ'
reset
hook "pnpm e2e ${PROJECT_WORKERS}"
check "heavy-run の包みが無いと止める" denied
check "包みの条件を名指す" mentions 'heavy-run の包み'
check "揃っている project の条件は名指さない" lacks '--project がちょうど'
check "揃っている workers の条件は名指さない" lacks '--workers (-j) が'
for flags in "--workers=1" "--project=a --project=b --workers=1" "--project a b --workers 1" "--project --workers=1"; do
    reset
    hook "heavy-run --label e -- pnpm e2e ${flags}"
    check "--project が 1 つでないと止める: ${flags}" denied
    check "--project の条件を名指す: ${flags}" mentions '--project がちょうど 1 つでない'
done
for flags in "--project=chromium" "--project=chromium --workers=2" "--project=chromium --workers 4" "--project=chromium -j 2" "--project=chromium --workers=50%" \
    "--project=chromium --workers=1 --workers=3"; do
    reset
    hook "heavy-run --label e -- pnpm e2e ${flags}"
    check "--workers が明示の 1 でないと止める: ${flags}" denied
    check "--workers の条件を名指す: ${flags}" mentions '--workers (-j) が明示の 1 でない'
done
reset
hook "pnpm e2e --project=a --workers=1 && heavy-run --label e -- pnpm e2e --project=b --workers=1"
check "1 つの命令に e2e が 2 本在ると止める" denied
check "2 本の条件を名指す" mentions '1 つの命令に e2e が 2 本'
reset
claim_live playwright bash "${T}/fake-playwright-run.sh"
hook "heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}"
check "機械で playwright が走っていると止める" denied
check "走っている e2e の条件を名指す" mentions '機械で e2e が 1 本走っている'
reset
claim_live e2e-run "${T}/bin/pnpm" "${T}/e2e-sleeper.sh"
hook "heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}"
check "命令行に playwright が無くても、 e2e を打つ命令なら走っている e2e に数える" denied

# --- 通す: 全部満たす形 ------------------------------------------------------------------------------------------------
for command in "heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}" "heavy-run --label e -- pnpm e2e --project chromium -j 1" \
    "heavy-run --label e -- npx playwright test --project=webkit --workers 1" "heavy-run --label e -- pnpm -C web e2e --project=x -j1" \
    "FOO=1 nice heavy-run --label e -- bash -c 'pnpm test:e2e -- --project=x --workers=1'" \
    "python3 .tooling/runners/heavy_run.py --label e -- task e2e -- --project=x --workers=1" \
    "cd web && heavy-run --label e -- yarn e2e --project=x --workers=1 2>&1 | tail -3"; do
    reset
    hook "${command}"
    check "通す: ${command}" silent
    check "通した行を記録する: ${command}" equals "$(row_count)" 1
done
reset
claim_live other-run "${PY}" -c 'import time; time.sleep(300)'
printf '{"pid": 999999, "command_pid": 999998}\n' > "${CLAIMS}/999999.json"
printf 'not json\n' > "${CLAIMS}/bad.json"
hook "heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}"
check "e2e でない命令の claim と、 居ない process と、 読めない claim は数えず、 通す" silent
reset
"${PY}" -c 'import os; print(os.getpid())' > "${T}/dead-pid"
OWNER_PID="$(cat "${T}/dead-pid")"
claim_live playwright bash "${T}/fake-playwright-run.sh"
OWNER_PID=""
hook "heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}"
check "claim の持ち主 (pid) が居ない物は、 命令が走っていても数えず、 通す" silent
reset
XENV="CI=1"
hook "pnpm e2e"
check "CI の環境変数が在る時は判定せず通す" silent
check "CI では記録も足さない" equals "$(row_count)" 0
for command in "grep e2e foo" "cat e2e.spec.ts" "gh run view 5 --log | grep e2e" "git log --oneline e2e" "echo pnpm e2e" "git commit -m 'pnpm e2e'" "pnpm test" \
    "npx playwright install" "task build" "ls"; do
    reset
    hook "${command}"
    check "e2e を走らせない命令は通す: ${command}" silent
    check "e2e を走らせない命令は記録しない: ${command}" equals "$(row_count)" 0
done
reset
hook "pnpm e2e" Bash PostToolUse
check "PostToolUse では何も言わない" silent

# --- 版を切る時の 1 回 (FULL_RUN_REASON=release) -------------------------------------------------------------------------
for command in "FULL_RUN_REASON=release heavy-run --label e -- pnpm e2e --workers=1" \
    "FULL_RUN_REASON=release heavy-run --label e -- pnpm e2e --project=a --project=b --workers=1" \
    "FULL_RUN_REASON=release heavy-run --label e -- npx playwright test --workers 1" "FULL_RUN_REASON=release heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}"; do
    reset
    hook "${command}"
    check "版を切る時の 1 回は --project の数を問わず通す: ${command}" silent
    check "版を切る時の 1 回も記録する: ${command}" equals "$(row_count)" 1
done
for command in "FULL_RUN_REASON=release pnpm e2e --workers=1" "FULL_RUN_REASON=release heavy-run --label e -- pnpm e2e" \
    "FULL_RUN_REASON=release heavy-run --label e -- pnpm e2e --workers=2" "FULL_RUN_REASON=night heavy-run --label e -- pnpm e2e --workers=1" \
    "FULL_RUN_REASON=operator heavy-run --label e -- pnpm e2e --workers=1" "echo 'FULL_RUN_REASON=release' && heavy-run --label e -- pnpm e2e --workers=1"; do
    reset
    hook "${command}"
    check "版を切る時の 1 回でも、 ほかの条件が欠ければ止める (release 以外の理由と引用の中の印は道にならない): ${command}" denied
done
reset
XENV="AGENT_CHILD=1"
hook "FULL_RUN_REASON=release heavy-run --label e -- pnpm e2e --workers=1"
check "子のタブは release の印を付けても止める" denied
check "release の印でも子の条件を名指す" mentions '打ったタブが子のタブ'
reset
claim_live playwright bash "${T}/fake-playwright-run.sh"
hook "FULL_RUN_REASON=release heavy-run --label e -- pnpm e2e --workers=1"
check "release の印でも、 機械で e2e が走っていれば止める" denied

# --- Monitor にも同じ関所 ------------------------------------------------------------------------------------------------
reset
hook "pnpm e2e" Monitor
check "Monitor が走らせる e2e も止める" denied
reset
hook "heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}" Monitor
check "Monitor でも条件が揃えば通す" silent
reset
hook "tail -f log" Monitor
check "Monitor の e2e でない命令は通す" silent

# --- 記録の行 ---------------------------------------------------------------------------------------------------------
reset
hook "pnpm e2e --project=chromium"
check "止めた行は 1 本足される" equals "$(row_count)" 1
check "止めた行は verdict が blocked" equals "$(last_row .verdict)" blocked
check "止めた行は欠けた条件 (包みと workers) の一覧を持つ" equals "$(last_row '.missing | length')" 2
check "止めた行は打ったタブ・段・cwd・命令を持つ" equals "$(last_row '[.sid, .tier, .cwd, .command] | join("|")')" "ses_head|tiers/AP|${REPO}|pnpm e2e --project=chromium"
check "止めた行の親は空" equals "$(last_row .parent)" ""
check "止めた行は時刻を持つ" bash -c "tail -n 1 '${LOG}' | jq -r .at | grep -q '^2027-01-1'"
hook "heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}"
check "通した行も足される" equals "$(row_count)" 2
check "通した行は verdict が allowed" equals "$(last_row .verdict)" allowed
check "通した行の欠けた条件は空" equals "$(last_row '.missing | length')" 0
reset
hook "pnpm e2e -- $(printf 'a%.0s' $(seq 1 400))"
check "命令は頭の 300 字だけ記録する" equals "$(last_row '.command | length')" 300
reset
mkdir -p "${LOG}"
hook "pnpm e2e"
check "記録が書けなくても、 止める判定は変わらない" denied
rm -rf "${LOG}"

# --- 親への知らせ -----------------------------------------------------------------------------------------------------
reset
XENV="AGENT_CHILD=1 PWA_SID=ses_kid PWA_PARENT_SID=ses_parent"
hook "pnpm e2e ${PROJECT_WORKERS}"
check "子のタブが止められると、 親へ tabs send を打つ" wait_for_tabs
check "知らせは親の id・本文の file・--no-work で打つ" bash -c "grep -q '^ARGS: send ses_parent .* --no-work\$' '${TABS_LOG}'"
check "知らせの本文は子の id・cwd・命令を言う" tabs_log_has "子 ses_kid の手元の e2e を関所で止めた: ${REPO} で \`pnpm e2e ${PROJECT_WORKERS}\`"
check "知らせの本文は欠けた条件を言う" tabs_log_has '欠けた条件: 打ったタブが子のタブ'
check "知らせの本文は子に打たせない事を言う" tabs_log_has '子に e2e を打たせない (CI に任せる)'
check "止めた行は親と子の id を持つ" equals "$(last_row '[.sid, .parent] | join("|")')" "ses_kid|ses_parent"
reset
XENV="PWA_SID=ses_head"
hook "pnpm e2e"
check "子でないタブ (親の id が無い) も止める" denied
check "子でないタブが止められても、 知らせは打たない" tabs_stays_silent
reset
XENV="PWA_PARENT_SID=ses_parent"
hook "heavy-run --label e -- pnpm e2e ${PROJECT_WORKERS}"
check "通した時は親へ知らせない" tabs_stays_silent
reset
XENV="AGENT_CHILD=1 PWA_PARENT_SID=ses_parent TABS_FAIL=1"
hook "pnpm e2e"
check "tabs が失敗しても、 止める判定は変わらない" denied
reset
XENV="AGENT_CHILD=1 PWA_PARENT_SID=ses_parent PATH=${T}/pybin:/usr/bin:/bin"
hook "pnpm e2e"
check "tabs が無くても、 止める判定は変わらない" denied
reset
XENV="AGENT_CHILD=1 PWA_PARENT_SID=ses_parent"
hook "FULL_RUN_REASON=release heavy-run --label e -- pnpm e2e --workers=1"
check "子が release の印で打って止まった時も、 親へ知らせる" wait_for_tabs

echo "test-e2e-gate: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
