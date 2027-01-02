#!/bin/bash
# Tests that a tab's top page is held to the common form: check-tab-links.py names what is wrong with top.json, with the
# files beside the top page and with the links a reader cannot open, and startup/tab_tops.py counts the live tabs that
# miss the form (the tier's own on the startup line, every tier's in the table of --all). A throwaway agent holds one tab
# in the normal tier and one in a tier below; `tabs list` is a stub that also names a child, a tab of another agent and
# a tab of another machine.
#
#   bash .tooling/tests/test-tab-tops.sh   (called by the template's `task ci`)
set -uo pipefail

# the root of the agent (or of the template's src/): this file lives in <root>/.tooling/tests/
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

AGENT="${T}/agent"
SCRIPTS="${AGENT}/.claude/skills/explainer-pages/scripts"
TAB="${AGENT}/pages/ses_one"
BELOW="${AGENT}/tiers/low/pages/ses_two"

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; sed 's/^/    /' "${T}/out"; fi
}
has() { grep -qF -- "$1" "${T}/out"; }
lacks() { ! grep -qF -- "$1" "${T}/out"; }
page() { # <path> [body]
    mkdir -p "$(dirname "$1")"
    printf '<html><head><title>t</title></head><body>\n<main><h1>t</h1>%s</main>\n</body></html>\n' "${2:-}" > "$1"
    python3 -I "${SCRIPTS}/install_toc.py" "$1" > /dev/null
}
top() { printf '%s\n' "$2" > "$1/top.json"; } # <tab folder> <json>
run_check() { python3 -I "${SCRIPTS}/check-tab-links.py" "$1" > "${T}/out" 2>&1; }
run_tops() { AGENT_TIER="$1" TAB_TOPS_TABS="${T}/tabs" python3 "${ROOT}/.tooling/startup/tab_tops.py" --root "${AGENT}" "${@:2}" > "${T}/out" 2>&1; }

GOOD='{"main": "what is looked at", "updated": "2027-01-01", "flow_title": "f", "flow": [{"name": "a"}, {"name": "b"}, {"name": "c"}], "done": ["d"], "open": [], "next": ["n"]}'

mkdir -p "${SCRIPTS}" "${AGENT}/pages/_common" "${AGENT}/.tooling"
cp "${ROOT}/.claude/skills/explainer-pages/scripts"/*.py "${SCRIPTS}/"
mkdir -p "${AGENT}/.tooling/startup" "${AGENT}/.tooling/lib"
cp "${ROOT}/.tooling/startup/pages_orphans.py" "${AGENT}/.tooling/startup/"
cp "${ROOT}/.tooling/lib/client_tabs.py" "${AGENT}/.tooling/lib/"
cp "${ROOT}/pages/_common/toc-sidebar.js" "${AGENT}/pages/_common/"
echo "# v" > "${AGENT}/vision.md"
mkdir -p "${AGENT}/tiers/low"
echo "# v" > "${AGENT}/tiers/low/vision.md"
for tier in "${AGENT}" "${AGENT}/tiers/low"; do
    page "${tier}/pages/index.html"
    page "${tier}/pages/design/index.html"
    echo '{"answers": {"purpose": {"text": "p"}}}' > "${tier}/pages/design/design.json"
done
page "${TAB}/index.html" '<section data-toc-pages><a href="branch/a.html">a</a></section>'
page "${TAB}/branch/a.html"
page "${BELOW}/index.html"
top "${BELOW}" "${GOOD}"

run_check "${TAB}"
check "a tab with no top.json is named" has "top.json が無い"
top "${TAB}" "${GOOD}"
run_check "${TAB}"
check "a tab in the common form passes" has "ok: "

echo '{"answers": {}}' > "${AGENT}/pages/design/design.json"
run_check "${TAB}"
check "a head with no purpose anywhere is named" has "「何のためか」にも答えが無い"
echo '{"answers": {"purpose": {"text": "p"}}}' > "${AGENT}/pages/design/design.json"

cp "${AGENT}/pages/_toc.json" "${T}/list.json"
echo '{"title": "t", "tabs": []}' > "${AGENT}/pages/_toc.json"
run_check "${TAB}"
check "a list written before the design page is named" has "一覧 _toc.json が古く"
python3 -I "${SCRIPTS}/install_toc.py" --all-tiers > "${T}/out"
check "every tier's list is rebuilt in one call" cmp -s "${AGENT}/pages/_toc.json" "${T}/list.json"
listed() { python3 -I -c 'import json, sys; d = json.load(open(sys.argv[1], encoding="utf-8")); print(eval(sys.argv[2]))' "${AGENT}/pages/_toc.json" "$1" > "${T}/out" 2>&1; }
listed '[(t["title"], t["path"]) for t in d["tiers"]]'
check "the list names the tiers directly below, with the way to their tops" has "[('t', '../tiers/low/pages/index.html')]"
page "${TAB}/index.html" '<section data-toc-pages><h3>Kept <code>words</code></h3><a href="branch/a.html">a</a></section>'
python3 -I "${SCRIPTS}/install_toc.py" --tier-only "${AGENT}" > /dev/null
listed 'd["tabs"][0]["folders"]'
check "a folder is named by the h3 over the first link into it" has "{'branch': 'Kept words'}"
page "${TAB}/index.html" '<section data-toc-pages><h3>Other</h3><h2>Pages</h2><a href="branch/a.html">a</a></section>'
python3 -I "${SCRIPTS}/install_toc.py" --tier-only "${AGENT}" > /dev/null
listed 'd["tabs"][0]["folders"]'
check "a folder under no h3 has no name" has "{}"
page "${TAB}/index.html" '<section data-toc-pages><a href="branch/a.html">a</a></section>'
python3 -I "${SCRIPTS}/install_toc.py" --tier-only "${AGENT}" > /dev/null
top "${TAB}" '{"main": "m"}'
run_check "${TAB}"
check "a tab that writes only what stands first passes" has "ok: "

top "${TAB}" '{"updated": "yesterday", "flow": [{"name": "a"}], "open": ["1","2","3","4","5","6","7"], "next": [{"text": "x", "href": "gone.html"}]}'
run_check "${TAB}"
check "a flow of too few boxes is named" has "flow (仕事の流れの図)"
check "a tab that does not say what stands first is named" has "main (最初の面"
check "too many lines are named" has "open が 7 行"
check "a line that leads nowhere is named" has "リンクの先が無い: gone.html"
check "a day that is no date is named" has "updated が YYYY-MM-DD"
top "${TAB}" "${GOOD}"
printf '## 2027-01-20 10:00\n- x\n' > "${AGENT}/log.md"
run_check "${TAB}"
check "a head older than the tier's log is named" has "今の段が古い"
printf '## 2027-01-05 10:00\n- x\n' > "${AGENT}/log.md"

echo x > "${TAB}/shot.png"
echo x > "${TAB}/branch/note.md"
echo x > "${TAB}/memo.md"
mkdir -p "${AGENT}/plans" "${TAB}/unseen"
echo x > "${AGENT}/plans/p.html"
echo x > "${TAB}/unseen/w.png"
page "${TAB}/branch/a.html" '<a href="../../../plans/p.html">p</a><a href="note.md">n</a><a href="../branch">b</a><a href="../index.html">top</a><script>var s = "<a href=\"none.html\">";</script>'
run_check "${TAB}"
check "a file beside the top page is named" has "直下に置かない file: shot.png"
check "a document the page server does not serve is named" has "開けない文書: branch/note.md"
check "the memo is not named as such" lacks "開けない文書: memo.md"
printf '`~/agent/vision.md`\n' > "${TAB}/memo.md"
HOME="${T}" run_check "${TAB}"
check "a .md the memo names asks for no link on the top page" lacks "メモにだけ書かれ"
printf '`~/agent/plans/p.html`\n' > "${TAB}/memo.md"
HOME="${T}" run_check "${TAB}"
check "another file the memo names still asks for one" has "メモにだけ書かれ"
run_check "${TAB}"
check "a link out of pages/ is named" has "../../../plans/p.html (pages/ の外"
check "a link to a document is named" has "note.md (配信口が .md を出さない"
check "a link to a folder is named" has "../branch (folder を指す"
check "a link written inside a script is not read" lacks "none.html"
check "a branch nothing leads to is named" has "トップページから何も辿れない枝 1 個: unseen"
for n in 1 2 3 4 5 6 7; do mkdir -p "${TAB}/b${n}"; done
run_check "${TAB}"
check "too many branches are named" has "直下の枝が 9 個"

cat > "${T}/tabs" <<'SH'
#!/bin/bash
cat <<'LIST'
ses_one  normal  口座=personal  眠り  境界=なし  One
ses_two  tiers/low  口座=personal  busy  境界=なし  Two
ses_kid  tiers/low  口座=personal  busy  境界=なし  A piece of work    (= 子のタブ、 親 ses_two)
ses_far  別の agent  口座=personal  眠り  境界=なし  Far
other:ses_away  別の機械  眠り  Away
LIST
SH
chmod +x "${T}/tabs"
run_tops normal
check "the startup line counts the tab of its own tier" has "tab_tops: 1 (One: "
run_tops tiers/low
check "a tier whose tabs are in form counts none" has "tab_tops: 0"
run_tops normal --all
check "the table holds the tabs of every tier" has "| Two | tiers/low | what is looked at | ✅ |"
check "the table leaves out a child, another agent and another machine" has "タブ 2 本のうち、揃っていない物 1 本"
rm -r "${AGENT}/tiers/low/pages/design"
run_tops tiers/low
check "a tier with no design page is named" has "階層に設計図"
printf '#!/bin/bash\nexit 3\n' > "${T}/tabs"
run_tops normal
check "an unread list is said, not counted as none" has "tab_tops: UNKNOWN"

echo "test-tab-tops: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
