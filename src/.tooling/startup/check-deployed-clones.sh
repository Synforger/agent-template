#!/usr/bin/env bash
# check-deployed-clones.sh - この機械が手元の clone から配備している repo が、 origin より遅れていないか
#
# 手元の clone から何かを配備している機械 (= その clone で build した画面を配る、 その clone の script を
# 常駐させる) は、 直しが merge された後も、 取り込んで配備し直すまで古い版を動かし続ける。 動いている物の
# 側にはそれを言う物が無いので、 起動のたびにここで数える。
#
# 派生は「この機械で、 手元の clone から配備している repo」 を `.tooling/startup/deployed-clones.txt` に
# 1 行ずつ宣言する (= 書き方 = `deployed-clones.example.txt`)。 宣言された clone ごとに、 追う branch の
# origin に在って clone の HEAD にまだ無い commit を数え、 1 行で出す:
#
#   clone_deploy(<名前>): ok (HEAD has origin/<branch> <sha>)
#   clone_deploy(<名前>): ok (held at <HEAD 7 字>, CI pending on <commit 7 字>)
#   clone_deploy(<名前>): ok (the update is moving this clone to <HEAD 7 字>, run started <HH:MM>)
#   clone_deploy(<名前>): ok (HEAD is what the update applied; <n> newer commit(s) since its last run at <HH:MM>)
#   clone_deploy(<名前>): BEHIND <n> commit(s) vs origin/<branch> (<sha> <subject>)
#   clone_deploy(<名前>): UNKNOWN (<理由>)
#
# 遅れを数えた時だけ、 器の自動の更新の状態 (`state/platform/update.json`) も読む (= 判定は `deployed_clone_hold.py`)。
# 自動の更新が最新の commit の CI 待ちで止めていて、 clone の HEAD が配備済みの最新の緑なら、 遅れではないので
# 2 行目の形 (held) で出す。
# 自動の更新は clone を進めてから build し、 記録はその回の終わりに書くので、 build の間は記録の `applied` が前の回のまま
# HEAD と食い違う。 自動の更新が今走っていて (= `update.json` と同じ folder の `update.lock` が持たれていて、 その file の
# 時刻 = 回の始まりが 30 分以内)、 `applied` が HEAD より前の祖先なら、 3 行目の形 (updating) で出す。
# 止めた理由がほかの物 (ci-red など) か、 配備した commit が HEAD と違う時は、
# BEHIND の行の末尾に ` (held: <理由>)` を足す。 状態が読めない・その名前の止めが無い時は、 BEHIND のまま。
# 止めの記録が無く、 配備した commit が HEAD と同じで、 記録が 30 分以内で、 遅れた commit のうち一番古い物の
# committer の時刻が自動の更新の最後の回 (`checked_at`) より後なら、 まだ見られていないだけなので 4 行目の形 (unseen) で
# 出す。 一番古い物が最後の回より前・記録が古い・配備した commit が HEAD と違う・commit の時刻が取れない時は、 BEHIND のまま。
# 30 分より古い記録 (= `checked_at` が古い・無い・読めない) は held と言わず、 ` (held: ci-pending (stale))` を足す
# (= 自動の更新が止まったまま古い止めが残ると、 本当の遅れを ok と言い続けて隠すため)。
#
# 数えるだけで取り込まない (= fetch は remote 追跡 ref しか動かさず、 作業木にも HEAD にも触らない)。
# fetch できない時は手元の origin/<branch> と比べ、 そう名乗る。 宣言の file が無い派生では何も出さない。
# 配備した file の中身までは比べない (= 取り込んだ後の build / 再起動の済み具合は、 その repo の配備の手順が持つ)。
#
# 走らせ方: bash .tooling/startup/check-deployed-clones.sh   (= startup-status.sh が呼ぶ)
# 宣言の file は DEPLOYED_CLONES_FILE、 自動の更新の状態は DEPLOYED_CLONES_UPDATE_STATE、 自動の更新の lock は
# DEPLOYED_CLONES_UPDATE_LOCK で差し替えられる (= test が使う)。

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FILE="${DEPLOYED_CLONES_FILE:-$ROOT/.tooling/startup/deployed-clones.txt}"
[ -f "$FILE" ] || exit 0
HOLD="$(dirname "${BASH_SOURCE[0]}")/deployed_clone_hold.py"
UPDATE_STATE="${DEPLOYED_CLONES_UPDATE_STATE:-${AGENT_PLATFORM_ROOT:-$HOME/agent-platform}/state/platform/update.json}"
UPDATE_LOCK="${DEPLOYED_CLONES_UPDATE_LOCK:-$(dirname "$UPDATE_STATE")/update.lock}"

# fetch を待つ上限 (= 秒)。 回線が無い時に起動を待たせない。 timeout が在る環境だけ上限を掛ける
FETCH_TIMEOUT_S=8
_to=""
command -v timeout >/dev/null 2>&1 && _to="timeout $FETCH_TIMEOUT_S"

while read -r name clone branch _rest || [ -n "${name:-}" ]; do
    case "${name:-}" in ''|'#'*) continue ;; esac
    if [ -z "${clone:-}" ] || [ -z "${branch:-}" ]; then
        echo "clone_deploy($name): UNKNOWN (the line needs <name> <clone path> <branch>)"
        continue
    fi
    shown="$clone"
    clone="${clone/#\~/$HOME}"     # a leading ~ is the home folder
    if ! git -C "$clone" rev-parse --git-dir >/dev/null 2>&1; then
        echo "clone_deploy($name): UNKNOWN (no clone at $shown)"
        continue
    fi
    note=""
    # shellcheck disable=SC2086  # $_to は「timeout 8」 の 2 語か空
    $_to git -C "$clone" fetch --quiet origin "$branch" 2>/dev/null \
        || note=" (not fetched: compared with the last known origin/$branch)"
    if ! git -C "$clone" rev-parse --verify --quiet "refs/remotes/origin/$branch" >/dev/null; then
        echo "clone_deploy($name): UNKNOWN (no origin/$branch in $shown)"
        continue
    fi
    behind="$(git -C "$clone" rev-list --count "HEAD..refs/remotes/origin/$branch" 2>/dev/null || true)"
    tip="$(git -C "$clone" log -1 --format='%h %s' "refs/remotes/origin/$branch" 2>/dev/null | cut -c1-80)"
    if [ -z "$behind" ]; then
        echo "clone_deploy($name): UNKNOWN (could not compare HEAD with origin/$branch in $shown)${note}"
    elif [ "$behind" -gt 0 ]; then
        hold_word="" hold_a="" hold_b=""
        if [ -f "$UPDATE_STATE" ] && command -v python3 >/dev/null 2>&1; then
            # 遅れた commit のうち一番古い物の committer の時刻。 取れなければ空 (= unseen とは言わない)
            oldest="$(git -C "$clone" log --format=%ct "HEAD..refs/remotes/origin/$branch" 2>/dev/null | sort -n | head -n 1)"
            head_sha="$(git -C "$clone" rev-parse HEAD 2>/dev/null)"
            # 記録の applied が HEAD より前の祖先か (= HEAD と同じは含めない。 その時は lock も試させない)
            applied="$(python3 "$HOLD" --applied "$UPDATE_STATE" "$name" 2>/dev/null)"
            applied_is_ancestor=""
            [ -n "$applied" ] && [ "$applied" != "$head_sha" ] \
                && git -C "$clone" merge-base --is-ancestor "$applied" "$head_sha" 2>/dev/null \
                && applied_is_ancestor=1
            read -r hold_word hold_a hold_b < <(python3 "$HOLD" "$UPDATE_STATE" "$name" \
                "$head_sha" "$oldest" "$applied_is_ancestor" "$UPDATE_LOCK" 2>/dev/null) || true
        fi
        case "$hold_word" in
            held) echo "clone_deploy($name): ok (held at $hold_a, CI pending on $hold_b)${note}" ;;
            updating) echo "clone_deploy($name): ok (the update is moving this clone to $hold_a, run started $hold_b)${note}" ;;
            unseen) echo "clone_deploy($name): ok (HEAD is what the update applied; $behind newer commit(s) since its last run at $hold_b)${note}" ;;
            reason) echo "clone_deploy($name): BEHIND $behind commit(s) vs origin/$branch (${tip})${note} (held: ${hold_a}${hold_b:+ $hold_b})" ;;
            *) echo "clone_deploy($name): BEHIND $behind commit(s) vs origin/$branch (${tip})${note}" ;;
        esac
    else
        echo "clone_deploy($name): ok (HEAD has origin/$branch ${tip%% *})${note}"
    fi
done < "$FILE"
