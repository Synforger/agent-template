#!/bin/bash
# test-merge-full-run.sh - merge_full_run.py は、 merge の記録を 1 行書き、 private の repo の merge の commit を一時の worktree で
# 全部流して、 結果と前の緑からの PR を 1 行書く。 同じ木の結果が在る commit は流さない。 作り物の repo・作り物の task・temp に向けた器の根で通す (= 本物の state に書かない)。
# FAIL 1 行ずつ。
#
#   bash .tooling/tests/test-merge-full-run.sh
set -u
RUN="$(cd "$(dirname "$0")/.." && pwd)/work/merge_full_run.py"
WORK="$(cd -P "$(mktemp -d)" && pwd)"
# 止める試験で作り物の task が残した process (= 直しの前の版では残る) は、 自分で書いた pid の file から止める
stop_stragglers() {
    local pid
    [ -f "${WORK}/task.pids" ] || return 0
    while read -r pid; do kill -KILL "${pid}" 2>/dev/null; done < "${WORK}/task.pids"
    return 0
}
trap 'stop_stragglers; rm -rf "${WORK}"' EXIT
fails=0
cases=0
check() {   # check <名前> <条件の終了コード>
    cases=$((cases + 1))
    [ "$2" -eq 0 ] || { echo "FAIL $1"; fails=$((fails + 1)); }
}

export GIT_CONFIG_GLOBAL="${WORK}/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "${GIT_CONFIG_GLOBAL}"
export AGENT_PLATFORM_ROOT="${WORK}/platform"
STATE="${AGENT_PLATFORM_ROOT}/state/ci-runs"
git init -q "${WORK}/repo"
git -C "${WORK}/repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m one
COMMIT="$(git -C "${WORK}/repo" rev-parse HEAD)"

# 作り物の task: `--list-all` には一覧を答え (FAKE_NO_CI で ci を外し、 FAKE_NO_TASKFILE で読めない時の 100)、
# ほかはどこで・どの選びで・何を流したかを書き、 FAKE_TASK_SLEEP の秒だけ `sleep` の子を持って待ち (= 自分と子の pid を
# FAKE_TASK_PIDS に書く)、 FAKE_TASK_EXIT の終了コードで返る
cat > "${WORK}/task" <<'TASK'
#!/bin/bash
if [ "$1" = "--list-all" ]; then
    [ -n "${FAKE_NO_TASKFILE:-}" ] && { echo "task: No Taskfile found" >&2; exit 100; }
    echo "task: Available tasks for this project:"
    [ -n "${FAKE_NO_CI:-}" ] || echo "* ci:            "
    echo "* ci:linux:      the linux bundle"
    exit 0
fi
echo "${PWD} ${TEST_SELECT:-} $*" >> "${FAKE_TASK_LOG}"
if [ -n "${FAKE_TASK_SLEEP:-}" ]; then
    echo "$$" >> "${FAKE_TASK_PIDS}"
    sleep "${FAKE_TASK_SLEEP}" &
    echo "$!" >> "${FAKE_TASK_PIDS}"
    wait
fi
exit "${FAKE_TASK_EXIT:-0}"
TASK
chmod +x "${WORK}/task"
export MERGE_FULL_RUN_TASK="${WORK}/task" FAKE_TASK_LOG="${WORK}/task.log" FAKE_TASK_PIDS="${WORK}/task.pids"
# 流す元は pr-land が渡す形 (= 打った worktree を merge の後に消しても残る、 repo の共通の .git)
git -C "${WORK}/repo" worktree add -q "${WORK}/landed-from" -b topic
CLONE="$(git -C "${WORK}/landed-from" rev-parse --path-format=absolute --git-common-dir)"
git -C "${WORK}/repo" worktree remove "${WORK}/landed-from"
# 同じ commit を何度も流す検査は、 前の行の木を消してから流す (= 同じ木の関所は下の専用の節で当てる)
forget_trees() {
    [ -f "${STATE}/merge-runs.jsonl" ] || return 0
    sed 's/"tree": "[0-9a-f]*", //' "${STATE}/merge-runs.jsonl" > "${WORK}/forgot" && cp "${WORK}/forgot" "${STATE}/merge-runs.jsonl"
}
full_run() { forget_trees; python3 "${RUN}" run --repo o/r --commit "${COMMIT}" --clone "${CLONE}" >/dev/null 2>&1; }
last_run() { tail -n 1 "${STATE}/merge-runs.jsonl"; }
field() { python3 -c 'import json, sys; print(json.dumps(json.loads(sys.argv[1]).get(sys.argv[2])))' "$1" "$2"; }

# --- 前の緑からの PR: 緑の流しの commit を merge した後の PR だけを、 merge した順に並べる ---
mkdir -p "${STATE}"
{
    echo '{"ts":"2026-12-01T00:00:00Z","repo":"o/r","pr":1,"checks_wait_sec":5,"push_to_merge_sec":60,"merge_commit":"aaa"}'
    echo '{"ts":"2026-12-02T00:00:00Z","repo":"o/r","pr":2,"checks_wait_sec":5,"push_to_merge_sec":60,"merge_commit":"bbb"}'
    echo '{"ts":"2026-12-02T01:00:00Z","repo":"x/other","pr":9,"checks_wait_sec":5,"push_to_merge_sec":60,"merge_commit":"zzz"}'
    echo '{"ts":"2026-12-03T00:00:00Z","repo":"o/r","pr":3,"checks_wait_sec":5,"push_to_merge_sec":60,"merge_commit":"ccc"}'
    echo "{\"ts\":\"2026-12-04T00:00:00Z\",\"repo\":\"o/r\",\"pr\":4,\"checks_wait_sec\":5,\"push_to_merge_sec\":60,\"merge_commit\":\"${COMMIT}\"}"
} > "${STATE}/pr-land.jsonl"
{
    echo '{"ts":"2026-12-01T00:10:00Z","repo":"o/r","commit":"aaa","result":"green","seconds":60,"prs_since_green":[1]}'
    echo '{"ts":"2026-12-02T00:10:00Z","repo":"o/r","commit":"bbb","result":"red","seconds":60,"prs_since_green":[2]}'
    echo 'not json'
} > "${STATE}/merge-runs.jsonl"
full_run; code=$?
line="$(last_run)"
check "緑の流しは green で 1 行書く (exit ${code}): ${line}" "$([ "${code}" -eq 0 ] && [ "$(field "${line}" result)" = '"green"' ] && [ "$(field "${line}" repo)" = '"o/r"' ] && [ "$(field "${line}" commit)" = "\"${COMMIT}\"" ]; echo $?)"
check "前の緑 (aaa = #1) の後から自分の merge (#4) までの PR を並べ、 別の repo は入れない:${line}" "$([ "$(field "${line}" prs_since_green)" = '[2, 3, 4]' ]; echo $?)"
check "秒と時刻を書く: ${line}" "$([[ "$(field "${line}" seconds)" =~ ^[0-9]+$ ]] && [[ "$(field "${line}" ts)" =~ ^\"20[0-9-]+T[0-9:]+Z\"$ ]]; echo $?)"
ran="$(tail -n 1 "${FAKE_TASK_LOG}")"
check "TEST_SELECT=all で task -x ci を流す (中の終了コードを返させる): ${ran}" "$([[ "${ran}" == *" all -x ci" ]]; echo $?)"
tree="${ran%% *}"
check "流した folder は repo の .git の外で、 終わったら消えている: ${tree}" "$([[ "${tree}" != "${WORK}/repo"* ]] && [ ! -e "${tree}" ] && [ "$(git -C "${WORK}/repo" worktree list | wc -l | tr -d ' ')" = 1 ]; echo $?)"
check "出した worktree は merge の commit だった" "$(grep -q "^${tree} " "${FAKE_TASK_LOG}"; echo $?)"

# --- 赤の流し: red、 次の流しの前の緑はまだ aaa ---
FAKE_TASK_EXIT=1 full_run
line="$(last_run)"
check "task ci が落ちたら red で、 理由は書かない: ${line}" "$([ "$(field "${line}" result)" = '"red"' ] && [ "$(field "${line}" reason)" = null ]; echo $?)"

# --- 流せなかった (= ci が 77): 赤でなく unknown と理由 ---
FAKE_TASK_EXIT=77 full_run
line="$(last_run)"
check "ci の終了コード 77 は unknown と理由: ${line}" "$([ "$(field "${line}" result)" = '"unknown"' ] && [[ "$(field "${line}" reason)" == *"exited 77"* ]]; echo $?)"
FAKE_TASK_EXIT=78 full_run
check "77 以外の 0 でない数は red: $(last_run)" "$([ "$(field "$(last_run)" result)" = '"red"' ]; echo $?)"

# --- ci の task が無い・Taskfile が読めない: 流さずに unknown、 理由が ci を足すよう案内する ---
: > "${FAKE_TASK_LOG}"
FAKE_NO_CI=1 full_run
line="$(last_run)"
check "ci の task が無ければ流さずに unknown と案内: ${line}" "$([ "$(field "${line}" result)" = '"unknown"' ] && [[ "$(field "${line}" reason)" == *"no ci task"*"add a \`ci\` task"* ]] && [ ! -s "${FAKE_TASK_LOG}" ]; echo $?)"
FAKE_NO_TASKFILE=1 full_run
line="$(last_run)"
check "Taskfile が読めなければ unknown と案内: ${line}" "$([ "$(field "${line}" result)" = '"unknown"' ] && [[ "$(field "${line}" reason)" == *"no readable Taskfile"* ]]; echo $?)"

# --- 流せない (= task が無い・commit が無い): unknown ---
MERGE_FULL_RUN_TASK="${WORK}/no-such-task" full_run
check "task を起動できなければ unknown: $(last_run)" "$([ "$(field "$(last_run)" result)" = '"unknown"' ]; echo $?)"
out="$(python3 "${RUN}" run --repo o/r --commit 0123456789012345678901234567890123456789 --clone "${CLONE}" 2>&1)"
check "commit を出せなければ unknown と理由: $(last_run)" "$([ "$(field "$(last_run)" result)" = '"unknown"' ] && [[ "$(field "$(last_run)" reason)" == *"could not check out"* ]]; echo $?)"
check "commit の有無の当ては log に fatal の行を残さない: ${out}" "$([[ "${out}" != *"Not a valid object name"* ]]; echo $?)"

# --- 負荷の線: 器の状態の file (B) と設定の file (A) を置き、 線の上では待ち、 上限を過ぎたら流さない ---
LOAD_SNAPSHOT="${AGENT_PLATFORM_ROOT}/state/platform/load-line.json"
mkdir -p "${AGENT_PLATFORM_ROOT}/manifest" "${AGENT_PLATFORM_ROOT}/state/platform"
printf '[line]\ntab_ratio = 0.75\ntab_exit_ratio = 0.6\n[hook]\nstale_minutes = 3\n' > "${AGENT_PLATFORM_ROOT}/manifest/load-line.toml"
load_state() {   # load_state <state> [B の時刻の何秒前]
    python3 -c 'import json, sys, time
from datetime import datetime
at = datetime.fromtimestamp(time.time() - float(sys.argv[2])).astimezone().isoformat(timespec="seconds")
json.dump({"at": at, "cores": 8, "load1": 1.0, "state": sys.argv[1]}, open(sys.argv[3], "w"))' "$1" "${2:-0}" "${LOAD_SNAPSHOT}"
}
runs_count() { wc -l < "${STATE}/merge-runs.jsonl" | tr -d ' '; }

load_state stop; : > "${FAKE_TASK_LOG}"; forget_trees
out="$(MERGE_FULL_RUN_WAIT_SEC=2 MERGE_FULL_RUN_POLL_SEC=1 python3 "${RUN}" run --repo o/r --commit "${COMMIT}" --clone "${CLONE}" 2>&1)"
line="$(last_run)"
check "(a) 線の上のまま上限を過ぎたら流さず、 unknown と線の理由: ${line}" "$([ "$(field "${line}" result)" = '"unknown"' ] && [[ "$(field "${line}" reason)" == '"the machine stayed over its load line for '*'s"' ]] && [ ! -s "${FAKE_TASK_LOG}" ]; echo $?)"
check "(a) 流さなかった理由を log にも 1 行出す: ${out}" "$([[ "${out}" == *"merge-full-run: not run: the machine stayed over its load line for "* ]]; echo $?)"
load_state stop 600; : > "${FAKE_TASK_LOG}"
LOAD_LINE_CPU=100 MERGE_FULL_RUN_WAIT_SEC=0 full_run
check "(a) B が古ければ今の機械の CPU で決め、 線の上なら流さない: $(last_run)" "$([[ "$(field "$(last_run)" reason)" == *"stayed over its load line"* ]] && [ ! -s "${FAKE_TASK_LOG}" ]; echo $?)"

load_state under; : > "${FAKE_TASK_LOG}"
MERGE_FULL_RUN_WAIT_SEC=0 full_run
check "(b) 線の下なら今までどおり流して green: $(last_run)" "$([ "$(field "$(last_run)" result)" = '"green"' ] && [ -s "${FAKE_TASK_LOG}" ]; echo $?)"
load_state stop 600; : > "${FAKE_TASK_LOG}"
LOAD_LINE_CPU=0.5 MERGE_FULL_RUN_WAIT_SEC=0 full_run
check "(b) B が古く今の機械の CPU が線の下なら流す: $(last_run)" "$([ "$(field "$(last_run)" result)" = '"green"' ] && [ -s "${FAKE_TASK_LOG}" ]; echo $?)"

# --- 機械で 1 本ずつ: 別の process が lock を持つ間は始まらず、 離した後に始まる ---
load_state under; : > "${FAKE_TASK_LOG}"
python3 -c 'import fcntl, os, sys, time
handle = open(sys.argv[1], "a")
fcntl.flock(handle, fcntl.LOCK_EX)
open(sys.argv[2], "w").close()
while not os.path.exists(sys.argv[3]):
    time.sleep(0.05)' "${STATE}/merge-full-run.lock" "${WORK}/held" "${WORK}/release" &
holder=$!
for _ in $(seq 1 100); do [ -e "${WORK}/held" ] && break; sleep 0.05; done
before="$(runs_count)"
full_run &
waiting=$!
sleep 1.5
check "(d) 別の process が lock を持つ間は始まらない" "$([ ! -s "${FAKE_TASK_LOG}" ] && [ "$(runs_count)" = "${before}" ] && kill -0 "${waiting}" 2>/dev/null; echo $?)"
touch "${WORK}/release"; wait "${holder}"; wait "${waiting}"
check "(d) lock を離した後に始まり、 結果を 1 行書く: $(last_run)" "$([ -s "${FAKE_TASK_LOG}" ] && [ "$(runs_count)" = "$((before + 1))" ] && [ "$(field "$(last_run)" result)" = '"green"' ]; echo $?)"

# --- 止められた時の片付け: 流している最中の run に SIGTERM・SIGHUP を送る (= run だけに送り、 task の process group には送らない) ---
alive() { kill -0 "$1" 2>/dev/null; }
leftover_count() { git -C "${WORK}/repo" worktree list | grep -c 'merge-full-run-'; }
temp_folders() { find "${WORK}/tmp" -mindepth 1 -maxdepth 1 -name 'merge-full-run-*' | wc -l | tr -d ' '; }
pid_count() { [ -f "${FAKE_TASK_PIDS}" ] && wc -l < "${FAKE_TASK_PIDS}" | tr -d ' ' || echo 0; }
stop_run_with() {   # stop_run_with <signal の名前>: 流しの最中に送り、 終了コードを code に、 task の pid を task_pids に残す (pid の file は追記だけ)
    local waited pid known
    : > "${FAKE_TASK_LOG}"; forget_trees; known="$(pid_count)"
    FAKE_TASK_SLEEP=60 TMPDIR="${WORK}/tmp" python3 "${RUN}" run --repo o/r --commit "${COMMIT}" --clone "${CLONE}" >"${WORK}/stopped.log" 2>&1 &
    pid=$!
    for waited in $(seq 1 100); do [ "$(pid_count)" -ge "$((known + 2))" ] && break; sleep 0.1; done
    task_pids="$(tail -n +"$((known + 1))" "${FAKE_TASK_PIDS}" | tr '\n' ' ')"
    kill -s "$1" "${pid}"
    wait "${pid}"; code=$?
}
mkdir -p "${WORK}/tmp"
for name in TERM HUP; do
    before="$(runs_count)"
    stop_run_with "${name}"
    line="$(last_run)"
    check "(g) SIG${name} で止めると worktree も temp folder も残らない (exit ${code}): $(git -C "${WORK}/repo" worktree list | tr '\n' ' ')" "$([ "$(leftover_count)" = 0 ] && [ "$(temp_folders)" = 0 ]; echo $?)"
    check "(g) SIG${name} で止めると unknown の行を 1 行足し、 理由は signal の名前 (exit ${code}): ${line}" "$([ "$(runs_count)" = "$((before + 1))" ] && [ "$(field "${line}" result)" = '"unknown"' ] && [ "$(field "${line}" reason)" = "\"stopped by signal SIG${name}\"" ] && [ "$(field "${line}" tree)" != null ]; echo $?)"
    check "(g) SIG${name} で止めた log に理由の 1 行を出し、 終了コードは 128 + signal の番号 (exit ${code}): $(tail -n 2 "${WORK}/stopped.log" | head -n 1)" "$([ "${code}" = "$([ "${name}" = TERM ] && echo 143 || echo 129)" ] && grep -q "^merge-full-run: not run: stopped by signal SIG${name}$" "${WORK}/stopped.log"; echo $?)"
    survivors=0; for pid in ${task_pids}; do alive "${pid}" && survivors=$((survivors + 1)); done
    check "(g) SIG${name} で止めると流していた task と子の process が残らない (pid ${task_pids}: 残り ${survivors})" "$([ -n "${task_pids}" ] && [ "${survivors}" = 0 ]; echo $?)"
done
known="$(pid_count)"; forget_trees
FAKE_TASK_SLEEP=60 TMPDIR="${WORK}/tmp" python3 "${RUN}" run --repo o/r --commit "${COMMIT}" --clone "${CLONE}" >/dev/null 2>&1 &
pid=$!
for _ in $(seq 1 100); do [ "$(pid_count)" -ge "$((known + 2))" ] && break; sleep 0.1; done
kill -TERM "${pid}"; kill -TERM "${pid}"; wait "${pid}"; code=$?
check "(g) 2 本目の signal は受け流して、 片付けを最後まで通す (exit ${code}): $(last_run)" "$([ "${code}" = 143 ] && [ "$(leftover_count)" = 0 ] && [ "$(temp_folders)" = 0 ] && [[ "$(field "$(last_run)" reason)" == *"stopped by signal"* ]]; echo $?)"
# task が同じ SIGTERM で先に終わり、 未回収の先頭だけが残った group (= macOS の killpg は EPERM) を止めても例外にならない。
# 例外になると RunStopped が OSError に置き換わり、 行の理由が「could not run task: Operation not permitted」になる
exited="$(python3 "$(dirname "${RUN}")/../tests/helpers/stop_exited_group.py" 2>&1)"
check "(g) 先頭が終わって未回収の group も止める処理を通す: ${exited}" "$([ "${exited}" = "exit 143" ]; echo $?)"

# --- 前の回の残り: 止められなかった回 (SIGKILL・電源断) の worktree が 2 本在っても、 枠を取った run が消して流す ---
mkdir -p "${WORK}/tmp/merge-full-run-aaa" "${WORK}/tmp/merge-full-run-bbb"
git -C "${WORK}/repo" worktree add -q --detach "${WORK}/tmp/merge-full-run-aaa/tree" "${COMMIT}"
git -C "${WORK}/repo" worktree add -q --detach "${WORK}/tmp/merge-full-run-bbb/tree" "${COMMIT}"
git -C "${WORK}/repo" worktree add -q --detach "${WORK}/kept-tree" "${COMMIT}"
before="$(leftover_count)"; : > "${FAKE_TASK_LOG}"; forget_trees
out="$(TMPDIR="${WORK}/tmp" python3 "${RUN}" run --repo o/r --commit "${COMMIT}" --clone "${CLONE}" 2>&1)"
check "(h) 前の回の残りの worktree が 2 本在る (${before})" "$([ "${before}" = 2 ]; echo $?)"
check "(h) 枠を取った run が残りを全部消し、 temp folder も残さない: $(git -C "${WORK}/repo" worktree list | tr '\n' ' ')" "$([ "$(leftover_count)" = 0 ] && [ "$(temp_folders)" = 0 ]; echo $?)"
check "(h) 消した数を出力に 1 行出す: ${out}" "$([[ "${out}" == *"merge-full-run: removed 2 leftover worktree(s) of earlier runs"* ]]; echo $?)"
check "(h) 残りを消した後で流しが進み green: $(last_run)" "$([ "$(field "$(last_run)" result)" = '"green"' ] && [ -s "${FAKE_TASK_LOG}" ]; echo $?)"
check "(h) path に印の無い worktree と主の worktree は消さない" "$([ -d "${WORK}/kept-tree" ] && [ -d "${WORK}/repo" ] && [ "$(git -C "${WORK}/repo" worktree list | wc -l | tr -d ' ')" = 2 ]; echo $?)"
git -C "${WORK}/repo" worktree remove --force "${WORK}/kept-tree"
forget_trees
out="$(TMPDIR="${WORK}/tmp" python3 "${RUN}" run --repo o/r --commit "${COMMIT}" --clone "${CLONE}" 2>&1)"
check "(h) 残りが無ければ 0 本と出す: ${out}" "$([[ "${out}" == *"merge-full-run: removed 0 leftover worktree(s) of earlier runs"* ]]; echo $?)"

# --- 古い merge は飛ばす: 同じ repo の新しい merge の流しが、 この commit の変更も確かめる ---
echo '{"ts":"2026-12-05T00:00:00Z","repo":"x/other","pr":6,"checks_wait_sec":5,"push_to_merge_sec":60,"merge_commit":"ddd"}' >> "${STATE}/pr-land.jsonl"
: > "${FAKE_TASK_LOG}"
full_run
check "(c) 別の repo の新しい merge では飛ばさない: $(last_run)" "$([ "$(field "$(last_run)" result)" = '"green"' ] && [ -s "${FAKE_TASK_LOG}" ]; echo $?)"
echo '{"ts":"2026-12-05T00:00:00Z","repo":"o/r","pr":5,"checks_wait_sec":5,"push_to_merge_sec":60,"merge_commit":"eee1234567890"}' >> "${STATE}/pr-land.jsonl"
: > "${FAKE_TASK_LOG}"
full_run
line="$(last_run)"
check "(c) 新しい merge の行があれば流さず、 unknown と superseded の理由: ${line}" "$([ "$(field "${line}" result)" = '"unknown"' ] && [ "$(field "${line}" reason)" = '"superseded by the newer merge eee1234; its run covers this commit"' ] && [ ! -s "${FAKE_TASK_LOG}" ]; echo $?)"
check "(c) 前の緑からの PR に後の merge (#5) は入れない: ${line}" "$([ "$(field "${line}" prs_since_green)" = '[2, 3, 4]' ]; echo $?)"
# 線の上で待つ間に新しい merge が来たら、 上限を待たずに飛ばす
NEWER=89abcdef0123456789abcdef0123456789abcdef
echo "{\"ts\":\"2026-12-06T00:00:00Z\",\"repo\":\"o/r\",\"pr\":10,\"checks_wait_sec\":5,\"push_to_merge_sec\":60,\"merge_commit\":\"${NEWER}\"}" >> "${STATE}/pr-land.jsonl"
load_state stop; : > "${FAKE_TASK_LOG}"
MERGE_FULL_RUN_WAIT_SEC=30 MERGE_FULL_RUN_POLL_SEC=1 python3 "${RUN}" run --repo o/r --commit "${NEWER}" --clone "${CLONE}" >/dev/null 2>&1 &
waiting=$!
sleep 1.5
echo '{"ts":"2026-12-07T00:00:00Z","repo":"o/r","pr":11,"checks_wait_sec":5,"push_to_merge_sec":60,"merge_commit":"fedcba9876543"}' >> "${STATE}/pr-land.jsonl"
waited_from=${SECONDS}; wait "${waiting}"
check "(c) 線の上で待つ間に来た新しい merge で、 上限を待たずに飛ばす ($((SECONDS - waited_from))s): $(last_run)" "$([ "$(field "$(last_run)" commit)" = "\"${NEWER}\"" ] && [ "$(field "$(last_run)" reason)" = '"superseded by the newer merge fedcba9; its run covers this commit"' ] && [ $((SECONDS - waited_from)) -lt 10 ]; echo $?)"
rm -f "${LOAD_SNAPSHOT}"

# --- 同じ木は流さない: 版を出す時の 3 回の merge (develop → main への昇格 → 差 0 の back-merge) は 1 回目だけ流す ---
rm -rf "${STATE}"; mkdir -p "${STATE}"
commit_of() {   # commit_of <中身> <message>: 中身が同じなら木が同じで、 message が違えば commit は違う
    local blob tree
    blob="$(echo "$1" | git -C "${WORK}/repo" hash-object -w --stdin)"
    tree="$(printf '100644 blob %s\tf\n' "${blob}" | git -C "${WORK}/repo" mktree)"
    git -C "${WORK}/repo" -c user.name=t -c user.email=t@example.invalid commit-tree "${tree}" -m "$2"
}
run_of() {   # run_of <commit> [repo]
    : > "${FAKE_TASK_LOG}"
    python3 "${RUN}" run --repo "${2:-o/r}" --commit "$1" --clone "${CLONE}" >/dev/null 2>&1
}
ran_green() { [ "$(field "$(last_run)" result)" = '"green"' ] && [ -s "${FAKE_TASK_LOG}" ]; }
skipped_as() {   # skipped_as <前の commit> <green|red>
    [ "$(field "$(last_run)" result)" = '"unknown"' ] && [ "$(field "$(last_run)" reason)" = "\"same tree as ${1:0:7} already $2\"" ] && [ ! -s "${FAKE_TASK_LOG}" ]
}
tree_written() { [ "$(field "$(last_run)" tree)" = "\"$(git -C "${WORK}/repo" rev-parse "$1^{tree}")\"" ]; }

DEVELOP="$(commit_of release develop)"; PROMOTE="$(commit_of release promote)"; BACK="$(commit_of release back-merge)"
run_of "${DEVELOP}"
check "(e) 1 回目 (develop の merge) は流す: $(last_run)" "$(ran_green; echo $?)"
check "(e) 流した行に commit の木を書く: $(last_run)" "$(tree_written "${DEVELOP}"; echo $?)"
run_of "${PROMOTE}"
check "(e) 2 回目 (main への昇格) は同じ木の green が在るので流さない: $(last_run)" "$(skipped_as "${DEVELOP}" green; echo $?)"
check "(e) 流さなかった行にも木を書く: $(last_run)" "$(tree_written "${PROMOTE}"; echo $?)"
run_of "${BACK}"
check "(e) 3 回目 (差 0 の back-merge) も流さない: $(last_run)" "$(skipped_as "${DEVELOP}" green; echo $?)"
run_of "${PROMOTE}" x/other
check "(e) 別の repo の同じ木では流す: $(last_run)" "$(ran_green; echo $?)"

RED_FIRST="$(commit_of broken one)"; RED_AGAIN="$(commit_of broken two)"
FAKE_TASK_EXIT=1 run_of "${RED_FIRST}"
check "(e) 木の違う commit は流す: $(last_run)" "$([ "$(field "$(last_run)" result)" = '"red"' ] && [ -s "${FAKE_TASK_LOG}" ]; echo $?)"
run_of "${RED_AGAIN}"
check "(e) 同じ木の red が在っても流さない: $(last_run)" "$(skipped_as "${RED_FIRST}" red; echo $?)"

SKIPPED_FIRST="$(commit_of flaky one)"; SKIPPED_AGAIN="$(commit_of flaky two)"
FAKE_TASK_EXIT=77 run_of "${SKIPPED_FIRST}"
run_of "${SKIPPED_AGAIN}"
check "(e) 同じ木でも unknown の行しか無ければ流す: $(last_run)" "$(ran_green; echo $?)"

record_of() {   # record_of <commit> [引数...]
    python3 "${RUN}" record --repo o/r --commit "$1" --result green --clone "${CLONE}" "${@:2}" 2>&1
}
CUT="$(commit_of cut release-cut)"; AFTER_CUT="$(commit_of cut merge)"
out="$(record_of "${CUT}" --source release-cut)"; code=$?
check "(f) record は外の流しの結果を木と source つきで 1 行足す (exit ${code}): $(last_run)" "$([ "${code}" -eq 0 ] && [ "$(field "$(last_run)" result)" = '"green"' ] && [ "$(field "$(last_run)" source)" = '"release-cut"' ] && tree_written "${CUT}"; echo $?)"
run_of "${AFTER_CUT}"
check "(f) record で足した行で、 次の同じ木の merge は流さない: $(last_run)" "$(skipped_as "${CUT}" green; echo $?)"
before="$(runs_count)"
out="$(record_of 0123456789012345678901234567890123456789)"; code=$?
check "(f) 木の読めない commit は記録せず、 終了コード 1 と理由 (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [[ "${out}" == *"the result was not recorded (no tree for 0123456"* ]] && [ "$(runs_count)" = "${before}" ]; echo $?)"

WAITER="$(commit_of waited one)"; FINISHED="$(commit_of waited two)"
load_state stop; : > "${FAKE_TASK_LOG}"
MERGE_FULL_RUN_WAIT_SEC=30 MERGE_FULL_RUN_POLL_SEC=1 python3 "${RUN}" run --repo o/r --commit "${WAITER}" --clone "${CLONE}" >/dev/null 2>&1 &
waiting=$!
sleep 1.5
record_of "${FINISHED}" >/dev/null
waited_from=${SECONDS}; wait "${waiting}"
check "(e) 線の上で待つ間に同じ木の green が記録されたら、 上限を待たずに飛ばす ($((SECONDS - waited_from))s): $(last_run)" "$(skipped_as "${FINISHED}" green && [ $((SECONDS - waited_from)) -lt 10 ]; echo $?)"
rm -f "${LOAD_SNAPSHOT}"

# --- after-merge: 記録の 1 行。 public は流さず、 private は切り離して流す ---
rm -rf "${STATE}"; : > "${FAKE_TASK_LOG}"
pull='{"mergedAt":"2026-12-07T05:00:00Z","commits":[{"committedDate":"2026-12-07T04:00:00Z"},{"committedDate":"2026-12-07T04:50:00Z"}]}'
out="$(printf '%s' "${pull}" | AGENT_TIER=tiers/P0 python3 "${RUN}" after-merge --repo o/r --pr 7 --commit "${COMMIT}" --checks-wait-sec 42 --visibility PUBLIC --clone "${CLONE}" 2>&1)"; code=$?
line="$(tail -n 1 "${STATE}/pr-land.jsonl")"
check "merge の記録は 7 つの欄 (merge を打った階層を含む) を持つ (exit ${code}): ${line}" "$([ "${code}" -eq 0 ] && [ "${line}" = "{\"checks_wait_sec\": 42, \"merge_commit\": \"${COMMIT}\", \"pr\": 7, \"push_to_merge_sec\": 600, \"repo\": \"o/r\", \"tier\": \"tiers/P0\", \"ts\": \"2026-12-07T05:00:00Z\"}" ]; echo $?)"
check "public の repo では全部を流さない: ${out}" "$([ -z "${out}" ] && [ ! -s "${FAKE_TASK_LOG}" ] && [ ! -f "${STATE}/merge-runs.jsonl" ]; echo $?)"
out="$(printf 'garbage' | python3 "${RUN}" after-merge --repo o/r --pr 8 --commit "${COMMIT}" --checks-wait-sec 0 --visibility PRIVATE --clone "${CLONE}" 2>&1)"; code=$?
line="$(tail -n 1 "${STATE}/pr-land.jsonl")"
check "PR の JSON が読めなくても記録し、 先頭から merge までの秒は null: ${line}" "$([ "${code}" -eq 0 ] && [ "$(field "${line}" push_to_merge_sec)" = null ] && [ "$(field "${line}" pr)" = 8 ]; echo $?)"
check "private の repo は全部の流しを裏で起動したと言って、 待たずに返る: ${out}" "$([[ "${out}" == *"full test run of ${COMMIT:0:7} started in the background"* ]]; echo $?)"
for _ in $(seq 1 100); do [ -s "${STATE}/merge-runs.jsonl" ] && break; sleep 0.2; done
line="$(tail -n 1 "${STATE}/merge-runs.jsonl" 2>/dev/null)"
check "裏の流しが結果を 1 行書く: ${line}" "$([ "$(field "${line}" result)" = '"green"' ] && [ "$(field "${line}" prs_since_green)" = '[7, 8]' ]; echo $?)"
check "裏の流しの出力は logs/ の 1 本に残る" "$(grep -q 'merge-full-run: TEST_SELECT=all' "${STATE}/logs/o-r-${COMMIT:0:7}.log"; echo $?)"

# --- 文書だけの merge (= 最初の親との差が文書だけ): private でも全部の流しを起こさず、 後の流しを飛ばす当てにも数えない ---
: > "${FAKE_TASK_LOG}"; runs_before="$(wc -l < "${STATE}/merge-runs.jsonl")"
mkdir -p "${WORK}/repo/docs"
echo guide > "${WORK}/repo/docs/guide.md"; echo pdf > "${WORK}/repo/docs/guide.PDF"; echo notes > "${WORK}/repo/release-notes.md"
git -C "${WORK}/repo" add docs/guide.md docs/guide.PDF release-notes.md
git -C "${WORK}/repo" -c user.name=t -c user.email=t@example.invalid commit -q -m docs
DOCS="$(git -C "${WORK}/repo" rev-parse HEAD)"
pull='{"mergedAt":"2026-12-07T06:00:00Z","commits":[{"committedDate":"2026-12-07T05:55:00Z"}]}'
out="$(printf '%s' "${pull}" | python3 "${RUN}" after-merge --repo o/r --pr 10 --commit "${DOCS}" --checks-wait-sec 3 --visibility PRIVATE --clone "${CLONE}" 2>&1)"; code=$?
line="$(tail -n 1 "${STATE}/pr-land.jsonl")"
check "文書だけの PR は記録に documents_only を付ける (exit ${code}): ${line}" "$([ "${code}" -eq 0 ] && [ "$(field "${line}" documents_only)" = true ]; echo $?)"
sleep 1
check "文書だけの PR は private でも全部を流さず、 そう言う: ${out}" "$([ "${out}" = "pr-land: no full test run after #10: it changed documents only" ] && [ ! -s "${FAKE_TASK_LOG}" ] && [ "$(wc -l < "${STATE}/merge-runs.jsonl")" -eq "${runs_before}" ]; echo $?)"
full_run
check "後に文書だけの merge しか無い commit は飛ばさずに流す: $(last_run)" "$([ "$(field "$(last_run)" result)" = '"green"' ] && [ -s "${FAKE_TASK_LOG}" ]; echo $?)"

# --- merge を打った階層: AGENT_TIER、 無ければ cwd の path、 --tier が先。 pr-land.jsonl と merge-runs.jsonl の行に書く ---
pull='{"mergedAt":"2026-12-07T07:00:00Z","commits":[{"committedDate":"2026-12-07T06:55:00Z"}]}'
printf '%s' "${pull}" | AGENT_TIER=tiers/P1 python3 "${RUN}" after-merge --repo o/r --pr 11 --commit "${COMMIT}" --checks-wait-sec 1 --visibility PUBLIC --clone "${CLONE}" >/dev/null 2>&1
line="$(tail -n 1 "${STATE}/pr-land.jsonl")"
check "起動の段 (AGENT_TIER) の階層を pr-land.jsonl の行に書く: ${line}" "$([ "$(field "${line}" tier)" = '"tiers/P1"' ]; echo $?)"
printf '%s' "${pull}" | AGENT_TIER=tiers/P1 python3 "${RUN}" after-merge --repo o/r --pr 12 --commit "${COMMIT}" --checks-wait-sec 1 --visibility PUBLIC --clone "${CLONE}" --tier tiers/X >/dev/null 2>&1
line="$(tail -n 1 "${STATE}/pr-land.jsonl")"
check "--tier を渡せば環境より先に使う: ${line}" "$([ "$(field "${line}" tier)" = '"tiers/X"' ]; echo $?)"
printf '%s' "${pull}" | env -u AGENT_TIER python3 "${RUN}" after-merge --repo o/r --pr 13 --commit "${COMMIT}" --checks-wait-sec 1 --visibility PUBLIC --clone "${CLONE}" >/dev/null 2>&1
line="$(tail -n 1 "${STATE}/pr-land.jsonl")"
check "起動の段も agent の folder の下の path も無ければ normal: ${line}" "$([ "$(field "${line}" tier)" = '"normal"' ]; echo $?)"
forget_trees; AGENT_TIER=tiers/P1/tiers/S1 python3 "${RUN}" run --repo o/r --commit "${COMMIT}" --clone "${CLONE}" >/dev/null 2>&1
check "全部の流しの行に階層を書く: $(last_run)" "$([ "$(field "$(last_run)" tier)" = '"tiers/P1/tiers/S1"' ]; echo $?)"
forget_trees; AGENT_TIER=tiers/P1 python3 "${RUN}" run --repo o/r --commit "${COMMIT}" --clone "${CLONE}" --tier tiers/X >/dev/null 2>&1
check "切り離した流しへは after-merge が決めた階層を --tier で渡す: $(last_run)" "$([ "$(field "$(last_run)" tier)" = '"tiers/X"' ]; echo $?)"
AGENT_TIER=tiers/P2 python3 "${RUN}" record --repo o/r --commit "${COMMIT}" --result red --source release --clone "${CLONE}" >/dev/null 2>&1
check "外で流した結果の行にも階層を書く: $(last_run)" "$([ "$(field "$(last_run)" tier)" = '"tiers/P2"' ] && [ "$(field "$(last_run)" source)" = '"release"' ]; echo $?)"

# --- 書けない置き場: 止めずに理由を 1 行 ---
out="$(AGENT_PLATFORM_ROOT="${WORK}/task" python3 "${RUN}" after-merge --repo o/r --pr 9 --commit "${COMMIT}" --checks-wait-sec 1 --visibility PUBLIC --clone "${CLONE}" </dev/null 2>&1)"; code=$?
check "記録を書けない時は終了コード 1 と理由の 1 行 (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [[ "${out}" == "pr-land: the merge of #9 was not recorded ("* ]]; echo $?)"

if [ "${fails}" -eq 0 ]; then
    echo "PASS: ${cases} cases"
else
    echo "FAIL: ${fails}/${cases}"
    exit 1
fi
