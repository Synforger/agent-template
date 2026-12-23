#!/bin/bash
# .tooling/startup/check_claude_version.py の test。 作り物の claude (版を言うだけ) と作り物の台帳 (file:// の json) で、
# 追いついている・遅れている・版が取れない、 の 3 つの形を 1 つずつ確かめる。 網には出ない。
#
#   bash .tooling/tests/test-claude-version.sh
set -uo pipefail

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/startup/check_claude_version.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

# <入っている版 (空なら版を言わない claude)> <台帳の版 (空なら台帳の file が無い)>
fixture() {
    printf '#!/bin/sh\n%s\n' "${1:+echo \"$1 (Claude Code)\"}" > "${T}/claude"
    chmod +x "${T}/claude"
    rm -f "${T}/latest.json"
    [ -n "$2" ] && printf '{"name": "@anthropic-ai/claude-code", "version": "%s"}\n' "$2" > "${T}/latest.json"
}

# <説明> <期待する行の正規表現>
expect() {
    local what="$1" pattern="$2" out
    out="$(CLAUDE_BIN="${T}/claude" CLAUDE_LATEST_URL="file://${T}/latest.json" python3 "${CHECK}")"
    if grep -qE -- "${pattern}" <<< "${out}"; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL: %s\n  want: %s\n  got:  %s\n' "${what}" "${pattern}" "${out}"
    fi
}

fixture 2.1.357 2.1.357
expect "最新と同じなら緑" '^claude_code: ok \(2\.1\.357 = latest\)$'
fixture 2.1.337 2.1.357
expect "古ければ BEHIND と両方の版" '^claude_code: BEHIND \(installed 2\.1\.337, latest 2\.1\.357\)$'
fixture 2.1.99 2.1.100
expect "版は数で比べる (文字の順ではない)" '^claude_code: BEHIND \(installed 2\.1\.99, latest 2\.1\.100\)$'
fixture 2.2.0 2.1.357
expect "入っている方が新しければ緑" '^claude_code: ok '
fixture 2.1.337 ""
expect "台帳が読めなければ UNKNOWN と入っている版" '^claude_code: UNKNOWN \(installed 2\.1\.337; '
fixture "" 2.1.357
expect "claude が版を言わなければ UNKNOWN" '^claude_code: UNKNOWN \(no version '

echo "test-claude-version: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
