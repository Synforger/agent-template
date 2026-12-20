#!/bin/bash
set -euo pipefail

# =============================================================================
# sync-from-base.sh
# -----------------------------------------------------------------------------
# 派生エージェント repo で実行。 agent-template (base) 最新を取り込む。
#
# Usage:
#   ./.tooling/distribute/sync-from-base.sh
#   ./.tooling/distribute/sync-from-base.sh -h | --help   (= この説明を出して、 何もせずに終わる)
#
# 引数は -h / --help の他に取らず、 他の引数は何も写さずに断る (= 打ち間違いで取り込みを走らせない)。
#
# Environment:
#   BASE_REPO_URL  : base repo の git URL (default: 下記 DEFAULT_BASE_URL)
#   BASE_REPO_PATH : ローカル base path を直接指定 (= clone をスキップ、 開発時用)
#   BASE_BRANCH    : base branch (default: develop。 base の新しい物は develop に入り、 main は release の時だけ進む)
#   SYNC_OVERWRITE : 1 にすると、 派生だけが変えた file を名指した上で base の版で上書きして進む
#   SYNC_KEEP_ON_FAIL : 1 にすると、 5〜7 で止まった時に写した物を戻さず、 写したまま exit 1 する
#                       (= 赤を派生の worktree で手で合わせる時だけ付ける。 付けない既定は、 写す前の状態へ戻して終わる)
#
# 動作:
#   1. base を tmpdir に clone (or BASE_REPO_PATH を直参照)
#   2. 写す path を決める: base の .synced-paths.txt が列挙する path と、 派生の .synced-paths.txt が列挙する
#      path を合わせ、 派生が `!` で外した path を引く (= 何を降ろすかの真値は base の宣言 1 本。 派生の file は
#      外す物と、 自分だけが足す物を書く。 base が後から足した file は、 派生が何もしなくても次の取り込みで降りる)
#   3. base が列挙する path を、 理由 (= `!<path>  # <理由>`) の無い `!` で外していれば、 その行を名指して
#      何も写さずに止まる (= 共通の物を黙って外したままにしない)。 外している物は毎回、 理由つきで並べて出す
#   4. 前の取り込みの base の版 (= 派生の .synced-paths.txt の `# synced from base: <sha>` の行) と比べ、
#      その後に派生だけが変えた・足した・消した file があれば、 名指して何も写さずに止まる。 記録が無い時
#      (= 初めての取り込み・記録の版が base から消えた時) は、 base の履歴のどこにも無い版を持つ file で止まる
#      (= 上書きで派生の直しが黙って消えるのを止める。 base へ上げるか、 `!` で外すか、 SYNC_OVERWRITE=1 で捨てる)
#   5. base/src/<path> → 派生/<path> に上書きし、 今の base の版を `# synced from base:` の行に書く。
#      写す直前に、 写す path と `.synced-paths.txt` の今の中身を控える (= git の HEAD でなく実物から取るので、 手元の直しも戻る)。
#      写している途中で予期しない止まり (set -e・シグナル) があっても、 6・7 を通るまでは同じ控えへ戻す
#   6. 派生の docs-check を流し、 FAIL があれば commit の案内を出さずに、 写す前の状態へ戻して exit 1
#   7. 写して変わった `.tooling/` の file に当たる試験だけを、 約束の表から選んで流す (= 派生の commit の hook と同じ選びと流し方で、
#      写した `.tooling/commit/run_gate_tests.py` が持つ。 全部の試験は流さない。 全部は型の CI が流す)。 60 秒の枠を越えた試験は
#      止めて持ち越し (= 赤でなく、 名前を出して `state/test-times/commit-gate-over.jsonl` に理由つきで記録)。 落ちた物があれば
#      名指して、 commit の案内を出さずに、 写す前の状態へ戻して exit 1
#      (= 戻すのは、 主の checkout の code を全部のタブが動かすので、 書きかけの写しが全部のタブの起動を止めるため。 SYNC_KEEP_ON_FAIL=1 は戻さない)
#   8. 今 変わっている file を 1 本ずつ名指す commit の案内を出す (= 写した新しい file も入り、 同じ repo の別の作業の stage を拾わない)。
#      `tiers/` と `orgs/` の下の物は「その階層のタブが commit する」 と分けて並べる
#
# 4 までで止まる時は何も写していないので、 戻す物は無い。
# base が .synced-paths.txt を持たない時は、 派生の列挙だけを写す。
# base が git の repo でない時 (= 開発時の BASE_REPO_PATH) は、 4 の見分けと 5 の版の記録をしない
#
# この file は sync 自身を運べないので (= init で一度だけ届く)、 判定も shell の中に置く
# (= 別の file に出すと、 その file を運ぶ口が無い)
# =============================================================================

case "${1:-}" in
    "") ;;
    -h|--help)
        sed -n '/^# Usage:/,/^# =====/{/^# =====/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
        exit 0
        ;;
    *)
        echo "error: unknown argument '$1' (this script takes none; see --help)" >&2
        exit 2
        ;;
esac

DEFAULT_BASE_URL="${BASE_REPO_URL:-git@github.com:synforger/agent-template.git}"
BASE_BRANCH="${BASE_BRANCH:-develop}"
RECORD_PREFIX="# synced from base: "

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AGENT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

SYNCED_PATHS_FILE="$AGENT_DIR/.synced-paths.txt"
if [ ! -f "$SYNCED_PATHS_FILE" ]; then
    echo "error: $SYNCED_PATHS_FILE not found" >&2
    exit 1
fi

WORK_DIR="$(mktemp -d)"

# 写し始めてから 6・7 を通るまでの間は 1。 この間に予期しない止まり (set -e・シグナル) で抜けると、 写しかけが残るので戻す
rollback_pending=0

# 終わる時の後始末: 写している途中で止まったなら (SYNC_KEEP_ON_FAIL=1 でなければ) 写す前の状態へ戻し、 作業 folder を消す
clean_up() {
    local status=$?
    if [ "$rollback_pending" -eq 1 ] && [ "${SYNC_KEEP_ON_FAIL:-0}" != "1" ]; then
        rollback_pending=0
        if roll_back_copy; then
            echo "↩ stopped unexpectedly (exit $status) while syncing; rolled back the synced paths and .synced-paths.txt to what they were before this sync." >&2
        else
            echo "✗ stopped unexpectedly (exit $status) while syncing, and rolling back failed; check 'git status' before going on." >&2
        fi
    fi
    rm -rf "$WORK_DIR"
}
trap clean_up EXIT

# base を確保。 clone は履歴を持つ (= 前の取り込みの版の木と比べるため) が、 中身は今の版の分だけ取る
if [ -n "${BASE_REPO_PATH:-}" ]; then
    BASE_DIR="$BASE_REPO_PATH"
    if [ ! -d "$BASE_DIR" ]; then
        echo "error: BASE_REPO_PATH=$BASE_DIR does not exist" >&2
        exit 1
    fi
    echo "==> using local base: $BASE_DIR"
else
    BASE_DIR="$WORK_DIR/agent-template"
    echo "==> clone $DEFAULT_BASE_URL ($BASE_BRANCH) → $BASE_DIR"
    git clone --quiet --filter=blob:none --branch="$BASE_BRANCH" "$DEFAULT_BASE_URL" "$BASE_DIR"
fi

# .synced-paths.txt の宣言を 1 行ずつ出す (= 1 行 1 path、 # コメント / 空行 skip、 `!` prefix はそのまま)
declarations() {
    local line
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%%#*}"
        line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        if [ -n "$line" ]; then printf '%s\n' "$line"; fi
    done < "$1"
}

# `!` 行を「path<TAB>理由」 で出す (= 理由は `#` の後ろ。 書いていなければ空)
exclusions() {
    local line path reason
    while IFS= read -r line || [ -n "$line" ]; do
        line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//')"
        case "$line" in "!"*) ;; *) continue ;; esac
        path="$(printf '%s' "${line%%#*}" | sed -e 's/[[:space:]]*$//')"
        reason=""
        case "$line" in *"#"*) reason="$(printf '%s' "${line#*#}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')" ;; esac
        printf '%s\t%s\n' "${path#!}" "$reason"
    done < "$1"
}

# A path is relative to the agent's root, and has no empty, '.', '..' or '.git' segment
plain_path() {
    case "$1" in ""|/*|"~"*) return 1 ;; esac
    case "/${1%/}/" in *//*|*/./*|*/../*|*/.git/*) return 1 ;; esac
    return 0
}

# 印 `# @machine-wide` の付いた列挙の行の path (= 口座の設定が 1 本の写しを呼ぶ hook とその試験)
machine_wide() {
    awk '/^[[:space:]]*[^[:space:]#!]/ && /#[[:space:]]*@machine-wide/ { sub(/#.*/, ""); gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print }' "$1"
}

own_listed="$(declarations "$SYNCED_PATHS_FILE" | grep -v '^!' || true)"
own_excluded="$(exclusions "$SYNCED_PATHS_FILE")"
excluded_paths="$(printf '%s\n' "$own_excluded" | cut -f1)"

BASE_SYNCED_PATHS_FILE="$BASE_DIR/.synced-paths.txt"
kept_out=""
if [ -f "$BASE_SYNCED_PATHS_FILE" ]; then
    base_listed="$(declarations "$BASE_SYNCED_PATHS_FILE" | grep -v '^!' || true)"
    unexplained=""
    while IFS=$'\t' read -r p reason; do
        [ -n "$p" ] || continue
        if [ "$p" = "@machine-wide" ]; then
            # 印の付いた物を、 この派生では 1 行でまとめて外す (= 理由は必須)
            if [ -z "$reason" ]; then
                unexplained="$unexplained    !@machine-wide"$'\n'
            else
                excluded_paths="$excluded_paths"$'\n'"$(machine_wide "$BASE_SYNCED_PATHS_FILE")"
                kept_out="$kept_out    @machine-wide  # $reason"$'\n'
            fi
            continue
        fi
        printf '%s\n' "$base_listed" | grep -xF -- "$p" > /dev/null || continue
        if [ -z "$reason" ]; then
            unexplained="$unexplained    !$p"$'\n'
        else
            kept_out="$kept_out    $p  # $reason"$'\n'
        fi
    done <<< "$own_excluded"
    if [ -n "$unexplained" ]; then
        echo "error: $SYNCED_PATHS_FILE keeps out path(s) the base ships to every agent, without a reason — nothing was synced:" >&2
        printf '%s' "$unexplained" >&2
        echo "  Write why after the line ('!<path>  # <reason>'), or drop the line to receive the file, then sync again." >&2
        exit 1
    fi
    candidates="$(printf '%s\n%s\n' "$base_listed" "$own_listed" | sed '/^$/d' | awk '!seen[$0]++')"
else
    candidates="$own_listed"
fi

sync_paths=()
while IFS= read -r p; do
    [ -n "$p" ] || continue
    printf '%s\n' "$excluded_paths" | grep -xF -- "$p" > /dev/null && continue
    sync_paths+=("$p")
done <<< "$candidates"

if [ "${#sync_paths[@]}" -eq 0 ]; then
    echo "error: no paths to sync (neither the base nor $SYNCED_PATHS_FILE lists any)" >&2
    exit 1
fi

for p in "${sync_paths[@]}"; do
    if ! plain_path "$p"; then
        echo "error: '$p' is not a path relative to the agent's root — nothing was synced" >&2
        exit 1
    fi
done

# --- 前の取り込みの後に、 派生だけが変えた file ------------------------------------------------

# 標準入力の相対 path のうち <root> の下に file として在る物を「path<TAB>blob」 で出す
# (= blob は <repo> で `git hash-object` した値で、 ls-tree の blob と同じ物差し)
blob_hashes() { # <root> <repo>
    local root="$1" repo="$2" f
    : > "$WORK_DIR/exist"
    while IFS= read -r f; do
        if [ -f "$root/$f" ]; then printf '%s\n' "$f" >> "$WORK_DIR/exist"; fi
    done
    if [ -s "$WORK_DIR/exist" ]; then
        while IFS= read -r f; do printf '%s/%s\n' "$root" "$f"; done < "$WORK_DIR/exist" \
            | git -C "$repo" hash-object --stdin-paths | paste "$WORK_DIR/exist" -
    fi
}

base_is_git=0
if git -C "$BASE_DIR" rev-parse --git-dir > /dev/null 2>&1; then base_is_git=1; fi
recorded="$(sed -n "s/^${RECORD_PREFIX}\([0-9a-f]\{40\}\)\$/\1/p" "$SYNCED_PATHS_FILE" | head -1)"

if [ "$base_is_git" -eq 1 ] && [ -n "$recorded" ] && ! git -C "$BASE_DIR" cat-file -e "${recorded}^{commit}" 2> /dev/null; then
    echo "note: the base no longer has the last synced version ${recorded:0:7}; this sync judges by the base's history instead and writes a new record."
    recorded=""
fi

if [ "$base_is_git" -eq 1 ]; then
    if [ -n "$recorded" ]; then
        # 前の取り込みの版の木
        git -C "$BASE_DIR" ls-tree -r --full-tree "$recorded" -- src/ \
            | awk -F'\t' '{ split($1, meta, " "); sub(/^src\//, "", $2); print $2 "\t" meta[3] }' > "$WORK_DIR/recorded.tsv"
        changed_since="changed in this agent since the last sync (base ${recorded:0:7})"
    else
        # 記録が無い時は、 base の履歴のどこかに在った版かで見る (= 在れば base の古い版を持っているだけ)
        echo "note: $SYNCED_PATHS_FILE has no record of the last sync; a file is named when this agent holds a version the base never had. This sync writes the record."
        : > "$WORK_DIR/recorded.tsv"
        changed_since="this agent holds in a version the base never had (no record of the last sync yet)"
    fi
    : > "$WORK_DIR/files.raw"
    pathspecs=()
    for p in "${sync_paths[@]}"; do
        pathspecs+=("src/$p")
        if [ -d "$BASE_DIR/src/$p" ] || [[ "$p" == */ ]]; then
            # folder は rsync --delete で丸ごと揃うので、 3 つの側の file を全部見る
            prefix="${p%/}/"
            awk -F'\t' -v pre="$prefix" 'index($1, pre) == 1 { print $1 }' "$WORK_DIR/recorded.tsv" >> "$WORK_DIR/files.raw"
            if [ -d "$BASE_DIR/src/$prefix" ]; then
                (cd "$BASE_DIR/src" && find "${prefix%/}" -type f) >> "$WORK_DIR/files.raw"
            fi
            git -C "$AGENT_DIR" ls-files --cached --others --exclude-standard -- "$prefix" >> "$WORK_DIR/files.raw"
        elif [ -f "$BASE_DIR/src/$p" ]; then
            # base に無い単体の path は写さないので、 派生の側を見る必要が無い
            printf '%s\n' "$p" >> "$WORK_DIR/files.raw"
        fi
    done
    awk '!seen[$0]++' "$WORK_DIR/files.raw" > "$WORK_DIR/files"
    blob_hashes "$BASE_DIR/src" "$BASE_DIR" < "$WORK_DIR/files" > "$WORK_DIR/base.tsv"
    blob_hashes "$AGENT_DIR" "$AGENT_DIR" < "$WORK_DIR/files" > "$WORK_DIR/agent.tsv"
    : > "$WORK_DIR/history.tsv"
    if [ -z "$recorded" ]; then
        # base の履歴が各 path に持たせた全部の blob (= 木だけを読むので、 blob:none の clone でも中身を取りに行かない)
        git -C "$BASE_DIR" log --no-abbrev --raw --format= HEAD -- "${pathspecs[@]}" \
            | awk -F'\t' '{ split($1, meta, " "); sub(/^src\//, "", $2)
                            for (i = 3; i <= 4; i++) if (meta[i] !~ /^0+$/) print $2 "\t" meta[i] }' > "$WORK_DIR/history.tsv"
    fi
    # 記録が在る時: 派生の版が base の今の版とも前の取り込みの版とも違う file を出す
    #   (= base が前の取り込みから変えていなければ、 派生だけが変えた物)。
    # 記録が無い時: 派生の版が base の今の版と違い、 base の履歴のどこにも無い file を出す。
    #   派生が消した file は、 写すと戻るだけなので出さない
    awk -F'\t' -v has_record="$([ -n "$recorded" ] && echo 1 || echo 0)" '
        FILENAME == ARGV[1] { rec[$1] = $2; next }
        FILENAME == ARGV[2] { now[$1] = $2; next }
        FILENAME == ARGV[3] { here[$1] = $2; next }
        FILENAME == ARGV[4] { had[$1 SUBSEP $2] = 1; known[$1] = 1; next }
        {
            f = $1
            r = (f in rec) ? rec[f] : "-"
            n = (f in now) ? now[f] : "-"
            d = (f in here) ? here[f] : "-"
            if (d == n) next
            if (has_record) {
                if (d == r) next
                if (r != n) kind = "changed here and in the base"
                else if (d == "-") kind = "deleted here"
                else if (r == "-") kind = "added here"
                else kind = "changed here"
            } else {
                if (d == "-" || ((f SUBSEP d) in had)) next
                kind = (n != "-" || (f in known)) ? "changed here" : "added here"
            }
            printf "    %-30s %s\n", kind, f
        }' "$WORK_DIR/recorded.tsv" "$WORK_DIR/base.tsv" "$WORK_DIR/agent.tsv" "$WORK_DIR/history.tsv" "$WORK_DIR/files" > "$WORK_DIR/local-changes"
    if [ -s "$WORK_DIR/local-changes" ]; then
        if [ "${SYNC_OVERWRITE:-0}" = "1" ]; then
            echo "==> SYNC_OVERWRITE=1: these files ${changed_since} are replaced by the base:"
            cat "$WORK_DIR/local-changes"
        else
            echo "error: files ${changed_since} — nothing was synced:" >&2
            cat "$WORK_DIR/local-changes" >&2
            echo "  For each: promote it to the base (promote-to-base.sh --file <path>; merge by hand first when the base changed it too)," >&2
            echo "  keep this agent's own copy with '!<path>  # <reason>' in .synced-paths.txt," >&2
            echo "  or drop the change and sync again with SYNC_OVERWRITE=1." >&2
            exit 1
        fi
    fi
fi

# --- 写す ---------------------------------------------------------------------------------

if [ -n "$kept_out" ]; then
    echo "==> kept out of this agent (the base ships them to every agent):"
    printf '%s' "$kept_out"
fi
BACKUP_DIR="$WORK_DIR/before"

# 写す直前の、 写す path の今の実物と、 無かった親の folder の控え (= 6・7 で止まった時に戻す元)
back_up_before_copy() {
    local p dst dir
    mkdir -p "$BACKUP_DIR/paths"
    : > "$BACKUP_DIR/new-dirs"
    for p in "${sync_paths[@]}"; do
        dst="$AGENT_DIR/${p%/}"
        if [ -d "$dst" ] && [ ! -L "$dst" ]; then
            mkdir -p "$BACKUP_DIR/paths/${p%/}"
            rsync -a "$dst/" "$BACKUP_DIR/paths/${p%/}/"
        elif [ -e "$dst" ] || [ -L "$dst" ]; then
            mkdir -p "$(dirname "$BACKUP_DIR/paths/${p%/}")"
            cp -pP "$dst" "$BACKUP_DIR/paths/${p%/}"
        fi
        dir="$(dirname "$dst")"
        while [ ! -e "$dir" ] && [ "$dir" != "$AGENT_DIR" ]; do
            printf '%s\n' "$dir" >> "$BACKUP_DIR/new-dirs"
            dir="$(dirname "$dir")"
        done
    done
    cp -p "$SYNCED_PATHS_FILE" "$BACKUP_DIR/synced-paths.txt"
}

# 写す path を控えの状態へ戻す (= 控えに在った物は中身と時刻ごと、 無かった物は消す)。 中身の同じ物は触らない。
# 写している途中の止まりでは、 どこまで写したか分からない (= 落ちた path は半分写っている) ので、 全部の path を見る
roll_back_copy() {
    local p dst kept dir
    for p in "${sync_paths[@]}"; do
        dst="$AGENT_DIR/${p%/}"
        kept="$BACKUP_DIR/paths/${p%/}"
        if [ -d "$kept" ] && [ ! -L "$kept" ]; then
            if [ ! -d "$dst" ] || [ -L "$dst" ]; then
                rm -rf "$dst"
                mkdir -p "$dst"
            fi
            rsync -a -c --delete "$kept/" "$dst/"
        elif [ -e "$kept" ] || [ -L "$kept" ]; then
            if [ -L "$kept" ] || [ -L "$dst" ] || [ ! -f "$dst" ] || ! cmp -s "$kept" "$dst"; then
                rm -rf "$dst"
                cp -pP "$kept" "$dst"
            fi
        else
            rm -rf "$dst"
        fi
    done
    # 深い物から外す。 写す前に無かった folder で、 空になった物だけ消える
    while IFS= read -r dir; do
        [ -n "$dir" ] || continue
        rmdir "$dir" 2> /dev/null || true
    done < <(sort -ur "$BACKUP_DIR/new-dirs")
    cmp -s "$BACKUP_DIR/synced-paths.txt" "$SYNCED_PATHS_FILE" || cat "$BACKUP_DIR/synced-paths.txt" > "$SYNCED_PATHS_FILE"
}

# 写した後の 6・7 で止まる: 理由の行 → 戻した事の 1 行 → 次の手、 の順に出して exit 1
stop_after_copy() { # <止まった理由の行> <SYNC_KEEP_ON_FAIL=1 の時に続ける案内> <直す物>
    rollback_pending=0
    if [ "${SYNC_KEEP_ON_FAIL:-0}" = "1" ]; then
        echo "$1 $2"
        exit 1
    fi
    echo "$1"
    roll_back_copy
    echo "↩ rolled back ${#written_paths[@]} synced path(s) and .synced-paths.txt to what they were before this sync."
    echo "  Next: fix $3, then sync again. To fix it by hand on the synced result, run this in the agent's worktree with SYNC_KEEP_ON_FAIL=1."
    exit 1
}

back_up_before_copy
rollback_pending=1
echo "==> sync ${#sync_paths[@]} paths from base/src/ → $AGENT_DIR/"
missing_paths=()
written_paths=()
for p in "${sync_paths[@]}"; do
    src="$BASE_DIR/src/$p"
    dst="$AGENT_DIR/$p"
    # 末尾 / の dir 同期 or 単体 file。 中身の同じ file は書かない (= 更新時刻を動かさない)。 skill の gate は
    # SKILL.md の更新時刻で「読んだ後に変わった」 を見るので、 中身の同じ file まで書くと、 取り込みのたびに
    # 全部のタブが読んだ skill を全部読み直す。 そのため rsync は -a の時刻 (-t) を外し、 中身 (-c) で比べる
    if [ -d "$src" ] || [[ "$p" == */ ]]; then
        mkdir -p "$dst"
        rsync -rlpcD --delete "$src/" "$dst/"
        written_paths+=("$p")
    elif [ -f "$src" ]; then
        mkdir -p "$(dirname "$dst")"
        cmp -s "$src" "$dst" || cp "$src" "$dst"
        written_paths+=("$p")
    else
        # 中間 stderr は完了バナーまでスクロールで流れる。 集計して末尾で再掲する
        # (= 運ばれなかった事実が「✓ sync complete」 と同じ画面に必ず並ぶ)
        echo "  warn: $src not found in base, skip" >&2
        missing_paths+=("$p")
    fi
done

# 今の base の版を記録する。 base に commit していない変更があると、 その版の木と写した中身が食い違うので書かない
if [ "$base_is_git" -eq 1 ]; then
    if [ -n "$(git -C "$BASE_DIR" status --porcelain -- src .synced-paths.txt)" ]; then
        echo "note: the base has uncommitted changes, so the record of this sync is not written."
    else
        current="$(git -C "$BASE_DIR" rev-parse HEAD)"
        grep -v "^${RECORD_PREFIX}" "$SYNCED_PATHS_FILE" > "$WORK_DIR/synced-paths.new" || true
        printf '%s%s\n' "$RECORD_PREFIX" "$current" >> "$WORK_DIR/synced-paths.new"
        cat "$WORK_DIR/synced-paths.new" > "$SYNCED_PATHS_FILE"
    fi
fi

echo ""
echo "==> changes:"
cd "$AGENT_DIR"
git status --short -- .synced-paths.txt "${sync_paths[@]}" || true

echo ""
if [ "${#missing_paths[@]}" -gt 0 ]; then
    echo "! ${#missing_paths[@]} listed path(s) do not exist in base — nothing was synced for them:"
    for p in "${missing_paths[@]}"; do
        echo "    - $p"
    done
    echo "  Either the base retired them (drop the line from .synced-paths.txt),"
    echo "  or your .synced-paths.txt is ahead of the base you synced from."
    echo ""
fi

# 赤のまま commit しないよう、 案内の前に派生の docs-check を通す
DOCS_CHECK="$AGENT_DIR/.tooling/docs-check/docs-check.sh"
if [ -f "$DOCS_CHECK" ]; then
    echo "==> docs-check"
    if ! bash "$DOCS_CHECK" > "$WORK_DIR/docs-check.out" 2>&1; then
        sed -e $'s/\033\\[[0-9;]*m//g' "$WORK_DIR/docs-check.out" | grep -E '^ *FAIL' || true
        echo ""
        stop_after_copy "✗ synced, but docs-check fails on the result." \
            "Fix the FAIL lines above, run docs-check again, then commit." "the FAIL lines above"
    fi
    echo "  docs-check passed"
    echo ""
fi

# 今 実際に変わっている file (= 写した物と、 写して新しくなった物)。 試験の選びと、 下の commit の案内の両方が読む
changed="$(git -c core.quotepath=off ls-files -m -d -o --exclude-standard -- .synced-paths.txt "${sync_paths[@]}"
           git -c core.quotepath=off diff --cached --name-only -- .synced-paths.txt "${sync_paths[@]}" 2> /dev/null || true)"
changed="$(printf '%s\n' "$changed" | sed '/^$/d' | sort -u)"

# 試験は、 変わった `.tooling/` の file に当たる物だけ。 選びと並列の流しと 60 秒の枠は、 写した `run_gate_tests.py` が持つ
# (= git とタブの環境変数を外して流す事、 赤の script を名指す事、 赤の数を終了コードで返す事も同じ)
GATE_TESTS="$AGENT_DIR/.tooling/commit/run_gate_tests.py"
tooling_changed="$(printf '%s\n' "$changed" | grep '^\.tooling/' || true)"
if [ -n "$tooling_changed" ] && [ -f "$GATE_TESTS" ]; then
    echo "==> tooling tests (the ones the $(printf '%s\n' "$tooling_changed" | wc -l | tr -d ' ') changed .tooling files select)"
    printf '%s\n' "$tooling_changed" > "$WORK_DIR/changed-tooling.txt"
    started=$(date +%s)
    failed=0
    # bytecode は書かない (= 赤で戻す時に、 派生の lib の folder に残る物を作らない)
    PYTHONDONTWRITEBYTECODE=1 python3 "$GATE_TESTS" --root "$AGENT_DIR" --paths-file "$WORK_DIR/changed-tooling.txt" --source sync || failed=$?
    if [ "$failed" -gt 0 ]; then
        echo ""
        stop_after_copy "✗ synced, but a tooling test the changed files select fails on the result." \
            "Fix it, run it again, then commit." "the failing tests above"
    fi
    echo "  selected tests passed in $(( $(date +%s) - started ))s"
    echo ""
else
    echo "==> tooling tests: none selected (no .tooling file changed, or this agent has no .tooling/commit/run_gate_tests.py)"
    echo ""
fi

rollback_pending=0
if [ "${#missing_paths[@]}" -gt 0 ]; then
    echo "✓ sync complete with ${#missing_paths[@]} skipped. Review with 'git diff', then commit the synced paths:"
else
    echo "✓ sync complete. Review with 'git diff', then commit the synced paths:"
fi
# 案内は、 上で出した「今 実際に変わっている file」 を 1 本ずつ名指す (= 一覧を先に決めると、 写した新しい file が漏れて
# untracked のまま残る。 派生の commit の見張りは「自分が書いた path を名指す」 commit だけを通す)。
# `tiers/` と `orgs/` の下は階層の folder の物で、 その階層のタブが commit する (= 他の階層の folder を作業 folder に持たないタブの commit は断られる)
root_files=()
tier_files=()
while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in tiers/*|orgs/*) tier_files+=("$f") ;; *) root_files+=("$f") ;; esac
done <<< "$changed"

# path を 1 本ずつ行を分けて並べる (= 多い時は 1 行に収まらない。 継ぎ目の \ は shell が読む)
print_paths() {
    local f
    for f in "$@"; do printf '      %q \\\n' "$f"; done
}
if [ "${#root_files[@]}" -gt 0 ]; then
    echo "  root files (commit them from this tab):"
    echo "  git add -- \\"
    print_paths "${root_files[@]}" | sed '$ s/ \\$//'
    echo "  git commit -m 'chore: sync from agent-template' -- \\"
    print_paths "${root_files[@]}" | sed '$ s/ \\$//'
fi
if [ "${#tier_files[@]}" -gt 0 ]; then
    echo ""
    echo "  files under tiers/ and orgs/ (the tab of that tier commits them, not this one):"
    printf '    %q\n' "${tier_files[@]}"
fi
if [ "${#root_files[@]}" -eq 0 ] && [ "${#tier_files[@]}" -eq 0 ]; then
    echo "  (nothing changed — nothing to commit)"
fi
echo ""
echo "if a derived-side change was overwritten, revert it individually:"
echo "  git checkout HEAD -- <path>"
