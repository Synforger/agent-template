#!/bin/bash
set -uo pipefail

# =============================================================================
# synced-paths-check.sh — .synced-paths.txt が src/ の実体と一致しているか検査
# =============================================================================
# `.synced-paths.txt` は sync-from-base / promote-to-base の唯一の真値だが、
# 制御 file 自身は sync 対象外なので、 payload に file を足しても列挙を忘れると
# 誰も気づかないまま「base は出荷しているのに派生に降りない」 が成立する。
# 本 check はその 2 方向を機械検出する:
#
#   A. 死に entry     = 列挙されているが src/ に実体が無い (= 退役時の消し忘れ)
#   B. 宣言漏れ       = src/ に出荷しているのに列挙も除外宣言もされていない
#   C. 持ち主の印     = 列挙した skill の frontmatter が owner: template でない、 `!` の skill が owner: template を持つ
#   D. 機械全体の印   = 印 `# @machine-wide` の無い列挙の code が、 印の付いた path を import するか名指す
#                       (= `!@machine-wide` の派生でその file が落ちる。 判定は machine_wide_deps.py)
#
# B の判定には「意図的に降ろさない」 の宣言が要る (= `.synced-paths.txt` の
# `!path` 行)。 宣言があるものは B から除外され、 コメントでなく機械が読む形で
# 意図が残る。 判定対象は機構と rule の payload のみ (= 下記 ENFORCED_GLOBS)。
# 雛形 dir (= tiers/_template-project/ 等) は dir 単位列挙なので対象外。
# 機構の payload は `src/.tooling/` の下の .sh・.py を深さによらず全部見る (= 試験の手伝いの `tests/helpers/` のように 2 段目にも置く)。
#
# 呼び出し元: `task ci`
# Exit code: 0 = clean / 1 = 不一致あり
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$ROOT" || { echo "repo root not found: $ROOT" >&2; exit 2; }

SYNCED_PATHS_FILE="$ROOT/.synced-paths.txt"
[ -f "$SYNCED_PATHS_FILE" ] || {
    echo "error: .synced-paths.txt not found at the repo root" >&2
    exit 2
}

# 列挙が必須な payload の範囲 (= 降ろし忘れが実害になるもの)
ENFORCED_GLOBS=(
    "src/rules/*.md"
    "src/.claude/skills/*.md"
    "src/.claude/skills/*/SKILL.md"
    "src/.claude/skills/*/scripts/*.py"
    "src/.claude/skills/*/scripts/*.sh"
    "src/.claude/skills/*/scripts/*.js"
)

listed=()
excluded=()
while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%#*}"
    line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [ -z "$line" ] && continue
    case "$line" in
        "!"*) excluded+=("${line#!}") ;;
        *)    listed+=("$line") ;;
    esac
done < "$SYNCED_PATHS_FILE"

fails=0

# A path is relative to the agent's root, and has no empty, '.', '..' or '.git' segment
plain_path() {
    case "$1" in ""|/*|"~"*) return 1 ;; esac
    case "/${1%/}/" in *//*|*/./*|*/../*|*/.git/*) return 1 ;; esac
    return 0
}
for p in ${listed[@]+"${listed[@]}"} ${excluded[@]+"${excluded[@]}"}; do
    if ! plain_path "$p"; then
        echo "  FAIL: not a relative path: $p"
        fails=$((fails + 1))
    fi
done

# ---- A. 死に entry (= 列挙されているが src/ に無い) ----
for p in "${listed[@]}"; do
    if [ ! -e "src/$p" ]; then
        echo "  FAIL: dead entry: $p (listed, but src/$p does not exist)"
        fails=$((fails + 1))
    fi
done

# ---- B. 宣言漏れ (= 出荷しているのに列挙も除外宣言もされていない) ----
in_list() {
    local needle="$1" item
    for item in "${listed[@]}"; do
        [ "$item" = "$needle" ] && return 0
        # dir 単位列挙 (= 末尾 /) は配下を包む
        case "$item" in */) case "$needle" in "$item"*) return 0 ;; esac ;; esac
    done
    for item in "${excluded[@]}"; do
        [ "$item" = "$needle" ] && return 0
    done
    return 1
}

# macOS の bash 3.2 は globstar を持たないので、 深さによらない機構の payload は find で並べる
enforced_files() {
    local glob f
    [ -d src/.tooling ] && find src/.tooling -type f \( -name '*.sh' -o -name '*.py' \) | LC_ALL=C sort
    for glob in "${ENFORCED_GLOBS[@]}"; do
        for f in $glob; do
            [ -e "$f" ] && printf '%s\n' "$f"
        done
    done
}
while IFS= read -r f; do
    rel="${f#src/}"
    if ! in_list "$rel"; then
        echo "  FAIL: undeclared: $rel (shipped in src/, but neither listed nor declared '!$rel')"
        fails=$((fails + 1))
    fi
done < <(enforced_files)

# ---- C. skill の持ち主の印 (= 列挙した skill は `owner: template`、 `!` の skill はその印を持たない) ----
# 持ち主の真値は .synced-paths.txt。 frontmatter の印は、 派生の docs-check が型の一覧を知らずに読むための写し
skill_owner() { awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } /^owner:/ { sub(/^owner:[[:space:]]*/, ""); print; exit }' "$1"; }
for f in src/.claude/skills/*/SKILL.md; do
    [ -e "$f" ] || continue
    rel="${f#src/}"
    owner="$(skill_owner "$f")"
    for item in "${excluded[@]}"; do
        if [ "$item" = "$rel" ]; then
            if [ "$owner" = template ]; then
                echo "  FAIL: owner mismatch: $rel (declared '!', yet its frontmatter says owner: template)"
                fails=$((fails + 1))
            fi
            continue 2
        fi
    done
    if in_list "$rel" && [ "$owner" != template ]; then
        echo "  FAIL: owner mismatch: $rel (listed, so its frontmatter needs owner: template)"
        fails=$((fails + 1))
    fi
done

# ---- D. 機械全体の印 (= 印の無い列挙の code が、 印の付いた path に寄りかからない) ----
machine_wide_out="$(python3 "$SCRIPT_DIR/machine_wide_deps.py")"
machine_wide_status=$?
if [ "$machine_wide_status" -ne 0 ]; then
    [ -n "$machine_wide_out" ] && echo "$machine_wide_out"
    fails=$((fails + $(printf '%s\n' "$machine_wide_out" | grep -c 'FAIL:') ))
    [ "$machine_wide_status" -eq 1 ] || fails=$((fails + 1))
fi

if [ "$fails" -gt 0 ]; then
    echo ""
    echo "synced-paths-check: $fails problem(s)."
    echo "  dead entry  -> drop the line (the payload retired it)"
    echo "  undeclared  -> list it to ship it, or declare '!<path>  # why' to keep it derivation-owned"
    echo "  owner       -> a listed skill says owner: template, a '!' skill does not"
    echo "  uses        -> mark the user '# @machine-wide' too, or drop the mark from the path it uses (a derivation"
    echo "                 that writes '!@machine-wide' keeps every marked path out)"
    exit 1
fi

echo "synced-paths-check: clean (${#listed[@]} listed, ${#excluded[@]} declared not-synced)"
exit 0
