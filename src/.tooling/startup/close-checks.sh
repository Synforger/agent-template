#!/usr/bin/env bash
# close-checks.sh - 締めるタブが流す、 作業の散らかりの検査 (= 締めの手) を 1 呼びで流す入口。 LLM 不使用、 token ゼロ。
# 呼ぶのは skill `session-end` の Step 2 の頭 (= journal を書く前。 書いた後の journal の検査は session-end/close-checks.sh)。 散らかした本人が締めの中で直す (= 直せない物は持ち主へ Deck の行で渡す)。 直したら同じ命令をもう一度打つ。
# 段は環境変数 `AGENT_TIER` (無ければ normal)。 出る物:
#   1. 手の行 (= 持ち主の階層のタブにだけ今の行で、 ほかの階層の分は `others:` の行)。 続く未解決の行も
#   2. 直せずに残った赤の件数 (= `<器の根>/state/startup/<エージェントの名前>/close/<段の path を _ でつないだ名>.txt` に置く。 0 件なら消す)
#   3. 当たった反応の決まり (= 締めの場所の節)
# 集計の手 (fixed_cost・startup_size・compacted_first) は、 前の集計から 24 時間を超えた締めでだけ流す (= aggregate_due.py)。
# 手の本体は steps.sh、 ほかの入口は startup-status.sh (起動)・resident-checks.sh (常駐)。
# 走らせ方: bash <agent-repo-root>/.tooling/startup/close-checks.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT" || { echo "ROOT not found: $ROOT"; exit 2; }
TMPD=$(mktemp -d)
trap 'rm -rf "$TMPD"' EXIT
# shellcheck source=steps.sh
source "$ROOT/.tooling/startup/steps.sh"

echo "===== close checks ($(date '+%Y-%m-%d %H:%M:%S')) ====="

AGGREGATE_STEPS=$(python3 .tooling/startup/aggregate_due.py --root "$ROOT")
# shellcheck disable=SC2086  # 集計の手の名前は空白で区切って 1 行に出る
run_steps leftovers children deck plans_stale pages_orphans page_list parent_hands tier_local stale_rules tree_checks \
    company_terms rule_hits question_marks $AGGREGATE_STEPS

python3 .tooling/startup/route_by_owner.py --root "$ROOT" "${STEP_FILES[@]}" | tee "$TMPD/status"
python3 .tooling/startup/unresolved.py record "$TMPD/status" --root "$ROOT" --place close | tee -a "$TMPD/status"
python3 .tooling/startup/close_report.py --root "$ROOT" "$TMPD/status"
echo "============================================"
python3 .tooling/startup/action_policy.py close "$TMPD/status" "$ROOT"
