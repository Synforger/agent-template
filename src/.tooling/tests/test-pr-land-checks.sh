#!/bin/bash
# test-pr-land-checks.sh - pr-land.sh は、 検査を読めない token では「検査なし」 として待たずに、 理由つきで止まる。
# merge の前で終わる場面だけなので repo も送りも持たず、 作り物の gh 1 つで通す (= 着地の側は test-pr-land.sh)。 FAIL 1 行ずつ。
#
#   bash .tooling/tests/test-pr-land-checks.sh
set -u
LAND="$(cd "$(dirname "$0")/.." && pwd)/work/pr-land.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
fails=0
cases=0
check() {   # check <名前> <条件の終了コード>
    cases=$((cases + 1))
    [ "$2" -eq 0 ] || { echo "FAIL $1"; fails=$((fails + 1)); }
}

cat > "${WORK}/gh" <<'GH'
#!/bin/bash
echo "$*" >> "${FAKE_CALLS}"
case "$1 $2" in
    "repo view") echo PRIVATE ;;
    "api repos/{owner}/{repo}/actions/workflows") echo 1 ;;
    "api repos/{owner}/{repo}/contents/.github/workflows") echo .github/workflows/ci.yml ;;
    "api repos/{owner}/{repo}/contents/.github/workflows/ci.yml") echo "on: pull_request" ;;
    "pr view") if [[ "$*" == *headRefName* ]]; then echo "7 main topic"; else echo 7; fi ;;
    "pr checks") if [ -n "${FAKE_PASS:-}" ]; then echo '[{"name":"gates","bucket":"pass"}]'; exit 0; fi
                 echo "${FAKE_ERROR}" >&2; exit 1 ;;
    "api repos/{owner}/{repo}/commits/7/check-runs") echo "${FAKE_HEAD_CHECKS:-0}" ;;
    "api repos/{owner}/{repo}/commits/7/status") echo 0 ;;
esac
GH
chmod +x "${WORK}/gh"
land() {    # land <gh が stderr に出す文>
    : > "${WORK}/calls"
    (cd "${WORK}" && FAKE_CALLS="${WORK}/calls" FAKE_ERROR="$1" PR_LAND_GH="${WORK}/gh" PR_LAND_INTERVAL=0 PR_LAND_TIMEOUT=2 \
        bash "${LAND}" 7 2>&1)
}
asked() { grep -c "^pr checks" "${WORK}/calls"; }
merges() { grep -c "^pr merge" "${WORK}/calls"; }

out="$(land "GraphQL: Resource not accessible by personal access token (node.statusCheckRollup)")"; code=$?
check "読めない token では 1 回で止まる (exit ${code}、 読み $(asked) 回)" "$([ "${code}" -eq 1 ] && [ "$(asked)" = 1 ]; echo $?)"
check "止まる理由と直し方を言う: ${out}" "$([[ "${out}" == *"could not read the checks"* ]] && [[ "${out}" == *"PR_LAND_GH"* ]]; echo $?)"
check "読めない時に merge しない" "$([ "$(merges)" = 0 ]; echo $?)"

out="$(land "no checks reported on the 'topic' branch")"; code=$?
check "検査がまだ無い時は今どおり待つ (exit ${code}、 読み $(asked) 回)" "$([ "${code}" -eq 1 ] && [ "$(asked)" -gt 1 ] && [[ "${out}" == *"no check was ever reported"* ]]; echo $?)"

# push の直後: gh pr checks は前の先頭の pass を返すが、 固定した先頭の sha にはまだ検査が無い (= 12-13 client #516)
out="$(FAKE_PASS=1 FAKE_HEAD_CHECKS=0 land "")"; code=$?
check "先頭の sha に検査が無い間は前の先頭の pass で merge しない (exit ${code}、 merge $(merges) 回)" "$([ "${code}" -eq 1 ] && [ "$(merges)" = 0 ] && [[ "${out}" == *"did not finish"* ]]; echo $?)"
out="$(FAKE_PASS=1 FAKE_HEAD_CHECKS=4 land "")"
check "先頭の sha に検査が在って全部通れば merge へ進む (merge $(merges) 回): ${out}" "$([ "$(merges)" -ge 1 ]; echo $?)"

if [ "${fails}" -eq 0 ]; then
    echo "PASS: ${cases} cases"
else
    echo "FAIL: ${fails}/${cases}"
    exit 1
fi
