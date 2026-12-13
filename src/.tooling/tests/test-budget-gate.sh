#!/bin/bash
# test-budget-gate.sh - hooks/budget_gate.py が、 改善の作業の線 (台帳の `cap_pct`) を公式の % が超えている間、 本文に `頼み主: 操作者` の行が無い
# `tabs new` だけを打つ前に止め、 線の下・印が在る本文・台帳が無い・値が読めない・ほかの tabs の命令は通すか。 hook の登録は本物の templates/claude-parent.json を読む。
# 見る台帳が立てる子の口座 (`--account` か打ったタブの `CLAUDE_CONFIG_DIR`) の物だけかも見る。
# 公式の % は作り物の `AGENT_PLATFORM_ROOT` の 7 日枠の行 (60%) と、 `BUDGET_GATE_LEDGERS` の台帳、 口座の根は `BUDGET_GATE_CONFIG` の設定で
# 差し替え、 実機の口座は読まない。
#
#   bash .tooling/tests/test-budget-gate.sh
set -u
TOOLING="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${TOOLING}/hooks/budget_gate.py"
PROFILE="${TOOLING}/../templates/claude-parent.json"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

unset CLAUDE_CONFIG_DIR # 打ったタブの口座を、 試験を流すタブから継がない
export BUDGET_GATE_CONFIG="${T}/plan-run.toml"
printf '[account_roots]\npersonal = "~/.claude"\nwork = "~/.claude-work"\n' > "${BUDGET_GATE_CONFIG}"

# 作り物の 7 日枠の行: 個人の口座の窓が 2100 年に戻り、 起点の後の公式の % が 60%
export AGENT_PLATFORM_ROOT="${T}/platform"
mkdir -p "${AGENT_PLATFORM_ROOT}/state/statusline"
echo '{"timestamp": 1800000000, "session_id": "s1", "account_id": "personal", "seven_day_pct": 60, "seven_day_resets_at": 4102444800}' \
    > "${AGENT_PLATFORM_ROOT}/state/statusline/rate-limits.jsonl"

ledger() { # <台帳の folder> <上限の %> [<口座>]
    mkdir -p "$1"
    printf '[[plans]]\nname = "improve"\nstart = 2026-01-01T00:00:00+09:00\ncap_pct = %s\nagents = ["x"]\n' "$2" > "$1/${3:-personal}.toml"
}
ledger "${T}/over" 50
ledger "${T}/under" 90
ledger "${T}/both" 90 personal
ledger "${T}/both" 20 work
echo '{"timestamp": 1800000000, "session_id": "w1", "account_id": "work", "seven_day_pct": 30, "seven_day_resets_at": 4102444800}' \
    >> "${AGENT_PLATFORM_ROOT}/state/statusline/rate-limits.jsonl"
mkdir -p "${T}/broken"
printf '[[plans]]\nname = "improve"\nstart = "yesterday"\ncap_pct = 50\n' > "${T}/broken/personal.toml"

mkdir -p "${T}/work"
printf '子の仕事の本文\n' > "${T}/work/plain.md"
printf '子の仕事の本文\n頼み主: 操作者\n' > "${T}/work/operator.md"
printf '子の仕事の本文\n- 頼み主：操作者\n' > "${T}/work/operator-bullet.md"
printf '子の仕事の本文\n頼み主: 子\n' > "${T}/work/other.md"
printf '頼み主: 操作者の頼みではない、 という文\n' > "${T}/work/prose.md"

# hook を 1 回呼ぶ: <命令> [台帳の folder] [道具] [event]
hook() {
    jq -cn --arg c "$1" --arg tool "${3:-Bash}" --arg e "${4:-PreToolUse}" --arg cwd "${T}/work" \
        '{hook_event_name: $e, session_id: "s-1", tool_name: $tool, cwd: $cwd, tool_input: {command: $c}}' \
        | BUDGET_GATE_LEDGERS="${2:-${T}/over}" python3 "${HOOK}"
}
stopped() { grep -qF '"permissionDecision": "deny"'; }
silent() { [ -z "$(cat)" ]; }
stops() { stopped < <(hook "$1" "${2:-${T}/over}"); }
passes() { silent < <(hook "$1" "${2:-${T}/over}"); }
says() { hook "$1" "${2:-${T}/over}" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "$3"; }

# --- 止まる例 (線の 50% を公式 60% が超え、 本文に印が無い) ------------------------------------------------------------
stop_count=0
while IFS= read -r command; do
    stop_count=$((stop_count + 1))
    check "止める: ${command}" stops "${command}"
done <<EOF
tabs new "x" plain.md
tabs new "x" ${T}/work/plain.md
tabs new --model opus --effort high "x" plain.md
tabs new "x" plain.md --account personal
tabs new "x" other.md
tabs new "x" prose.md
cd ${T}/work && tabs new "x" plain.md
FOO=1 tabs new "x" plain.md
/usr/local/bin/tabs new "x" plain.md
bash -c 'tabs new "x" plain.md'
echo ok; tabs new "x" plain.md
tabs new "x" operator.md; tabs new "y" plain.md
EOF

# --- 通る例 ---------------------------------------------------------------------------------------------------------
pass_count=0
passing() { # <説明> <命令> [台帳の folder]
    pass_count=$((pass_count + 1))
    check "通す: $1" passes "$2" "${3:-${T}/over}"
}
passing "印の行が在る本文" 'tabs new "x" operator.md'
passing "全角のコロンと箇条書きの印" 'tabs new "x" operator-bullet.md'
passing "旗が付いた命令の印" 'tabs new --model opus "x" operator.md'
passing "命令の中で本文を書く (file はまだ無く、 印は命令に在る)" 'printf "a\n頼み主: 操作者\n" > task-body.md && tabs new "x" task-body.md'
passing "本文の file が読めない" 'tabs new "x" missing.md'
passing "本文の語が無い" 'tabs new "x"'
passing "線の下" 'tabs new "x" plain.md' "${T}/under"
passing "台帳の folder が無い" 'tabs new "x" plain.md' "${T}/no-such-ledgers"
passing "台帳を読めない" 'tabs new "x" plain.md' "${T}/broken"
passing "tabs list" 'tabs list'
passing "tabs send" 'tabs send ses_x plain.md'
passing "tabs report" 'tabs report done plain.md'
passing "tabs new を語に持つだけの命令" 'echo tabs new "x" plain.md'
passing "引用符の中の tabs new" 'grep "tabs new x plain.md" log'
passing "tabs でない命令" 'git status'
passing "空の命令" ''

# 値が読めない: 7 日枠の行が無い口座は、 線を超えたとは言えないので通す
passes_without_rows() { silent < <(AGENT_PLATFORM_ROOT="${T}/empty-platform" hook 'tabs new "x" plain.md' "${T}/over"); }
pass_count=$((pass_count + 1)); check "通す: 7 日枠の行が無い" passes_without_rows

# 道具・event が違う / 壊れた入力
pass_count=$((pass_count + 1)); check "通す: Bash でない道具" silent < <(hook 'tabs new "x" plain.md' "${T}/over" Read)
pass_count=$((pass_count + 1)); check "通す: PreToolUse でない event" silent < <(hook 'tabs new "x" plain.md' "${T}/over" Bash PostToolUse)
pass_count=$((pass_count + 1)); check "通す: 壊れた入力" silent < <(echo 'not json' | python3 "${HOOK}")

# --- 止めた時の文: 値と、 立て直し方を言う -------------------------------------------------------------------------------
check "文に線の値" says 'tabs new "x" plain.md' "${T}/over" 'improve(personal) 公式 60% / 上限 50%'
check "文に改善の作業の事" says 'tabs new "x" plain.md' "${T}/over" '改善の作業'
check "文に印の書き方" says 'tabs new "x" plain.md' "${T}/over" '`頼み主: 操作者`'
check "文は 3 行" test "$(hook 'tabs new "x" plain.md' | jq -r '.hookSpecificOutput.permissionDecisionReason' | wc -l | tr -d ' ')" -eq 3

# --- 口座: 見るのは立てる子の口座の台帳だけ (both = work は 30% で線の上、 personal は 60% で線の下) ---------------------------
in_tab() { local dir="$1"; shift; CLAUDE_CONFIG_DIR="${dir}" "$@"; } # <CLAUDE_CONFIG_DIR> <コマンド...>
check "通す: personal のタブ (CLAUDE_CONFIG_DIR 無し)" passes 'tabs new "x" plain.md' "${T}/both"
check "通す: personal の根を書いたタブ" in_tab "${HOME}/.claude/" passes 'tabs new "x" plain.md' "${T}/both"
check "通す: work のタブから personal の子" in_tab "${HOME}/.claude-work" passes 'tabs new "x" plain.md --account personal' "${T}/both"
check "止める: --account work" stops 'tabs new "x" plain.md --account work' "${T}/both"
check "止める: 引用符の --account" stops 'tabs new "x" plain.md --account "work"' "${T}/both"
check "止める: work のタブ (~ の形)" in_tab '~/.claude-work' stops 'tabs new "x" plain.md' "${T}/both"
check "止める: work のタブ (絶対 path)" in_tab "${HOME}/.claude-work" stops 'tabs new "x" plain.md' "${T}/both"
check "止める: 2 つ目の子が work" stops 'tabs new "x" plain.md; tabs new "y" plain.md --account work' "${T}/both"
check "通す: 印の在る子が work で、 印の無い子は personal" passes 'tabs new "x" operator.md --account work; tabs new "y" plain.md' "${T}/both"
check "止める: どの根にも当たらないタブは全部の台帳" in_tab "${HOME}/.claude-other" stops 'tabs new "x" plain.md' "${T}/both"
check "止める: 口座の表に無い --account は全部の台帳" stops 'tabs new "x" plain.md --account "$ACCOUNT"' "${T}/both"
no_roots() { BUDGET_GATE_CONFIG="${T}/no-such.toml" stops 'tabs new "x" plain.md' "${T}/both"; }
check "止める: 口座の根が設定に無ければ全部の台帳" no_roots
check "通す: work のタブでも印の在る本文" in_tab "${HOME}/.claude-work" passes 'tabs new "x" operator.md' "${T}/both"
check "文は止めた口座の線だけ" says 'tabs new "x" plain.md --account work' "${T}/both" '(improve(work) 公式 30% / 上限 20%)'

# --- 掛かる時間: 線の判定は数秒以内 ------------------------------------------------------------------------------------
started=$(date +%s)
hook 'tabs new "x" plain.md' >/dev/null
check "止める判定は 5 秒以内 (= $(( $(date +%s) - started )) 秒)" test $(( $(date +%s) - started )) -lt 5

# --- 配線: 本物の claude-parent.json の PreToolUse (Bash) に 1 本ある -----------------------------------------------------
check "PreToolUse の Bash から hook を 1 本だけ呼ぶ" python3 - "${PROFILE}" <<'PY'
import json, re, sys
hooks = json.load(open(sys.argv[1]))["settings"]["hooks"]
found = [entry for entry in hooks.get("PreToolUse", []) for hook in entry["hooks"] if "budget_gate.py" in hook["command"]]
if len(found) != 1 or not re.fullmatch(found[0].get("matcher", ""), "Bash") or re.fullmatch(found[0]["matcher"], "Monitor"):
    sys.exit(1)
PY

echo "pass=${pass} fail=${fail} (止まる例 ${stop_count}・通る例 ${pass_count})"
[ "${fail}" -eq 0 ]
