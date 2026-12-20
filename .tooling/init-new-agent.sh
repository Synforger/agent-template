#!/bin/bash
set -euo pipefail

# =============================================================================
# init-new-agent.sh
# -----------------------------------------------------------------------------
# agent-template から派生エージェント repo を新規立ち上げる。
#
# Usage:
#   ./.tooling/init-new-agent.sh <agent-dir>
#
# 引数:
#   agent-dir : 派生先の absolute path (= 例 ~/path/to/your-agent)
#
# 動作:
#   1. agent-dir が既存なら error (= --force で上書き)
#   2. base の src/ 配下で git が追跡している file を agent-dir 直下へ写す
#      (= 追跡外の file = 手元の作業の跡は写さない)
#   3. base の運用 file (LICENSE / .githooks/pre-commit) を agent-dir にも同梱し、 派生の .synced-paths.txt を
#      外す物も足す物も無い形で書く (= 何を降ろすかは base の宣言が決めるので、 新しい派生は全部受け取る)
#      (the agent's .githooks/pre-commit is a copy of .tooling/distribute/agent-pre-commit)
#   4. base の sync-from-base.sh / promote-to-base.sh を派生 .tooling/distribute/ に配置
#   5. *.template 拡張子を実 file に rename (= CLAUDE.template.md → CLAUDE.md 等)
#   6. agent-dir で git init -b main + initial commit (through the hooks: made on a temporary branch, renamed to main)
#
# 完了後:
#   派生 dir で CLAUDE.md / profile/profile.md / rules/always.md の personal section
#   を書いていく。
# =============================================================================

FORCE=0
if [ "${1:-}" = "--force" ]; then
    FORCE=1
    shift
fi

AGENT_DIR="${1:-}"
if [ -z "$AGENT_DIR" ]; then
    echo "Usage: $0 [--force] <agent-dir>" >&2
    exit 2
fi

# tilde 展開
AGENT_DIR="${AGENT_DIR/#\~/$HOME}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ -e "$AGENT_DIR" ] && [ "$FORCE" -eq 0 ]; then
    echo "error: $AGENT_DIR already exists (use --force to overwrite)" >&2
    exit 1
fi

mkdir -p "$AGENT_DIR"

# 写すのは git が追跡している file だけ (= base の checkout に残った追跡外の file =
# bytecode / 生成物 / 書きかけのメモを、 新しい派生に混ぜない)。 dir 構造を保つ
# .gitkeep も追跡されているので一緒に写る。 git の作業ツリーでない base (= 展開した
# archive) には追跡外という区別が無いので、 src/ をそのまま写す。
if git -C "$BASE_DIR" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    echo "==> copy the tracked files under src/ to $AGENT_DIR"
    ( cd "$BASE_DIR/src" && git ls-files -z ) | while IFS= read -r -d '' _f; do
        # 追跡されているが手元で消してある file は写せないので飛ばす
        [ -f "$BASE_DIR/src/$_f" ] || continue
        mkdir -p "$AGENT_DIR/$(dirname "$_f")"
        cp -p "$BASE_DIR/src/$_f" "$AGENT_DIR/$_f"
    done
else
    echo "==> copy src/ to $AGENT_DIR (base is not a git work tree: copying everything)"
    rsync -a "$BASE_DIR/src/" "$AGENT_DIR/"
fi

echo "==> copy operational files (LICENSE / .githooks) and write .synced-paths.txt"
cp "$BASE_DIR/LICENSE" "$AGENT_DIR/LICENSE"
cat > "$AGENT_DIR/.synced-paths.txt" <<'SYNCED'
# =============================================================================
# このエージェントが agent-template から受け取る物の例外
# =============================================================================
# 何を降ろすかの真値は agent-template の .synced-paths.txt。 sync-from-base.sh はそこに列挙された path を全部写し、
# ここには例外だけを書く:
#   !<path>  # <理由>   base が全エージェントへ降ろす path を、 このエージェントでは受け取らない (= 理由は必須。
#                        無いと sync が名指して止まる)
#   <path>              base が列挙していない path を、 このエージェントだけ受け取る
# 表記は派生先 root からの相対 path (= base 側の src/ プレフィックスは剥がす)。 末尾 / で dir 全体
# =============================================================================
SYNCED
mkdir -p "$AGENT_DIR/.githooks"
cp "$BASE_DIR/.tooling/distribute/agent-pre-commit" "$AGENT_DIR/.githooks/pre-commit"
chmod +x "$AGENT_DIR/.githooks/pre-commit"
# 禁止語彙の scan は派生 repo に配らない (= マシン常駐の guard-dispatcher が
# 全 repo の commit / push 境界で回す、 word list はマシン config 側)

echo "==> install sync-from-base / promote-to-base scripts"
mkdir -p "$AGENT_DIR/.tooling/distribute"
cp "$BASE_DIR/.tooling/distribute/sync-from-base.sh" "$AGENT_DIR/.tooling/distribute/sync-from-base.sh"
cp "$BASE_DIR/.tooling/distribute/promote-to-base.sh" "$AGENT_DIR/.tooling/distribute/promote-to-base.sh"
chmod +x "$AGENT_DIR/.tooling/distribute/sync-from-base.sh"
chmod +x "$AGENT_DIR/.tooling/distribute/promote-to-base.sh"

echo "==> expand *.template files"
# .gitignore.template → .gitignore
if [ -f "$AGENT_DIR/.gitignore.template" ]; then
    mv "$AGENT_DIR/.gitignore.template" "$AGENT_DIR/.gitignore"
fi
# CLAUDE.template.md → CLAUDE.md
if [ -f "$AGENT_DIR/CLAUDE.template.md" ]; then
    mv "$AGENT_DIR/CLAUDE.template.md" "$AGENT_DIR/CLAUDE.md"
fi
# vision.template.md → vision.md
if [ -f "$AGENT_DIR/vision.template.md" ]; then
    mv "$AGENT_DIR/vision.template.md" "$AGENT_DIR/vision.md"
fi
# profile/profile.template.md → profile/profile.md
if [ -f "$AGENT_DIR/profile/profile.template.md" ]; then
    mv "$AGENT_DIR/profile/profile.template.md" "$AGENT_DIR/profile/profile.md"
fi

# 展開した実 file の日付 placeholder だけ埋める (= 機械が確実に書ける 1 箇所を
# 人の宿題に回さない。 雛形 dir 配下の `{{YYYY-MM-DD}}` は雛形のまま残す)
TODAY="$(date +%F)"
for _f in CLAUDE.md vision.md profile/profile.md; do
    # sed -i は macOS と Linux で引数の形が違うので、 一時 file へ書いて置き換える
    if [ -f "$AGENT_DIR/$_f" ]; then
        sed "s/{{YYYY-MM-DD}}/${TODAY}/g" "$AGENT_DIR/$_f" > "$AGENT_DIR/$_f.tmp"
        mv "$AGENT_DIR/$_f.tmp" "$AGENT_DIR/$_f"
    fi
done

# pc-labels.example.txt は派生に降ろさない (= 各派生で必要なら手動 cp)
if [ -f "$AGENT_DIR/.tooling/startup/pc-labels.example.txt" ]; then
    : # 残置: 派生先で cp pc-labels.example.txt pc-labels.txt して書く
fi

# 台帳を建ててから commit する (= 建てないと docs-check step 11 が全 section を
# 未登録として並べ、 台帳を指す参照も dead になる。 機械が建てられるものを宿題にしない)
echo "==> build the rule ledger"
if command -v python3 > /dev/null 2>&1; then
    ( cd "$AGENT_DIR" && python3 .tooling/rules/build-rule-registry.py )
else
    echo "  warn: python3 not found — run .tooling/rules/build-rule-registry.py by hand" >&2
fi

echo "==> git init + initial commit"
cd "$AGENT_DIR"
if [ ! -d .git ]; then
    git init -b main
fi
# core.hooksPath は local に設定しない (= git は hooksPath を 1 つしか見ないので、
# local 上書きはマシン常駐の guard-dispatcher を丸ごと無効化する。 dispatcher が
# repo の .githooks/ へ委譲するため、 branch guard は設定なしでも効く)
git add -A
if git diff --cached --quiet; then
    echo "(no files to commit)"
else
    # The bootstrap commit goes through the hooks too, so the guard's checks and the conflict-marker check reach it.
    # The branch guard refuses a commit on a branch named main or develop, so the commit is made on a temporary
    # branch that then takes the target's name; renaming a branch is not a commit and runs no hook.
    # When a hook refuses the commit, set -e stops here on the temporary branch instead of reporting success.
    target="$(git symbolic-ref --short -q HEAD || echo main)"
    git checkout -q -B agent-bootstrap
    git commit -m "chore: bootstrap from agent-template" -q
    git branch -M agent-bootstrap "$target"
fi

echo ""
echo "✓ Agent initialized at: $AGENT_DIR"
echo ""
echo "Next steps in $AGENT_DIR:"
echo "  1. Edit CLAUDE.md (persona)"
echo "  2. Edit profile/profile.md (the profile of your primary user, one file)"
echo "  3. Write vision.md (where the agent stands; docs-check flags its placeholders until they are filled)"
echo "  4. Add your word list to the machine config (~/.config/anon-words/, via guard-dispatcher)"
echo "  5. Write the rules of this agent alone in rules/always.md (rules/base.md holds the shared ones)"
echo "  6. (optional) cp .tooling/startup/pc-labels.example.txt .tooling/startup/pc-labels.txt and edit"
echo "  7. (optional) if this machine deploys from local clones: cp .tooling/startup/deployed-clones.example.txt"
echo "     .tooling/startup/deployed-clones.txt and list them (startup then says when a clone is behind its origin)"
echo "  8. Add remote: git remote add origin <your-repo-url>"
