#!/usr/bin/env bash
# =============================================================================
# guard-update.sh — 番人をこの PC で最新にする (= 冪等、 何度流しても同じ)
# =============================================================================
#   bash <エージェントの repo>/.tooling/distribute/guard-update.sh
#
# 番人 (= guard-dispatcher) を直した後、 もう 1 台の PC で追いつく時、 起動時の点検が guard_deploy STALE を
# 出した時に流す。 session の中からでも流せる。
# 1. エージェントの repo を取り込む (= fetch の後に rebase。 追う branch の無い repo は飛ばす。 ほかの git の index の lock は消えるまで待つ)
# 2. 番人の clone を develop に揃えて導入し直す (= bootstrap。 番人は clone から直接動くので clone は develop に留める。
#    手元に origin に無い commit / commit していない変更があれば止める。 作業中の変更は worktree で持つ)
# 3. Claude Code の設定を全 config dir へ配る (= その script を持つ派生だけ。 templates/claude-settings.json が真値)
# =============================================================================
set -uo pipefail

AGENT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# 番人の clone は、 導入先 (= ~/.git-hooks の中の link) が指している folder
GUARD_CLONE="${GUARD_CLONE:-$(cd -P "$HOME/.git-hooks/scripts" 2>/dev/null && cd .. && pwd)}"
[ -n "${GUARD_CLONE}" ] || { echo "番人が導入されていません (= ~/.git-hooks/scripts が無い)。 番人の README の手順で導入してください"; exit 1; }
LOG="${TMPDIR:-/tmp}/guard-update.log"
: > "${LOG}"
# GitHub は時々 fetch を publickey で断り、 打ち直すと通る。 網に出る fetch だけを打ち直し、 rebase は 1 回で止める
# (= 衝突で止まった rebase を打ち直すと状態が壊れる)
FETCH_TRIES="${GUARD_UPDATE_FETCH_TRIES:-5}"
FETCH_WAIT_S="${GUARD_UPDATE_FETCH_WAIT_S:-3}"

fetch_retry() { # <repo> [fetch の引数...]
    local repo="$1" try
    shift
    for try in $(seq 1 "${FETCH_TRIES}"); do
        git -C "${repo}" fetch -q "$@" 2>> "${LOG}" && return 0
        [ "${try}" -lt "${FETCH_TRIES}" ] && sleep "${FETCH_WAIT_S}"
    done
    echo "   fetch が ${FETCH_TRIES} 回とも落ちました (= ${LOG} の末尾を見てください)"
    return 1
}

# ほかのタブの commit が index の lock を持つ間は、 rebase の autostash が即座に落ちる。 commit の hook が試験を流す間
# (= 全部を 1 本ずつ流すと 649 秒の実測) は待ち、 上限を過ぎた lock は持ち主の終わった残りとして名指して止める
LOCK_WAIT_S="${GUARD_UPDATE_LOCK_WAIT_S:-900}"

wait_for_index() { # <repo>
    local lock waited=0
    lock="$(git -C "$1" rev-parse --path-format=absolute --git-path index.lock)"
    [ -e "${lock}" ] && echo "   別の git が index を使っています。 消えるのを待ちます (上限 ${LOCK_WAIT_S} 秒): ${lock}"
    while [ -e "${lock}" ]; do
        if [ "${waited}" -ge "${LOCK_WAIT_S}" ]; then
            echo "   index の lock が ${LOCK_WAIT_S} 秒消えませんでした。 使う git が無ければ前の回の残りです: ${lock}"
            return 1
        fi
        sleep 1
        waited=$((waited + 1))
    done
    return 0
}

echo "== 1/3 エージェントの repo を取り込む"
# 追う branch の無い repo (= remote を持たない手元だけの repo) は取り込む先が無いので飛ばして番人の導入へ進む
# (= 起動の点検の remote_sync と同じ扱い)
if ! git -C "${AGENT}" rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
    echo "   (skipped, no upstream branch)"
else
    { fetch_retry "${AGENT}" && wait_for_index "${AGENT}" && git -C "${AGENT}" rebase -q --autostash '@{u}'; } \
        || { echo "   pull が止まりました。 ${AGENT} の状態を確かめてください"; exit 1; }
    # 退避した手元の変更の戻しが衝突しても rebase は 0 で終わる
    unmerged="$(git -C "${AGENT}" diff --name-only --diff-filter=U | sort -u)"
    if [ -n "${unmerged}" ]; then
        echo "   pull の戻しが衝突し、 衝突の印が付きました。 持ち主のタブの書きかけなので、 消さずに直してください:"
        echo "${unmerged}"
        exit 1
    fi
fi

echo "== 2/3 番人を develop に揃えて導入し直す"
fetch_retry "${GUARD_CLONE}" origin develop || exit 1
if [ -n "$(git -C "${GUARD_CLONE}" log --oneline origin/develop..develop 2>/dev/null)" ]; then
    echo "   手元の develop に origin に無い commit があります (= 消さずに止めます): git -C ${GUARD_CLONE} log origin/develop..develop"
    exit 1
fi
if [ -n "$(git -C "${GUARD_CLONE}" status --porcelain)" ]; then
    echo "   clone に commit していない変更があります (= 消さずに止めます): git -C ${GUARD_CLONE} status"
    exit 1
fi
git -C "${GUARD_CLONE}" checkout -q -B develop origin/develop || exit 1
if bash "${GUARD_CLONE}/scripts/bootstrap-machine.sh" >> "${LOG}" 2>&1; then
    echo "   導入しました ($(git -C "${GUARD_CLONE}" log -1 --format='%h %s'))"
else
    echo "   bootstrap が findings を出しました (= ${LOG} の末尾を見てください)"
fi

echo "== 3/3 Claude Code の設定を配る"
if [ -f "${AGENT}/.tooling/distribute/sync-claude-settings.sh" ]; then
    bash "${AGENT}/.tooling/distribute/sync-claude-settings.sh" --apply | tail -2
else
    echo "   (skipped, この repo は設定を配る script を持たない)"
fi
echo "== 終わりました"
