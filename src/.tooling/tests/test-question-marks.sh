#!/bin/bash
# test-question-marks.sh - question_marks.py が、 直前の 1 週と前の 1 週の操作者の発話の「？」の割合を週が明けて最初の 1 回だけ 1 行で出し、
# 階層の境界を越えず、 読めない所では黙る事を試す。 作り物のエージェントの folder と journal を作り、 出た行と黙った所を見る。
set -u
TOOL="$(cd "$(dirname "$0")/.." && pwd)/startup/question_marks.py"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
export AGENT_PLATFORM_ROOT="${WORK}/platform"
ROOT="${WORK}/agent"
fails=0

# words <folder> <date> <session> <text>...: その日の発話の journal を 1 本書く (= 1 引数が 1 発話)
words() {
    local folder="$1" day="$2" name="$3"; shift 3
    mkdir -p "${folder}/journal/${day}"
    python3 - "${folder}/journal/${day}/session-${name}-operator-words.jsonl" "$@" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as out:
    for text in sys.argv[2:]:
        out.write(json.dumps({"ts": "x", "session": "s", "tier": "t", "text": text}, ensure_ascii=False) + "\n")
PY
}

# run <today> <tier>: 起動の検査の行を出す
run() {
    QUESTION_MARKS_TODAY="$1" AGENT_TIER="$2" python3 "${TOOL}" --root "${ROOT}"
}

# expect <case> <want grep pattern|-> <output>: `-` は黙る事
expect() {
    if [ "$2" = "-" ]; then
        [ -z "$3" ] || { echo "FAIL $1: want silence got='$3'"; fails=$((fails + 1)); }
    else
        printf '%s' "$3" | grep -q -- "$2" || { echo "FAIL $1: want /$2/ got='$3'"; fails=$((fails + 1)); }
    fi
}

# 2026-12-07 (月) の前の 1 週 = 11-30〜12-06 (W49)、 その前 = 11-23〜11-29 (W48)
words "${ROOT}" 2026-12-02 01 "これは何？" "？？なんで" "普通の文" "また？？？" "https://x.test/a?b=1 を見て"
words "${ROOT}" 2026-11-25 01 "はい" "なにこれ？"
words "${ROOT}" 2026-12-07 01 "今日の文は数えない？"
words "${ROOT}/projects/alpha" 2026-12-03 01 "alpha の発話？" "alpha の別の発話"
words "${ROOT}/projects/alpha/subprojects/sub" 2026-12-04 01 "下の階層？？"
words "${ROOT}/projects/beta" 2026-12-03 01 "他のプロジェクト？？"
python3 - "${ROOT}/journal/2026-12-02/session-02-operator-words.jsonl" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as out:
    out.write(json.dumps({"text": "レビューの行？？", "source": "review"}, ensure_ascii=False) + "\n")
    out.write("壊れた行\n")
PY

# 親は全階層を数える: 発話 5 + alpha 2 + sub 1 + beta 1 = 9 本。 印を含むのは 3 + 1 + 1 + 1 = 6 本 (= URL の `?b=1` は数えない)
out="$(run 2026-12-07 normal)"
expect "親は全階層の 9 発話を数える" "question_marks: 2026-W49 9 utterances: ? 67% / ?? 44% / starts with ? 11%" "${out}"
expect "前の週も並べる" "before: 2026-W48 2 utterances: ? 50% / ?? 0% / starts with ? 0%" "${out}"
expect "2 度目は黙る" "-" "$(run 2026-12-07 normal)"
expect "同じ週の別の日も黙る" "-" "$(run 2026-12-09 normal)"

# プロジェクトの階層は、 その階層と下だけ (= 他のプロジェクトと親の journal は読まない)
out="$(run 2026-12-07 projects/alpha)"
expect "alpha の階層は自分と下の 3 発話だけ" "question_marks: 2026-W49 3 utterances: ? 67% / ?? 33% / starts with ? 0%" "${out}"
expect "alpha の階層に前の週が無ければ before を出さない" "-" "$(printf '%s' "${out}" | grep 'before:')"

# 次の週は新しい行
words "${ROOT}" 2026-12-09 03 "次の週の発話？"
expect "次の週は新しい行を出す (= 12-07 と 12-09 の 2 発話)" "question_marks: 2026-W50 2 utterances: ? 100% / ?? 0% / starts with ? 0%" "$(run 2026-12-14 normal)"

# 発話が読めない週は黙り、 印も残さない
expect "発話の無い週は黙る" "-" "$(run 2026-12-28 normal)"
[ "$(grep -c 'W52' "${AGENT_PLATFORM_ROOT}/state/question-marks.jsonl")" = "0" ] || { echo "FAIL 発話の無い週に印を残した"; fails=$((fails + 1)); }
expect "folder が無くても黙る" "-" "$(QUESTION_MARKS_TODAY=2026-12-07 AGENT_TIER=normal python3 "${TOOL}" --root "${WORK}/none")"
expect "今日の指定が壊れていても黙る" "-" "$(QUESTION_MARKS_TODAY=bad AGENT_TIER=normal python3 "${TOOL}" --root "${ROOT}")"

# org の在る木 (= 根の projects/ と orgs/<O>/projects/<P>/subprojects/<S>)。 org は自分と下の段だけ、 normal は全部を数える
ROOT="${WORK}/org-agent"
words "${ROOT}" 2026-12-02 01 "根の発話？"
words "${ROOT}/projects/solo" 2026-12-02 01 "根の project"
words "${ROOT}/orgs/acme" 2026-12-02 01 "org の発話？？"
words "${ROOT}/orgs/acme/projects/inhouse/subprojects/widget" 2026-12-03 01 "org の下の subproject？"
words "${ROOT}/orgs/vault" 2026-12-03 01 "別の org"
expect "org の在る木で、 親は根の project と 2 つの org の下まで 5 発話を数える" \
    "question_marks: 2026-W49 5 utterances: ? 60% / ?? 20% / starts with ? 0%" "$(run 2026-12-07 normal)"
expect "org は自分と下の subproject の 2 発話だけ (= 別の org と根は読まない)" \
    "question_marks: 2026-W49 2 utterances: ? 100% / ?? 50% / starts with ? 0%" "$(run 2026-12-07 orgs/acme)"
expect "org の下の project は自分と下だけ" \
    "question_marks: 2026-W49 1 utterances: ? 100% / ?? 0% / starts with ? 0%" "$(run 2026-12-07 orgs/acme/projects/inhouse)"

[ "${fails}" -eq 0 ] && echo "test-question-marks: all passed"
exit "${fails}"
