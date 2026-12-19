#!/bin/bash
# Tests the check of check-tab-links.py that a page which entered git within NEW_PAGE_DAYS days has a link carrying
# data-added on the tab's top page. A throwaway agent holds one tab: a page committed 30 days ago, pages committed now
# (one with a dated link, one without), a page not committed yet, and a page whose only dated link lies outside the
# element marked data-toc-pages. The pages without a date are named, the others are not; a tab outside git and a tab
# git ignores are not checked.
#
#   bash .tooling/tests/test-check-tab-links-added.sh   (called by the template's `task ci`)
set -uo pipefail

# the root of the agent (or of the template's src/): this file lives in <root>/.tooling/tests/
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SKILL_SCRIPTS="${ROOT}/.claude/skills/explainer-pages/scripts"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

# no machine-wide hook or identity may reach the throwaway repository
export GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = t\n\temail = t@example.com\n' > "${GIT_CONFIG_GLOBAL}"

AGENT="${T}/agent"
TAB="${AGENT}/pages/ses_tab"
SCRIPTS="${AGENT}/.claude/skills/explainer-pages/scripts"
DAY_SECONDS=86400

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
has() { grep -qF -- "$1" "${T}/out"; }
lacks() { ! grep -qF -- "$1" "${T}/out"; }
page() { # <path> [body]
    mkdir -p "$(dirname "$1")"
    printf '<html><head><title>t</title></head><body>\n<main><h1>t</h1>%s</main>\n</body></html>\n' "${2:-}" > "$1"
}
agit() { git -C "${AGENT}" "$@"; }
commit_at() { # <days ago> <message> <path...>
    local stamp="$(( $(date +%s) - $1 * DAY_SECONDS )) +0000" message="$2"
    shift 2
    agit add -- "$@" > /dev/null
    export GIT_AUTHOR_DATE="${stamp}" GIT_COMMITTER_DATE="${stamp}"
    agit commit -q -m "${message}" --no-verify
    unset GIT_AUTHOR_DATE GIT_COMMITTER_DATE
}
run_check() { python3 -I "${SCRIPTS}/check-tab-links.py" "$1" > "${T}/out" 2>&1; }
install_toc() { python3 -I "${SCRIPTS}/install_toc.py" "$@" > /dev/null; }

mkdir -p "${SCRIPTS}" "${AGENT}/pages/_common" "${AGENT}/.tooling/startup" "${AGENT}/.tooling/lib"
cp "${SKILL_SCRIPTS}"/*.py "${SCRIPTS}/"
cp "${ROOT}/.tooling/startup/pages_orphans.py" "${AGENT}/.tooling/startup/"
cp "${ROOT}/.tooling/lib/client_tabs.py" "${AGENT}/.tooling/lib/"
cp "${ROOT}/pages/_common/toc-sidebar.js" "${AGENT}/pages/_common/toc-sidebar.js"
echo "# v" > "${AGENT}/vision.md"
page "${AGENT}/pages/index.html"

# the top page links every page, so only the dates differ
page "${TAB}/index.html" '
<a href="old.html">old</a>
<a href="fresh.html">fresh, no date</a>
<a href="dated.html" data-added="2026-01-02">dated</a>
<a href="untracked.html">not committed, no date</a>'
for name in old fresh dated untracked; do page "${TAB}/${name}.html"; done
install_toc "${TAB}"

run_check "${TAB}"
check "a tab outside git is not asked for dates" lacks "data-added が無い"
check "a tab outside git has no other finding" has "ok: "

agit init -q
# the first commit is 30 days old and holds everything except the pages written "now"
commit_at 30 "old pages" .claude pages/_common pages/index.html pages/ses_tab/index.html pages/ses_tab/old.html vision.md
commit_at 0 "new pages" pages/ses_tab/fresh.html pages/ses_tab/dated.html

run_check "${TAB}"
check "a new page whose link has no date is named" has "新しく足したページのリンクに data-added が無い: fresh.html"
check "the days since it entered git are told" has "git に入って 0 日"
check "a page not committed yet whose link has no date is named" has "data-added が無い: untracked.html"
check "a new page whose link has a date is not named" lacks "data-added が無い: dated.html"
check "a page older than the limit is not named" lacks "data-added が無い: old.html"
check "the top page is not named" lacks "data-added が無い: index.html"
check "the run exits 1 while a date is missing" bash -c "python3 -I '${SCRIPTS}/check-tab-links.py' '${TAB}' > /dev/null 2>&1; [ \$? -eq 1 ]"

# a date on a link outside the element marked data-toc-pages does not count: the sidebar reads only the marked one
page "${TAB}/marked.html"
page "${TAB}/index.html" '
<a href="marked.html" data-added="2026-01-03">dated outside the mark</a>
<section data-toc-pages><a href="marked.html">inside the mark, no date</a>
<a href="dated.html" data-added="2026-01-02">dated</a><a href="fresh.html" data-added="2026-01-02">dated</a>
<a href="old.html">old</a><a href="untracked.html" data-added="2026-01-02">dated</a></section>'
install_toc "${TAB}"
run_check "${TAB}"
check "a date outside the marked element does not count" has "data-added が無い: marked.html"
check "a page dated inside the marked element is not named" lacks "data-added が無い: fresh.html"
check "a page not committed yet but dated inside the mark is not named" lacks "data-added が無い: untracked.html"

# a tab in a folder git ignores is not asked for dates, even though its pages are new
IGNORED="${AGENT}/pages/ses_ignored"
page "${IGNORED}/index.html" '<a href="x.html">x, no date</a>'
page "${IGNORED}/x.html"
install_toc "${IGNORED}"
printf 'pages/ses_ignored/\n' > "${AGENT}/.gitignore"
run_check "${IGNORED}"
check "a tab git ignores is not asked for dates" lacks "data-added が無い"
check "a tab git ignores has no other finding" has "ok: "

[ "${fail}" -eq 0 ] || sed 's/^/    /' "${T}/out"
echo "test-check-tab-links-added: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
