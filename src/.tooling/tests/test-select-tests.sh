#!/bin/bash
# .tooling/commit/select_tests.py の試験。 作り物の repo に約束の表と道具を置き、 stage した物ごとに、
# 流す試験の一覧・ALL・無し の出力を確かめる。
#
#   bash .tooling/tests/test-select-tests.sh
set -u

SELECT="$(cd "$(dirname "$0")/.." && pwd)/commit/select_tests.py"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
# commit の前の検査から流れても、 本物の repo でなく作り物の repo に書く
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
REPO="${WORK}/repo"
pass=0
fail=0

check() { # <説明> <期待する出力 (空白区切り)>
    local actual
    actual="$(python3 "${SELECT}" --root "${REPO}" 2>&1 | tr '\n' ' ')"
    actual="${actual% }"
    if [ "$2" = "${actual}" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (期待 '$2'、 実際 '${actual}')"; fi
}
write() { # <path> <中身>
    mkdir -p "$(dirname "${REPO}/$1")"
    printf '%s\n' "$2" > "${REPO}/$1"
}
stage() { # <path>... (= 前の stage を戻してから、 中身を 1 行足して stage する)
    git -C "${REPO}" reset -q --hard
    local path
    for path in "$@"; do
        mkdir -p "$(dirname "${REPO}/${path}")"
        echo "# changed" >> "${REPO}/${path}"
        git -C "${REPO}" add -- "${path}"
    done
}

git init -q "${REPO}"
# 名前は作り物の repo の中だけに置く。 番人の入った機械でも通る、 持ち主の無い宛先を使う
git -C "${REPO}" config user.name t
git -C "${REPO}" config user.email noreply@github.com
write .tooling/contracts.base.txt "$(printf '%s\n' \
    '# <対象> | <試験> | <約束>' \
    'work/tool.py     | tests/test-tool.sh   | a' \
    'work/tool.py     | tests/test-tool-2.sh | b' \
    '?hooks/gate.py   | tests/test-gate.sh   | c' \
    'startup/local.d  | tests/test-gate.sh   | d' \
    'work/manual.sh   | - 人が打つ           | e' \
    'work/dropped.py  | tests/test-gate.sh   | f' \
    'work/absent.py   | tests/test-absent.sh | g')"
write .tooling/contracts.txt "$(printf '%s\n' \
    '!work/dropped.py  # この派生は持たない' \
    'work/own.py | tests/test-own.sh | h')"
for name in tool tool-2 gate own; do write ".tooling/tests/test-${name}.sh" "exit 0"; done
# test-tool.sh は手伝い helper.py を名前で呼ぶ (= lonely.py はどの試験も呼ばない)
write .tooling/tests/test-tool.sh "python3 \"\$(dirname \"\$0\")/helpers/helper.py\""
for path in work/tool.py work/own.py work/manual.sh work/dropped.py work/absent.py work/unknown.py \
    hooks/gate.py startup/local.d/step.sh work/ledgers/personal.toml tests/helpers/helper.py tests/helpers/lonely.py \
    tests/helpers/notes.md; do
    write ".tooling/${path}" "x"
done
write .tooling/work/runner "x"
chmod +x "${REPO}/.tooling/work/runner"
write docs/guide.md "x"
write scripts/outside.py "x"
git -C "${REPO}" add -A
git -C "${REPO}" commit -q -m base

stage .tooling/tests/test-own.sh
check "試験そのものは、 その試験" ".tooling/tests/test-own.sh"
stage .tooling/work/tool.py
check "表に載る道具は、 その行の試験の全部" ".tooling/tests/test-tool-2.sh .tooling/tests/test-tool.sh"
stage .tooling/work/own.py .tooling/hooks/gate.py
check "派生の表の行と ? の行を足して読む" ".tooling/tests/test-gate.sh .tooling/tests/test-own.sh"
stage .tooling/startup/local.d/step.sh
check "folder を名指す行は、 下の file に当たる" ".tooling/tests/test-gate.sh"
stage .tooling/work/manual.sh
check "試験の無い行の道具は、 無し" ""
stage .tooling/work/unknown.py
check "表に無い code は ALL" "ALL"
stage .tooling/work/runner
check "表に無い実行の印の付いた file は ALL" "ALL"
stage .tooling/tests/helpers/helper.py
check "試験の手伝いは、 その名前を書いている試験" ".tooling/tests/test-tool.sh"
stage .tooling/tests/helpers/lonely.py
check "どの試験も名前を書いていない手伝いは ALL" "ALL"
stage .tooling/tests/helpers/notes.md
check "試験の folder の文書は無し" ""
stage .tooling/work/dropped.py
check "派生が外した行の道具は、 表に無い code" "ALL"
stage .tooling/work/absent.py
check "持っていない試験は出さない" ""
stage .tooling/work/ledgers/personal.toml
check "設定 1 行は無し" ""
stage docs/guide.md scripts/outside.py
check "文書と .tooling の外の code は無し" ""
stage docs/guide.md .tooling/work/own.py
check "文書と道具を混ぜると、 道具の試験だけ" ".tooling/tests/test-own.sh"

git -C "${REPO}" reset -q --hard
git -C "${REPO}" rm -q .tooling/tests/test-own.sh
check "消した試験は出さない" ""
git -C "${REPO}" reset -q --hard
git -C "${REPO}" mv .tooling/work/own.py docs/own.py
check "名前を変えて外へ出した道具は、 前の path の試験を流す" ".tooling/tests/test-own.sh"
git -C "${REPO}" reset -q --hard
git -C "${REPO}" rm -q .tooling/work/runner
check "表に無い実行の印の付いた file は、 消す時も ALL" "ALL"
git -C "${REPO}" reset -q --hard
echo "# unstaged" >> "${REPO}/.tooling/work/unknown.py"
check "stage していない変更は見ない" ""

echo "test-select-tests: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
