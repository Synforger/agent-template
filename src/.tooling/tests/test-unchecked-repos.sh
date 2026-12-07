#!/bin/bash
# test-unchecked-repos.sh - unchecked_repos.py が、 番人の doctor の一覧から、 このタブが読める境界と境界の外・除外の
# 行だけ path を出し、 ほかは数だけにし、 もう在らない repo は数えず消えた数だけ言い、 一覧の無い機械では黙ることを、
# 作り物の一覧と作り物の番人で確かめる。
#   bash .tooling/tests/test-unchecked-repos.sh
set -u
TOOL="$(cd "$(dirname "$0")/.." && pwd)/startup/unchecked_repos.py"
W="$(mktemp -d)"
trap 'rm -rf "${W}"' EXIT
export UNCHECKED_REPOS_FILE="${W}/unchecked-repos.txt"
export AREA_GUARD_HOOK="${W}/area-guard.py"
pass=0
fail=0
check() { # <説明> <コマンド...>
    local what="$1"; shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
# 番人の身代わり: `reach` は FAKE_REACH (空白区切り) を 1 行ずつ返す
cat > "${AREA_GUARD_HOOK}" <<'PY'
import os, sys
if sys.argv[1:] == ["reach"]:
    print("\n".join(os.environ.get("FAKE_REACH", "").split()))
PY
run() { FAKE_REACH="${1:-}" python3 "${TOOL}"; }

check "一覧の無い機械では黙る" [ -z "$(run)" ]

printf '# written 2026-11-15T18:52:50Z by doctor.sh --machine\n' > "${UNCHECKED_REPOS_FILE}"
check "当たる repo が無ければ none と書いた時刻" [ "$(run)" = "unchecked_repos: none (written 2026-11-15T18:52:50Z)" ]

# 一覧の repo は在る物として作る (= 在らない repo の行は数えない)
R="${W}/w"
mkdir -p "${R}/area-a/repo1" "${R}/free/repo2" "${R}/x/repo3" "${R}/area-b/repo4"
printf 'outside\tarea-a\t%s/area-a/repo1\tguard.scope exempt\noutside\t-\t%s/free/repo2\tno remote\noutside\t_exempt\t%s/x/repo3\texempt folder\noutside\tarea-b\t%s/area-b/repo4\tguard.scope exempt\n' \
    "${R}" "${R}" "${R}" "${R}" >> "${UNCHECKED_REPOS_FILE}"
out="$(run)"
check "頭の行は全部の数 (${out})" grep -q "^unchecked_repos: 4 repo(s) outside the guard's matching (written 2026-11-15T18:52:50Z)$" <<< "${out}"
check "境界の外と除外の行は、 境界を読まないタブにも path を出す" bash -c 'grep -qF "repo: $2/free/repo2 (area -; no remote)" <<< "$1" && grep -qF "repo: $2/x/repo3 (area _exempt; exempt folder)" <<< "$1"' _ "${out}" "${R}"
check "読まない境界の path は出さず、 数だけ" bash -c '! grep -q "area-a\|area-b" <<< "$1" && grep -q "^  2 more in areas this tab does not read$" <<< "$1"' _ "${out}"
out="$(run area-a)"
check "読める境界の path は出す" bash -c 'grep -qF "repo: $2/area-a/repo1 (area area-a; guard.scope exempt)" <<< "$1" && ! grep -q "area-b" <<< "$1" && grep -q "^  1 more in areas" <<< "$1"' _ "${out}" "${R}"
out="$(AREA_GUARD_HOOK="${W}/no-such.py" run area-a)"
check "番人に訊けない時は、 境界の行を全部数だけにする" bash -c '! grep -q "area-a\|area-b" <<< "$1" && grep -q "^  2 more in areas" <<< "$1"' _ "${out}"
mkdir -p "${R}/free/kept1"
printf 'kept\t-\t%s/free/kept1\towner keeps it outside\n' "${R}" >> "${UNCHECKED_REPOS_FILE}"
out="$(run)"
check "持ち主がわざと外に置いた kept の行は数えず、 出さない" bash -c 'grep -q "^unchecked_repos: 4 repo" <<< "$1" && ! grep -q kept1 <<< "$1"' _ "${out}"

# 消えた repo: 数えず、 path も出さず、 頭の行の括弧に消えた数を足す (= 読めない境界の行も同じ)
printf 'outside\t-\t%s/free/gone1\tno remote\noutside\tarea-b\t%s/area-b/gone2\tguard.scope exempt\n' "${R}" "${R}" >> "${UNCHECKED_REPOS_FILE}"
out="$(run)"
check "消えた repo は数えず、 頭の行に消えた数" grep -qx "unchecked_repos: 4 repo(s) outside the guard's matching (written 2026-11-15T18:52:50Z; 2 listed repo(s) gone)" <<< "${out}"
check "消えた repo の path は出さず、 読めない境界の消えた行も数えない" bash -c '! grep -q "gone1" <<< "$1" && grep -q "^  2 more in areas" <<< "$1"' _ "${out}"
rm -rf "${R}/area-a" "${R}/free/repo2" "${R}/x" "${R}/area-b"
out="$(run)"
check "全部消えていれば none と消えた数" [ "${out}" = "unchecked_repos: none (written 2026-11-15T18:52:50Z; 6 listed repo(s) gone)" ]

echo "test-unchecked-repos: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
