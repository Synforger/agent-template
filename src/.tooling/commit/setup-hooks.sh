#!/usr/bin/env bash
# setup-hooks.sh - エージェント配下の git hooks + Claude Code UserPromptSubmit hook 案内
# 用途: エージェント clone 後 or hook 更新時に実行 (= idempotent)
# .git/hooks/pre-commit を install + ~/.claude/settings.json の手動編集案内
# 注: SessionEnd hook (= 旧 extract-artifact-index.sh 自動発火) は廃止
#     理由 = 終了プロトコル発動外の軽い対話で空打ち jsonl が量産される構造欠陥
#     現運用 = エージェントが終了プロトコル Step 1 で extract-artifact-index.sh を明示実行

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT" || exit 1

HOOKS_DIR=".git/hooks"
[ -d "$HOOKS_DIR" ] || { echo "Not a git repo (.git/hooks not found)"; exit 1; }

# pre-commit hook = precommit-conflict-check.sh を呼ぶ
# git-lfs hook が存在する場合は先に git-lfs を呼んで、 その後 conflict-check
cat > "$HOOKS_DIR/pre-commit" <<'EOF'
#!/usr/bin/env bash
# エージェント pre-commit hook
# 1. git-lfs があれば呼ぶ (= 既存 LFS hook 互換)
# 2. エージェント precommit-conflict-check.sh で section 名重複 / 同 rule 文重複 を警告 (= soft fail)
ROOT="$(git rev-parse --show-toplevel)"
if command -v git-lfs >/dev/null 2>&1; then
    git lfs pre-push "$@" >/dev/null 2>&1 || true
fi
bash "$ROOT/.tooling/commit/check-conflict-markers.sh" --staged || exit 1
exec "$ROOT/.tooling/commit/precommit-conflict-check.sh"
EOF
chmod +x "$HOOKS_DIR/pre-commit"

echo "Installed: $HOOKS_DIR/pre-commit -> .tooling/commit/precommit-conflict-check.sh"
echo ""
echo "=================================================="
echo "Claude Code hook setup (optional, for multi-PC sync)"
echo "=================================================="
echo ""
echo "NOTE: this script does not edit ~/.claude/settings.json (so existing entries are never broken)"
echo "    add the entry below to your existing hooks array manually:"
echo ""
cat <<'JSON'
Add to "hooks" > "PreToolUse", "UserPromptSubmit" and "SessionStart" (asks for a skill once, the first
time a session does what the skill is for; the table is .tooling/hooks/skill-triggers.toml; recommended):

  {
    "matcher": "*",
    "hooks": [
      {
        "type": "command",
        "command": "f=\"<agent-repo-root>/.tooling/hooks/skill_gate.py\"; [ -f \"$f\" ] || exit 0; exec python3 \"$f\""
      }
    ]
  }

  (UserPromptSubmit and SessionStart: the same "hooks" entry without "matcher". The command checks the
  file first: python exits 2 on a missing file, and 2 is a hook's stop)

Add to "hooks" > "PermissionRequest" (in a session that skips prompts, refuses the few Bash prompts Claude
Code still shows, such as an rm whose target it cannot resolve, and says how to rewrite the command, so the
tab does not wait for the operator; recommended with "defaultMode": "bypassPermissions"):

  {
    "matcher": "Bash",
    "hooks": [
      {
        "type": "command",
        "command": "f=\"<agent-repo-root>/.tooling/hooks/bypass_prompt_gate.py\"; [ -f \"$f\" ] || exit 0; exec python3 \"$f\""
      }
    ]
  }

Add to "hooks" > "PreToolUse" (in a public repo whose pull requests run `task ci` on Actions, refuses a
full `task ci` run locally, so the same suite does not run twice; recommended):

  {
    "matcher": "Bash",
    "hooks": [
      {
        "type": "command",
        "command": "f=\"<agent-repo-root>/.tooling/hooks/ci_duplicate_guard.py\"; [ -f \"$f\" ] || exit 0; exec python3 \"$f\""
      }
    ]
  }

🚨 SessionEnd hook は設置しない (= 2026-06-29 廃止):
    旧運用で SessionEnd hook 経由で extract-artifact-index.sh を自動発火していたが、
    終了プロトコル発動外の軽い対話 (= CC 自然 exit) で空打ち jsonl が量産される構造欠陥のため廃止。
    現運用 = エージェントが終了プロトコル Step 1 で extract-artifact-index.sh を明示実行 (= CLAUDE.md 参照)。
JSON
echo ""
echo "verify (manual dry-run):"
echo "  bash <agent-repo-root>/.tooling/session-end/extract-artifact-index.sh"
echo "  bash <agent-repo-root>/.tooling/startup/detect-stale-rules.sh --summary"
echo "  bash <agent-repo-root>/.tooling/commit/precommit-conflict-check.sh"
