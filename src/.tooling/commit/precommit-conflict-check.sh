#!/usr/bin/env bash
# precommit-conflict-check.sh - rule 改訂 commit 前に section 名重複 / 同 rule 文重複を機械検査 (= LLM 不使用)
# 用途: .git/hooks/pre-commit から呼ばれる、 stderr 警告のみで blocking なし (= soft fail)
# 走らせ方: bash <agent-repo-root>/.tooling/commit/precommit-conflict-check.sh (= 単体実行可)

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT" || exit 0

# 改訂対象 file の filter (= rule + profile + CLAUDE + skill の md)。 skill の md は SKILL.md と同じ folder に割った
# 続きの file で、 台帳と同じ線を .tooling/lib/skill_files.py --filter が引く (= pathspec と find の * は / もまたぐ)
SKILL_FILTER=(python3 .tooling/lib/skill_files.py --filter)
# 前半は関数にして、 何も無い時は return で抜ける (= exit で抜けると、 下の容量緩和の警告まで届かない)
check_duplicate_sections() {
    DIFF_FILES=$(git diff --cached --name-only -- \
        CLAUDE.md \
        'profile/*.md' \
        'rules/*.md' \
        '.claude/skills/*/*.md' 2>/dev/null | "${SKILL_FILTER[@]}" | grep -v '^$' || true)

    [ -z "$DIFF_FILES" ] && return 0

    # 新規追加された H2/H3 section 名 (= ## or ### 行)
    NEW_SECTIONS=$(git diff --cached -- $DIFF_FILES | grep -E '^\+##+\s' | sed 's/^+//' | sort -u || true)

    [ -z "$NEW_SECTIONS" ] && return 0

    # 既存 file の section 名と突き合わせ
    local WARNED=0
    ALL_RULE_FILES=$(find . \
        -path "./.git" -prune -o \
        -path "./.claude/worktrees" -prune -o \
        -path "*/_wt" -prune -o \
        \( \
          -path "./CLAUDE.md" -o \
          -path "./profile/*.md" -o \
          -path "./rules/always.md" -o \
          -path "./.claude/skills/*/*.md" \
        \) -print 2>/dev/null | "${SKILL_FILTER[@]}" | sort)

    while IFS= read -r new_sec; do
        [ -z "$new_sec" ] && continue
        # diff の section 名と同 prefix の section が他 file にあるか
        matches=$(grep -l -F "$new_sec" $ALL_RULE_FILES 2>/dev/null | head -5)
        # 空 stdin に grep -c . は "0" を吐きつつ exit 1 で `|| echo 0` も発火し
        # count が "0\n0" になる。 空を先に振り分けて非空時のみ count 取る。
        if [ -z "$matches" ]; then
            count=0
        else
            count=$(printf '%s\n' "$matches" | grep -c .)
        fi
        if [ "$count" -gt 1 ]; then
            if [ "$WARNED" -eq 0 ]; then
                echo "" >&2
                echo "===== precommit-conflict-check: duplicate section-name candidates =====" >&2
                WARNED=1
            fi
            echo "  \"${new_sec}\" appears in multiple files:" >&2
            echo "$matches" | sed 's/^/    /' >&2
        fi
    done <<< "$NEW_SECTIONS"

    if [ "$WARNED" -eq 1 ]; then
        echo "" >&2
        echo "please check: is the source of truth split across locations?" >&2
        echo "non-blocking (soft fail); commit may proceed after review" >&2
        echo "====================================================" >&2
    fi
}
check_duplicate_sections

# ===== 容量緩和 reflex 警告 =====
# rules/always.md § meta の容量表が変わった commit に他の rule/profile/CLAUDE 本体が混在 = reflex sign
META_CAP_LINES=$(git diff --cached -- rules/always.md 2>/dev/null | grep -E '^\+.*\|.*[0-9]+\s*KB' | head -3)
if [ -n "$META_CAP_LINES" ]; then
    # 削除 (D) / rename (R) は「容量緩和 reflex + 内容追加」 の反例。
    # 形態 D 移行のような cleanup 系 rename が誤警告を出していたため、
    # 追加 (A) + 変更 (M) のみを反 reflex 判定の対象にする。
    # pathspec の `*` は `/` も跨ぐので、 `projects/*/…` と `orgs/*/…` は org の中の project とサブプロが何段続いても当たる
    OTHER_FILES=$(git diff --cached --name-only --diff-filter=AM -- \
        CLAUDE.md 'profile/*.md' '.claude/skills/*/*.md' \
        'projects/*/rules/always.md' 'projects/*/.claude/skills/*/*.md' \
        'orgs/*/rules/always.md' 'orgs/*/.claude/skills/*/*.md' \
        2>/dev/null | "${SKILL_FILTER[@]}" | grep -v 'rules/always.md$' || true)
    if [ -n "$OTHER_FILES" ]; then
        echo "" >&2
        echo "===== precommit-conflict-check: capacity-relaxation reflex warning =====" >&2
        echo "  capacity table and other rule/profile/CLAUDE files staged in the same commit:" >&2
        echo "$OTHER_FILES" | sed 's/^/    /' >&2
        echo "" >&2
        echo "  please check: relax capacity in its own commit; add content in a separate commit/session" >&2
        echo "  (prevents the relax-then-stuff reflex)" >&2
        echo "  non-blocking (soft fail); proceed if intentional" >&2
        echo "====================================================" >&2
    fi
fi

exit 0
