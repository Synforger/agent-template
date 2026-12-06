#!/usr/bin/env bash
# 番人の置き場 (= 設定・禁止語の一覧・印・監査の記録) を、 この機械に配備した番人の部品に訊く。
# エージェントの shell の道具が source して `guard_place <名前>` を呼ぶ (= 名前は番人の scanners/guard_places.py の物)。
#
# 置き場の真値は番人の部品で、 器の根があれば根の下、 無ければ HOME の 6 か所になる。
# 番人が入っていない HOME (= 試験の作り物の HOME・入れる前の機械) では部品を読めないので、
# 番人が根の無い時に使う置き場をそのまま返す。

guard_place() {
    local places="$HOME/.git-hooks/scanners/guard_places.py"
    if [ -f "${places}" ]; then
        python3 "${places}" "$1"
        return
    fi
    case "$1" in
        master-words) printf '%s\n' "${ANON_TRUTH_PATH:-$HOME/.config/anon-words/master.txt}" ;;
        words)        printf '%s\n' "$(dirname "${ANON_TRUTH_PATH:-$HOME/.config/anon-words/master.txt}")" ;;
        marks)        printf '%s\n' "${AREA_GUARD_STATE:-$HOME/.cache/area-guard}" ;;
        audit-logs)   printf '%s\n' "$HOME/.local/state/guard-dispatcher" ;;
        *)            printf '%s\n' "${GUARD_CONFIG_DIR:-$HOME/.config/guard}/$1" ;;
    esac
}

# 番人がその folder の repo をどの種類と判定するかを、 番人の部品 `dispatcher::detect_repo_kind` に訊く
# (= 起動の検査の `step_pending_approvals` が、 自分の repo を持つ階層ごとに呼ぶ)。 部品が無い機械と訊けない時は空。
# 部品の在処は `GUARD_DISPATCHER_COMMON` で差し替えられる。 python の道具から番人の部品を呼ぶと、 番人がその呼び出しに
# 渡す path を書き先に数えて境界を読んだタブの命令を止めるので、 訊くのは shell のこの関数に置く。
guard_repo_kind() {
    local common="${GUARD_DISPATCHER_COMMON:-$HOME/.git-hooks/_internal/dispatcher-common.sh}"
    [ -f "${common}" ] || return 0
    (cd "$1" 2>/dev/null && bash -c '. "$1" && dispatcher::detect_repo_kind' _ "${common}" 2>/dev/null) || true
}
