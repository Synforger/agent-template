#!/usr/bin/env bash
# extract-artifact-index.sh - 当 session で触った file/commit/PR を自動抽出 (= LLM 不使用)
# 用途: エージェント終了プロトコル Step 2 で発火、 当 session の正規 journal location に jsonl 出力
# 走らせ方: bash <agent-repo-root>/.tooling/session-end/extract-artifact-index.sh <journal-dir> [--nn <NN>]
#   引数必須。 名前が journal の folder だけを受ける (= 数や別の語は exit 2。 close-checks.sh の引数の読み違いで根に索引を書かない)。 エージェントが終了時に当 session 実際に touch した階層 (= journal/ / tiers/<A>/journal/ / tiers/<A>/tiers/<B>/journal/ / ...) を明示指定
#   親+サブ両方触った場合は 2 回呼ぶ (= 階層ごとに 1 回ずつ)
#   --nn = この session の journal の番号 (= 終了手順の最初に決めた番号をそのまま渡す)。 渡せば journal (.md) を
#   書く前でも後でも、 同じ日の別の機械の journal を後から取り込んでいても、 その番号で書く。 無ければ .md の最大 + 1
#
# 永続 state file 方式は 2026-07-02 廃止 (= 複数 session 併走で他 session の値を拾う事故が発生、
# 引数省略の default 解決を無くして毎回明示指定に一本化)
#
# 階層自己完結原則: jsonl は当 session の正規階層に出力、 他階層に pointer stub 量産しない
# 載せる commit は、 journal の階層の folder (= journal-dir の親) の中の物だけ。 その下の階層 (= tiers/) は除く。
# 全タブが同じ checkout で commit するので、 repo 全体を読むと別のタブの commit が混ざり、 自分の repo を持つ階層では
# 自分の commit が 1 本も載らない

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT" || exit 0

if [ -z "${1:-}" ]; then
    echo "ERROR: argument <journal-dir> required (the journal tier this session touched, e.g. journal / tiers/<A>/journal)" >&2
    exit 2
fi
JOURNAL_DIR_ARG="$1"
shift
if [ "$(basename "$JOURNAL_DIR_ARG")" != journal ]; then
    echo "ERROR: <journal-dir> is a folder named journal (<tier>/journal), got: $JOURNAL_DIR_ARG (usage: extract-artifact-index.sh <journal-dir> [--nn <NN>])" >&2
    exit 2
fi
NN_ARG=""
NN_GIVEN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --nn)
            NN_GIVEN=1
            NN_ARG="${2:-}"
            shift 2 || shift
            ;;
        *)
            echo "ERROR: unknown argument: $1 (usage: extract-artifact-index.sh <journal-dir> [--nn <NN>])" >&2
            exit 2
            ;;
    esac
done
if [ "$NN_GIVEN" -eq 1 ] && ! printf '%s' "$NN_ARG" | grep -qE '^(0?[1-9]|[1-9][0-9])$'; then
    echo "ERROR: --nn takes the session number of this journal (1 to 99), got: ${NN_ARG:-nothing}" >&2
    exit 2
fi

# session 開始時刻 = 当 transcript 1 行目以降の最初の timestamp、 fallback = 24h
# 当 session の transcript は session id で名指しで引く (= session-end-precheck.py と同じ引き方)。
# ⚠ 「一番新しい file」で選ぶと、並行する別 session や別の config dir (= ~/.claude と
#    ~/.claude-work) の transcript を掴む。id が無い時だけ、~/.claude*/ の中の最新に倒す。
ROOT_SLUG=$(printf '%s' "$ROOT" | sed 's|/|-|g')
LATEST_TRANSCRIPT=""
if [ -n "${CLAUDE_CODE_SESSION_ID:-}" ]; then
    LATEST_TRANSCRIPT=$(ls "$HOME"/.claude*/projects/*/"${CLAUDE_CODE_SESSION_ID}.jsonl" 2>/dev/null | head -1)
fi
if [ -z "$LATEST_TRANSCRIPT" ]; then
    LATEST_TRANSCRIPT=$(ls -t "$HOME"/.claude*/projects/"$ROOT_SLUG"/*.jsonl 2>/dev/null | head -1)
fi
SINCE_ISO=""
session_uuid=""
if [ -n "$LATEST_TRANSCRIPT" ]; then
    session_uuid=$(basename "$LATEST_TRANSCRIPT" .jsonl)
    SINCE_ISO=$(python3 -c "
import json,sys
try:
    with open('$LATEST_TRANSCRIPT') as f:
        for line in f:
            d=json.loads(line)
            ts=d.get('timestamp')
            if ts:
                print(ts); break
except Exception: pass
" 2>/dev/null)
fi
SINCE_ARG="${SINCE_ISO:-24 hours ago}"

today=$(date '+%Y-%m-%d')
# 引数は相対 (= ROOT 基準) と絶対の両方を受ける。 絶対 path に ROOT を重ねると
# repo 直下に絶対 path がそのまま連結された gitignore 外の誤配置が生まれ、
# 別文脈の journal index が意図しない remote に push される事故になる。
case "$JOURNAL_DIR_ARG" in
    /*) JOURNAL_DIR="$JOURNAL_DIR_ARG" ;;
    *)  JOURNAL_DIR="$ROOT/$JOURNAL_DIR_ARG" ;;
esac
DATE_DIR="$JOURNAL_DIR/$today"
TIER_DIR="$(dirname "$JOURNAL_DIR")"
# 書き先は引数で決まる。 入口の番人はこの script の中を読まないので、 この session がそこへ書けるかを
# 書く前に自分で訊く (= 拒まれたら folder も作らずに止まる。 番人の 1 行はそのまま stderr に出る)
if ! python3 "$ROOT/.tooling/lib/guard-may-write.py" "$DATE_DIR"; then
    echo "ERROR: this session may not write under $JOURNAL_DIR_ARG; run it from a session that may" >&2
    exit 1
fi
mkdir -p "$DATE_DIR"
# 採番真値は .md のみ (= エージェント が書いた journal)。 jsonl は副産物 = 採番に使わない
# session_nn = .md の最大 NN + 1 (= 当日 エージェント が締めた session 数 + 1 = 今 session)
# 同 session 内で hook が複数回発火しても同 NN を上書きするので NN インフレしない
# file 名に uuid8 を入れない = NN だけで一意、 transcript 切替 (= compact/resume) に強い
max_nn=0
for f in "$DATE_DIR"/session-*.md; do
    [ -f "$f" ] || continue
    n=$(basename "$f" | sed -E 's/session-0*([0-9]+).*/\1/')
    [ "$n" -gt "$max_nn" ] && max_nn=$n
done
session_nn=$(printf "%02d" $((max_nn + 1)))
# 番号を渡されたら、 それが真値 (= 数え方は呼ぶ順と機械の数に左右される)
[ -n "$NN_ARG" ] && session_nn=$(printf "%02d" "$((10#$NN_ARG))")
OUT_FILE="$DATE_DIR/session-${session_nn}-auto-index.jsonl"

# この階層の folder の中で、 session 開始 ts 以降に入った commit と file。 pathspec は -C の folder から読まれるので、
# 親の repo に入った階層も、 自分の repo を持つ階層も同じ形で絞れる (= 下の階層を持つ folder の名前は
# lib/tier_paths.py の tiers/)
TIER_PATHS=(. ':(exclude)tiers')
# log の path は repo の根からの相対なので、 今在るかを当てる根も渡す
TIER_TOP="$(git -C "$TIER_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
agent_files=$(git -C "$TIER_DIR" -c core.quotePath=false log --since="$SINCE_ARG" --name-only --pretty=format: -- "${TIER_PATHS[@]}" 2>/dev/null | sort -u | grep -v '^$' || true)
agent_commits=$(git -C "$TIER_DIR" -c core.quotePath=false log --since="$SINCE_ARG" --format='%H %s' -- "${TIER_PATHS[@]}" 2>/dev/null || true)

# 当日 関連 PR (= gh があれば)
gh_prs=""
if command -v gh >/dev/null 2>&1; then
    gh_prs=$(gh search prs --author=@me --created=">=$today" --limit 20 --json number,title,repository 2>/dev/null | python3 -c "
import json,sys
try:
    data=json.load(sys.stdin)
    for pr in data:
        repo=pr.get('repository',{}).get('nameWithOwner','?')
        print(f\"{repo}#{pr['number']} {pr['title']}\")
except Exception:
    pass
" 2>/dev/null || true)
fi

# JSONL 1 record、 上書き mode (= 同 session 再発火で重複根絶)
python3 - "$agent_files" "$agent_commits" "$gh_prs" "$today" "$session_nn" "$OUT_FILE" "$session_uuid" "$SINCE_ISO" "$TIER_TOP" <<'PYEOF'
import sys, json, os
from datetime import datetime
# file は今在る物だけを並べる。 消えた file の path は、 番人が今在る自分の区画として照らしから抜けないので、
# ほかの境界の文の写しと読まれて締めの commit を止める (= 消した事は commit の題と差分が持つ)
tier_top = sys.argv[9]
agent_files = [l for l in sys.argv[1].split("\n") if l.strip() and os.path.lexists(os.path.join(tier_top, l))]

# commit subject は hash 12 桁 + 先頭 100 字に切る。 エージェントの session-end subject は
# journal の description と同じ本文を丸ごと持つため、 全文を載せると次の起動が読む
# auto-index の 9 割を占める (= 全文の真値は git log と journal 側)。
SUBJECT_MAX = 100
def _trim(line):
    h, _, subj = line.partition(" ")
    if len(subj) > SUBJECT_MAX:
        subj = subj[:SUBJECT_MAX] + "…"
    return f"{h[:12]} {subj}"
agent_commits = [_trim(l) for l in sys.argv[2].split("\n") if l.strip()]
gh_prs = [l for l in sys.argv[3].split("\n") if l.strip()]
date_str = sys.argv[4]
session_nn = sys.argv[5]
out_file = sys.argv[6]
session_uuid = sys.argv[7]
since_iso = sys.argv[8]

record = {
    "session": f"{date_str}-{session_nn}",
    "session_uuid": session_uuid,
    "session_start": since_iso or "(fallback: 24h)",
    "ts": datetime.now().astimezone().isoformat(timespec="seconds"),
    "touched_files_agent": agent_files,
    "commits_agent": agent_commits,
    "prs_today": gh_prs,
}
with open(out_file, "w", encoding="utf-8") as f:
    f.write(json.dumps(record, ensure_ascii=False) + "\n")
print(f"wrote: {out_file}")
PYEOF
