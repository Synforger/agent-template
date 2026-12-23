#!/usr/bin/env bash
# resident-checks.sh - 機械の状態を測る手 (= 常駐の検査) を流し、 行を stdout に出す入口。 LLM 不使用、 token ゼロ。
# 呼ぶのは器の `platform update` で、 機械で 1 本だけ呼ぶ (cwd はエージェントの folder、 環境に AGENT_PLATFORM_ROOT)。 新しい commit を
# 取り込んだ回と、 出力の file が 60 分より古い回だけ呼ばれ、 stdout は `<器の根>/state/startup/<エージェントの名前>/resident.txt` に置かれる。
# 起動の hook がその file を読み (`start_view.py`)、 持ち主の階層のタブにだけ見せるので、 ここは持ち主で振らず全部の行をそのまま出す。
# 器は実行権のある file だけを呼ぶ (= `chmod +x` を外さない)。 失敗すると器が頭に `resident_checks: failed (<理由>)` を書く。
# 手の本体は steps.sh、 ほかの入口は startup-status.sh (起動)・close-checks.sh (締め)。
# 器は 300 秒で打ち切り、 その時は出力を捨てて `failed` の 1 行だけを置く。 そこで手が終わる前にここで締め切りを切り、 終わらなかった手は
# 行を `<名前>: not finished in <秒> s (load <負荷>)` に差し替えて、 頭に `resident_checks: partial (not finished: <名前>...)` を足す
# (= 終わった手の行は残り、 どの手が遅いかが起動の行に出る)。
# 走らせ方: bash <agent-repo-root>/.tooling/startup/resident-checks.sh

set -uo pipefail
# 器の打ち切り (manifest の resident_checks.py の TIMEOUT_S = 300 秒) の前に、 手を止めて出力を書く余裕を残した秒
RESIDENT_DEADLINE_S="${RESIDENT_DEADLINE_S:-240}"
export STEP_DEADLINE_S="${RESIDENT_DEADLINE_S}"
# 器の更新の plist の PATH には `tabs` の置き場 (= ~/.local/bin) が無いので、 client の命令を呼ぶ手 (same_login) のために足す
export PATH="$HOME/.local/bin:$PATH"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT" || exit 2
TMPD=$(mktemp -d)
trap 'rm -rf "$TMPD"' EXIT
# shellcheck source=steps.sh
source "$ROOT/.tooling/startup/steps.sh"

run_steps weekly_audit git_guard claude_settings anon_words launch_pins claude_version guard_deploy clone_deploys platform_check \
    template_lag tab_health ticket_stays same_login tool_actions dep_audit merge_runs ci_speed peer_health unchecked_repos local plan_budget
if [ "${#STEP_UNFINISHED[@]}" -gt 0 ]; then
    echo "resident_checks: partial (not finished: ${STEP_UNFINISHED[*]})"
fi
cat "${STEP_FILES[@]}"
