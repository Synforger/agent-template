#!/bin/bash
set -euo pipefail

# =============================================================================
# promote-to-base.sh
# -----------------------------------------------------------------------------
# 派生エージェント repo で実行。 派生で発見した機構改善を agent-template (base) へ
# 逆昇格する。
#
# Usage:
#   ./.tooling/distribute/promote-to-base.sh [--file <path>]... [<commit-message>]
#   ./.tooling/distribute/promote-to-base.sh -h | --help
#
# Options:
#   --file <path> : 指定 file のみ promote (= 複数指定可、 書き戻せる集合の中のもののみ受理。
#                   folder の行で配る物は、 その中の file を名指してもよい)。
#                   省略時は集合の全件を書き戻し。
#   -h, --help    : この説明を出して、 何もせずに終わる
#   上の他の `-` で始まる引数は断る (= 選択肢の打ち間違いを commit の文にして上げない)。
#   `-` で始まる commit の文は `--` の後に書く
#
# Environment:
#   BASE_REPO_URL  : base repo の git URL (default: 下記)
#   BASE_REPO_PATH : ローカル base path (= clone をスキップ、 開発時用。 commit までで push しない)
#   BASE_CLONE     : 手元の base の clone (default: <AGENT_PLATFORM_ROOT>/tools/agent-template)。 在れば、 そこから
#                    <clone>.worktrees/<feature branch> を切って上げる
#   BASE_BRANCH    : base branch (default: develop。 feature branch はここから切り、 PR もここへ向ける)
#   FEATURE_BRANCH : 上げる feature branch 名 (default: feature/promote-<timestamp>)
#
# 動作:
#   1. **先に sync-from-base.sh を実行することを推奨** (= 競合解決を派生で済ます)
#   2. base を用意する。 BASE_REPO_PATH を直参照 > 手元の base の clone から worktree > tmpdir に clone の順。
#      worktree は git の置き場が clone の下に在るので、 その folder に当てた git の名前と口座の設定
#      (= `includeIf "gitdir:..."`) がそのまま効く。 tmpdir の clone には効かず、 エージェントの名前で commit する
#   3. 書き戻す path を決める: base の .synced-paths.txt が列挙する path と派生が列挙する path を合わせ、
#      派生が `!` で外した path を引く (= sync-from-base.sh が写す path と同じ集合)。 派生/<path> → base/src/<path>
#      に書き戻す (= 派生独自 file (集合の外) は弾く、 --file 指定時は対象を絞る)
#   4. base 側で feature branch を切って commit + push
#   5. PR 提案 (= gh pr create) or push URL を出力
# =============================================================================

DEFAULT_BASE_URL="${BASE_REPO_URL:-git@github.com:synforger/agent-template.git}"
BASE_BRANCH="${BASE_BRANCH:-develop}"

usage() {
    sed -n '/^# Usage:/,/^# =====/{/^# =====/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
}

# --file 引数を抽出 (= 残りは commit message)
SELECTED_FILES=()
POSITIONAL=()
while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            POSITIONAL+=("$@")
            break
            ;;
        --file)
            shift
            SELECTED_FILES+=("$1")
            shift
            ;;
        --file=*)
            SELECTED_FILES+=("${1#--file=}")
            shift
            ;;
        -*)
            echo "error: unknown option '$1' (see --help)" >&2
            exit 2
            ;;
        *)
            POSITIONAL+=("$1")
            shift
            ;;
    esac
done

# A path is relative to the agent's root, and has no empty, '.', '..' or '.git' segment
plain_path() {
    case "$1" in ""|/*|"~"*) return 1 ;; esac
    case "/${1%/}/" in *//*|*/./*|*/../*|*/.git/*) return 1 ;; esac
    return 0
}

for sel in ${SELECTED_FILES[@]+"${SELECTED_FILES[@]}"}; do
    if ! plain_path "$sel"; then
        echo "error: --file '$sel' is not a path relative to the agent's root" >&2
        exit 1
    fi
done

COMMIT_MSG="${POSITIONAL[0]:-chore: promote changes from derived agent}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AGENT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

SYNCED_PATHS_FILE="$AGENT_DIR/.synced-paths.txt"
if [ ! -f "$SYNCED_PATHS_FILE" ]; then
    echo "error: $SYNCED_PATHS_FILE not found" >&2
    exit 1
fi

# feature branch (= base の worktree を切る時にも使う)
TS="$(git -C "$AGENT_DIR" rev-parse --short HEAD 2>/dev/null || echo init)"
FEATURE_BRANCH="${FEATURE_BRANCH:-feature/promote-$TS}"

# base を確保 (= MODE は path / worktree / clone)
BASE_CLONE="${BASE_CLONE:-${AGENT_PLATFORM_ROOT:+$AGENT_PLATFORM_ROOT/tools/agent-template}}"
MODE=clone
MADE_WORKTREE=0
if [ -n "${BASE_REPO_PATH:-}" ]; then
    BASE_DIR="$BASE_REPO_PATH"
    MODE=path
    if [ ! -d "$BASE_DIR" ]; then
        echo "error: BASE_REPO_PATH=$BASE_DIR does not exist" >&2
        exit 1
    fi
    echo "==> using local base: $BASE_DIR"
elif [ -n "$BASE_CLONE" ] && git -C "$BASE_CLONE" rev-parse --git-dir > /dev/null 2>&1; then
    MODE=worktree
    BASE_DIR="$BASE_CLONE.worktrees/$FEATURE_BRANCH"
    git -C "$BASE_CLONE" fetch -q origin "$BASE_BRANCH"
    if [ -d "$BASE_DIR" ]; then
        echo "==> reuse base worktree: $BASE_DIR"
    elif git -C "$BASE_CLONE" show-ref --verify -q "refs/heads/$FEATURE_BRANCH"; then
        git -C "$BASE_CLONE" worktree add -q "$BASE_DIR" "$FEATURE_BRANCH"
        MADE_WORKTREE=1
    else
        git -C "$BASE_CLONE" worktree add -q -b "$FEATURE_BRANCH" "$BASE_DIR" "origin/$BASE_BRANCH"
        MADE_WORKTREE=1
    fi
    echo "==> base worktree from $BASE_CLONE ($BASE_BRANCH) → $BASE_DIR"
else
    TMP_DIR="$(mktemp -d)"
    BASE_DIR="$TMP_DIR/agent-template"
    echo "==> clone $DEFAULT_BASE_URL ($BASE_BRANCH) → $BASE_DIR"
    git clone --branch="$BASE_BRANCH" "$DEFAULT_BASE_URL" "$BASE_DIR"
fi

# 書き戻せる path の集合 (= sync-from-base.sh が写す集合と同じ。 この file は自分を運べないので、 同じ組み方を
# ここにも置く)。 1 行 1 path、 # コメント / 空行 skip、 `!` prefix はそのまま
declarations() {
    local line
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%%#*}"
        line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        if [ -n "$line" ]; then printf '%s\n' "$line"; fi
    done < "$1"
}

own_declared="$(declarations "$SYNCED_PATHS_FILE")"
own_listed="$(printf '%s\n' "$own_declared" | grep -v '^!' || true)"
excluded_paths="$(printf '%s\n' "$own_declared" | grep '^!' | sed 's/^!//' || true)"
if [ -f "$BASE_DIR/.synced-paths.txt" ]; then
    base_listed="$(declarations "$BASE_DIR/.synced-paths.txt" | grep -v '^!' || true)"
    candidates="$(printf '%s\n%s\n' "$base_listed" "$own_listed" | sed '/^$/d' | awk '!seen[$0]++')"
else
    candidates="$own_listed"
fi
# `!@machine-wide` は、 型の列挙の行で `# @machine-wide` の印の付いた path を全部外す (= sync-from-base.sh と同じ集合)
if printf '%s\n' "$excluded_paths" | grep -xF -- "@machine-wide" > /dev/null && [ -f "$BASE_DIR/.synced-paths.txt" ]; then
    excluded_paths="$excluded_paths"$'\n'"$(awk '/^[[:space:]]*[^[:space:]#!]/ && /#[[:space:]]*@machine-wide/ { sub(/#.*/, ""); gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print }' "$BASE_DIR/.synced-paths.txt")"
fi
all_sync_paths=()
while IFS= read -r p; do
    [ -n "$p" ] || continue
    printf '%s\n' "$excluded_paths" | grep -xF -- "$p" > /dev/null && continue
    all_sync_paths+=("$p")
done <<< "$candidates"

# --file 指定がある場合は selective、 synced-paths 内のもののみ受理
sync_paths=()
if [ "${#SELECTED_FILES[@]}" -gt 0 ]; then
    for sel in "${SELECTED_FILES[@]}"; do
        found=0
        for p in "${all_sync_paths[@]}"; do
            # folder の行 (`pages/_common/`) で配る物は、その中の file を名指しても受ける
            if [ "$sel" = "$p" ] || [[ "$sel" == "${p%/}/"* ]]; then
                sync_paths+=("$sel")
                found=1
                break
            fi
        done
        # 受けた folder の中でも、派生が `!` で外した file は書き戻さない
        if [ "$found" -eq 1 ] && printf '%s\n' "$excluded_paths" | grep -xF -- "$sel" > /dev/null; then
            unset 'sync_paths[${#sync_paths[@]}-1]'
            found=0
        fi
        if [ "$found" -eq 0 ]; then
            echo "error: --file '$sel' is neither shipped by the base nor listed in .synced-paths.txt, or this agent keeps it out (derived-only files cannot be promoted)" >&2
            exit 1
        fi
    done
    echo "==> selective promote: ${#sync_paths[@]} file(s)"
else
    sync_paths=("${all_sync_paths[@]}")
fi

for p in "${sync_paths[@]}"; do
    if ! plain_path "$p"; then
        echo "error: '$p' is not a path relative to the agent's root — nothing was promoted" >&2
        exit 1
    fi
done

cd "$BASE_DIR"
# 同じ feature branch へ 2 回目以降を積めるようにする (= 1 回の昇格は複数の promote で
# 構成されることがあり、 `-b` 固定だと 2 本目で落ちて手 cp への逃げ道を作ってしまう)
git checkout -b "$FEATURE_BRANCH" 2>/dev/null || git checkout "$FEATURE_BRANCH"

# 派生 → base 書き戻し
echo "==> write back ${#sync_paths[@]} paths from $AGENT_DIR → base/src/"
for p in "${sync_paths[@]}"; do
    src="$AGENT_DIR/$p"
    dst="$BASE_DIR/src/$p"
    if [ -d "$src" ] || [[ "$p" == */ ]]; then
        mkdir -p "$dst"
        rsync -a --delete "$src/" "$dst/"
    elif [ -f "$src" ]; then
        mkdir -p "$(dirname "$dst")"
        cp "$src" "$dst"
    else
        echo "  warn: $src not found in derived, skip" >&2
    fi
done

# base 側 diff チェック
# 新しい file だけを上げる時も変更として数える (= `git diff` は追われていない file を見ない)
if [ -z "$(git status --porcelain)" ]; then
    echo ""
    echo "✓ no changes to promote (base and derived are identical)"
    if [ "$MODE" = clone ]; then rm -rf "$TMP_DIR"; fi
    if [ "$MADE_WORKTREE" -eq 1 ]; then
        git -C "$BASE_CLONE" worktree remove "$BASE_DIR"
        git -C "$BASE_CLONE" branch -q -D "$FEATURE_BRANCH"
    fi
    exit 0
fi

echo ""
echo "==> changes to promote:"
git status --short

echo ""
echo "==> commit + push"
git add -A
git commit -m "$COMMIT_MSG" -q

if [ "$MODE" != path ]; then
    git push -u origin "$FEATURE_BRANCH"
    echo ""
    echo "✓ pushed to $FEATURE_BRANCH on base remote"
    echo ""
    if command -v gh > /dev/null 2>&1; then
        echo "Create PR with:"
        echo "  cd $BASE_DIR && gh pr create --base $BASE_BRANCH --title \"$COMMIT_MSG\" --body 'Promoted from derived agent.'"
    else
        echo "Open PR manually on the base repo."
    fi
    echo ""
    if [ "$MODE" = worktree ]; then
        echo "(base worktree left at $BASE_DIR — merge the PR from inside it, then remove the worktree)"
    else
        echo "(base clone left at $BASE_DIR — remove after PR is merged)"
    fi
else
    echo ""
    echo "✓ committed on local base ($BASE_DIR) branch $FEATURE_BRANCH"
    echo "  Review + push manually."
fi
