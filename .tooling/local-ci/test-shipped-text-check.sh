#!/bin/bash
# .tooling/local-ci/shipped-text-check.sh (= 派生へ配る文の検査を src/ に流す段) の test。
# 作り物の型の木に shipped-text-check.sh と、 src/ の本物の検査 2 本 (check-equals-asides・check-positive-form) を写し、
# skill の主文の否定形と `(= …)` の言い足しで段が赤になり、 直した文で緑に戻る事を確かめる。
#
#   bash .tooling/local-ci/test-shipped-text-check.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "${HERE}/../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# 型の作り物の木: 本物の docs-check.sh と、 検査 2 本とその部品だけを写す (= 対象の file は検査が src/ から自分で拾う)
mkdir -p "${T}/repo/.tooling/local-ci" "${T}/repo/src/.tooling/docs-check" "${T}/repo/src/.tooling/lib" \
    "${T}/repo/src/.claude/skills/sample" "${T}/repo/src/rules"
cp "${HERE}/shipped-text-check.sh" "${T}/repo/.tooling/local-ci/"
cp "${REPO}/src/.tooling/docs-check/check-equals-asides.py" "${REPO}/src/.tooling/docs-check/check-positive-form.py" \
    "${T}/repo/src/.tooling/docs-check/"
cp "${REPO}/src/.tooling/lib/md_fences.py" "${REPO}/src/.tooling/lib/skill_files.py" "${REPO}/src/.tooling/lib/tier_paths.py" \
    "${T}/repo/src/.tooling/lib/"
SKILL="${T}/repo/src/.claude/skills/sample/SKILL.md"
RULES="${T}/repo/src/rules/always.md"
run() { (cd "${T}/repo" && bash .tooling/local-ci/shipped-text-check.sh) > "${T}/out" 2>&1; }

printf '# 見本\n\n- **落ちた段だけ直す**\n' > "${SKILL}"
printf '# 見本\n\n- **通る道を最後まで読んでから直す**\n' > "${RULES}"
run
check "揃った木は緑" [ $? -eq 0 ]
check "緑の行が段の名前を出す" grep -qF "shipped-text: clean" "${T}/out"

printf '# 見本\n\n- **落ちた段だけ直して投げ直さない**\n' > "${SKILL}"
run
check "skill の主文が否定形なら赤" [ $? -eq 1 ]
check "赤の行が skill を名指す" grep -qF ".claude/skills/sample/SKILL.md:3" "${T}/out"
check "赤の行が否定形の検査を名指す" grep -qF "shipped-text (check-positive-form.py)" "${T}/out"

printf '# 見本\n\n- **落ちた段だけ直す**\n' > "${SKILL}"
run
check "否定形を直せば緑" [ $? -eq 0 ]

printf '# 見本\n\n- **通る道を最後まで読んでから直す** (= 落ちた段だけ直すと往復が増える)\n' > "${RULES}"
run
check "always.md に (= …) の言い足しが在れば赤" [ $? -eq 1 ]
check "赤の行が言い足しの検査を名指す" grep -qF "shipped-text (check-equals-asides.py)" "${T}/out"

printf '# 見本\n\n- **通る道を最後まで読んでから直す**\n' > "${RULES}"
run
check "言い足しを直せば緑" [ $? -eq 0 ]

# 検査が無いまま緑を出さない (= 検査していないのに通ったことになる)
rm "${T}/repo/src/.tooling/docs-check/check-positive-form.py"
run
check "検査の file が無ければ赤" [ $? -eq 1 ]
check "無い検査を名指す" grep -qF "check-positive-form.py not found" "${T}/out"

echo "passed ${pass}, failed ${fail}"
[ "${fail}" -eq 0 ]
