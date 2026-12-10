#!/bin/bash
# test-shell-segments.sh - lib/shell_segments.py が Bash の命令を引用の外の区切りだけで段に割り (= `2>&1` の `&` では割らない)、
# 注釈と heredoc の中身を命令に数えないかを、 `segments(without_text(命令))` を直に呼んで確かめる。
# 見本は `task ci` を打つ段が在るか無いかで見る。 hook の動きは tests/test-ci-duplicate-guard.sh が持ち、 この file は hook の無い派生にも降りる。
#
#   bash .tooling/tests/test-shell-segments.sh
set -u
export LIB="$(cd "$(dirname "$0")/../lib" && pwd)"
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
# split <Python の式> <命令>: S (= 命令の段の並び) と P (= 命令ごとの pipe の段の並び) を使う式が真なら 0。 ci (= 頭の代入を除いて `task ci` で始まる段が在るか) も使える
split() {
    python3 -c 'import os, sys
sys.path.insert(0, os.environ["LIB"])
from shell_segments import pipelines, segments, without_text
S = segments(without_text(sys.argv[2]))
P = pipelines(without_text(sys.argv[2]))
def bare(words):
    while words and "=" in words[0] and not words[0].startswith("-"):
        words = words[1:]
    return words
ci = any(bare(words)[:2] == ["task", "ci"] for words in S)
sys.exit(0 if eval(sys.argv[1]) else 1)' "$1" "$2"
}

NL=$'\n'
for command in "gh pr create --body \"checks pass; task ci runs in Actions.; done\"" \
    "git commit -m \"checks pass${NL}task ci runs in Actions${NL}done\"" \
    "gh pr create --body 'checks pass && task ci && done'" \
    "cat > notes <<'EOF'${NL}it's here${NL}task ci${NL}EOF" \
    "git commit -F - -- f <<-EOF${NL}task ci${NL}EOF" \
    "ls # then; task ci"; do
    check "文章の中の task ci は段に数えない: ${command}" split 'not ci' "${command}"
done
for command in "echo ok # don't${NL}task ci" \
    "echo \${#HOME} && task ci" \
    "cat > notes <<'EOF'${NL}it's here${NL}EOF${NL}task ci" \
    "cat > notes <<EOF && task ci${NL}text${NL}EOF" \
    "echo 'a; b' ; task ci" \
    "task \\${NL} ci" \
    "FOO=1 task ci"; do
    check "命令の task ci は段に数える: ${command}" split 'ci' "${command}"
done
check "命令の task ci は段に数え、 2>&1 の & では割らない: task ci 2>&1 | tail -5" \
    split 'S == [["task", "ci", "2>&1"], ["tail", "-5"]]' "task ci 2>&1 | tail -5"

check "pipelines は ; && || & 改行で命令に、 | で段に分ける" \
    split 'P == [[["date"]], [["cat", "a"], ["python3", "x.py"]], [["ls"]], [["b"], ["tail", "-1"]], [["c"]], [["d"]]]' \
    "date; cat a | python3 x.py && ls || b | tail -1 & c${NL}d"
check "pipelines も 2>&1 の & と引用の中の | では割らない" \
    split 'P == [[["task", "ci", "2>&1"], ["grep", "a|b"]]]' "task ci 2>&1 | grep 'a|b'"
check "segments は pipelines を平らにした物" \
    split 'S == [words for pipeline in P for words in pipeline]' "date; cat a | python3 x.py && ls || b | tail -1"

echo "test-shell-segments: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
