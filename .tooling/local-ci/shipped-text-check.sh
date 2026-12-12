#!/bin/bash
set -uo pipefail

# =============================================================================
# shipped-text-check.sh — 派生へ配る文 (= src/) に、 派生の docs-check と同じ検査を流す
# =============================================================================
# 派生の docs-check (= src/.tooling/docs-check/docs-check.sh) は、 決まりの文を読む検査を 2 本持つ:
#   check-equals-asides.py  主文の `(= …)` の言い足し
#   check-positive-form.py  主文の否定形
# 型の docs-check (= .tooling/local-ci/docs-check.sh) は path・task・木の古さしか見ないので、
# 型の CI が緑のまま、 派生の取り込みの docs-check だけが同じ文で赤になった。
# 本 check は 2 本を src/ に流す。 対象の file (= 常時読み込みの rules・各階層の rules・skill の md) は
# 検査が src/ を根にして自分で拾うので、 ここには一覧を持たない。
#
# 検査は違反を 1 行ずつ出し、 緑なら何も出さない。 出力があるか、 exit が 0 でなければ赤。
# `.tooling/local-ci/docs-check.sh` は上流の repository template が配る file なので、 型の固有の段は
# `.tooling/local-ci/synced-paths-check.sh` と同じく、 ここに別 file として持つ。
#
# 呼び出し元: `task ci` (= Taskfile.yml の shipped-text)
# Exit code: 0 = clean / 1 = 赤い文あり
# =============================================================================

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../.." && pwd)"
CHECK_DIR="${ROOT}/src/.tooling/docs-check"
CHECKS="check-equals-asides.py check-positive-form.py"

status=0
for check in ${CHECKS}; do
    if [ ! -f "${CHECK_DIR}/${check}" ]; then
        # 検査が無いまま緑を出すと、 検査していないのに通ったことになる
        echo "shipped-text: ${check} not found in ${CHECK_DIR}" >&2
        status=1
        continue
    fi
    rc=0
    out="$(python3 "${CHECK_DIR}/${check}" 2>&1)" || rc=$?
    if [ -n "${out}" ] || [ "${rc}" -ne 0 ]; then
        printf 'shipped-text (%s):\n%s\n' "${check}" "${out}"
        status=1
    fi
done

[ "${status}" -eq 0 ] && echo "shipped-text: clean (${CHECKS})"
exit "${status}"
