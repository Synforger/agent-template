#!/bin/bash
# .tooling/commit/check-conflict-markers.sh の試験。 作り物の repo で、 衝突の印の入った file を commit の前 (--staged) と
# 追跡している木 (--tree) の両方で止め、 似た形の普通の行と空白の乱れは通すかを確かめる。
#
#   bash .tooling/tests/test-conflict-markers.sh
set -u

CHECK="$(cd "$(dirname "$0")/.." && pwd)/commit/check-conflict-markers.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
# commit の前の検査から流れても、 本物の repo でなく作り物の repo に書く
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
export GIT_CONFIG_GLOBAL="${WORK}/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = t\n\temail = t@example.invalid\n' > "${GIT_CONFIG_GLOBAL}"
REPO="${WORK}/repo"
pass=0
fail=0

check() { # <説明> <期待する exit> <実際の exit>
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (期待 $2、 実際 $3)"; cat "${WORK}/out"; fi
}
run() { (cd "${REPO}" && bash "${CHECK}" "$@") > "${WORK}/out" 2>&1; }
# 印はこの file に直に書かない (= この file 自身が検査に当たる)
mark() { printf "%0.s$1" 1 2 3 4 5 6 7; }
conflicted() { printf 'a\n%s Updated upstream\nb\n%s\nc\n%s Stashed changes\n' "$(mark '<')" "$(mark '=')" "$(mark '>')"; }
fresh() {
    rm -rf "${REPO}"
    git init -q "${REPO}"
}

fresh
conflicted > "${REPO}/settings.txt"
git -C "${REPO}" add settings.txt
run --staged
check "最初の commit でも、 .md でない file の印を止める" 1 $?
grep -q '^  settings.txt:2: ' "${WORK}/out"
check "止めた file と行を言う" 0 $?
git -C "${REPO}" commit -q -m marked
run --tree
check "commit に入った印を、 木の検査が止める" 1 $?
run --staged
check "印に触らない commit は --staged では止めない" 0 $?

fresh
printf 'title\n=====\nvalue = "<<<"  \n%s\n' '>>>>>> six, not seven' > "${REPO}/plain.md"
git -C "${REPO}" add plain.md
run --staged
check "似た形の行と行末の空白は止めない" 0 $?
git -C "${REPO}" commit -q -m plain
run --tree
check "印の無い木は通す" 0 $?

conflicted > "${REPO}/unstaged.txt"
run --staged
check "stage していない file は見ない" 0 $?

(cd "${WORK}" && GIT_CEILING_DIRECTORIES="${WORK}" bash "${CHECK}" --staged) > "${WORK}/out" 2>&1
check "確かめられない時 (= repo の外)、 --staged は commit を止めない" 0 $?
grep -q 'not checked' "${WORK}/out"
check "確かめられなかった事は言う" 0 $?
(cd "${WORK}" && GIT_CEILING_DIRECTORIES="${WORK}" bash "${CHECK}" --tree) > "${WORK}/out" 2>&1
check "確かめられない時、 --tree は通さない" 2 $?

echo "test-conflict-markers: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
