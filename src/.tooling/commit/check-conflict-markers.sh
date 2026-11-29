#!/usr/bin/env bash
# 衝突の印 (= git の leftover conflict marker) の入った行を名指して止める。 判定は git diff --check の物をそのまま使い、
# 空白の乱れは見ない。 .md に限らず、 git が文字として読む全部の file が対象。
# 呼ぶのは、 commit の前の検査 (--staged = この commit が足す行) と、 型の CI (--tree = HEAD の木の全部)。
#
#   bash .tooling/commit/check-conflict-markers.sh --staged | --tree
#
# exit 1 = 印が在る。 git が答えない時は、 --staged は理由を出して通し (= commit を全部止めない)、 --tree は 2 で止める。
# rebase --autostash は戻しが衝突しても 0 で終わり、 印は書いた本人でないタブの作業木にも落ちる。
set -uo pipefail

mode="${1:-}"
case "${mode}" in
    --staged) range=(--cached) ;;
    --tree) range=("$(git hash-object -t tree /dev/null)" HEAD) ;;
    *) echo "usage: check-conflict-markers.sh --staged | --tree" >&2; exit 2 ;;
esac

out="$(git -c core.quotePath=false diff --check --no-ext-diff --no-color "${range[@]}" -- 2>&1)"
code=$?
# 0 = 何も無い、 2 = 印か空白の乱れが在る、 ほかは git が答えられなかった
if [ "${code}" -ne 0 ] && [ "${code}" -ne 2 ]; then
    echo "conflict markers: not checked, git answered ${code}: ${out%%$'\n'*}" >&2
    [ "${mode}" = "--staged" ] && exit 0
    exit 2
fi

found="$(grep ': leftover conflict marker$' <<< "${out}")"
[ -n "${found}" ] || exit 0
echo "conflict markers left in:"
while IFS= read -r line; do echo "  ${line}"; done <<< "${found}"
echo "resolve them (keep one side and delete the marker lines), stage the file, then commit again."
exit 1
