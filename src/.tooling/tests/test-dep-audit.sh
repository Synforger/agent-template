#!/bin/bash
# .tooling/startup/dep_audit_run.py (= 道具の repo ごとの `task audit` を流して結果を書く) と dep_audit_status.py (= 結果を
# 起動の検査の `dep_audit` の行にする。 判定は lib/dep_audit.py) の test。
# `task` の身代わりと temp に向けた器の根で、 赤の repo の件数と種類・見ていない物 (Swift の Package.resolved・流せなかった
# anon-scan) の行・clone が無い道具と報告を残さない失敗の UNKNOWN・古い結果の STALE・結果が無い時の NO RUN を確かめ、
# 各道具の出力の形 (pnpm / pip-audit / npm / gitleaks) から件数を読める事と、 件数が読めなくても赤のままな事を確かめる。
#
#   bash .tooling/tests/test-dep-audit.sh
set -uo pipefail

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN="${TOOLING}/startup/dep_audit_run.py"
STATUS="${TOOLING}/startup/dep_audit_status.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); printf 'FAIL: %s\n  got: %s\n' "$1" "${2//$'\n'/ | }"; }
has() { if grep -qE -- "$3" <<< "$2"; then ok; else bad "$1 (want: $3)" "$2"; fi; }
lacks() { if grep -qE -- "$3" <<< "$2"; then bad "$1 (must not match: $3)" "$2"; else ok; fi; }

export AGENT_PLATFORM_ROOT="${T}/platform"
RESULTS="${AGENT_PLATFORM_ROOT}/state/dep-audit"
mkdir -p "${AGENT_PLATFORM_ROOT}/manifest" "${AGENT_PLATFORM_ROOT}/config/platform"

# 器の宣言: 道具 4 本 (= clone の無い物を含む) と、 道具ではないエージェントの体 1 本
cat > "${AGENT_PLATFORM_ROOT}/manifest/repos.toml" <<'EOF'
[[repo]]
name = "red-tool"
path = "tools/red-tool"

[[repo]]
name = "clean-tool"
path = "tools/clean-tool"

[[repo]]
name = "gone-tool"
path = "tools/gone-tool"
EOF
cat > "${AGENT_PLATFORM_ROOT}/config/platform/repos.toml" <<'EOF'
[[repo]]
name = "bare-tool"
path = "tools/bare-tool"

[[repo]]
name = "a-body"
path = "agents/a-body"
EOF
for name in red-tool clean-tool bare-tool a-body; do
    mkdir -p "${AGENT_PLATFORM_ROOT}/tools/${name}" "${AGENT_PLATFORM_ROOT}/agents/${name}"
done
printf 'red\n' > "${AGENT_PLATFORM_ROOT}/tools/red-tool/.mode"
printf 'clean\n' > "${AGENT_PLATFORM_ROOT}/tools/clean-tool/.mode"
printf 'fail-no-report\n' > "${AGENT_PLATFORM_ROOT}/tools/bare-tool/.mode"

# `task audit` の身代わり: clone の .mode で、 audit.sh と同じ形の報告 (`AUDIT_REPORT_DIR` の report.tsv と section-N.out) を残す
FAKE_TASK="${T}/fake-task"
cat > "${FAKE_TASK}" <<'EOF'
#!/bin/bash
[ "$1" = audit ] || exit 64
mode="$(cat .mode)"
report="${AUDIT_REPORT_DIR}/report.tsv"
case "${mode}" in
    red)
        printf 'section-1.out\terror\tanon-scan\tanon-scan (exit 2: word list missing or broken)\n' >> "${report}"
        printf 'section-2.out\tfindings\tgitleaks\tgitleaks (full history)\n' >> "${report}"
        printf '\033[90m8:14PM\033[0m \033[33mWRN\033[0m leaks found: 44\n' > "${AUDIT_REPORT_DIR}/section-2.out"
        printf 'section-3.out\tfindings\tpnpm-audit\tpnpm audit (frontend)\n' >> "${report}"
        printf '5 vulnerabilities found\nSeverity: 2 moderate | 3 high\n' > "${AUDIT_REPORT_DIR}/section-3.out"
        printf 'section-4.out\tfindings\tpnpm-audit\tpnpm audit (web)\n' >> "${report}"
        printf '16 vulnerabilities found\n' > "${AUDIT_REPORT_DIR}/section-4.out"
        printf 'section-5.out\tnot-checked\tunscanned\tios (Package.resolved: no scanner for Swift packages)\n' >> "${report}"
        exit 1 ;;
    clean)
        printf 'section-1.out\tclean\tgitleaks\tgitleaks (full history)\n' >> "${report}"
        exit 0 ;;
    fail-no-report)
        echo 'task: Task "audit" does not exist' >&2
        exit 200 ;;
esac
EOF
chmod +x "${FAKE_TASK}"
export DEP_AUDIT_TASK="${FAKE_TASK}"

# --- 1. 状態の無い機械は NO RUN と言う ---
out="$(python3 "${STATUS}")"
has 'with no result the line says NO RUN and where it looked' "${out}" "^dep_audit: NO RUN \\(no result in ${RESULTS}\\)\$"

# --- 2. 流す: 道具 4 本、 体は流さない ---
run_out="$(python3 "${RUN}" 2>&1)"
run_code=$?
[ "${run_code}" -eq 0 ] && ok || bad 'the run ends 0 when every result is saved' "${run_code}"
has 'a red tool is told with the count of each kind and what was not checked' "${run_out}" '^dep_audit\(red-tool\): RED gitleaks 44, pnpm audit 21 \(0d ago\); not checked: anon-scan \(exit 2: word list missing or broken\); ios \(Package.resolved: no scanner for Swift packages\)$'
has 'a clean tool says clean' "${run_out}" '^dep_audit\(clean-tool\): clean$'
has 'a tool with no clone is UNKNOWN' "${run_out}" '^dep_audit\(gone-tool\): UNKNOWN \(no clone at the declared path\)$'
has 'a task that left no report and failed is UNKNOWN with its last line' "${run_out}" '^dep_audit\(bare-tool\): UNKNOWN \(task audit exit 200 and left no report: task: Task "audit" does not exist\)$'
lacks 'the body of an agent is not audited' "${run_out}" 'a-body'
[ -f "${RESULTS}/red-tool.json" ] && [ -f "${RESULTS}/red-tool.log" ] && ok || bad 'the result and the log are saved' "$(ls "${RESULTS}")"
[ ! -e "${RESULTS}/a-body.json" ] && ok || bad 'no result for the body of an agent' "$(ls "${RESULTS}")"

# --- 3. 起動の検査の行: 赤と UNKNOWN は道具ごと、 全体の 1 行は数と見ていない物 ---
out="$(python3 "${STATUS}")"
has 'the status line of a red tool' "${out}" '^dep_audit\(red-tool\): RED gitleaks 44, pnpm audit 21 \(0d ago\); not checked: '
has 'the status line of a tool that could not be read' "${out}" '^dep_audit\(gone-tool\): UNKNOWN '
lacks 'a clean tool has no line of its own' "${out}" '^dep_audit\(clean-tool\)'
has 'the whole line counts the clean tools and names what was not looked at' "${out}" '^dep_audit: 1 of 4 repo\(s\) clean \(oldest result 0d ago\); not checked: red-tool: anon-scan'
[ "$(grep -c '^dep_audit' <<< "${out}")" -eq 4 ] && ok || bad 'three tool lines and the whole line' "${out}"

# --- 4. 古い結果は STALE ---
python3 - "${RESULTS}/clean-tool.json" <<'PY'
import json, sys
path = sys.argv[1]
result = json.load(open(path))
result["ts"] = "2020-01-01T00:00:00Z"
json.dump(result, open(path, "w"))
PY
out="$(python3 "${STATUS}")"
has 'a result older than the weekly run is STALE with its age in days' "${out}" '^dep_audit\(clean-tool\): STALE \(last run [0-9]+d ago\)$'
has 'the whole line shows the oldest result' "${out}" '^dep_audit: 0 of 4 repo\(s\) clean \(oldest result [0-9]{4}d ago\)'

# --- 5. 壊れた結果の file は、 その道具が無かった事にして読み飛ばす ---
printf '{broken' > "${RESULTS}/red-tool.json"
out="$(python3 "${STATUS}")"
lacks 'a broken result file is skipped, not read as a result' "${out}" '^dep_audit\(red-tool\)'
has 'the whole line counts only the readable results' "${out}" '^dep_audit: [0-9] of 3 repo\(s\) clean'

# --- 6. 名前を渡せばその道具だけ流す。 無い名前は 2 ---
python3 "${RUN}" clean-tool > "${T}/one.out" 2>&1
[ "$(wc -l < "${T}/one.out")" -eq 1 ] && ok || bad 'a named tool is the only one run' "$(cat "${T}/one.out")"
python3 "${RUN}" no-such-tool > /dev/null 2>&1
[ "$?" -eq 2 ] && ok || bad 'an unknown name ends 2' "$?"

# --- 7. 各道具の出力の形から件数を読む (= 読めなくても赤は変わらない) ---
counts="$(python3 - "${TOOLING}/lib" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
from dep_audit import count_findings
cases = [
    ("pip-audit", "Found 10 known vulnerabilities in 1 package\nName Version ID Fix Versions\n"),
    ("pnpm-audit", "5 vulnerabilities found\nSeverity: 2 moderate | 3 high"),
    ("npm-audit", "node_modules/lodash\n\n1 high severity vulnerability\n"),
    ("npm-audit", "2 moderate severity vulnerabilities\n3 high severity vulnerabilities\n"),
    ("npm-audit", "5 vulnerabilities (2 moderate, 3 high)"),
    ("gitleaks", "\x1b[90m8:14PM\x1b[0m \x1b[33mWRN\x1b[0m leaks found: 44"),
    ("gitleaks", "error: could not read the history"),
    ("anon-scan", "hits: 3"),
]
print(" ".join(str(count_findings(kind, text)) for kind, text in cases))
PY
)"
[ "${counts}" = "10 5 1 5 5 44 None None" ] && ok || bad 'counts read from the form each scanner prints' "${counts}"

printf 'dep-audit: %d passed, %d failed\n' "${pass}" "${fail}"
[ "${fail}" -eq 0 ]
