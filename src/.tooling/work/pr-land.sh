#!/bin/bash
# =============================================================================
# pr-land.sh — PR を、 検査が通ったのを確かめてから merge し、 merge されたのを確かめてから tag を打つ
# =============================================================================
#   bash <エージェントの folder>/.tooling/work/pr-land.sh <PR 番号か PR の URL> [--repo <owner/name>] [--squash|--merge] [--tag <名前>]
#       [--keep-branch] [--match-head <sha>] [--subject <text>] [--body-file <file>] [--author-email <住所>]
#   (= 既定は、 その PR の repo の中で打つ。 型へ上げた PR なら型の worktree の中。 merge の仕方の既定は --squash。
#   別の repo の PR (= 番人など) は、 今いる folder が何の repo でも、 `--repo <owner/name>` か PR の URL
#   (`https://github.com/<owner>/<name>/pull/<番号>`) で名指して merge する。 名指した時は gh の操作が全部その repo へ向き、
#   元の branch の掃除も API で行う。 `--tag` は今いる folder の clone に打つので、 名指した repo とは一緒に使えない。
#   gh の口座は今いる folder の direnv が決める。 別の持ち主の repo は、 その持ち主の folder の口座を `PR_LAND_GH` で渡す)
#
# 何のために在るか (= 手で続けて打って 2 種類の誤りが出た):
#   - 検査の結果を見ないまま merge した。 PR を作った直後は検査がまだ 1 つも登録されておらず、
#     `gh pr checks --watch` は「検査なし」 で即座に戻る。 続けて打った merge がそのまま通る
#   - merge されていないのに tag を打った。 merge が衝突で止まっても、 続けて打った tag は古い main に付く
#
# やること:
#   0. その番号の PR が対象の repo (= 名指した repo、 無ければ今いる folder の repo) に無ければ、 待たずに止まる
#   1. 検査が 1 つ以上登録され、 全部が終わるまで待つ。 1 つでも落ちていれば止まる (= merge しない)。
#      通った時は `pr-land: #<n> checks passed (<数>) after <待った秒>s`、 落ちて止まる時も `after <待った秒>s` を添える
#      (= 待ちが妥当かを、 出力だけを読むタブが決められるように)。 待ちが WAIT_BREAKDOWN_SEC (= 60 秒) を超えた通った時だけ、
#      続けて `pr-land: #<n> the checks that took longest: <名前> <秒>s, ...` を、 検査ごとの startedAt から completedAt までの
#      秒が長い順に 3 本まで言う (= 秒を読めない時は `pr-land: #<n> the checks' own seconds could not be read`。 merge は止めない)
#      ただし private の repo で、 PR の先頭に検査を作る workflow (= base への pull request か、 head の branch への push で
#      走る物) が 1 本も無い時は待たない (= 検査は来ない。 決まりでは、 private の repo の検査は merge の前に手元で流す `task ci` (= 差分から選んだ試験) で、
#      それを流してから打つ)。 公開の repo は Actions の結果で判定するので、 検査を作る workflow が無ければ止まる。
#      作るかを数えるのは、 先頭に検査がまだ 1 本も載っていない時だけ (= 載っていれば数えずに待つ)。 base の
#      `.github/workflows/` の各 file の `on:` を lib/pr_workflows.py で読み、 読めない file と、 folder を読めない時は
#      作ると数える (= 待つ側に倒す。 空待ちは遅いだけだが、 来る検査を待たずに merge すると赤のまま入る)
#      gh が repo の公開・非公開を読めない時は、 待たずに止まる (= 使っている口座がその repo を見られないので、
#      検査も読めず、 待っても必ず時間切れになる)
#      The head is read before the wait, and only that head is merged: a head that moved during the wait was
#      not checked, so the script stops (--match-head names the head the caller read). --subject and --body-file
#      set the merge commit's text on both ways of merging
#   1a. 検査を待つ前に、 題が fix の PR が既に在る試験の期待の行を消すか書き換えていないかを見る。 していて、 本文に
#      `Expectation-change: <どこで決まったか、 または元の期待が誤りだった訳>` の行が無ければ止まる (= 判定は lib/expectation_change.py)。
#      差分を読めない時も、 その行が無ければ止まる
#   2. merge して、 PR の状態が MERGED になったのを読んで確かめる。 なっていなければ、 gh が最後に出した 1 行を
#      添えて止まる。 GraphQL の口が「Merge already in progress」 と答えた時は、 GitHub の側に処理中の merge が
#      残っていて同じ口では通らないので、 REST の口へ PR の先頭の sha を付けて 1 回だけ頼み直す。
#      確かめたら `pr-land: #<n> merged into <base> (<7 桁>)` を言い、 次の順で進む (= 取り込みを本番へ早く入れるため、 起こしを一番先に打つ。
#      起こしは branch の掃除と merge の記録の結果を使わないので、 それらは起こしの後。 起こしに要る repo の名前は検査を待つ前に読んである)
#      (a) merge した repo が器の道具 (= 器の設定の道具のうち、 `url` の末尾の repo の名前が merge した repo と同じ物で、
#      その `path` に clone が在り、 `auto_update` の道具で、 追う branch が merge した base) なら、 その機械の取り込み
#      (= launchd の `com.synforger.platform-update`、 10 分ごと) を `launchctl kickstart` で 1 回すぐ起こす
#      (= 次の定期を待たずに本番へ入る)。 取り込みは別の取り込みの最中に起こされると lock を待たずに抜けるので、
#      待たせる起動はせず launchd に任せる (= 走っている最中の kickstart は何もしない)。
#      起こす前 (= 1 回目も 2 回目も) に、 器の根の `state/platform/update-rerun` を作るか mtime を今にする (= 更新が走っている最中に
#      起こしても、 その回の終わりにもう 1 回回してもらう印。 `state/platform/` が無ければ作る。 置けなくても起こしは打ち、
#      `pr-land: rerun mark not placed: <理由>` の 1 行を言う。 起こさない時は置かない)
#      起こした時は `pr-land: kicked the platform update for <道具>`、 起こさなかった時 (= 道具でない・追わない branch・
#      clone が無い・plist が無い・命令が落ちた) は `pr-land: platform update not kicked: <理由>` の 1 行を言う
#      (b) もう 1 台の機械の取り込みも、 同じ時に起こす (= 10 分ごとの見回りを待たずに、 自宅への配備まで入る)。 起こす相手は、 器の
#      `config/claude-pwa-client/config.json` の `agent_message_peers` の名前の全部 (= 固定で書かない) で、 1 台ずつ `tabs peer-update <名前>`
#      (= 相手の backend に、 器の更新を起こすことだけを頼む口。 終了コード 0 = 起こした、 0 以外 = 起こせなかった。 標準エラーに理由) を打つ。
#      起こした時は `pr-land: kicked the platform update on <名前>`、 起こせなかった時 (= 相手が 1 台も無い・設定を読めない・命令が無い・
#      命令が落ちた) は `pr-land: peer update not kicked: <理由>` の 1 行を言い、 merge と後の手は止めない。 この機械の plist が無くても
#      相手へは起こす。 pr-land を通らない merge は、 相手の 10 分ごとの見回りが受ける
#      (c) 元の branch が remote に残っていれば消す (= `gh pr merge --delete-branch` は、 その branch が別の
#      作業場所で開かれている時や repo の設定によって、 何も言わずに残すことがある)
#      (d) merge が済んだら、 器の state/ci-runs/pr-land.jsonl に 1 行 (= 検査を待った秒・PR の先頭の commit から merge までの秒・merge を打った階層) を
#      書く (= merge_full_run.py after-merge。 書くだけで、 全部の試験は起こさない。 書けない時も merge は止めずに stderr に 1 行)。
#      全部の試験は、 区切り・版を出す前・洗い出しが要る時・長く回していない時に、 タブが `merge_full_run.py run` を手で打つ
#      (e) merge の commit の木が PR の先頭の commit の木と違う時 (= base が進んでいて、 取り込みは merge の commit の
#      Actions の run が済むまで取らない) だけ、 (a)(b) で 1 台でも起こせていれば、 (c)(d) の後に merge の commit の run が全部 completed に
#      なるまで待ち (= 上限は PR_LAND_TIMEOUT。 run が 1 本も来ない時は 60 秒 (= PR_LAND_TIMEOUT が短ければそれ) で切る。 待ちが
#      WAIT_BREAKDOWN_SEC を超えたら `pr-land: waited <秒>s for the runs on <merge の commit の 7 桁>` と言う)、 全部通ったら
#      この機械をもう 1 回起こして `pr-land: kicked the platform update again after the checks of <merge の commit の 7 桁>` と言う。
#      木が同じ時は、 PR で緑だった木がそのまま取られるので待たない。 run が赤の時・上限で切れた時・run が来ない時・木を読めない時・2 回目の命令が落ちた時は
#      起こさず `pr-land: platform update not kicked again: <理由>` の 1 行を言う。 どの場合も merge と後の手は止めない
#      相手へも、 この機械の 2 回目の起こしと同じ時に 1 回起こし直し
#      `pr-land: kicked the platform update on <名前> again after the checks of <7 桁>` (起こせなければ `peer update not kicked again: <名前>: <理由>`) と言う
#   3. --tag が在れば、 その PR の merge commit に tag を打って push する (= 2 が通った時だけ)
#
# 終了コード: 0 = 着地した / 1 = 止まった (= 理由を 1 行) / 2 = 使い方の誤り
# 調整 (= 環境変数): PR_LAND_TIMEOUT (= 検査を待つ上限の秒、 既定 900) / PR_LAND_INTERVAL (= 見に行く間隔の秒、 既定 2。 検査の終わりから merge までの待ちを縮めるため。 1 本の待ちは 1 分前後で API を 100 回以下しか呼ばない)
#   PR_LAND_GH (= gh の代わりに呼ぶコマンド。 既定は、 direnv が効く場所なら `direnv exec . gh`、 でなければ `gh`)
#   PR_LAND_KICK (= 取り込みを起こす代わりに呼ぶコマンド。 既定は `launchctl kickstart gui/<uid>/com.synforger.platform-update`。
#   差し替えた時は plist の有無を見ない) / PR_LAND_PEER_KICK (= もう 1 台を起こす代わりに呼ぶコマンド。 既定は `tabs peer-update`。
#   末尾に相手の名前を 1 つ付けて呼ぶ。 試験が本物の相手を叩かない) / AGENT_PLATFORM_ROOT (= 器の根。 既定は ~/agent-platform。 印もここへ置く)
#   PR_LAND_CLOCK (= 待った秒を測る時計の代わりに呼ぶコマンド。 今の時刻を秒の 1 つの数で出す。 既定は `date +%s`。 試験が待たずに長い待ちを作る)
# =============================================================================
set -uo pipefail

usage() { echo "usage: pr-land.sh <PR number or PR URL> [--repo <owner/name>] [--squash|--merge] [--tag <name>] [--keep-branch] [--match-head <sha>] [--subject <text>] [--body-file <file>] [--author-email <address>]" >&2; exit 2; }
how="--squash"; tag=""; keep=0; pr=""; named=""; subject=""; body_file=""; author=""; repo=""
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) [[ "${2:-}" =~ ^[^/[:space:]]+/[^/[:space:]]+$ ]] || usage; repo="$2"; shift ;;
        https://*/pull/[0-9]*)
            [[ "$1" =~ ^https://([^/]+)/([^/]+)/([^/]+)/pull/([0-9]+)/?$ ]] || usage
            repo="${BASH_REMATCH[2]}/${BASH_REMATCH[3]}"; pr="${BASH_REMATCH[4]}"
            [ "${BASH_REMATCH[1]}" = "github.com" ] || repo="${BASH_REMATCH[1]}/${repo}" ;;
        --squash|--merge) how="$1" ;;
        --tag) [ -n "${2:-}" ] || usage; tag="$2"; shift ;;
        --keep-branch) keep=1 ;;
        --match-head) [[ "${2:-}" =~ ^[0-9a-f]{40}$ ]] || usage; named="$2"; shift ;;
        --subject) [ -n "${2:-}" ] || usage; subject="$2"; shift ;;
        --body-file) [ -f "${2:-}" ] && [ -r "$2" ] || usage; body_file="$2"; shift ;;
        --author-email) [ -n "${2:-}" ] || usage; author="$2"; shift ;;   # 公開の repo で merge の author を noreply に固定する
        [0-9]*) pr="$1" ;;
        *) usage ;;
    esac
    shift
done
[ -n "${pr}" ] || usage
if [ -n "${repo}" ]; then
    [ -z "${tag}" ] || usage   # tag は今いる folder の clone に打つので、 名指した repo とは使えない
    export GH_REPO="${repo}"   # gh の pr・run・api (= {owner}/{repo} の置き換えも) は、 全部この repo へ向く
fi

TIMEOUT="${PR_LAND_TIMEOUT:-900}"
INTERVAL="${PR_LAND_INTERVAL:-2}"
if [ -n "${PR_LAND_GH:-}" ]; then
    read -r -a GH <<< "${PR_LAND_GH}"
elif command -v direnv >/dev/null 2>&1 && direnv exec . true >/dev/null 2>&1; then
    GH=(direnv exec . gh)      # path で決まる認証を使う (= 素の gh は別の口座のことがある)
else
    GH=(gh)
fi
gh_() { "${GH[@]}" "$@" 2>/dev/null; }
# `gh repo view` だけは GH_REPO を読まないので、 名指した repo を引数で渡す
repo_view() { gh_ repo view ${repo:+"${repo}"} "$@"; }
if [ -n "${PR_LAND_CLOCK:-}" ]; then read -r -a CLOCK <<< "${PR_LAND_CLOCK}"; else CLOCK=(date +%s); fi
now_sec() { "${CLOCK[@]}"; }
# 待ちがこれより長いと、 待った中身を 1 行足す (= 検査は 1 分に収まる物が多く、 1 分を超えた待ちが妥当かをタブが決められるように)
WAIT_BREAKDOWN_SEC=60
UPDATE_LABEL="com.synforger.platform-update"
UPDATE_PLIST="${HOME}/Library/LaunchAgents/${UPDATE_LABEL}.plist"
PLATFORM_ROOT="${AGENT_PLATFORM_ROOT:-${HOME}/agent-platform}"
# 走っている最中の更新に「終わったらもう 1 回」 を頼む印 (= 器の根からの path。 更新の側の約束と同じ file)
RERUN_MARK_FILE="state/platform/update-rerun"
if [ -n "${PR_LAND_KICK:-}" ]; then
    read -r -a KICK <<< "${PR_LAND_KICK}"
else
    KICK=(launchctl kickstart "gui/$(id -u)/${UPDATE_LABEL}")
fi
if [ -n "${PR_LAND_PEER_KICK:-}" ]; then
    read -r -a PEER_KICK <<< "${PR_LAND_PEER_KICK}"
else
    PEER_KICK=(tabs peer-update)
fi
stop() { echo "pr-land: stopped — $1" >&2; exit 1; }

# PR の先頭に検査を作る workflow の本数 (= 読めない時は空。 空は待つ側に数える)
listening_workflows() {
    [ "${workflows}" = "0" ] && { echo 0; return; }
    [ -n "${workflows}" ] && [ -n "${base}" ] || return
    local paths folder path file
    local -a files=()
    paths="$(gh_ api 'repos/{owner}/{repo}/contents/.github/workflows' -X GET -f ref="${base}" \
        -q '.[] | select(.name | test("\\.ya?ml$")) | .path')" || return
    folder="$(mktemp -d)"
    while IFS= read -r path; do
        [ -n "${path}" ] || continue
        file="${folder}/${#files[@]}.yml"
        gh_ api "repos/{owner}/{repo}/contents/${path}" -X GET -f ref="${base}" -H 'Accept: application/vnd.github.raw' \
            > "${file}" || rm -f "${file}"
        files+=("${file}")
    done <<< "${paths}"
    python3 "$(dirname "${BASH_SOURCE[0]}")/../lib/pr_workflows.py" --base "${base}" --head "${head_ref}" \
        ${files[@]+"${files[@]}"}
    rm -rf "${folder}"
}

# 検査を作る workflow が無い時: private は待たずに merge へ進み (= 0 を返す)、 公開の repo は止まる。 ほかは待ち続ける (= 1)
no_check_comes() {
    case "${visibility}" in
        PRIVATE) echo "pr-land: #${pr} is in a private repo with no workflow that runs on a pull request to ${base} or a push to ${head_ref}; its check is the task ci run before the merge, so nothing is awaited" ;;
        PUBLIC) stop "#${pr} is in a public repo with no workflow that runs on a pull request to ${base} or a push to ${head_ref}; a public repo is judged by its Actions (not merged)" ;;
        *) return 1 ;;
    esac
}

# 検査を待った秒が WAIT_BREAKDOWN_SEC を超えた時だけ、 一番長くかかった検査を 1 行言う (= 引数は待った秒。 秒を読めなくても merge は止めない)
say_longest_checks() {
    local checks longest
    [ "$1" -gt "${WAIT_BREAKDOWN_SEC}" ] || return 0
    checks="$(gh_ pr checks "${pr}" --json name,startedAt,completedAt)"
    if longest="$(printf '%s' "${checks}" | python3 "$(dirname "${BASH_SOURCE[0]}")/../lib/check_durations.py")"; then
        echo "pr-land: #${pr} the checks that took longest: ${longest}"
    else
        echo "pr-land: #${pr} the checks' own seconds could not be read"
    fi
}

# 1. 検査: PR の先頭に検査を作る workflow が在れば、 1 つ以上在って、 全部終わるまで待つ
visibility="$(repo_view --json visibility -q .visibility)"
# merge の確認から起こしまでの間に gh を呼ばないよう、 起こしと記録が使う repo の名前は検査を待つ前に読んでおく
slug="$(repo_view --json nameWithOwner -q .nameWithOwner)"
workflows="$(gh_ api 'repos/{owner}/{repo}/actions/workflows' -q .total_count)"
read -r pinned base head_ref <<< "$(gh_ pr view "${pr}" --json headRefOid,baseRefName,headRefName \
    -q '.headRefOid + " " + .baseRefName + " " + .headRefName')"
if [ -z "${visibility}" ]; then
    stop "gh could not read the repository of #${pr} (not merged). The account it uses may not see this repository:
  run it with GH_TOKEN, or PR_LAND_GH, set to an account that can"
elif [ -z "${pinned}" ]; then
    # 検査を待つ前に確かめる: 無い番号では `gh pr checks` が空を返し続け、 上限まで「検査なし」 で待つ
    stop "this repository ($(repo_view --json nameWithOwner -q .nameWithOwner)) has no #${pr} (not merged).
  Run pr-land inside the repository the PR belongs to, or name it with --repo <owner/name> or the PR's URL"
elif [ -n "${named}" ] && [ "${named}" != "${pinned}" ]; then
    stop "the head of #${pr} is ${pinned:0:7}, not the named ${named:0:7} (not merged)"
fi
# 不具合の直し (= 題が fix) に、 前に決めた期待の変更を混ぜない。 本文と差分は題が fix の時だけ読む
check_expectations() {
    local title body diff unreadable="" why
    title="$(gh_ pr view "${pr}" --json title -q .title)"
    [ -n "${title}" ] || stop "gh could not read the title of #${pr} (not merged)"
    [[ "${title}" == fix* ]] || return 0
    body="$(gh_ pr view "${pr}" --json body -q .body)"
    diff="$(gh_ pr diff "${pr}")" || unreadable=1
    why="$(printf '%s\n' "${diff}" | PR_TITLE="${title}" PR_BODY="${body}" PR_DIFF_UNREADABLE="${unreadable}" \
        python3 "$(dirname "${BASH_SOURCE[0]}")/../lib/expectation_change.py")" && return 0
    stop "#${pr} ${why:-the expectations of its tests could not be judged} (not merged)"
}
check_expectations
# PR の先頭の commit に付いた workflow の run のうち、 まだ終わっていない数 (= 読めなければ空)。 前の job の出力で後から
# 登録される job (matrix) は、 登録の前は検査に載らないが、 その run は全部の job が終わるまで completed にならない
runs_going() { gh_ run list --commit "${pinned}" --json status -q '[.[] | select(.status != "completed")] | length'; }
# 固定した先頭の commit に付いた検査 (check run と commit の status) の数 (= 読めなければ空)。 push の直後は、 GitHub が新しい
# 先頭の検査を登録する前に `gh pr checks` が前の先頭の結果を返すので、 先頭の sha の検査が 0 の間は通ったと読まない
checks_on_pinned() {
    local runs statuses
    runs="$(gh_ api "repos/{owner}/{repo}/commits/${pinned}/check-runs" -q .total_count 2>/dev/null)" || return 0
    statuses="$(gh_ api "repos/{owner}/{repo}/commits/${pinned}/status" -q .total_count 2>/dev/null)" || statuses=0
    [[ "${runs}" =~ ^[0-9]+$ ]] || return 0
    [[ "${statuses}" =~ ^[0-9]+$ ]] || statuses=0
    echo $((runs + statuses))
}
listening=""
counted=0
waiting=1
if [ "${workflows}" = "0" ]; then
    listening=0
    counted=1
    no_check_comes && waiting=0
fi
waited=0
wait_started="$(now_sec)"
checks_wait_sec=""
elapsed_sec() { echo $(($(now_sec) - wait_started)); }
checks_err="$(mktemp)"
trap 'rm -f "${checks_err}"' EXIT
while [ "${waiting}" = 1 ]; do
    verdict="$("${GH[@]}" pr checks "${pr}" --json name,bucket 2>"${checks_err}" | python3 -c '
import json, sys
try:
    checks = json.load(sys.stdin)
except ValueError:
    checks = []
buckets = [c.get("bucket") for c in checks]
bad = [c.get("name", "?") for c in checks if c.get("bucket") in ("fail", "cancel")]
if bad:
    print("fail " + ", ".join(bad))
elif not buckets:
    print("none")
elif "pending" in buckets:
    print("pending")
else:
    print("pass %d" % len(buckets))
')"
    case "${verdict}" in
        pass*)
            # 載っている検査が全部通っても、 run が走っていれば後から検査が足される (= 読めない時は検査だけで決める)
            # 載っている検査が前の先頭の物なら、 先頭の sha にはまだ検査が無い (= 読めない時は今までどおり検査で決める)
            going="$(runs_going)"
            on_head="$(checks_on_pinned)"
            if [ "${going:-0}" = "0" ] && [ "${on_head:-1}" != "0" ]; then
                checks_wait_sec="$(elapsed_sec)"
                echo "pr-land: #${pr} checks passed (${verdict#pass }) after ${checks_wait_sec}s"
                say_longest_checks "${checks_wait_sec}"; break
            fi
            verdict="pending" ;;
        fail*) stop "a check failed on #${pr}: ${verdict#fail } after $(elapsed_sec)s (not merged)" ;;
    esac
    # 読めない token は待っても読めない (= 「検査なし」 として上限まで待たない)
    if grep -q "Resource not accessible" "${checks_err}"; then
        stop "gh could not read the checks of #${pr} (not merged): this account's token may not read them.
  Run it with PR_LAND_GH (e.g. PR_LAND_GH=gh with GH_TOKEN) set to an account that can"
    fi
    # 検査がまだ 1 本も載っていない時だけ、 来るかを数える (= 1 回だけ。 載っていれば数えずに待つ)
    if [ "${verdict}" = "none" ] && [ "${counted}" = 0 ]; then
        counted=1
        listening="$(listening_workflows)"
        [ "${listening}" = "0" ] && no_check_comes && break
    fi
    if [ "${waited}" -ge "${TIMEOUT}" ]; then
        # 衝突のある PR には GitHub が pull_request の run を立てない (= Actions の切り替えでは直らない)
        if [ "${verdict}" = "none" ] && [ "$("${GH[@]}" pr view "${pr}" --json mergeStateStatus -q .mergeStateStatus 2>/dev/null)" = "DIRTY" ]; then
            stop "no check was ever reported on #${pr} in ${TIMEOUT}s (not merged): the PR conflicts with its base,
  and GitHub starts no pull_request run for a conflicting PR. Merge the base into the branch, resolve, push again"
        fi
        heard="${listening} workflow(s) on ${base} run on a pull request to it or a push to ${head_ref}"
        [ -n "${listening}" ] || heard="a workflow here may run on a pull request"
        [ "${verdict}" = "none" ] && stop "no check was ever reported on #${pr} in ${TIMEOUT}s (not merged).
  If the PR has no conflict, ${heard}, and GitHub created no run for this PR at all, GitHub's
  record of which workflow starts on which event is stale for this repository: turn the repository's
  Actions off and on again ('gh api -X PUT repos/{owner}/{repo}/actions/permissions -F enabled=false',
  then the same with '-F enabled=true' and the allowed_actions it had), then push to the PR again"
        stop "the checks on #${pr} did not finish in ${TIMEOUT}s (not merged)"
    fi
    sleep "${INTERVAL}"
    waited=$((waited + INTERVAL + 1))
done

[ -n "${checks_wait_sec}" ] || checks_wait_sec="$(elapsed_sec)"

# 2. merge して、 merge されたのを読んで確かめる
read_state() {
    local landed
    landed="$(gh_ pr view "${pr}" --json state,baseRefName,mergeCommit,headRefName,headRefOid -q '.state + " " + .baseRefName + " " + (.mergeCommit.oid // "-") + " " + .headRefOid + " " + .headRefName')"
    read -r state base commit head_at head <<< "${landed}"
    [ "${commit:-}" = "-" ] && commit=""
}
# gh の stderr の最後の 1 行 (= direnv が出す読み込みの行は除く)
last_error_line() { printf '%s\n' "$1" | grep -v 'direnv: ' | sed '/^[[:space:]]*$/d' | tail -n 1; }
now="$(gh_ pr view "${pr}" --json headRefOid -q .headRefOid)"
[ "${now}" = "${pinned}" ] || stop "the head of #${pr} moved from ${pinned:0:7} to ${now:0:7} during the wait (not merged).
  Run pr-land again to await the checks of the new head"
merge_args=(pr merge "${pr}" "${how}")
[ "${keep}" -eq 1 ] || merge_args+=(--delete-branch)
merge_args+=(--match-head-commit "${pinned}")
rest_args=(-f merge_method="${how#--}" -f sha="${pinned}")
if [ -n "${subject}" ]; then merge_args+=(--subject "${subject}"); rest_args+=(-f commit_title="${subject}"); fi
if [ -n "${body_file}" ]; then merge_args+=(--body-file "${body_file}"); rest_args+=(-F commit_message="@${body_file}"); fi
[ -n "${author}" ] && merge_args+=(--author-email "${author}")
merge_err="$("${GH[@]}" "${merge_args[@]}" 2>&1 >/dev/null)"
read_state
if [ "${state:-}" != "MERGED" ] && [[ "${merge_err}" == *"Merge already in progress"* ]] && [ -z "${author}" ]; then   # REST の merge は author を決められない
    echo "pr-land: GitHub answered 'Merge already in progress' on #${pr}; asking again through the REST merge with the head ${pinned:0:7}"
    rest_err="$("${GH[@]}" api -X PUT "repos/{owner}/{repo}/pulls/${pr}/merge" "${rest_args[@]}" 2>&1 >/dev/null)"
    merge_err="${rest_err:-${merge_err}}"
    read_state
fi
if [ "${state:-}" != "MERGED" ]; then
    said="$(last_error_line "${merge_err}")"
    reason="a conflict, or a rule of the branch"
    [ -n "${said}" ] && reason="gh: ${said#gh: }"
    stop "#${pr} is ${state:-unreadable} after the merge was asked for (${reason}); nothing was tagged"
fi
echo "pr-land: #${pr} merged into ${base} (${commit:0:7})"

# 取り込みを起こす命令を 1 回打つ (= 起こせたら 0。 落ちたら、 理由を 1 行だけ出して 1)
run_kick() {
    local said
    said="$("${KICK[@]}" 2>&1)" && return 0
    said="$(last_error_line "${said}")"
    echo "${KICK[0]} failed${said:+ (${said})}"
    return 1
}

# 取り込みを起こす前に、 器の更新へ 「走っている最中なら終わりにもう 1 回」 を頼む印を置く (= 無ければ作り、 在れば mtime を今にする。
# 走っている最中の kickstart は何もしないので、 その回が merge より前に fetch を済ませていると、 印が無ければ次の定期まで遅れる)。
# 置けなくても起こしは打つので、 理由を 1 行言うだけにする。 `$(...)` の中の run_kick では言葉が消えるので、 呼ぶ側が置く
place_rerun_mark() {
    local mark="${PLATFORM_ROOT}/${RERUN_MARK_FILE}" said
    if ! said="$(mkdir -p "$(dirname "${mark}")" 2>&1 && touch "${mark}" 2>&1)"; then
        echo "pr-land: rerun mark not placed: $(last_error_line "${said}")"
    fi
}

# もう 1 台の機械の名前 (= 器の `config/claude-pwa-client/config.json` の `agent_message_peers` の鍵。 1 行に 1 つ)。 読めない時は 1 で、 理由を 1 行出す
peer_names() {
    local config="${PLATFORM_ROOT}/config/claude-pwa-client/config.json"
    [ -f "${config}" ] || { echo "${config} does not exist on this machine"; return 1; }
    python3 -c 'import json, sys
try:
    peers = json.load(open(sys.argv[1])).get("agent_message_peers", {})
except (OSError, ValueError, AttributeError):
    print(sys.argv[1] + " is unreadable"); sys.exit(1)
if not isinstance(peers, dict) or not peers:
    print("no peer is configured in " + sys.argv[1]); sys.exit(1)
print("\n".join(peers))' "${config}"
}

# 相手 1 台の取り込みを起こす (= 起こせたら 0。 落ちたら、 理由を 1 行だけ出して 1)
run_peer_kick() {
    local said
    said="$("${PEER_KICK[@]}" "$1" 2>&1)" && return 0
    said="$(last_error_line "${said}")"
    echo "${said:-${PEER_KICK[0]} failed}"
    return 1
}

# 相手の機械の取り込みを 1 台ずつ起こす (= 起こせた名前を PEERS_KICKED に足す)
PEERS_KICKED=()
kick_peers() {
    local names name why
    if ! names="$(peer_names)"; then
        echo "pr-land: peer update not kicked: ${names}"; return
    fi
    while IFS= read -r name; do
        [ -n "${name}" ] || continue
        if why="$(run_peer_kick "${name}")"; then
            echo "pr-land: kicked the platform update on ${name}"; PEERS_KICKED+=("${name}")
        else
            echo "pr-land: peer update not kicked: ${name}: ${why}"
        fi
    done <<< "${names}"
}

# 最初に起こせた相手へ、 merge の commit の run が済んだ後にもう 1 回起こす
kick_peers_again() {
    local name why short="${commit:0:7}"
    for name in ${PEERS_KICKED[@]+"${PEERS_KICKED[@]}"}; do
        if why="$(run_peer_kick "${name}")"; then
            echo "pr-land: kicked the platform update on ${name} again after the checks of ${short}"
        else
            echo "pr-land: peer update not kicked again: ${name}: ${why}"
        fi
    done
}

# commit に付いた Actions の run の今の姿を 1 語で言う (= none: 1 本も無い・読めない / pending: 終わっていない run が在る /
# fail: 全部終わって、 緑でも skipped でも neutral でもない run が在る / pass: 全部終わって緑)
COMMIT_RUNS_VERDICT='if length == 0 then "none"
    elif any(.[]; .status != "completed") then "pending"
    elif any(.[]; (.conclusion | IN("success", "skipped", "neutral")) | not) then "fail"
    else "pass" end'
RUNS_REGISTER_SEC=60

# merge の commit の run が全部終わるまで待ち、 結果を pass・fail・none・timeout の 1 語で出す (= 待つ上限は TIMEOUT。
# run が 1 本も来ないまま RUNS_REGISTER_SEC (= TIMEOUT が短ければそれ) 経てば none)
await_commit_runs() {
    local sha="$1" waited=0 verdict register="${RUNS_REGISTER_SEC}"
    [ "${TIMEOUT}" -lt "${register}" ] && register="${TIMEOUT}"
    while :; do
        verdict="$(gh_ run list --commit "${sha}" --json status,conclusion -q "${COMMIT_RUNS_VERDICT}")"
        case "${verdict:-none}" in
            pass|fail) echo "${verdict}"; return ;;
            none) [ "${waited}" -ge "${register}" ] && { echo none; return; } ;;
        esac
        [ "${waited}" -ge "${TIMEOUT}" ] && { echo timeout; return; }
        sleep "${INTERVAL}"
        waited=$((waited + INTERVAL + 1))
    done
}

# 最初の起こしの後、 merge の commit の木が PR の先頭の木と違う時だけ、 その commit の run が済んでからもう 1 回起こす
kick_again_after_checks() {
    local merge_tree head_tree short="${commit:0:7}" why began verdict runs_wait_sec
    local not_kicked="pr-land: platform update not kicked again:"
    [ -n "${commit:-}" ] || { echo "${not_kicked} #${pr} names no merge commit"; return; }
    merge_tree="$(gh_ api "repos/{owner}/{repo}/commits/${commit}" -q .commit.tree.sha)"
    head_tree="$(gh_ api "repos/{owner}/{repo}/commits/${head_at}" -q .commit.tree.sha)"
    if [ -z "${merge_tree}" ] || [ -z "${head_tree}" ]; then
        echo "${not_kicked} could not read the trees of ${short} and of the head ${head_at:0:7}"; return
    fi
    [ "${merge_tree}" = "${head_tree}" ] && return
    began="$(now_sec)"
    verdict="$(await_commit_runs "${commit}")"
    runs_wait_sec=$(($(now_sec) - began))
    [ "${runs_wait_sec}" -gt "${WAIT_BREAKDOWN_SEC}" ] && echo "pr-land: waited ${runs_wait_sec}s for the runs on ${short}"
    case "${verdict}" in
        pass)
            if [ "${local_kicked}" = 1 ]; then
                place_rerun_mark
                if why="$(run_kick)"; then echo "pr-land: kicked the platform update again after the checks of ${short}"
                else echo "${not_kicked} ${why}"; fi
            fi
            kick_peers_again ;;
        fail) echo "${not_kicked} a run on ${short} did not pass" ;;
        none) echo "${not_kicked} no run was reported on ${short}" ;;
        *) echo "${not_kicked} the runs on ${short} did not finish in ${TIMEOUT}s" ;;
    esac
}

# 器の道具へ merge した時だけ、 この機械の取り込みと、 もう 1 台の取り込みを 1 回すぐ起こす (= 1 回目) (= merge を止めない。 起こせない理由は 1 行言う)
local_kicked=0
kick_platform_update() {
    local tool why
    if ! tool="$(python3 "$(dirname "${BASH_SOURCE[0]}")/../lib/platform_tool.py" --root "${PLATFORM_ROOT}" --repo "${slug##*/}" --base "${base}")"; then
        echo "pr-land: platform update not kicked: ${tool:-the platform tools could not be read}"; return
    fi
    if [ -z "${PR_LAND_KICK:-}" ] && [ ! -f "${UPDATE_PLIST}" ]; then
        echo "pr-land: platform update not kicked: ${UPDATE_PLIST} does not exist on this machine"
    else
        place_rerun_mark
        if ! why="$(run_kick)"; then
            echo "pr-land: platform update not kicked: ${why}"
        else
            echo "pr-land: kicked the platform update for ${tool}"; local_kicked=1
        fi
    fi
    kick_peers
}

# 2 回目の起こし: 1 回目で 1 台でも起こせた時だけ
kick_again_when_kicked() {
    if [ "${local_kicked}" = 1 ] || [ "${#PEERS_KICKED[@]}" -gt 0 ]; then kick_again_after_checks; fi
}

# 残っている元の branch は、 PR の先頭と同じ commit を指している時だけ消す (= 後から積まれた物は残す)
remove_merged_branch() {
    local left
    [ "${keep}" -eq 0 ] && [ -n "${head:-}" ] || return 0
    if [ -n "${repo}" ]; then   # 今いる folder の clone は別の repo なので、 API で読んで消す
        left="$(gh_ api "repos/{owner}/{repo}/git/ref/heads/${head}" -q .object.sha)"
        removed() { gh_ api -X DELETE "repos/{owner}/{repo}/git/refs/heads/${head}"; }
    else
        left="$(git ls-remote --heads origin "${head}" 2>/dev/null | cut -f1)"
        removed() { git push -q origin --delete "${head}" 2>/dev/null; }
    fi
    if [ -n "${left}" ] && [ "${left}" = "${head_at}" ]; then
        removed && echo "pr-land: removed the merged branch ${head} from origin"
    elif [ -n "${left}" ]; then
        echo "pr-land: ${head} is still on origin and has moved since the PR (left alone)"
    fi
}

# merge の記録 (= merge を止めない。 理由は merge_full_run.py が stderr に言う。 全部の試験は起こさない)
record_merge() {
    "${GH[@]}" pr view "${pr}" --json mergedAt,commits 2>/dev/null \
        | python3 "$(dirname "${BASH_SOURCE[0]}")/merge_full_run.py" after-merge --pr "${pr}" --commit "${commit:-}" \
            --repo "${slug}" --checks-wait-sec "${checks_wait_sec}"
}

# 起こしは merge を確かめた行の直後に打ち、 branch の掃除と merge の記録は起こしの後に回す (= 起こしは、 それらの結果を使わない)。
# 2 回目の起こしは run を待つので、 掃除と記録の後
kick_platform_update
remove_merged_branch
record_merge
kick_again_when_kicked

# 3. tag は、 merge された commit にだけ打つ
if [ -n "${tag}" ]; then
    [ -n "${commit:-}" ] || stop "#${pr} is merged but names no merge commit; ${tag} was not placed"
    git fetch -q origin "${base}" || stop "could not fetch ${base}; ${tag} was not placed"
    git cat-file -e "${commit}^{commit}" 2>/dev/null || stop "the merge commit ${commit:0:7} is not here after the fetch; ${tag} was not placed"
    git tag "${tag}" "${commit}" || stop "could not place ${tag}"
    git push -q origin "${tag}" || stop "${tag} is placed here but was not pushed"
    echo "pr-land: ${tag} placed on ${commit:0:7} and pushed"
fi
