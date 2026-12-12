#!/bin/bash
# Tests that the scans of the whole tree leave out the tiers the entry guard refuses (lib/tier_paths.py `refused_tiers`):
# docs-check (docs-scan, journal-integrity, check-vision-shape, check-declarations and the folder check of docs-check.sh)
# and startup/detect-stale-rules.sh. A fake guard (AREA_GUARD_HOOK, the one place the guard's location is swapped)
# refuses the tier `shut`. Every tier, the refused one and its deep tier included, holds the same breakages: an md without
# frontmatter, an md over its declared capacity, a vision without its sections, a journal whose number is wrong and a
# stray file. A run with a guard that refuses nothing names all of them (so the checks do bite); a run with the refusal
# names none of what is under `shut`, not even its path, and still names every breakage of the readable tiers.
#
#   bash .tooling/tests/test-scan-refused.sh   (called by the template's `task ci`)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
has() { grep -qF -- "$1" "${T}/out"; }
has_line() { grep -F -- "$1" "${T}/out" | grep -qF -- "$2"; }
lacks() { ! grep -qF -- "$1" "${T}/out"; }

export GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "${GIT_CONFIG_GLOBAL}"

R="${T}/agent"
OPEN="tiers/open"
SHUT="tiers/shut"
TIERS=("${OPEN}" "${OPEN}/tiers/low" "${SHUT}" "${SHUT}/tiers/deep")

doc() { # <path> <body lines...>
    local path="${R}/$1"
    shift
    mkdir -p "$(dirname "${path}")"
    { printf -- '---\ntitle: sample\ndescription: sample\n---\n\n'; printf '%s\n' "$@"; } > "${path}"
}
journal() { # <path> <number in the file> <date>
    mkdir -p "$(dirname "${R}/$1")"
    printf -- '---\ntitle: j\ndescription: j\nsession: %s\ndate: %s\n---\n' "$2" "$3" > "${R}/$1"
}

# --- the throwaway agent: its own copy of the tools, a sound base, and the same breakages in every tier ----------------
mkdir -p "${R}"
cp -R "${SRC}" "${R}/.tooling"
rm -rf "${R}/.tooling/tests"
rm -f "${R}/.tooling/layout.base.txt" "${R}/.tooling/contracts.base.txt" "${R}/.tooling/docs-check/local-excludes.txt"
(cd "${R}/.tooling" && { find . -maxdepth 2 \( -name '*.sh' -o -name '*.py' \) ! -path './[_.]*/*'
                         find . -path './*/local.d/*' \( -name '*.sh' -o -name '*.py' \); } \
    | sed 's#^\./##; s#$# | - a stand-in tool | stand-in#') > "${R}/.tooling/contracts.txt"
cat > "${R}/.tooling/layout.txt" <<'TXT'
. : .tooling/** tiers/ rules/** ?journal/** vision.md ?.claude/**
tiers : */
tiers/* : ?_README.md rules/** journal/** plans/** vision.md ?.claude/** ?tiers/
tiers/**/tiers : */
tiers/**/tiers/* : ?_README.md rules/** journal/** plans/** vision.md ?.claude/** ?tiers/
TXT
doc rules/always.md '# rules'
doc vision.md '# now' '' '## 今どこ' '' 'one paragraph' '' '## 到達点' '' 'one paragraph'
for tier in "${TIERS[@]}"; do
    doc "${tier}/rules/always.md" '# rules'
    mkdir -p "${R}/${tier}/journal" "${R}/${tier}/plans"
    printf '# no frontmatter\n' > "${R}/${tier}/plans/bare.md"
    { printf -- '---\ntitle: big\ncapacity: 1\n---\n\n'; head -c 2048 /dev/zero | tr '\0' 'x'; echo; } > "${R}/${tier}/plans/big.md"
    doc "${tier}/vision.md" '# now'
    journal "${tier}/journal/2026-01-02/session-03.md" 4 2026-01-02
    printf 'x\n' > "${R}/${tier}/stray.txt"
done
# a tier with a tracked file and no _README.md: the folder check of docs-check.sh names the readable one only
for tier in "${OPEN}2" "${SHUT}2"; do
    doc "${tier}/rules/always.md" '# rules'
    doc "${tier}/vision.md" '# now' '' '## 今どこ' '' 'one paragraph' '' '## 到達点' '' 'one paragraph'
    mkdir -p "${R}/${tier}/journal" "${R}/${tier}/plans"
done
git -C "${R}" init -q
git -C "${R}" add -A > /dev/null 2>&1
# the commits are old, so every rule file is a retirement candidate of detect-stale-rules.sh
GIT_AUTHOR_DATE="2020-01-01T00:00:00" GIT_COMMITTER_DATE="2020-01-01T00:00:00" \
    git -C "${R}" -c user.name=t -c user.email=t@example.com commit -q -m "old" > /dev/null 2>&1

# the fake guard: it refuses every folder named shut or shut2, and tells which ones on stderr as the real one does
cat > "${T}/fake-guard.py" <<'PY'
import sys

refused = [path for path in sys.argv[2:] if path.endswith(("/tiers/shut", "/tiers/shut2"))]
for path in refused:
    print(path, file=sys.stderr)
sys.exit(1 if refused else 0)
PY
cat > "${T}/open-guard.py" <<'PY'
import sys
sys.exit(0)
PY

docs_check() { # <guard>: the output without colours goes to out, the exit code is returned
    (cd "${R}" && AREA_GUARD_HOOK="$1" bash .tooling/docs-check/docs-check.sh 2>&1) | sed $'s/\033\\[[0-9;]*m//g' > "${T}/out"
    return "${PIPESTATUS[0]}"
}
stale() { (cd "${R}" && AREA_GUARD_HOOK="$1" bash .tooling/startup/detect-stale-rules.sh "${@:2}" 2>&1) > "${T}/out"; }

# --- a guard that refuses nothing: every breakage of every tier is named, so the checks do bite -------------------------
docs_check "${T}/open-guard.py"
for tier in "${TIERS[@]}"; do
    check "open guard: ${tier} md without frontmatter" has "${tier}/plans/bare.md: no frontmatter"
    check "open guard: ${tier} md over its capacity" has "${tier}/plans/big.md: "
    check "open guard: ${tier} vision without sections" has "${tier}/vision.md"
    check "open guard: ${tier} journal with a wrong number" has "${tier}/journal/2026-01-02/session-03.md: filename NN"
    check "open guard: ${tier} stray file" has "${tier}/stray.txt"
done
check "open guard: the folder check names a tier without _README.md (readable)" has "folder consistency: tiers/open2/ has no _README.md"
check "open guard: the folder check names a tier without _README.md (the one refused later)" \
    has "folder consistency: tiers/shut2/ has no _README.md"
stale "${T}/open-guard.py"
check "open guard: detect-stale-rules names the rule file of the tier refused later" has "tiers/shut/rules/always.md"
stale "${T}/open-guard.py" --summary
open_total="$(grep -o 'total=[0-9]*' "${T}/out")"

# --- a guard that refuses `shut` and `shut2`: nothing under them is named, nothing of the readable tiers is lost ----------
docs_check "${T}/fake-guard.py"
check "refused: the run still ends red for the readable tiers" [ $? -eq 1 ]
check "refused: no line names the refused tier or what is under it" lacks "tiers/shut"
for tier in "${OPEN}" "${OPEN}/tiers/low"; do
    check "refused: ${tier} md without frontmatter is still named" has "${tier}/plans/bare.md: no frontmatter"
    check "refused: ${tier} md over its capacity is still named" has "${tier}/plans/big.md: "
    check "refused: ${tier} vision without sections is still named" has "${tier}/vision.md"
    check "refused: ${tier} journal with a wrong number is still named" \
        has "${tier}/journal/2026-01-02/session-03.md: filename NN"
    check "refused: ${tier} stray file is still named" has "${tier}/stray.txt"
done
check "refused: the folder check still names the readable tier without _README.md" \
    has "folder consistency: tiers/open2/ has no _README.md"

stale "${T}/fake-guard.py"
check "refused: detect-stale-rules does not name the rule file of a refused tier" lacks "tiers/shut"
check "refused: detect-stale-rules still names the rule file of a readable tier" has "tiers/open/rules/always.md"
stale "${T}/fake-guard.py" --summary
check "refused: detect-stale-rules counts fewer files than when nothing is refused: $(cat "${T}/out") < ${open_total}" \
    [ "$(grep -o 'total=[0-9]*' "${T}/out")" != "${open_total}" ]

echo "test-scan-refused: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
