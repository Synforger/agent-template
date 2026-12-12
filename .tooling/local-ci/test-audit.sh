#!/bin/bash
# audit.sh (= `task audit`) と audit_targets.py の test。
# 作り物の repo (= git add しただけの依存の一覧を、 深さの違う 4 か所と Swift に置く) と、 PATH の先頭に置いた走査の道具の
# 身代わりで、 git に在る依存の一覧が全部走る事 (= 任意の深さの pnpm と npm と uv)、 git に無い一覧は走らない事、
# 読む道具の無い一覧 (Swift の Package.resolved・lock の無い package.json) が「見ていない」と警告に出て clean に数えられない事、
# 報告の folder (AUDIT_REPORT_DIR) に区画ごとの出力と状態が残る事、 道具が無い時は skipped で、 赤の区画が終了コード 1 になる事を確かめる。
#
#   bash .tooling/local-ci/test-audit.sh
set -uo pipefail

LOCAL_CI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); printf 'FAIL: %s\n  got: %s\n' "$1" "${2//$'\n'/ | }"; }
has() { if grep -qE -- "$3" <<< "$2"; then ok; else bad "$1 (want: $3)" "$2"; fi; }
lacks() { if grep -qE -- "$3" <<< "$2"; then bad "$1 (must not match: $3)" "$2"; else ok; fi; }

# --- 作り物の repo: git add だけ (= commit しない)。 VULN の file が在る folder の走査が赤になる ---
REPO="${T}/repo"
mkdir -p "${REPO}/.tooling" "${REPO}/web" "${REPO}/tools/deep/ui" "${REPO}/legacy" "${REPO}/pkg/extra" "${REPO}/app" "${REPO}/node_modules/x"
cp -r "${LOCAL_CI}" "${REPO}/.tooling/local-ci"
git -C "${REPO}" init -q
printf '[project]\nname = "r"\n' > "${REPO}/pyproject.toml"
: > "${REPO}/uv.lock"
: > "${REPO}/VULN"
printf '{}\n' | tee "${REPO}/web/package.json" "${REPO}/tools/deep/ui/package.json" "${REPO}/legacy/package.json" \
    "${REPO}/pkg/extra/package.json" "${REPO}/node_modules/x/package.json" > /dev/null
: > "${REPO}/web/pnpm-lock.yaml"
: > "${REPO}/tools/deep/ui/pnpm-lock.yaml"
: > "${REPO}/tools/deep/ui/VULN"
: > "${REPO}/legacy/package-lock.json"
: > "${REPO}/pkg/extra/yarn.lock"
printf '{}\n' > "${REPO}/app/Package.resolved"
printf '[project]\nname = "sub"\n' > "${REPO}/pkg/pyproject.toml"
git -C "${REPO}" add -A .
git -C "${REPO}" rm -rq --cached node_modules

# --- 1. audit_targets.py: git に在る一覧だけを、 深さに関わらず ---
targets="$(python3 "${REPO}/.tooling/local-ci/audit_targets.py" "${REPO}")"
has 'the root uv list' "${targets}" $'^uv\t\\.\t$'
has 'a pnpm list one folder down' "${targets}" $'^pnpm\tweb\t$'
has 'a pnpm list three folders down' "${targets}" $'^pnpm\ttools/deep/ui\t$'
has 'an npm list with package-lock.json' "${targets}" $'^npm\tlegacy\t$'
has 'a yarn.lock folder is said as not scanned' "${targets}" $'^unscanned\tpkg/extra\tpackage.json with yarn.lock: no scanner$'
has 'a pyproject below the root with no uv.lock is not scanned' "${targets}" $'^unscanned\tpkg\tpyproject.toml without uv.lock$'
has 'a Swift Package.resolved is said as not scanned' "${targets}" $'^unscanned\tapp\tPackage.resolved: no scanner for Swift packages$'
lacks 'an ignored folder is never listed' "${targets}" 'node_modules'
[ -z "$(python3 "${REPO}/.tooling/local-ci/audit_targets.py" "${T}")" ] && ok || bad 'a folder that is not a repository has no targets' "$(python3 "${REPO}/.tooling/local-ci/audit_targets.py" "${T}")"

# --- 2. 走査の道具の身代わり: cwd に VULN が在れば赤 (= 本物の出力の形で件数を言う) ---
STUBS="${T}/stubs"
mkdir -p "${STUBS}" "${T}/home"
cat > "${STUBS}/uv" <<'EOF'
#!/bin/bash
echo "uv-ran: $PWD" >> "${STUB_LOG}"
[ -e VULN ] && { echo "Found 2 known vulnerabilities in 1 package"; exit 1; }
exit 0
EOF
cat > "${STUBS}/pnpm" <<'EOF'
#!/bin/bash
echo "pnpm-ran: $PWD" >> "${STUB_LOG}"
[ -e VULN ] && { echo "3 vulnerabilities found"; exit 1; }
exit 0
EOF
cat > "${STUBS}/npm" <<'EOF'
#!/bin/bash
echo "npm-ran: $PWD" >> "${STUB_LOG}"
exit 0
EOF
cat > "${STUBS}/gitleaks" <<'EOF'
#!/bin/bash
echo "no leaks found"
exit 0
EOF
chmod +x "${STUBS}"/*
export STUB_LOG="${T}/stub.log"
# HOME を差し替えて、 この機械の匿名の走査 (~/.git-hooks) を呼ばない (= anon-scan は skipped になる)
audit() { (cd "${REPO}" && HOME="${T}/home" PATH="${STUBS}:/usr/bin:/bin" "$@" bash .tooling/local-ci/audit.sh 2>&1); }

# --- 3. 全部の走査が走り、 赤が終了コード 1 になり、 見ていない物が警告に出る ---
REPORT="${T}/report"
mkdir -p "${REPORT}"
out="$(AUDIT_REPORT_DIR="${REPORT}" audit env)"
code=$?
[ "${code}" -eq 1 ] && ok || bad 'a red section makes the audit exit 1' "${code}"
logged="$(cat "${STUB_LOG}")"
has 'uv ran in the root' "${logged}" "^uv-ran: .*/repo\$"
has 'pnpm ran one folder down' "${logged}" '^pnpm-ran: .*/repo/web$'
has 'pnpm ran three folders down' "${logged}" '^pnpm-ran: .*/repo/tools/deep/ui$'
has 'npm ran for the folder with package-lock.json' "${logged}" '^npm-ran: .*/repo/legacy$'
lacks 'nothing ran for a yarn.lock folder' "${logged}" 'pkg/extra'
lacks 'nothing ran for a folder git does not track' "${logged}" 'node_modules'
has 'a Swift list is warned as not checked' "${out}" 'app: not checked \(Package.resolved: no scanner for Swift packages\)'
has 'a package.json with a yarn.lock is warned as not checked' "${out}" 'pkg/extra: not checked \(package.json with yarn.lock: no scanner\)'
has 'a red section is told as findings' "${out}" 'pip-audit \(\., uv\): findings'
has 'the clean pnpm folder is told clean' "${out}" 'pnpm audit \(web\): clean'
has 'the scanner that is not installed is told skipped' "${out}" 'anon-scan: skipped'

# --- 4. 報告の folder: 区画ごとの状態と出力 ---
report="$(cat "${REPORT}/report.tsv")"
has 'the report names the red uv section with its kind' "${report}" $'\tfindings\tpip-audit\tpip-audit \\(\\., uv\\)$'
has 'the report names the red pnpm section' "${report}" $'\tfindings\tpnpm-audit\tpnpm audit \\(tools/deep/ui\\)$'
has 'the report names the clean pnpm section' "${report}" $'\tclean\tpnpm-audit\tpnpm audit \\(web\\)$'
has 'the report names the skipped scanner' "${report}" $'\tskipped\tanon-scan\tanon-scan \\(scanner not found'
has 'the report names a list nobody reads' "${report}" $'\tnot-checked\tunscanned\tapp \\(Package.resolved: no scanner for Swift packages\\)$'
section="$(awk -F'\t' '$4 ~ /pnpm audit \(tools\/deep\/ui\)/ {print $1}' "${REPORT}/report.tsv")"
has 'the output of a red section is kept for counting' "$(cat "${REPORT}/${section}")" '^3 vulnerabilities found$'

# --- 5. 報告の folder を頼まなければ何も残さず、 道具が無ければ skipped ---
rm -f "${STUB_LOG}"
rm -rf "${REPORT}"
out="$(audit env)"
[ ! -e "${REPORT}" ] && ok || bad 'without AUDIT_REPORT_DIR nothing is written' "$(ls "${T}")"
rm "${STUBS}/pnpm"
out="$(audit env)"
has 'pnpm that is not installed is told skipped, not clean' "${out}" 'pnpm audit \(web\): skipped \(pnpm not installed\)'

printf 'audit: %d passed, %d failed\n' "${pass}" "${fail}"
[ "${fail}" -eq 0 ]
