#!/usr/bin/env bash
# startup-status.sh - セッション起動の hook が毎回測る手 (= load・operator_deck・remote_sync・pending_approvals・e2e_gate・children_done) と機械の名前を、 1 ブロックで出す入口。
# LLM 不使用、 token ゼロ。 呼ぶのは起動の hook の組み立て (`start_view.py`、 `tier_load.py` から)。 タブが自分で打つ物ではない。
# 起動の検査の手は出る場所で 3 本の入口に割る (= 手の本体は steps.sh):
#   startup-status.sh   起動 = 今測らないと古くなる手 (load・operator_deck・remote_sync・pending_approvals・e2e_gate・children_done) だけ。 ここ
#   resident-checks.sh  常駐 = 機械の状態。 器の更新が 1 本だけ流し、 結果は起動が file から読む
#   close-checks.sh     締め = 作業の散らかり。 散らかした本人が締めで直し、 残りは次の起動に出る
# 出した行は持ち主の階層のタブにだけ今の行で出し、 ほかの階層の分は末尾の `others:` の行にまとめる (= route_by_owner.py)。
# 反応の決まりと続く未解決は、 起動の側 (`start_view.py`) が常駐と締めの残りの行と合わせて当てる。
# 走らせ方: bash <agent-repo-root>/.tooling/startup/startup-status.sh

set -uo pipefail
# 自分がどれだけ待たせたかを最後に名乗る (= 遅くなったことに気づけるのは数字が出ている時だけ)
_T0="${EPOCHREALTIME:-$(date +%s)}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT" || { echo "ROOT not found: $ROOT"; exit 2; }
TMPD=$(mktemp -d)
trap 'rm -rf "$TMPD"' EXIT
# shellcheck source=steps.sh
source "$ROOT/.tooling/startup/steps.sh"

echo "===== agent startup status ($(date '+%Y-%m-%d %H:%M:%S')) ====="

# 負荷の線の状態は、 ほかの手が走り出す前に 1 本だけで読む (= 同時に読むと、 手自身が上げた負荷平均を見て線の上に出る)
run_steps pc load
FIRST_FILES=("${STEP_FILES[@]}")
run_steps operator_deck remote_sync pending_approvals e2e_gate children_done

python3 .tooling/startup/route_by_owner.py --root "$ROOT" "${FIRST_FILES[@]}" "${STEP_FILES[@]}"
awk -v a="$_T0" -v b="${EPOCHREALTIME:-$(date +%s)}" \
    'BEGIN{printf "elapsed: %.1fs (= 手は並列、 律速は最も遅い 1 本)\n", b-a}'

echo "============================================"
