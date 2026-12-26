#!/bin/bash
# test-pr-land.sh - pr-land.sh は、 検査が通るまで merge せず、 merge されるまで tag を打たない。 merge したら記録を 1 行書き、
# private の repo でも全部の試験は起こさず、 別の repo の PR は `--repo` か PR の URL で名指して merge でき、 器の道具へ merge したら、
# その機械の取り込みを 1 回すぐ起こし、 merge の commit の木が PR の先頭と違う時だけ、 その commit の検査が済んでからもう 1 回起こす。
# 作り物の gh (= 場面ごとに返す物を file から読む)・作り物の origin を持つ repo・作り物の task・temp に向けた器の根で通す。 FAIL 1 行ずつ。
set -u
LAND="$(cd "$(dirname "$0")/.." && pwd)/work/pr-land.sh"
READER="$(cd "$(dirname "$0")/.." && pwd)/lib/pr_workflows.py"
WORK="$(cd -P "$(mktemp -d)" && pwd)"
trap 'rm -rf "${WORK}"' EXIT
fails=0
cases=0
check() {   # check <名前> <条件の終了コード>
    cases=$((cases + 1))
    [ "$2" -eq 0 ] || { echo "FAIL $1"; fails=$((fails + 1)); }
}

# --- 作り物の origin と repo ---
# ⚠ この機械の git 設定から切り離す (= 番人の test と同じ)。 切り離さないと、 作り物の commit が機械の
#    commit の検査で止まり、 「古い main」 と「merge の commit」 が同じ物になる (= tag の位置を見分けられない)
export GIT_CONFIG_GLOBAL="${WORK}/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "${GIT_CONFIG_GLOBAL}"
# 記録は temp の器の根へ、 全部の試験を起こしてしまった時の task は作り物へ (= 本物の state と試験に触らない)
export AGENT_PLATFORM_ROOT="${WORK}/platform" MERGE_FULL_RUN_TASK="${WORK}/task" FAKE_TASK_LOG="${WORK}/task.log"
RECORDS="${AGENT_PLATFORM_ROOT}/state/ci-runs"
printf '#!/bin/bash\n[ "$1" = --list-all ] && { echo "* ci:"; exit 0; }\necho "${PWD} ${TEST_SELECT:-} $*" >> "${FAKE_TASK_LOG}"\n' > "${WORK}/task"
chmod +x "${WORK}/task"
git init -q --bare "${WORK}/origin.git"
git init -q "${WORK}/repo"
cd "${WORK}/repo" || exit 2
git -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m "old main"
git branch -M main
git remote add origin "${WORK}/origin.git"
git push -q origin main
OLD="$(git rev-parse HEAD)"
# merge の commit は別の clone から origin へ入る (= GitHub の上で merge された形。 手元はそれをまだ持っていない)
git clone -q -b main "${WORK}/origin.git" "${WORK}/elsewhere"
git -C "${WORK}/elsewhere" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m "the merge"
git -C "${WORK}/elsewhere" push -q origin main
MERGE="$(git -C "${WORK}/elsewhere" rev-parse HEAD)"
check "fixture: 古い main と merge の commit は別物で、 手元は古い側に居て merge の commit をまだ持っていない" \
    "$([ "${#OLD}" = 40 ] && [ "${#MERGE}" = 40 ] && [ "${OLD}" != "${MERGE}" ] && [ "$(git rev-parse HEAD)" = "${OLD}" ] \
        && ! git cat-file -e "${MERGE}^{commit}" 2>/dev/null \
        && [ "$(git ls-remote origin refs/heads/main | cut -f1)" = "${MERGE}" ]; echo $?)"

# --- 作り物の gh: checks は呼ばれるたびに次の 1 行、 merge は記録、 view は state の file ---
cat > "${WORK}/gh" <<'GH'
#!/bin/bash
S="${FAKE_GH}"
echo "$*" >> "${S}/calls"
[ -n "${GH_REPO:-}" ] && echo "${GH_REPO}" >> "${S}/repos"
case "$1 $2" in
    "pr checks")
        # 検査ごとの秒 (= startedAt を頼まれた時): durations の file をそのまま答える。 無ければ読めない。 検査の数え (n) は進めない
        if [[ "$*" == *startedAt* ]]; then [ -f "${S}/durations" ] && cat "${S}/durations"; exit 0; fi
        n=$(cat "${S}/n" 2>/dev/null || echo 0); n=$((n + 1)); echo "${n}" > "${S}/n"
        line="$(sed -n "${n}p" "${S}/checks")"; [ -n "${line}" ] || line="$(tail -n 1 "${S}/checks")"
        echo "${line}" ;;
    # 先頭の commit の走っている run の数: 呼ばれるたびに次の 1 行 (= runs の file が無ければ 0)
    "run list")
        # merge の commit の run の今の姿 (= pass・fail・pending・none): 呼ばれるたびに merge-runs の次の 1 行。 file が無ければ何も答えない
        if [[ "$*" == *"--commit ${MERGE}"* ]]; then
            [ -f "${S}/merge-runs" ] || exit 0
            m=$(cat "${S}/mn" 2>/dev/null || echo 0); m=$((m + 1)); echo "${m}" > "${S}/mn"
            line="$(sed -n "${m}p" "${S}/merge-runs")"; [ -n "${line}" ] || line="$(tail -n 1 "${S}/merge-runs")"
            echo "${line}"; exit 0
        fi
        [ -f "${S}/runs" ] || { echo 0; exit 0; }
        r=$(cat "${S}/rn" 2>/dev/null || echo 0); r=$((r + 1)); echo "${r}" > "${S}/rn"
        line="$(sed -n "${r}p" "${S}/runs")"; [ -n "${line}" ] || line="$(tail -n 1 "${S}/runs")"
        echo "${line}" ;;
    "pr merge")
        if [ -f "${S}/merge.err" ]; then cat "${S}/merge.err" >&2; exit 1; fi
        [ -f "${S}/merges" ] && cp "${S}/state.after" "${S}/state"; exit 0 ;;
    "api -X")
        if [ -f "${S}/rest.err" ]; then cat "${S}/rest.err" >&2; exit 1; fi
        [ -f "${S}/merges" ] && cp "${S}/state.after" "${S}/state"; exit 0 ;;
    "pr diff") [ -f "${S}/diff" ] || exit 1; cat "${S}/diff" ;;
    "pr view")
        [ -f "${S}/missing" ] && exit 1
        if [[ "$*" == *"--json title "* ]]; then
            if [ -f "${S}/title" ]; then cat "${S}/title"; else echo "feat: something"; fi
        elif [[ "$*" == *"--json body "* ]]; then
            cat "${S}/body" 2>/dev/null
        elif [[ "$*" == *"--json headRefOid "* ]]; then
            # the head moves once a check was asked for, when the scene says so
            if [ -f "${S}/moves" ] && [ -f "${S}/n" ]; then cat "${S}/moves"; else cut -d' ' -f4 "${S}/state"; fi
        elif [[ "$*" == *mergedAt* ]]; then
            echo '{"mergedAt":"2026-12-07T05:10:00Z","commits":[{"committedDate":"2026-12-07T05:00:00Z"}]}'
        elif [[ "$*" == *"--json headRefOid,baseRefName,headRefName "* ]]; then
            read -r _ base _ head_at head < "${S}/state"; echo "${head_at} ${base} ${head}"
        elif [[ "$*" == *mergeStateStatus* ]]; then
            cat "${S}/mergestate" 2>/dev/null
        else
            cat "${S}/state"
        fi ;;
    # repo を引数で名指された時 (= `gh repo view <owner/name>`) は、 その名前を答える
    "repo view") if [[ "$*" == *nameWithOwner* ]]; then if [[ "${3:-}" != --* ]]; then echo "$3"; else echo o/r; fi; else [ -f "${S}/visibility" ] && cat "${S}/visibility"; fi ;;
    "api repos/{owner}/{repo}/git/ref/heads/topic") cut -d' ' -f4 "${S}/state" ;;
    "api repos/{owner}/{repo}/actions/workflows") [ -f "${S}/workflows" ] && cat "${S}/workflows" ;;
    # base の workflow の folder: 場面の wf/ の file を並べる (= wf/ が無ければ読めない)
    "api repos/{owner}/{repo}/contents/.github/workflows")
        echo "$*" | grep -q -- "-f ref=main" || exit 1
        [ -d "${S}/wf" ] || exit 1
        [ -f "${S}/wf.list" ] && { cat "${S}/wf.list"; exit 0; }
        for f in "${S}"/wf/*; do echo ".github/workflows/${f##*/}"; done ;;
    "api repos/{owner}/{repo}/contents/.github/workflows/"*)
        f="${S}/wf/${2##*/}"; [ -f "${f}" ] || exit 1; cat "${f}" ;;
    # commit の木: tree.<sha> の file を答える (= 無ければ読めない)。 check-runs と status は今までどおり何も答えない
    "api repos/{owner}/{repo}/commits/"*)
        case "$2" in */check-runs|*/status) exit 0 ;; esac
        [ -f "${S}/tree.${2##*/}" ] || exit 1
        cat "${S}/tree.${2##*/}" ;;
esac
GH
chmod +x "${WORK}/gh"
scene() {   # scene <名前> <merge が通るか: yes|no> <checks の行...>
    export FAKE_GH="${WORK}/$1"; mkdir -p "${FAKE_GH}"; shift
    local merges="$1"; shift
    printf '%s\n' "$@" > "${FAKE_GH}/checks"
    echo PUBLIC > "${FAKE_GH}/visibility"; echo 1 > "${FAKE_GH}/workflows"
    mkdir -p "${FAKE_GH}/wf"; printf 'on: pull_request\n' > "${FAKE_GH}/wf/ci.yml"
    # PR の元の branch (= topic) は、 PR の先頭 (= HEAD_AT、 既定は OLD) を指して origin に在る
    git push -q -f origin "${OLD}:refs/heads/topic"
    echo "OPEN main - ${HEAD_AT:-${OLD}} topic" > "${FAKE_GH}/state"
    if [ "${merges}" = yes ]; then touch "${FAKE_GH}/merges"; echo "MERGED main ${MERGE} ${HEAD_AT:-${OLD}} topic" > "${FAKE_GH}/state.after"; fi
    : > "${FAKE_GH}/calls"
}
# 取り込みを起こす命令は作り物 (= 呼ばれた時の、 merge の commit の run を読んだ回数を記録する。 kick.fail が在れば、 その中の数
# (= 空なら 0) 以上の回数を起こした後の呼びから落ちる)。 本物の launchctl は試験のどの場面でも呼ばれない。
# 呼ばれた時の更新の印 (= 器の根の state/platform/update-rerun) の古さ (秒。 無ければ none) を mark.log に 1 行足し、 印があれば
# 古い時刻へ戻す (= 更新が回の始まりを取った後の形。 2 回目の起こしが印を置き直したかが見える)
cat > "${WORK}/fake-kick" <<'KICK'
#!/bin/bash
before=$([ -f "${FAKE_KICK_LOG}" ] && wc -l < "${FAKE_KICK_LOG}" | tr -d ' ' || echo 0)
echo "after $(grep -c "^run list --commit ${MERGE}" "${FAKE_GH}/calls" 2>/dev/null) reads of the merge runs" >> "${FAKE_KICK_LOG}"
mark="${AGENT_PLATFORM_ROOT}/state/platform/update-rerun"
if [ -e "${mark}" ]; then
    python3 -c 'import os, sys, time; print(int(time.time() - os.stat(sys.argv[1]).st_mtime))' "${mark}" >> "${FAKE_MARK_LOG}"
    touch -t 200001010000 "${mark}"
else
    echo none >> "${FAKE_MARK_LOG}"
fi
if [ -f "${FAKE_KICK_FAIL}" ]; then
    from="$(cat "${FAKE_KICK_FAIL}")"
    [ "${before}" -ge "${from:-0}" ] && { echo "Could not find service" >&2; exit 113; }
fi
exit 0
KICK
chmod +x "${WORK}/fake-kick"
export FAKE_KICK_LOG="${WORK}/kick.log" FAKE_KICK_FAIL="${WORK}/kick.fail" FAKE_MARK_LOG="${WORK}/mark.log" MERGE
# もう 1 台の取り込みを起こす命令も作り物 (= 呼ばれた相手の名前を peer.log に 1 行ずつ足す。 peer.fail に `<名前> <数>` が在れば、 その名前を
# <数> 回起こした後の呼びから落ちる)。 本物の `tabs peer-update` は試験のどの場面でも呼ばれない
cat > "${WORK}/fake-peer-kick" <<'PEER'
#!/bin/bash
before=$(grep -cx "$1" "${FAKE_PEER_LOG}" 2>/dev/null)
echo "$1" >> "${FAKE_PEER_LOG}"
if [ -f "${FAKE_PEER_FAIL}" ]; then
    read -r name from < "${FAKE_PEER_FAIL}"
    [ "${name}" = "$1" ] && [ "${before:-0}" -ge "${from:-0}" ] && { echo "peer refused" >&2; exit 1; }
fi
exit 0
PEER
chmod +x "${WORK}/fake-peer-kick"
export FAKE_PEER_LOG="${WORK}/peer.log" FAKE_PEER_FAIL="${WORK}/peer.fail"
# 待った秒を測る時計は作り物 (= 呼ばれるたびに場面の clock の file の次の 1 行 (= 秒) を答え、 行が尽きたら最後の行を答える。
# file が無ければ 0。 本当に 60 秒待たずに、 長い待ちを作れる)
cat > "${WORK}/fake-clock" <<'CLOCK'
#!/bin/bash
c=$(cat "${FAKE_GH}/cn" 2>/dev/null || echo 0); c=$((c + 1)); echo "${c}" > "${FAKE_GH}/cn"
[ -f "${FAKE_GH}/clock" ] || { echo 0; exit 0; }
line="$(sed -n "${c}p" "${FAKE_GH}/clock")"; [ -n "${line}" ] || line="$(tail -n 1 "${FAKE_GH}/clock")"
echo "${line}"
CLOCK
chmod +x "${WORK}/fake-clock"
land() { AGENT_TIER=tiers/P0 PR_LAND_CLOCK="${WORK}/fake-clock" PR_LAND_KICK="${WORK}/fake-kick" PR_LAND_PEER_KICK="${WORK}/fake-peer-kick" PR_LAND_GH="${WORK}/gh" PR_LAND_INTERVAL=0 PR_LAND_TIMEOUT="${TIMEOUT:-30}" bash "${LAND}" "$@" 2>&1; }
merged() { grep -c "^pr merge" "${FAKE_GH}/calls"; }
PASS='[{"bucket":"pass","name":"gates"}]'
PENDING='[{"bucket":"pending","name":"gates"}]'

# --- 先に載った検査が通っても、 先頭の run が走っている間は待つ (= 前の job が後から matrix の job を足す workflow) ---
scene matrix yes "${PASS}" "${PASS}" "${PASS}"
printf '%s\n' 1 1 0 > "${FAKE_GH}/runs"
out="$(land 7)"; code=$?
check "載った検査が通っても、 run が終わるまで待ってから merge する (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(sed '/^pr merge/,$d' "${FAKE_GH}/calls" | grep -c '^run list')" = 3 ]; echo $?)"

# --- 検査がまだ登録されていない → 走っている → 通った: 通ってから 1 回だけ merge する ---
# (= workflow は workflow_dispatch だけの 1 本と本文を読めない 1 本。 読めない本文は検査を作ると数え、 公開の repo でも止めずに待つ)
scene late yes '[]' '[]' "${PENDING}" "${PASS}"
printf 'on: workflow_dispatch\n' > "${FAKE_GH}/wf/ci.yml"; printf '%s\n' .github/workflows/ci.yml .github/workflows/gone.yml > "${FAKE_GH}/wf.list"
out="$(land 7)"; code=$?
check "検査が後から登録されても、 通るまで待ってから merge する (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ]; echo $?)"
check "検査がまだ無い時に workflow を 1 回だけ数え、 本文を読めない workflow は検査を作ると数えて待つ" "$([ "$(grep -c '^api repos/{owner}/{repo}/contents/.github/workflows ' "${FAKE_GH}/calls")" = 1 ] && grep -q '^api repos/{owner}/{repo}/contents/.github/workflows/gone.yml ' "${FAKE_GH}/calls"; echo $?)"
check "merge の前に検査を 4 回見ている" "$([ "$(sed '/^pr merge/,$d' "${FAKE_GH}/calls" | grep -c '^pr checks')" = 4 ] && [ "$(grep -m1 '^pr merge' "${FAKE_GH}/calls")" = "pr merge 7 --squash --delete-branch --match-head-commit ${OLD}" ]; echo $?)"
check "着地した PR と commit を言う" "$([[ "${out}" == *"#7 merged into main (${MERGE:0:7})"* ]]; echo $?)"
landed="$(tail -n 1 "${RECORDS}/pr-land.jsonl" 2>/dev/null)"
check "merge したら待った秒と先頭から merge までの秒と打った階層を 1 行書く: ${landed}" "$(python3 -c '
import json, sys
r = json.loads(sys.argv[1])
want = {"merge_commit": sys.argv[2], "pr": 7, "push_to_merge_sec": 600, "repo": "o/r", "tier": "tiers/P0", "ts": "2026-12-07T05:10:00Z"}
sys.exit(0 if isinstance(r.pop("checks_wait_sec"), int) and r == want else 1)' "${landed}" "${MERGE}" 2>/dev/null; echo $?)"
check "public の repo では全部の試験を起動しない" "$([ ! -f "${FAKE_TASK_LOG}" ] && [[ "${out}" != *"full test run"* ]]; echo $?)"
check "gh の操作を別の repo へ向けない (= repo を名指さなければ GH_REPO は空)" "$([ ! -f "${FAKE_GH}/repos" ]; echo $?)"

# --- 検査を待った秒を、 通った行と落ちた行に出し、 60 秒を超えた時だけ長くかかった検査を 3 本まで言う ---
# (= 待った秒は作り物の時計で作る: clock の file の 1 行目が待ち始め、 2 行目が待ち終わり)
durations() {   # durations <名前>=<秒>... : 場面の durations の file を、 全部が同じ時刻に始まって秒だけ違う検査の一覧にする
    python3 - "${FAKE_GH}/durations" "$@" <<'PY'
import json, sys
from datetime import datetime, timedelta, timezone
start = datetime(2026, 12, 14, tzinfo=timezone.utc)
checks = []
for each in sys.argv[2:]:
    name, seconds = each.rsplit("=", 1)
    checks.append({"name": name, "startedAt": start.isoformat().replace("+00:00", "Z"),
                   "completedAt": (start + timedelta(seconds=int(seconds))).isoformat().replace("+00:00", "Z")})
open(sys.argv[1], "w").write(json.dumps(checks))
PY
}
asked_seconds() { grep -c startedAt "${FAKE_GH}/calls"; }
LONGEST="the checks that took longest:"
UNREAD="the checks' own seconds could not be read"

scene wait-short yes "${PASS}"
printf '%s\n' 100 130 > "${FAKE_GH}/clock"; durations gates=30
out="$(land 7)"; code=$?
check "検査が通った行に待った秒を足し、 60 秒以下なら内訳を出さず、 検査ごとの秒も頼まない (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [[ "${out}" == *"pr-land: #7 checks passed (1) after 30s"* ]] \
        && [[ "${out}" != *"${LONGEST}"* ]] && [[ "${out}" != *"${UNREAD}"* ]] && [ "$(asked_seconds)" = 0 ]; echo $?)"
check "待った秒を merge の記録に書く" "$([ "$(tail -n 1 "${RECORDS}/pr-land.jsonl" | python3 -c 'import json, sys; print(json.load(sys.stdin)["checks_wait_sec"])')" = 30 ]; echo $?)"

scene wait-edge yes "${PASS}"
printf '%s\n' 0 60 > "${FAKE_GH}/clock"; durations gates=60
out="$(land 7)"; code=$?
check "ちょうど 60 秒なら内訳を出さない (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [[ "${out}" == *"checks passed (1) after 60s"* ]] && [[ "${out}" != *"${LONGEST}"* ]] && [ "$(asked_seconds)" = 0 ]; echo $?)"

scene wait-long yes "${PASS}"
printf '%s\n' 0 61 > "${FAKE_GH}/clock"; durations lint=12 build=50 unit=31 docs=3 slow=44
out="$(land 7)"; code=$?
check "60 秒を超えたら通った行の次に、 長い順に 3 本だけ言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] \
        && [[ "${out}" == *"pr-land: #7 checks passed (1) after 61s"$'\n'"pr-land: #7 ${LONGEST} build 50s, slow 44s, unit 31s"$'\n'* ]] && [[ "${out}" != *"lint 12s"* ]]; echo $?)"

scene wait-unread yes "${PASS}"
printf '%s\n' 0 200 > "${FAKE_GH}/clock"
out="$(land 7)"; code=$?
check "検査ごとの秒を読めない時は、 読めないと 1 行言って merge は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [[ "${out}" == *"checks passed (1) after 200s"$'\n'"pr-land: #7 ${UNREAD}"$'\n'* ]] && [[ "${out}" != *"${LONGEST}"* ]]; echo $?)"
scene wait-skipped yes "${PASS}"
printf '%s\n' 0 200 > "${FAKE_GH}/clock"
printf '%s' '[{"name":"skipped","startedAt":"0001-01-01T00:00:00Z","completedAt":"0001-01-01T00:00:00Z"},{"name":"queued","startedAt":"","completedAt":""},{"name":"odd","startedAt":"soon","completedAt":null}]' > "${FAKE_GH}/durations"
out="$(land 7)"; code=$?
check "走らなかった検査と読めない時刻の検査しか無ければ、 読めないと言って merge は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [[ "${out}" == *"pr-land: #7 ${UNREAD}"* ]] && [[ "${out}" != *"${LONGEST}"* ]]; echo $?)"
scene wait-mixed yes "${PASS}"
printf '%s\n' 0 200 > "${FAKE_GH}/clock"
durations fast=7
python3 - "${FAKE_GH}/durations" <<'PY'
import json, sys
checks = json.load(open(sys.argv[1]))
checks.append({"name": "skipped", "startedAt": "0001-01-01T00:00:00Z", "completedAt": "0001-01-01T00:00:00Z"})
open(sys.argv[1], "w").write(json.dumps(checks))
PY
out="$(land 7)"
check "走らなかった検査は外し、 秒を読めた検査だけを言う: ${out}" "$([[ "${out}" == *"pr-land: #7 ${LONGEST} fast 7s"$'\n'* ]] && [[ "${out}" != *"skipped"* ]]; echo $?)"

scene wait-red yes "[{\"bucket\":\"pass\",\"name\":\"lint\"},{\"bucket\":\"fail\",\"name\":\"gates\"}]"
printf '%s\n' 0 75 > "${FAKE_GH}/clock"; durations gates=70
out="$(land 7)"; code=$?
check "検査が落ちて止まる行にも待った秒を足す (exit ${code}): ${out}" \
    "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"a check failed on #7: gates after 75s (not merged)"* ]]; echo $?)"

# 既定の時計 (= date +%s) でも、 待った秒が整数で出る
scene wait-real yes "${PASS}"
out="$(AGENT_TIER=tiers/P0 PR_LAND_KICK="${WORK}/fake-kick" PR_LAND_PEER_KICK="${WORK}/fake-peer-kick" PR_LAND_GH="${WORK}/gh" PR_LAND_INTERVAL=0 bash "${LAND}" 7 2>&1)"; code=$?
check "時計を差し替えなければ本当の秒で測る (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [[ "${out}" =~ checks\ passed\ \(1\)\ after\ [0-9]+s ]]; echo $?)"

# --- --author-email: merge の頼みにそのまま渡し、 値が無ければ usage で止まる ---
scene author yes "${PASS}"
out="$(land 7 --author-email 1+a@users.noreply.github.com)"; code=$?
check "--author-email を gh pr merge へ渡す (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && grep -qxF "pr merge 7 --squash --delete-branch --match-head-commit ${OLD} --author-email 1+a@users.noreply.github.com" "${FAKE_GH}/calls"; echo $?)"
check "先頭に検査が載っていれば、 workflow を読まずに待って merge する" "$(! grep -q '^api repos/{owner}/{repo}/contents/' "${FAKE_GH}/calls"; echo $?)"
out="$(land 7 --author-email)"; code=$?
check "--author-email に値が無ければ usage で止まる (exit ${code})" "$([ "${code}" -eq 2 ]; echo $?)"

# --- 検査が 1 つも登録されないまま: merge しない ---
scene never yes '[]'
rm -rf "${FAKE_GH}/wf"   # workflow の folder を読めない: 検査を作ると数えて待つ
out="$(TIMEOUT=2 land 7)"; code=$?
check "検査が 1 つも無いままなら merge しない (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"no check was ever reported"* ]]; echo $?)"
check "workflow の folder を読めない時は待ち切り、 検査を作る workflow が在るかもしれないと案内する: ${out}" "$([[ "${out}" == *"a workflow here may run on a pull request"* ]]; echo $?)"

# --- 検査が 1 つも無く、 PR が base と衝突している: Actions ではなく衝突を案内する ---
scene dirty yes '[]'
echo DIRTY > "${FAKE_GH}/mergestate"
out="$(TIMEOUT=2 land 7)"; code=$?
check "衝突のある PR では衝突の解き方を案内し、 Actions の切り替えは出さない (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"conflicts with its base"* ]] && [[ "${out}" != *"actions/permissions"* ]]; echo $?)"

# --- 今いる repo に無い PR 番号: 検査を待たずに止まる (= 別の repo の中で打った時) ---
scene missing yes '[]'
touch "${FAKE_GH}/missing"
out="$(TIMEOUT=600 land 9999)"; code=$?
check "無い PR 番号なら待たずに止まり、 repo を名指す (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && ! grep -q '^pr checks' "${FAKE_GH}/calls" && [[ "${out}" == *"this repository (o/r) has no #9999"* ]]; echo $?)"
echo PRIVATE > "${FAKE_GH}/visibility"; echo 0 > "${FAKE_GH}/workflows"
out="$(land 9999)"; code=$?
check "workflow の無い private の repo でも、 無い番号なら merge を頼まずに止まる (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"has no #9999"* ]]; echo $?)"

# --- workflow の無い private の repo: 待たずに merge する (= merge の前に手元で流す `task ci` が検査) ---
scene private-none yes '[]'
echo PRIVATE > "${FAKE_GH}/visibility"; echo 0 > "${FAKE_GH}/workflows"
out="$(TIMEOUT=2 land 7)"; code=$?
check "workflow の無い private の repo は待たずに merge する (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(grep -c '^pr checks' "${FAKE_GH}/calls")" = 0 ] && [[ "${out}" == *"private repo with no workflow"* ]] && [[ "${out}" == *"its check is the task ci run before the merge"* ]]; echo $?)"
sleep 1
check "private の repo でも merge の記録は書き、 全部の試験は起こさない (記録は ${RECORDS}): ${out}" "$([[ "${out}" != *"full test run"* ]] && [ ! -f "${FAKE_TASK_LOG}" ] && [ ! -e "${RECORDS}/merge-runs.jsonl" ] && [ "$(tail -n 1 "${RECORDS}/pr-land.jsonl" | python3 -c 'import json, sys; print(json.load(sys.stdin)["merge_commit"])')" = "${MERGE}" ]; echo $?)"
mv "${RECORDS}" "${WORK}/records.kept"; : > "${WORK}/platform/state/ci-runs"
scene unrecorded yes "${PASS}"
out="$(land 7)"; code=$?
check "記録を書けなくても merge は止めず、 理由を 1 行言う (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [[ "${out}" == *"the merge of #7 was not recorded"* ]]; echo $?)"
rm -f "${WORK}/platform/state/ci-runs"; mv "${WORK}/records.kept" "${RECORDS}"

# --- 別の repo の PR: --repo か PR の URL で名指せば、 今いる folder が何の repo でも、 gh の操作は全部その repo へ向く ---
scene named yes "${PASS}"
out="$(land 7 --repo acme/guard)"; code=$?
check "--repo で名指した repo の PR を merge する (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [[ "${out}" == *"#7 merged into main (${MERGE:0:7})"* ]]; echo $?)"
check "gh の操作は全部、 名指した repo へ向く (GH_REPO)" "$([ -s "${FAKE_GH}/repos" ] && [ "$(sort -u "${FAKE_GH}/repos")" = acme/guard ]; echo $?)"
check "merge の記録は名指した repo の名前で書く" "$([ "$(tail -n 1 "${RECORDS}/pr-land.jsonl" | python3 -c 'import json, sys; print(json.load(sys.stdin)["repo"])')" = acme/guard ]; echo $?)"
check "元の branch は API で消し、 今いる folder の origin には触らない" "$(grep -q '^api -X DELETE repos/{owner}/{repo}/git/refs/heads/topic' "${FAKE_GH}/calls" && [ -n "$(git ls-remote --heads origin topic)" ] && [[ "${out}" == *"removed the merged branch topic from origin"* ]]; echo $?)"
scene named-url yes "${PASS}"
out="$(land https://github.com/acme/guard/pull/7)"; code=$?
check "PR の URL でも名指せる: repo と番号を URL から読む (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && grep -q '^pr merge 7 ' "${FAKE_GH}/calls" && [ "$(sort -u "${FAKE_GH}/repos")" = acme/guard ]; echo $?)"
scene named-tag yes "${PASS}"
out="$(land 7 --repo acme/guard --tag v1.0.0)"; code=$?
check "名指した repo には --tag を使えない (= tag は今いる folder の clone に打つ。 exit ${code})" "$([ "${code}" -eq 2 ] && [ "$(merged)" = 0 ] && [ -z "$(git tag -l v1.0.0)" ]; echo $?)"
scene named-bad yes "${PASS}"
out="$(land 7 --repo notarepo)"; code=$?
check "owner/name の形でない --repo は使い方の誤り (exit ${code})" "$([ "${code}" -eq 2 ] && [ "$(merged)" = 0 ]; echo $?)"

# --- workflow の無い公開の repo: merge しない (= 公開の repo は Actions で判定する) ---
scene public-none yes '[]'
echo PUBLIC > "${FAKE_GH}/visibility"; echo 0 > "${FAKE_GH}/workflows"
out="$(TIMEOUT=2 land 7)"; code=$?
check "workflow の無い公開の repo は merge しない (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"public repo with no workflow"* ]]; echo $?)"

# --- gh が repo を読めない (= 口座がその repo を見られない): 待たずに止まる ---
scene unreadable yes "${PASS}"
rm -f "${FAKE_GH}/visibility" "${FAKE_GH}/workflows"
out="$(TIMEOUT=30 land 7)"; code=$?
check "repo を読めない時は検査を待たずに止まる (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [ "$(grep -c '^pr checks' "${FAKE_GH}/calls")" = 0 ] && [[ "${out}" == *"could not read the repository"* ]]; echo $?)"

# --- workflow の在る private の repo: 今までどおり検査を待つ ---
scene private-with yes '[]' "${PASS}"
echo PRIVATE > "${FAKE_GH}/visibility"; echo 2 > "${FAKE_GH}/workflows"
out="$(land 7)"; code=$?
check "workflow の在る private の repo は検査を待ってから merge する (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(grep -c '^pr checks' "${FAKE_GH}/calls")" = 2 ]; echo $?)"
check "検査を待った private の repo でも全部の試験は起こさない" "$([ ! -f "${FAKE_TASK_LOG}" ] && [ ! -e "${RECORDS}/merge-runs.jsonl" ]; echo $?)"

# --- 検査が終わらない: merge しない ---
scene slow yes "${PENDING}"
out="$(TIMEOUT=2 land 7)"; code=$?
check "検査が終わらないなら merge しない (exit ${code})" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"did not finish"* ]]; echo $?)"

# --- 検査が落ちた: merge しない ---
for bucket in fail cancel; do
    scene "red-${bucket}" yes "[{\"bucket\":\"pass\",\"name\":\"lint\"},{\"bucket\":\"${bucket}\",\"name\":\"gates\"}]"
    out="$(land 7 --tag v9.9.9)"; code=$?
    check "検査が ${bucket} なら merge も tag もしない (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"a check failed on #7: gates"* ]] && [ -z "$(git tag -l v9.9.9)" ]; echo $?)"
done

# --- 検査は通ったが merge が通らなかった (= 衝突): tag を打たない ---
scene conflict no "${PASS}"
out="$(land 7 --merge --tag v1.0.0)"; code=$?
check "merge されなかったら止まる (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [[ "${out}" == *"#7 is OPEN after the merge was asked for"* ]]; echo $?)"
check "merge されなかったら tag を打たない (= 手元にも origin にも無い)" "$([ -z "$(git tag -l v1.0.0)" ] && [ -z "$(git ls-remote --tags origin v1.0.0)" ]; echo $?)"
check "頼んだ merge の仕方で打っている" "$(grep -q '^pr merge 7 --merge --delete-branch' "${FAKE_GH}/calls"; echo $?)"

check "gh が何も言わずに通らなかった時は、 衝突か branch の決まりと言う" "$([[ "${out}" == *"(a conflict, or a rule of the branch)"* ]]; echo $?)"

# --- merge が通らず gh が理由を言った: その 1 行を添えて止まり、 REST へは回らない ---
scene refused yes "${PASS}"
printf '%s\n' "direnv: loading ~/x/.envrc" "X Pull request #7 is not mergeable: the base branch policy prohibits the merge." > "${FAKE_GH}/merge.err"
out="$(land 7 --tag v2.0.0)"; code=$?
check "gh の言った理由を添えて止まる (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [[ "${out}" == *"#7 is OPEN after the merge was asked for (gh: X Pull request #7 is not mergeable: the base branch policy prohibits the merge.)"* ]] && [[ "${out}" != *"direnv"* ]]; echo $?)"
check "ほかの理由では REST の口へ回らず、 tag も打たない" "$(! grep -q '^api -X' "${FAKE_GH}/calls" && [ -z "$(git tag -l v2.0.0)" ]; echo $?)"

# --- GitHub の側に処理中の merge が残っている: REST の口へ先頭の sha を付けて 1 回だけ頼み直す ---
scene in-progress yes "${PASS}"
echo "GraphQL: Merge already in progress (mergePullRequest)" > "${FAKE_GH}/merge.err"
out="$(land 7)"; code=$?
check "Merge already in progress なら REST の口で着地する (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [[ "${out}" == *"asking again through the REST merge with the head ${OLD:0:7}"* ]] && [[ "${out}" == *"#7 merged into main (${MERGE:0:7})"* ]]; echo $?)"
check "REST の口へは頼んだ仕方と PR の先頭の sha を付けて 1 回だけ打つ" "$([ "$(grep -c '^api -X' "${FAKE_GH}/calls")" = 1 ] && grep -qxF "api -X PUT repos/{owner}/{repo}/pulls/7/merge -f merge_method=squash -f sha=${OLD}" "${FAKE_GH}/calls"; echo $?)"
check "REST の口で着地しても、 残った元の branch を消す" "$([ -z "$(git ls-remote --heads origin topic)" ]; echo $?)"
scene in-progress-merge yes "${PASS}"
echo "GraphQL: Merge already in progress (mergePullRequest)" > "${FAKE_GH}/merge.err"
land 7 --merge >/dev/null
check "--merge なら REST の口にも merge で頼む" "$(grep -q '^api -X PUT .* -f merge_method=merge ' "${FAKE_GH}/calls"; echo $?)"
scene in-progress-refused yes "${PASS}"
echo "GraphQL: Merge already in progress (mergePullRequest)" > "${FAKE_GH}/merge.err"
echo "gh: Head branch was modified. Review and try the merge again. (HTTP 409)" > "${FAKE_GH}/rest.err"
out="$(land 7 --tag v3.0.0)"; code=$?
check "REST の口も断ったら、 その 1 行を添えて止まる (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [[ "${out}" == *"(gh: Head branch was modified. Review and try the merge again. (HTTP 409))"* ]] && [ -z "$(git tag -l v3.0.0)" ]; echo $?)"

# --- 着地して tag: merge の commit に付く (= 手元の古い main ではない) ---
scene tagged yes "${PASS}"
out="$(land 7 --tag v1.0.0)"; code=$?
check "着地したら tag を打って push する (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [[ "${out}" == *"v1.0.0 placed on ${MERGE:0:7} and pushed"* ]]; echo $?)"
check "tag は merge の commit に付く (= 古い main ではない)" "$([ "$(git rev-parse v1.0.0)" = "${MERGE}" ] && [ "$(git rev-parse v1.0.0)" != "${OLD}" ]; echo $?)"
check "tag は origin にも在る" "$([ "$(git ls-remote --tags origin v1.0.0 | cut -f1)" = "${MERGE}" ]; echo $?)"

check "着地したら、 origin に残っていた元の branch を消す" "$([ -z "$(git ls-remote --heads origin topic)" ] && [[ "${out}" == *"removed the merged branch topic"* ]]; echo $?)"

# --- 元の branch: 残す指定 / PR の後に動いていたら触らない / merge されなかったら触らない ---
scene keep yes "${PASS}"
land 7 --keep-branch >/dev/null
check "--keep-branch では branch を消す指定を付けない" "$(grep -qxF "pr merge 7 --squash --match-head-commit ${OLD}" "${FAKE_GH}/calls"; echo $?)"
check "--keep-branch では origin の branch も残す" "$([ -n "$(git ls-remote --heads origin topic)" ]; echo $?)"
HEAD_AT="${MERGE}" scene moved yes "${PASS}"
out="$(land 7)"; code=$?
check "PR の後に動いた branch は消さない (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [ -n "$(git ls-remote --heads origin topic)" ] && [[ "${out}" == *"has moved since the PR (left alone)"* ]]; echo $?)"
scene unmerged no "${PASS}"
land 7 >/dev/null
check "merge されなかった PR の branch は消さない" "$([ -n "$(git ls-remote --heads origin topic)" ]; echo $?)"

# --- the head that is merged is the head whose checks were awaited ---
scene head-moves yes "${PENDING}" "${PASS}"
echo "${MERGE}" > "${FAKE_GH}/moves"
out="$(land 7 --tag v4.0.0)"; code=$?
check "a head that moved during the wait is not merged (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"the head of #7 moved"* ]] && [ -z "$(git tag -l v4.0.0)" ]; echo $?)"
scene head-named-wrong yes "${PASS}"
out="$(land 7 --match-head "${MERGE}")"; code=$?
check "another head than the named one is refused before the wait (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && ! grep -q '^pr checks' "${FAKE_GH}/calls" && [[ "${out}" == *"not the named"* ]]; echo $?)"
scene head-named yes "${PASS}"
out="$(land 7 --match-head "${OLD}")"; code=$?
check "the named head is merged (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ]; echo $?)"

# --- the subject and the body reach both ways of merging ---
printf '%s\n' "the body" > "${WORK}/body.md"
scene text yes "${PASS}"
land 7 --subject "fix: a title" --body-file "${WORK}/body.md" >/dev/null
check "gh pr merge gets the subject and the body file" "$(grep -qxF "pr merge 7 --squash --delete-branch --match-head-commit ${OLD} --subject fix: a title --body-file ${WORK}/body.md" "${FAKE_GH}/calls"; echo $?)"
scene text-rest yes "${PASS}"
echo "GraphQL: Merge already in progress (mergePullRequest)" > "${FAKE_GH}/merge.err"
land 7 --subject "fix: a title" --body-file "${WORK}/body.md" >/dev/null
check "the REST merge gets the same text and head" "$(grep -qxF "api -X PUT repos/{owner}/{repo}/pulls/7/merge -f merge_method=squash -f sha=${OLD} -f commit_title=fix: a title -F commit_message=@${WORK}/body.md" "${FAKE_GH}/calls"; echo $?)"

# --- workflow は在るが、 base への pull_request で走る物が無い (= 全部 workflow_dispatch だけ) ---
dispatch_only() {   # dispatch_only: 場面の wf/ を、 3 つの書き方の workflow_dispatch だけの 6 本にする
    rm -rf "${FAKE_GH}/wf"; mkdir -p "${FAKE_GH}/wf"; echo 6 > "${FAKE_GH}/workflows"
    printf 'name: a\non: workflow_dispatch\njobs: {}\n' > "${FAKE_GH}/wf/a.yml"
    printf 'name: b\non: [workflow_dispatch]\n' > "${FAKE_GH}/wf/b.yml"
    printf 'on:\n  workflow_dispatch:\n    inputs:\n      x:\n        type: string\n' > "${FAKE_GH}/wf/c.yaml"
    printf '"on":\n  - workflow_dispatch\n' > "${FAKE_GH}/wf/d.yml"
    printf "'on': {workflow_dispatch: {}}\\n" > "${FAKE_GH}/wf/e.yml"
    printf '# pull_request: is only a comment here\non:   # the trigger\n  workflow_dispatch: # pull_request\n' > "${FAKE_GH}/wf/f.yml"
}
asked_checks() { grep -c '^pr checks' "${FAKE_GH}/calls"; }
# 数えるのは、 先頭に検査がまだ 1 本も載っていない時だけ (= 1 回目に見た検査の一覧が空の時)
scene private-dispatch no '[]'
echo PRIVATE > "${FAKE_GH}/visibility"; dispatch_only
out="$(TIMEOUT=2 land 7)"; code=$?
check "private の repo で 6 本が全部 workflow_dispatch だけなら、 検査を 1 回見て待たずに merge へ進む (exit ${code}): ${out}" "$([ "$(asked_checks)" = 1 ] && [ "$(merged)" = 1 ] && [[ "${out}" == *"private repo with no workflow that runs on a pull request to main or a push to topic"* ]]; echo $?)"
scene private-one-pr no '[]' "${PASS}"
echo PRIVATE > "${FAKE_GH}/visibility"; echo 2 > "${FAKE_GH}/workflows"
printf 'on: workflow_dispatch\n' > "${FAKE_GH}/wf/a.yml"; printf 'on:\n  pull_request:\n  workflow_dispatch:\n' > "${FAKE_GH}/wf/c.yaml"
out="$(land 7)"; code=$?
check "private の repo で 1 本でも pull_request で走れば、 数えた後も今どおり検査を待つ (exit ${code}): ${out}" "$([ "$(asked_checks)" = 2 ] && [ "$(merged)" = 1 ] && grep -q '^api repos/{owner}/{repo}/contents/.github/workflows/c.yaml ' "${FAKE_GH}/calls"; echo $?)"
scene public-dispatch no '[]'
echo 2 > "${FAKE_GH}/workflows"; printf 'on: workflow_dispatch\n' > "${FAKE_GH}/wf/ci.yml"; printf 'on: [workflow_dispatch]\n' > "${FAKE_GH}/wf/b.yml"
out="$(TIMEOUT=2 land 7)"; code=$?
check "公開の repo で全部 workflow_dispatch だけなら止まる (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(asked_checks)" = 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"public repo with no workflow that runs on a pull request to main"* ]]; echo $?)"

# --- on: の書き方ごとに、 PR (= base は main、 head は topic) の先頭に検査を作るかを読む (= 読み手を直に呼ぶ) ---
# 書き方を 1 本ずつ wait/ か nowait/ に置き、 束ごとに 1 回読む (= 数が合わない時だけ 1 本ずつ読んで名指す)
mkdir -p "${WORK}/forms/wait" "${WORK}/forms/nowait"
listens() {   # listens <作るか: wait|nowait> <名前> <workflow の本文>
    printf '%b' "$3" > "${WORK}/forms/$1/$2.yml"
}
judge_forms() {   # judge_forms <wait|nowait>: 束の全部が作る (wait) か、 全部が作らない (nowait) か
    local files=("${WORK}/forms/$1"/*.yml) each=0 got file
    [ "$1" = wait ] && each=1
    got="$(python3 "${READER}" --base main --head topic "${files[@]}")"
    check "on: の書き方 ${#files[@]} 本は全部 $1 (作る本数 ${got})" "$([ "${got}" = "$((each * ${#files[@]}))" ]; echo $?)"
    [ "${got}" = "$((each * ${#files[@]}))" ] && return
    for file in "${files[@]}"; do
        [ "$(python3 "${READER}" --base main --head topic "${file}")" = "${each}" ] \
            || echo "FAIL   on: の書き方 '$(basename "${file}" .yml)' は $1 でない"
    done
}
listens wait   string            'on: pull_request\n'
listens wait   string-quoted     'on: "pull_request_target"\n'
listens wait   list              'on: [push, pull_request]\n'
listens wait   list-block        'on:\n  - push\n  - pull_request\n'
listens wait   list-block-flush  'on:\n- push\n- pull_request\nname: x\n'
listens nowait list-flush-other  'on:\n- release\n- workflow_dispatch\njobs: {}\n'
listens wait   map               'on:\n  push:\n    branches: [main]\n  pull_request:\n    types: [opened, synchronize]\n'
listens wait   map-flow          'on: {push: {branches: [main]}, pull_request_target: {}}\n'
listens nowait string-other      'on: release\n'
listens nowait list-other        'on: [release, workflow_dispatch]\n'
listens nowait map-other         'on:\n  release:\n    types: [published]\n  push:\n    branches:\n      - main\n  schedule:\n    - cron: "0 0 * * *"\n'
listens nowait no-on             'name: reusable\njobs: {}\n'
# base の名前の絞り (= branches・branches-ignore。 pattern は GitHub の書き方)
listens wait   branch-named      'on:\n  pull_request:\n    branches: [main]\n'
listens nowait branch-other      'on:\n  pull_request:\n    branches:\n      - develop\n      - "release/**"\n'
listens wait   branch-glob       'on:\n  pull_request:\n    branches: ["ma*"]\n'
listens nowait branch-negated    'on:\n  pull_request:\n    branches: ["**", "!main"]\n'
listens nowait branch-ignored    'on:\n  pull_request:\n    branches-ignore: [main]\n'
listens wait   branch-not-ignored 'on:\n  pull_request:\n    branches-ignore: [develop]\n'
# head の branch (= topic) への push も PR の先頭に検査を作る (= 絞りは head の branch 名で当てる)
listens wait   push              'on: push\n'
listens wait   push-head         'on:\n  push:\n    branches: [topic]\n'
listens nowait push-main-only    'on:\n  push:\n    branches: [main]\n'
listens wait   push-not-ignored  'on:\n  push:\n    branches-ignore: [main]\n'
listens nowait push-tags-only    'on:\n  push:\n    tags: ["v*"]\n'
# 2 つ目の報告の形 (= workflow_dispatch だけで、 job は if: false)
listens nowait dispatch-if-false 'name: ci\non:\n  workflow_dispatch:\njobs:\n  run:\n    if: false\n    runs-on: ubuntu-latest\n    steps:\n      - run: task ci\n'
# 読めない形は「走る」 と数えて待つ (= 走る検査を待たずに merge すると赤のまま入る)
listens wait   anchor            'x: &t\n  pull_request:\non: *t\n'
listens wait   multi-document    'on: release\n---\non: pull_request\n'
listens wait   block-scalar      'on: |\n  push\n'
judge_forms wait
judge_forms nowait

# --- 器の道具へ merge したら、 その機械の取り込みを 1 回すぐ起こす ---
# 器の設定は temp の器の根の manifest/repos.toml (= 作り物の gh が答える repo は o/r なので、 道具は tools/r)
KICKS() { [ -f "${FAKE_KICK_LOG}" ] && wc -l < "${FAKE_KICK_LOG}" | tr -d ' ' || echo 0; }
platform_entry() {   # platform_entry <name> <url> <path> <branch> [<欄>...]  (= 器の一覧に、 この 1 行だけの道具を書く。 path の folder は clone として作る)
    mkdir -p "${AGENT_PLATFORM_ROOT}/manifest" "${AGENT_PLATFORM_ROOT}/$3" "${AGENT_PLATFORM_ROOT}/config/platform"
    rm -f "${AGENT_PLATFORM_ROOT}/config/platform/repos.toml" "${FAKE_KICK_LOG}" "${FAKE_KICK_FAIL}" "${FAKE_MARK_LOG}"
    { printf '[[repo]]\nname = "%s"\nurl = "%s"\npath = "%s"\nbranch = "%s"\n' "$1" "$2" "$3" "$4"; shift 4; printf '%s\n' "$@"; } \
        > "${AGENT_PLATFORM_ROOT}/manifest/repos.toml"
}
tool_entry() { platform_entry r git@github.com:o/r.git tools/r "$@"; }   # tool_entry <branch> [<欄>...]
scene kick-tracked yes "${PASS}"
tool_entry main 'auto_update = true'
out="$(land 7)"; code=$?
check "追う branch への merge で取り込みを 1 回だけ起こし、 道具の名前を言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 1 ] && [[ "${out}" == *"pr-land: kicked the platform update for r"* ]]; echo $?)"

# 起こす前に、 更新の印を置く (= 無ければ state/platform ごと作り、 在れば mtime を今にする)。 fake-kick が呼ばれた時の印の古さを見る
MARK="${AGENT_PLATFORM_ROOT}/state/platform/update-rerun"
MARKS() { tr '\n' ' ' < "${FAKE_MARK_LOG}" 2>/dev/null; }   # 起こすたびの印の古さ (秒。 無ければ none) を 1 行に
fresh() { [ "$1" != none ] && [ "$1" -le 5 ]; }
scene kick-mark yes "${PASS}"
tool_entry main 'auto_update = true'
rm -rf "${AGENT_PLATFORM_ROOT}/state/platform"
out="$(land 7)"; code=$?
check "印の folder が無くても作って、 起こす前に印を置く (exit ${code}, 起こした時の印の古さ: $(MARKS)): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 1 ] && fresh "$(MARKS)"; echo $?)"
scene kick-mark-stale yes "${PASS}"
tool_entry main 'auto_update = true'
mkdir -p "${AGENT_PLATFORM_ROOT}/state/platform"; touch -t 200001010000 "${MARK}"
out="$(land 7)"
check "古い印は mtime を今にしてから起こす (起こした時の印の古さ: $(MARKS)): ${out}" "$([ "$(KICKS)" = 1 ] && fresh "$(MARKS)"; echo $?)"
scene kick-mark-fails yes "${PASS}"
tool_entry main 'auto_update = true'
mkdir -p "${AGENT_PLATFORM_ROOT}/state"; rm -rf "${AGENT_PLATFORM_ROOT}/state/platform"; touch "${AGENT_PLATFORM_ROOT}/state/platform"
out="$(land 7)"; code=$?
rm -f "${AGENT_PLATFORM_ROOT}/state/platform"
check "印を置けなくても起こしは打ち、 merge は進めて、 理由を 1 行言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 1 ] && [ "$(MARKS)" = "none " ] && [[ "${out}" == *"pr-land: rerun mark not placed: "* ]] \
        && [[ "${out}" == *"pr-land: kicked the platform update for r"* ]]; echo $?)"

scene kick-branch yes "${PASS}"
tool_entry develop 'auto_update = true'
rm -rf "${AGENT_PLATFORM_ROOT}/state/platform"
out="$(land 7)"; code=$?
check "道具が追わない branch への merge では起こさず、 理由を言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 0 ] && [[ "${out}" == *"platform update not kicked: r follows develop, not main"* ]]; echo $?)"
check "起こさない時は印も置かない" "$([ ! -e "${MARK}" ]; echo $?)"

scene kick-unknown yes "${PASS}"
tool_entry main 'auto_update = true'
rm -rf "${AGENT_PLATFORM_ROOT}/tools/r"
out="$(land 7)"; code=$?
check "器に clone の無い repo では起こさず、 理由を言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 0 ] && [[ "${out}" == *"platform update not kicked: r has no clone"* ]]; echo $?)"

scene kick-listed yes "${PASS}"
tool_entry main 'auto_update = true'
printf '[[repo]]\nname = "other"\nurl = "git@github.com:o/other.git"\npath = "tools/other"\nbranch = "main"\nauto_update = true\n' > "${AGENT_PLATFORM_ROOT}/manifest/repos.toml"
out="$(land 7)"; code=$?
check "clone は在っても器の設定に無い repo では起こさない (exit ${code}): ${out}" \
    "$([ "$(KICKS)" = 0 ] && [[ "${out}" == *"platform update not kicked: r is not a tool of the platform"* ]]; echo $?)"

for field in 'auto_update = false' 'auto_update = true
freeze = "held for a test"'; do
    scene kick-held yes "${PASS}"
    tool_entry main "${field}"
    out="$(land 7)"
    check "取り込まれない道具 (${field//$'\n'/, }) では起こさない: ${out}" "$([ "$(KICKS)" = 0 ] && [[ "${out}" == *"platform update not kicked: r is "* ]]; echo $?)"
done

scene kick-personal yes "${PASS}"
tool_entry develop 'auto_update = true'
printf '[[repo]]\nname = "r"\nbranch = "main"\n' > "${AGENT_PLATFORM_ROOT}/config/platform/repos.toml"
out="$(land 7)"
check "この機械の設定が重なった追う branch で決める: ${out}" "$([ "$(KICKS)" = 1 ] && [[ "${out}" == *"kicked the platform update for r"* ]]; echo $?)"

scene kick-broken yes "${PASS}"
tool_entry main 'auto_update = true'
printf 'this is = = not toml\n' > "${AGENT_PLATFORM_ROOT}/config/platform/repos.toml"
out="$(land 7)"; code=$?
check "設定を読めない時は起こさず、 merge は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 0 ] && [[ "${out}" == *"platform update not kicked: the platform's repos.toml is unreadable"* ]]; echo $?)"

scene kick-fails yes "${PASS}"
tool_entry main 'auto_update = true'
touch "${FAKE_KICK_FAIL}"
out="$(land 7 --tag v9.0.0)"; code=$?
check "起こす命令が落ちても merge と tag は進み、 理由を 1 行言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 1 ] && [[ "${out}" == *"platform update not kicked: ${WORK}/fake-kick failed (Could not find service)"* ]] \
        && [[ "${out}" == *"v9.0.0 placed on ${MERGE:0:7} and pushed"* ]]; echo $?)"

scene kick-noplist yes "${PASS}"
tool_entry main 'auto_update = true'
mkdir -p "${WORK}/home"
out="$(HOME="${WORK}/home" env -u PR_LAND_KICK AGENT_TIER=tiers/P0 PR_LAND_GH="${WORK}/gh" PR_LAND_INTERVAL=0 PATH="${WORK}/nolaunchctl:${PATH}" bash "${LAND}" 7 2>&1)"; code=$?
check "既定の命令は plist の無い機械では起こさず、 理由を言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [[ "${out}" == *"platform update not kicked: ${WORK}/home/Library/LaunchAgents/com.synforger.platform-update.plist does not exist"* ]]; echo $?)"

# 道具は器の一覧の行の url の末尾の repo の名前で引き、 clone は行の path で見る (= 器の repo のように tools/ の外でもよい)
for url in git@github.com:o/r.git https://github.com/o/r.git https://github.com/o/r "${WORK}/mirrors/r"; do
    scene kick-url yes "${PASS}"
    platform_entry manifest "${url}" manifest main 'auto_update = true'
    out="$(land 7)"; code=$?
    check "url の末尾が repo の名前なら、 path が tools の外の道具も起こす (${url}) (exit ${code}): ${out}" \
        "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 1 ] && [[ "${out}" == *"pr-land: kicked the platform update for manifest"* ]]; echo $?)"
done
for url in git@github.com:o/r2.git git@github.com:o/xr.git https://github.com/o/r/other.git; do
    scene kick-nourl yes "${PASS}"
    tool_entry main 'auto_update = true'
    sed -i.bak "s|git@github.com:o/r.git|${url}|" "${AGENT_PLATFORM_ROOT}/manifest/repos.toml"
    out="$(land 7)"
    check "url の末尾が repo の名前と合わない道具は引かず、 path が合っても起こさない (${url}): ${out}" \
        "$([ "$(KICKS)" = 0 ] && [[ "${out}" == *"platform update not kicked: r is not a tool of the platform"* ]]; echo $?)"
done
scene kick-noclone yes "${PASS}"
platform_entry manifest git@github.com:o/r.git manifest main 'auto_update = true'
sed -i.bak 's|path = "manifest"|path = "emptied"|' "${AGENT_PLATFORM_ROOT}/manifest/repos.toml"
out="$(land 7)"
check "行の path に clone が無ければ起こさず、 その path を言う: ${out}" \
    "$([ "$(KICKS)" = 0 ] && [[ "${out}" == *"platform update not kicked: manifest has no clone at ${AGENT_PLATFORM_ROOT}/emptied"* ]]; echo $?)"

# merge の commit の木が PR の先頭の木と違う時だけ、 その commit の検査が済んでからもう 1 回起こす
trees() { echo "$1" > "${FAKE_GH}/tree.${MERGE}"; echo "$2" > "${FAKE_GH}/tree.${OLD}"; }   # trees <merge の木> <PR の先頭の木>
again_scene() {   # again_scene <名前> <merge の commit の run の行...>
    scene "$1" yes "${PASS}"; shift
    tool_entry main 'auto_update = true'
    trees treeA treeB
    [ $# -eq 0 ] || printf '%s\n' "$@" > "${FAKE_GH}/merge-runs"
}
reads() { grep -c "^run list --commit ${MERGE}" "${FAKE_GH}/calls"; }
NOT_AGAIN="platform update not kicked again:"

scene kick-same yes "${PASS}"
tool_entry main 'auto_update = true'
trees treeA treeA
out="$(land 7)"; code=$?
check "木が同じなら 1 回だけ起こし、 merge の commit の run を待たない (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 1 ] && [ "$(reads)" = 0 ] && [[ "${out}" != *"again"* ]]; echo $?)"

again_scene kick-again pending pending pass
out="$(land 7)"; code=$?
check "木が違えば、 run が全部済むまで待ってからもう 1 回起こす (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 2 ] && [ "$(reads)" = 3 ] \
        && [ "$(sed -n 1p "${FAKE_KICK_LOG}")" = "after 0 reads of the merge runs" ] && [ "$(sed -n 2p "${FAKE_KICK_LOG}")" = "after 3 reads of the merge runs" ] \
        && [[ "${out}" == *"pr-land: kicked the platform update again after the checks of ${MERGE:0:7}"* ]]; echo $?)"

again_scene kick-again-mark pending pass
out="$(land 7)"
check "2 回目の起こしの前にも印を置き直す (= 1 回目の後に印が古くなっていても、 起こした時の印の古さは両方とも新しい: $(MARKS)): ${out}" \
    "$([ "$(KICKS)" = 2 ] && fresh "$(sed -n 1p "${FAKE_MARK_LOG}")" && fresh "$(sed -n 2p "${FAKE_MARK_LOG}")"; echo $?)"

again_scene kick-again-long pending pending pass
printf '%s\n' 0 5 100 190 > "${FAKE_GH}/clock"
out="$(land 7)"; code=$?
check "2 回目の起こしの前に merge の commit の run を 60 秒より長く待ったら、 待った秒を 1 行言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 2 ] && [[ "${out}" == *"pr-land: waited 90s for the runs on ${MERGE:0:7}"$'\n'"pr-land: kicked the platform update again after the checks of ${MERGE:0:7}"* ]]; echo $?)"
again_scene kick-again-edge pending pass
printf '%s\n' 0 5 100 160 > "${FAKE_GH}/clock"
out="$(land 7)"
check "2 回目の起こしの前の待ちがちょうど 60 秒なら、 待った秒を言わない: ${out}" "$([[ "${out}" != *"waited "* ]] && [[ "${out}" == *"kicked the platform update again"* ]]; echo $?)"
again_scene kick-again-long-red pending fail
printf '%s\n' 0 5 100 400 > "${FAKE_GH}/clock"
out="$(land 7)"
check "run が赤で終わった長い待ちも、 待った秒を言ってから理由を言う: ${out}" \
    "$([[ "${out}" == *"pr-land: waited 300s for the runs on ${MERGE:0:7}"$'\n'"pr-land: ${NOT_AGAIN} a run on ${MERGE:0:7} did not pass"* ]]; echo $?)"
scene kick-same-long yes "${PASS}"
tool_entry main 'auto_update = true'
trees treeA treeA
printf '%s\n' 0 5 100 900 > "${FAKE_GH}/clock"
out="$(land 7)"
check "木が同じで待たなければ、 待った秒の行は出ない: ${out}" "$([[ "${out}" != *"waited "* ]]; echo $?)"

again_scene kick-again-tag pass
out="$(land 7 --tag v10.0.0)"; code=$?
check "run が最初から緑ならすぐ 2 回目を起こし、 tag も打つ (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 2 ] && [ "$(reads)" = 1 ] && [[ "${out}" == *"v10.0.0 placed on ${MERGE:0:7} and pushed"* ]]; echo $?)"

again_scene kick-red pending fail
out="$(land 7)"; code=$?
check "run が赤なら 2 回目を起こさず、 理由を 1 行言い、 merge は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 1 ] && [[ "${out}" == *"${NOT_AGAIN} a run on ${MERGE:0:7} did not pass"* ]]; echo $?)"

again_scene kick-slow pending
out="$(TIMEOUT=3 land 7)"; code=$?
check "run が上限までに済まなければ 2 回目を起こさず、 理由を 1 行言い、 merge は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 1 ] && [[ "${out}" == *"${NOT_AGAIN} the runs on ${MERGE:0:7} did not finish in 3s"* ]]; echo $?)"

again_scene kick-norun
out="$(TIMEOUT=3 land 7)"; code=$?
check "run が 1 本も来なければ上限を待たずに切り、 2 回目を起こさず理由を言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 1 ] && [[ "${out}" == *"${NOT_AGAIN} no run was reported on ${MERGE:0:7}"* ]]; echo $?)"

again_scene kick-again-fails pass
echo 1 > "${FAKE_KICK_FAIL}"
out="$(land 7)"; code=$?
check "2 回目の起こしだけが落ちたら、 理由を 1 行言い、 merge は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 2 ] && [[ "${out}" == *"pr-land: kicked the platform update for r"* ]] \
        && [[ "${out}" == *"${NOT_AGAIN} ${WORK}/fake-kick failed (Could not find service)"* ]]; echo $?)"

scene kick-no-trees yes "${PASS}"
tool_entry main 'auto_update = true'
out="$(land 7)"; code=$?
check "木を読めない時は 2 回目を起こさず、 理由を言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(KICKS)" = 1 ] && [ "$(reads)" = 0 ] && [[ "${out}" == *"${NOT_AGAIN} could not read the trees of ${MERGE:0:7}"* ]]; echo $?)"

scene kick-untracked-again yes "${PASS}"
tool_entry develop 'auto_update = true'
trees treeA treeB
printf '%s\n' pass > "${FAKE_GH}/merge-runs"
out="$(land 7)"
check "最初の起こしをしなかった時は、 木が違っても run を待たず 2 回目も起こさない: ${out}" \
    "$([ "$(KICKS)" = 0 ] && [ "$(reads)" = 0 ] && [[ "${out}" != *"again"* ]]; echo $?)"

# --- もう 1 台の機械の取り込みも、 同じ時に起こす (= 相手の名前は器の client の設定の `agent_message_peers` から読む) ---
PEER_CONFIG="${AGENT_PLATFORM_ROOT}/config/claude-pwa-client/config.json"
PEERS_LOG() { [ -f "${FAKE_PEER_LOG}" ] && tr '\n' ' ' < "${FAKE_PEER_LOG}" || true; }
peer_scene() {   # peer_scene <名前> <peers の JSON>  (= 追う道具の場面に、 この peers の設定を置く)
    scene "$1" yes "${PASS}"
    tool_entry main 'auto_update = true'
    rm -f "${FAKE_PEER_LOG}" "${FAKE_PEER_FAIL}"
    mkdir -p "$(dirname "${PEER_CONFIG}")"
    printf '{"machine_name": "company", "agent_message_peers": %s}\n' "$2" > "${PEER_CONFIG}"
}

peer_scene peer-one '{"home": {"url": "https://h.example", "address": "100.64.0.2"}}'
out="$(land 7)"; code=$?
check "設定の相手の名前で 1 回起こし、 この機械も 1 回起こす (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 1 ] && [ "$(PEERS_LOG)" = "home " ] \
        && [[ "${out}" == *"pr-land: kicked the platform update for r"$'\n'"pr-land: kicked the platform update on home"* ]]; echo $?)"

# 起こしは、 merge を確かめた直後に打つ (= 元の branch の削除と merge の記録より前)。 この機械と相手を起こす命令が呼ばれた時の、
# origin の branch の有無と、 merge の記録のために PR を読んだ回数を、 呼ばれた順に order.log へ足す作り物で見る
cat > "${WORK}/fake-order" <<'ORDER'
#!/bin/bash
echo "$1 branch=$([ -n "$(git ls-remote --heads origin topic)" ] && echo present || echo gone) record-reads=$(grep -c mergedAt "${FAKE_GH}/calls")" >> "${FAKE_ORDER_LOG}"
ORDER
printf '#!/bin/bash\nexec "%s/fake-order" local\n' "${WORK}" > "${WORK}/fake-kick-order"
printf '#!/bin/bash\nexec "%s/fake-order" "peer-$1"\n' "${WORK}" > "${WORK}/fake-peer-order"
chmod +x "${WORK}/fake-order" "${WORK}/fake-kick-order" "${WORK}/fake-peer-order"
export FAKE_ORDER_LOG="${WORK}/order.log"
peer_scene kick-first '{"home": {}}'
rm -f "${FAKE_ORDER_LOG}"
out="$(AGENT_TIER=tiers/P0 PR_LAND_KICK="${WORK}/fake-kick-order" PR_LAND_PEER_KICK="${WORK}/fake-peer-order" PR_LAND_GH="${WORK}/gh" PR_LAND_INTERVAL=0 bash "${LAND}" 7 2>&1)"; code=$?
check "起こしは元の branch の削除と merge の記録より前に打たれ、 その後で削除と記録が行われる (exit ${code}, 呼ばれた順: $(tr '\n' ',' < "${FAKE_ORDER_LOG}")): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(cat "${FAKE_ORDER_LOG}")" = "$(printf 'local branch=present record-reads=0\npeer-home branch=present record-reads=0')" ] \
        && [ -z "$(git ls-remote --heads origin topic)" ] && [ "$(grep -c mergedAt "${FAKE_GH}/calls")" = 1 ]; echo $?)"

peer_scene peer-two '{"home": {}, "office": {}}'
out="$(land 7)"
check "相手が 2 台なら 1 台ずつ名前で起こす: ${out}" \
    "$([ "$(PEERS_LOG)" = "home office " ] && [[ "${out}" == *"kicked the platform update on home"* ]] && [[ "${out}" == *"kicked the platform update on office"* ]]; echo $?)"

peer_scene peer-fails '{"home": {}, "office": {}}'
echo "home 0" > "${FAKE_PEER_FAIL}"
out="$(land 7 --tag v11.0.0)"; code=$?
check "相手の命令が落ちたら理由を 1 行言い、 後の相手・merge・tag は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(PEERS_LOG)" = "home office " ] \
        && [[ "${out}" == *"pr-land: peer update not kicked: home: peer refused"* ]] && [[ "${out}" == *"kicked the platform update on office"* ]] \
        && [[ "${out}" == *"v11.0.0 placed on ${MERGE:0:7} and pushed"* ]]; echo $?)"

peer_scene peer-local-fails '{"home": {}}'
touch "${FAKE_KICK_FAIL}"
out="$(land 7)"; code=$?
check "この機械の起こしが落ちても、 相手へは起こす (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(PEERS_LOG)" = "home " ] && [[ "${out}" == *"platform update not kicked: ${WORK}/fake-kick failed"* ]] \
        && [[ "${out}" == *"kicked the platform update on home"* ]]; echo $?)"

peer_scene peer-none '{}'
out="$(land 7)"; code=$?
check "相手が 1 台も書かれていなければ起こさず、 理由を言い、 この機械は起こす (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 1 ] && [ -z "$(PEERS_LOG)" ] && [[ "${out}" == *"pr-land: peer update not kicked: no peer is configured in ${PEER_CONFIG}"* ]]; echo $?)"

peer_scene peer-broken '{}'
printf 'not json\n' > "${PEER_CONFIG}"
out="$(land 7)"; code=$?
check "client の設定を読めなければ起こさず、 理由を言い、 merge は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ -z "$(PEERS_LOG)" ] && [[ "${out}" == *"pr-land: peer update not kicked: ${PEER_CONFIG} is unreadable"* ]]; echo $?)"

peer_scene peer-noconfig '{}'
rm -f "${PEER_CONFIG}"
out="$(land 7)"
check "client の設定が無い機械では起こさず、 理由を言う: ${out}" \
    "$([ -z "$(PEERS_LOG)" ] && [[ "${out}" == *"pr-land: peer update not kicked: ${PEER_CONFIG} does not exist on this machine"* ]]; echo $?)"

peer_scene peer-untracked '{"home": {}}'
tool_entry develop 'auto_update = true'
out="$(land 7)"
check "器の道具でない merge (追わない branch) では、 相手へも起こさず、 相手の行も言わない: ${out}" \
    "$([ -z "$(PEERS_LOG)" ] && [[ "${out}" != *"peer update"* ]] && [[ "${out}" != *" on home"* ]]; echo $?)"

peer_scene peer-again '{"home": {}}'
trees treeA treeB
printf '%s\n' pending pass > "${FAKE_GH}/merge-runs"
out="$(land 7)"; code=$?
check "木が違えば、 run が済んだ後に相手へももう 1 回起こす (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(KICKS)" = 2 ] && [ "$(PEERS_LOG)" = "home home " ] \
        && [[ "${out}" == *"pr-land: kicked the platform update on home again after the checks of ${MERGE:0:7}"* ]]; echo $?)"

peer_scene peer-again-red '{"home": {}}'
trees treeA treeB
printf '%s\n' pending fail > "${FAKE_GH}/merge-runs"
out="$(land 7)"
check "run が赤なら相手へも起こし直さない: ${out}" \
    "$([ "$(PEERS_LOG)" = "home " ] && [[ "${out}" == *"${NOT_AGAIN} a run on ${MERGE:0:7} did not pass"* ]] && [[ "${out}" != *"on home again"* ]]; echo $?)"

peer_scene peer-again-fails '{"home": {}}'
trees treeA treeB
printf '%s\n' pass > "${FAKE_GH}/merge-runs"
echo "home 1" > "${FAKE_PEER_FAIL}"
out="$(land 7)"; code=$?
check "相手への 2 回目だけが落ちたら、 理由を 1 行言い、 merge は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(PEERS_LOG)" = "home home " ] \
        && [[ "${out}" == *"pr-land: kicked the platform update on home"$'\n'* ]] && [[ "${out}" == *"pr-land: peer update not kicked again: home: peer refused"* ]]; echo $?)"

peer_scene peer-first-failed-no-again '{"home": {}}'
trees treeA treeB
printf '%s\n' pass > "${FAKE_GH}/merge-runs"
echo "home 0" > "${FAKE_PEER_FAIL}"
out="$(land 7)"
check "最初に起こせなかった相手へは、 2 回目も起こさない: ${out}" "$([ "$(PEERS_LOG)" = "home " ]; echo $?)"

# 既定の命令は `tabs peer-update <名前>` (= PATH の先頭に作り物の tabs を置く。 PR_LAND_PEER_KICK は渡さない)
peer_scene peer-default '{"home": {}}'
mkdir -p "${WORK}/fake-bin"
printf '#!/bin/bash\necho "$*" >> "${FAKE_PEER_LOG}"\n' > "${WORK}/fake-bin/tabs"; chmod +x "${WORK}/fake-bin/tabs"
out="$(AGENT_TIER=tiers/P0 PR_LAND_KICK="${WORK}/fake-kick" PR_LAND_GH="${WORK}/gh" PR_LAND_INTERVAL=0 PATH="${WORK}/fake-bin:${PATH}" bash "${LAND}" 7 2>&1)"
check "既定の命令は tabs peer-update に相手の名前を付けて呼ぶ: ${out}" \
    "$([ "$(PEERS_LOG)" = "peer-update home " ] && [[ "${out}" == *"kicked the platform update on home"* ]]; echo $?)"

peer_scene peer-no-tabs '{"home": {}}'
# PATH は、 この機械の命令から tabs だけを抜いた folder 1 つ (= python3 の folder には client の tabs が、 /usr/bin には macOS の端末の tabs が
# 在りうるので、 folder を並べると本物を呼ぶ)
mkdir -p "${WORK}/no-tabs-bin"
ln -s "$(command -v python3)" "$(command -v bash)" "${WORK}/no-tabs-bin"
ln -s /usr/bin/* /bin/* "${WORK}/no-tabs-bin" 2>/dev/null   # 同じ名前は先の物を残す
rm -f "${WORK}/no-tabs-bin/tabs"
out="$(AGENT_TIER=tiers/P0 PR_LAND_KICK="${WORK}/fake-kick" PR_LAND_GH="${WORK}/gh" PR_LAND_INTERVAL=0 LC_ALL=C PATH="${WORK}/no-tabs-bin" bash "${LAND}" 7 2>&1)"; code=$?
check "tabs が無い機械では相手へ起こせず、 理由を言い、 merge は進める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [[ "${out}" == *"pr-land: peer update not kicked: home: "*"tabs: command not found"* ]]; echo $?)"
rm -f "${PEER_CONFIG}" "${FAKE_PEER_LOG}" "${FAKE_PEER_FAIL}"

# --- 題が fix の PR が、 既に在る試験の期待の行を消すか書き換える時は、 理由の 1 行が無ければ merge しない ---
fixing() {   # fixing <場面の名前> <題>  (= 差分は標準入力)
    scene "$1" yes "${PASS}"
    echo "$2" > "${FAKE_GH}/title"
    cat > "${FAKE_GH}/diff"
}
waited_for_checks() { grep -c '^pr checks' "${FAKE_GH}/calls"; }
CHANGED_ASSERT='diff --git a/tests/test_sum.py b/tests/test_sum.py
--- a/tests/test_sum.py
+++ b/tests/test_sum.py
@@ -1,3 +1,3 @@
 def test_sum():
     total = add(1, 2)
-    assert total == 3
+    assert total == 4'

fixing expect-changed "fix(sum): count the carried one" <<< "${CHANGED_ASSERT}"
out="$(land 7)"; code=$?
check "fix の PR が期待の行を書き換えたら、 検査を待たずに止め、 file と行と足す 1 行を言う (exit ${code}): ${out}" \
    "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [ "$(waited_for_checks)" = 0 ] \
        && [[ "${out}" == *"tests/test_sum.py:3: assert total == 3"* ]] && [[ "${out}" == *"Expectation-change: <"* ]]; echo $?)"

fixing expect-explained "fix(sum): count the carried one" <<< "${CHANGED_ASSERT}"
printf 'Counts the carry.\n\nExpectation-change: the old total ignored the carried one\r\n' > "${FAKE_GH}/body"
out="$(land 7)"; code=$?
check "本文に理由の 1 行が在れば merge する (exit ${code}): ${out}" "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ]; echo $?)"

fixing expect-placeholder "fix: count the carried one" <<< "${CHANGED_ASSERT}"
printf 'Expectation-change: <where it was decided, or why the old expectation was wrong>\nExpectation-change:\n' > "${FAKE_GH}/body"
out="$(land 7)"; code=$?
check "書き方の見本のままの行と空の行は、 理由に数えない (exit ${code}): ${out}" "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ]; echo $?)"

fixing expect-feature "feat(sum): count the carried one" <<< "${CHANGED_ASSERT}"
out="$(land 7)"; code=$?
check "題が fix でない PR は差分を読まずに merge する (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ] && [ "$(grep -c '^pr diff' "${FAKE_GH}/calls")" = 0 ]; echo $?)"

fixing expect-added "fix: cover the empty list" <<'DIFF'
diff --git a/tests/test_empty.py b/tests/test_empty.py
new file mode 100644
--- /dev/null
+++ b/tests/test_empty.py
@@ -0,0 +1,2 @@
+def test_empty():
+    assert add() == 0
diff --git a/tests/test_sum.py b/tests/test_sum.py
--- a/tests/test_sum.py
+++ b/tests/test_sum.py
@@ -1,4 +1,6 @@
+def test_zero():
+    assert add(0, 0) == 0
 def test_sum():
-    total = add(1, 2)
+    total = add(2, 1)
     assert total == 3
diff --git a/src/sum.py b/src/sum.py
--- a/src/sum.py
+++ b/src/sum.py
@@ -1 +1 @@
-assert LIMIT == 3
+assert LIMIT == 4
DIFF
out="$(land 7)"; code=$?
check "試験を足しただけ・期待でない行の変更・試験でない file の assert では止めない (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ]; echo $?)"

fixing expect-moved "fix: split the sum tests" <<'DIFF'
diff --git a/tests/test_old.py b/tests/test_renamed.py
similarity index 100%
rename from tests/test_old.py
rename to tests/test_renamed.py
diff --git a/tests/test_sum.py b/tests/test_sum.py
--- a/tests/test_sum.py
+++ b/tests/test_sum.py
@@ -1,4 +1,2 @@
-def test_carry():
-    assert add(9, 1) == 10
 def test_sum():
     assert add(1, 2) == 3
diff --git a/tests/test_carry.py b/tests/test_carry.py
new file mode 100644
--- /dev/null
+++ b/tests/test_carry.py
@@ -0,0 +1,2 @@
+def test_carry():
+    assert add(9, 1) == 10
DIFF
out="$(land 7)"; code=$?
check "名前を変えただけの試験と、 新しい試験の file へ移した期待の行では止めない (exit ${code}): ${out}" \
    "$([ "${code}" -eq 0 ] && [ "$(merged)" = 1 ]; echo $?)"

fixing expect-shell "fix(cli): say the count once" <<'DIFF'
diff --git a/tests/test-cli.sh b/tests/test-cli.sh
--- a/tests/test-cli.sh
+++ b/tests/test-cli.sh
@@ -4,4 +4,4 @@
 out="$(run)"
 check "the count is said" \
-    "$([ "${out}" = "3 rows" ]; echo $?)"
+    "$([ "${out}" = "4 rows" ]; echo $?)"
 echo done
diff --git a/app/list.bats b/app/list.bats
deleted file mode 100644
--- a/app/list.bats
+++ /dev/null
@@ -1,3 +0,0 @@
-@test "lists" {
-  [ "$output" = "a b" ]
-}
diff --git a/web/list.test.ts b/web/list.test.ts
--- a/web/list.test.ts
+++ b/web/list.test.ts
@@ -2,3 +2,2 @@
   const rows = list();
-  expect(rows).toHaveLength(2);
   render(rows);
DIFF
out="$(land 7)"; code=$?
check "shell の続きの行・消した bats の比べ・消した expect も当てる (exit ${code}): ${out}" \
    "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *'tests/test-cli.sh:6: "$([ "${out}" = "3 rows" ]; echo $?)"'* ]] \
        && [[ "${out}" == *'app/list.bats:2: [ "$output" = "a b" ]'* ]] && [[ "${out}" == *"web/list.test.ts:3: expect(rows).toHaveLength(2);"* ]]; echo $?)"

fixing expect-unreadable "fix: a diff too large to read" <<< ""
rm "${FAKE_GH}/diff"
out="$(land 7)"; code=$?
check "fix の PR の差分を読めない時は、 理由の行が無ければ止める (exit ${code}): ${out}" \
    "$([ "${code}" -eq 1 ] && [ "$(merged)" = 0 ] && [[ "${out}" == *"could not read the diff"* ]]; echo $?)"

# --- 使い方の誤り ---
scene usage yes "${PASS}"
for args in "" "--squash" "seven" "7 --rebase" "7 --tag" "7 --subject" "7 --body-file" "7 --body-file /nonexistent/body" "7 --match-head" "7 --match-head abc123"; do
    # shellcheck disable=SC2086
    land ${args} >/dev/null; code=$?
    check "使い方の誤りは何もせずに返す: '${args}' (exit ${code})" "$([ "${code}" -eq 2 ] && [ "$(merged)" = 0 ]; echo $?)"
done

if [ "${fails}" -eq 0 ]; then
    echo "PASS: ${cases} cases"
else
    echo "FAIL: ${fails}/${cases}"
    exit 1
fi
