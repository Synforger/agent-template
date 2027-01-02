#!/bin/bash
# Tests in a headless Chrome that the contents sidebar (pages/_common/toc-sidebar.js) folds its tree. A throwaway tier
# holds two tabs; the first has two folders of two pages each, one page at its top, and four links on its top page that
# carry data-added. The pages are served over http (the sidebar reads the tier's _toc.json by fetch) and the probe
# script of this test writes what the sidebar built into the page, which `--dump-dom` prints. Four things are tried:
#   1. the branches show a fold mark (▸) and start folded
#   2. only the branches that hold the current page start open
#   3. a branch the reader opens stays open on the next load (localStorage)
#   4. the newest NEW_PAGE_COUNT dated pages are listed above the tree
# and the same 1 and 2 again for a tier with no _toc.json, where the sidebar reads the tab's top page instead.
# Then the design page: a tier without pages/design/index.html shows nothing of it; once the file is there, a tab page
# and the tier's top get the row that leads to it (the top also a link after its h1), and the design page and a page
# under design/detail/ have that row as their current page, without being shown as a tab.
# Last, the head of a tab's top page (pages/_common/tab-top.js, loaded by the sidebar): it shows what top.json and the
# tier's list hold, says so where a tab wrote nothing, and is on no other page.
# Along the way: the two captions of the left list, the names of folders taken from the h3 of the top page, the crumbs,
# the headings a closed <details> keeps out, a tier with one tab of its own name, the tiers below, and on the top page the
# order, the widths and the colours of its faces and what its list of pages leaves out.
# Skipped, saying so, when no Chrome is installed.
#
#   bash .tooling/tests/test-toc-sidebar-fold.sh   (called by the template's `task ci`)
set -uo pipefail

# the root of the agent (or of the template's src/): this file lives in <root>/.tooling/tests/
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPONENT="${ROOT}/pages/_common/toc-sidebar.js"
CHROME_WAIT_SECONDS=60
VIRTUAL_TIME_MS=8000
WINDOW="1280,900"

chrome=""
for candidate in "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" google-chrome google-chrome-stable chromium chromium-browser; do
    if [ -x "${candidate}" ] || command -v "${candidate}" > /dev/null 2>&1; then chrome="${candidate}"; break; fi
done
if [ -z "${chrome}" ]; then
    echo "test-toc-sidebar-fold: skipped (no Chrome found)"
    exit 0
fi

T="$(mktemp -d)"
server_pid=""
cleanup() {
    [ -z "${server_pid}" ] || kill "${server_pid}" 2> /dev/null
    rm -rf "${T}"
}
trap cleanup EXIT
pass=0
fail=0

check() { # <what> <want> <got>
    if [ "$3" = "$2" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL: $1"
        echo "  want: $2"
        echo "  got:  $3"
    fi
}
# a value out of a probe result: <result file> <python expression over d>
value() { python3 -I -c 'import json, sys; d = json.load(open(sys.argv[1], encoding="utf-8")); print(eval(sys.argv[2]))' "$1" "$2" 2>&1; }

# --- the fixture: <T>/web/agent/pages is the tier ------------------------------------------------
WEB="${T}/web"
PAGES="${WEB}/agent/pages"
mkdir -p "${PAGES}/_common"
cp "${COMPONENT}" "${PAGES}/_common/toc-sidebar.js"
cp "${ROOT}/pages/_common/tab-top.js" "${PAGES}/_common/tab-top.js"
cat > "${PAGES}/_common/probe.js" <<'JS'
/* Writes what the sidebar built into the page: its branches (name, fold mark, open or folded) and the new-page list. */
(function () {
  var TRIES = 60;
  var WAIT_MS = 100;
  var SETTLE_MS = 500;
  function collect() {
    var nav = document.querySelector(".tsb-left");
    var branches = [].map.call(nav.querySelectorAll(".tsb-branch"), function (node) {
      var head = node.querySelector(":scope > .tsb-head");
      var button = head.querySelector("button");
      var name = head.querySelector(".tsb-caption") || head.querySelector("a");
      var count = head.querySelector(".tsb-count");
      return { name: name ? name.textContent.trim() : "", count: count ? count.textContent : "",
               twist: !!(button && button.querySelector(".tsb-twist")),
               expanded: button ? button.getAttribute("aria-expanded") : null };
    });
    var fresh = nav.querySelector(".tsb-new");
    var firstBranch = nav.querySelector(".tsb-branch");
    var design = nav.querySelector(".tsb-design > ol > li > a");
    var entry = document.querySelector("main h1 + .tsb-design-entry a");
    var crumbs = document.querySelector(".tsb-crumbs");
    var shown = function (node) { return node.getClientRects().length > 0; };
    var texts = function (selector) { return [].filter.call(nav.querySelectorAll(selector), shown).map(function (node) { return node.textContent.trim(); }); };
    return {
      captions: texts("h6"), inPage: texts(".tsb-inpage li a"),
      rows: texts("a").filter(function (label) { return label !== ""; }),
      padding: getComputedStyle(document.body).paddingTop,
      crumbLines: crumbs ? getComputedStyle(crumbs).whiteSpace : "",
      design: design ? { label: design.textContent, href: design.getAttribute("href").replace(/^.*\/pages\//, ""),
                         top: nav.firstElementChild === design.closest(".tsb-design"),
                         here: design.classList.contains("tsb-here"),
                         sections: nav.querySelectorAll(".tsb-inpage .tsb-local a").length } : null,
      entry: entry ? entry.getAttribute("href").replace(/^.*\/pages\//, "") : null,
      crumbs: crumbs ? crumbs.textContent : "",
      pager: !!document.querySelector(".tsb-pager"),
      sectionLists: nav.querySelectorAll(".tsb-local").length,
      branches: branches,
      fresh: fresh ? [].map.call(fresh.querySelectorAll("a"), function (a) { return a.firstChild.textContent.trim(); }) : [],
      freshBeforeTree: !!(fresh && firstBranch && (fresh.compareDocumentPosition(firstBranch) & Node.DOCUMENT_POSITION_FOLLOWING))
    };
  }
  /** What the top page of a tab shows: the row of faces, and for the face that is shown its words. */
  function collectTop() {
    var texts = function (selector) { return [].map.call(document.querySelectorAll(selector), function (node) { return node.textContent; }); };
    var shown = function (node) { return node.getClientRects().length > 0; };
    var style = function (selector, property) {
      var node = document.querySelector(selector);
      return node ? getComputedStyle(node)[property] : null;
    };
    var boxes = [].filter.call(document.querySelectorAll(".tt-box"), shown);
    var parts = [["way", ".tt-design"], ["standing", ".tt-now"], ["flow", ".tt-flow"]].filter(function (part) {
      var node = document.querySelector(part[1]);
      return node && shown(node);
    }).sort(function (a, b) {
      return document.querySelector(a[1]).getBoundingClientRect().top - document.querySelector(b[1]).getBoundingClientRect().top;
    }).map(function (part) { return part[0]; });
    return {
      order: parts,
      widths: boxes.map(function (box) { return Math.round(box.getBoundingClientRect().width); }).filter(function (width, i, all) { return all.indexOf(width) === i; }).length,
      cut: boxes.filter(function (box) { var name = box.querySelector("b"); return name.scrollWidth > name.clientWidth; }).length,
      down: !!document.querySelector(".tt-flow.tt-down"),
      phrases: boxes.map(function (box) { return [].filter.call(box.querySelector("b").childNodes, function (node) { return node.nodeType === 3; }).map(function (node) { return node.textContent; }).join("|"); }),
      colours: [style("body", "color"), style(".tt-row a[aria-current]", "borderBottomColor"), style(".tt-waiting", "borderTopColor")],
      headings: [].filter.call(document.querySelectorAll("main h2, main h3"), shown).map(function (node) { return node.textContent; }),
      card: texts(".tt-design")[0] || "",
      faces: texts(".tt-row a"), current: texts(".tt-row a[aria-current]"),
      bar: !!document.querySelector(".tsb-bar, .tsb-side"),
      captions: [].filter.call(document.querySelectorAll(".tt-cap"), shown).map(function (node) { return node.textContent; }),
      boxes: [].filter.call(document.querySelectorAll(".tt-col"), shown).map(function (node) { return node.textContent; }),
      what: texts(".tt-what")[0], flow: texts(".tt-box b"), numbers: texts(".tt-numbers b"),
      design: [].map.call(document.querySelectorAll(".tt-design"), function (node) { return node.getAttribute("href").replace(/^.*\/pages\//, ""); })[0] || null,
      visible: [].filter.call(document.querySelectorAll("main a, main p, main li"), shown).map(function (node) { return node.textContent; })
    };
  }
  function write(result) {
    var out = document.createElement("pre");
    out.id = "probe-result";
    out.textContent = JSON.stringify(result);
    document.body.appendChild(out);
  }
  function clickBranch(name) {
    [].forEach.call(document.querySelectorAll(".tsb-left .tsb-branch"), function (node) {
      var head = node.querySelector(":scope > .tsb-head");
      var label = head.querySelector(".tsb-caption") || head.querySelector("a");
      var button = head.querySelector("button");
      if (button && label && label.textContent.trim() === name) { button.click(); }
    });
  }
  var tries = 0;
  var timer = setInterval(function () {
    tries += 1;
    if (!document.querySelector(".tsb-left .tsb-branch, .tt-design, .tt-col") && tries < TRIES) { return; }
    clearInterval(timer);
    if (document.querySelector(".tt-row")) { setTimeout(function () { write(collectTop()); }, SETTLE_MS); return; }
    if (!document.querySelector(".tsb-left")) { write({ error: "no sidebar" }); return; }
    var click = /click=(.+)/.exec(decodeURIComponent(location.hash));
    if (click) { clickBranch(click[1]); }
    if (location.hash === "#unfold") { [].forEach.call(document.querySelectorAll("details"), function (box) { box.open = true; }); }
    // the design row comes from a request of its own, which may end after the tree is built
    setTimeout(function () { write(collect()); }, SETTLE_MS);
  }, WAIT_MS);
})();
JS

# a page: <path under the tier> <title> <body>; it loads the sidebar and the probe by the path from its own folder
page() {
    local path="${PAGES}/$1" up=""
    mkdir -p "$(dirname "${path}")"
    local depth
    depth="$(printf '%s' "$1" | awk -F/ '{print NF - 1}')"
    # not seq: BSD seq counts down for `seq 1 0`, which would break the path of a page at the top
    for ((i = 0; i < depth; i++)); do up="${up}../"; done
    printf '<html><head><meta charset="utf-8"><title>%s</title></head><body>\n<main><h1>%s</h1>%s</main>\n<script src="%s_common/toc-sidebar.js" defer></script>\n<script src="%s_common/probe.js" defer></script>\n</body></html>\n' \
        "$2" "$2" "${3:-}" "${up}" "${up}" > "${path}"
}

day() { python3 -I -c 'import sys; from datetime import date, timedelta; print(date.today() - timedelta(days=int(sys.argv[1])))' "$1"; }

page index.html "Fixture tier"
page ses_tab/index.html "Tab A" "<section data-toc-pages>
<h3>Models</h3>
<a href='model/a.html' data-added='$(day 5)'>Model A</a>
<a href='model/b.html' data-added='$(day 4)'>Model B</a>
<h3>Checks</h3>
<a href='verify/c.html' data-added='$(day 40)'>Verify C</a>
<a href='verify/d.html' data-added='$(day 2)'>Verify D</a>
<a href='extra/h.html'>Extra H</a>
<h2>Loose</h2>
<a href='plain/f.html'>Plain F</a><a href='plain/g.html'>Plain G</a>
<a href='e.html' data-added='$(day 2)'>Top E</a>
<a href='../design/index.html' data-added='$(day 1)'>Design link</a></section>"
page ses_tab/plain/f.html "Plain F" '<h2>Top part</h2><details><summary><h3>Folded</h3></summary><h3>Inside the fold</h3></details>'
page ses_tab/plain/g.html "Plain G"
page ses_tab/extra/h.html "Extra H"
page ses_tab/model/a.html "Model A"
page ses_tab/model/b.html "Model B"
page ses_tab/verify/c.html "Verify C"
page ses_tab/verify/d.html "Verify D"
page ses_tab/e.html "Top E"
page ses_other/index.html "Tab B" '<section data-toc-pages><h3>Others</h3><a href="other/x.html">Other X</a><a href="other/y.html">Other Y</a></section>'
page ses_other/other/x.html "Other X"
page ses_other/other/y.html "Other Y"
cat > "${PAGES}/_toc.json" <<'JSON'
{"title": "Fixture tier", "tabs": [
 {"folder": "ses_tab", "title": "Tab A", "top": "ses_tab/index.html", "folders": {"model": "Models", "verify": "Checks", "extra": "Checks"}, "pages": [
  {"path": "ses_tab/plain/f.html", "title": "Plain F"}, {"path": "ses_tab/plain/g.html", "title": "Plain G"},
  {"path": "ses_tab/model/a.html", "title": "Model A"}, {"path": "ses_tab/model/b.html", "title": "Model B"},
  {"path": "ses_tab/verify/c.html", "title": "Verify C"}, {"path": "ses_tab/verify/d.html", "title": "Verify D"},
  {"path": "ses_tab/e.html", "title": "Top E"}, {"path": "ses_tab/extra/h.html", "title": "Extra H"}]},
 {"folder": "ses_other", "title": "Tab B", "top": "ses_other/index.html", "folders": {"other": "Others"}, "pages": [
  {"path": "ses_other/other/x.html", "title": "Other X"}, {"path": "ses_other/other/y.html", "title": "Other Y"}]}],
 "tiers": [{"title": "Below", "path": "../tiers/low/pages/index.html"}]}
JSON
cp "${PAGES}/_toc.json" "${T}/tier-list.json"

# --- a local server, and a headless Chrome that prints the page after its scripts ran --------------
PORT="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
python3 -I -m http.server "${PORT}" --bind 127.0.0.1 --directory "${WEB}" > /dev/null 2>&1 &
server_pid=$!
for _ in $(seq 1 50); do
    python3 -I -c 'import sys, urllib.request; urllib.request.urlopen(sys.argv[1], timeout=1)' \
        "http://127.0.0.1:${PORT}/agent/pages/index.html" > /dev/null 2>&1 && break
    sleep 0.1
done

# the probe result of a page: <profile name> <page path under the tier> [<hash>] > <result file>
# One profile name is one browser profile, so the localStorage of its runs is shared.
probe() {
    # a Chrome that timed out writes nothing, and the page of the run before must not be read as its answer
    : > "${T}/dom.html"
    python3 -I - "${chrome}" "${T}/profile-$1" "http://127.0.0.1:${PORT}/agent/pages/$2${3:-}" "${T}/dom.html" <<'PY'
import subprocess, sys
chrome, profile, url, out = sys.argv[1:5]
command = [chrome, "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
           f"--user-data-dir={profile}", "--window-size=1280,900", "--virtual-time-budget=8000", "--dump-dom", url]
try:
    done = subprocess.run(command, capture_output=True, text=True, timeout=60, check=False)
except subprocess.TimeoutExpired:
    sys.exit("chrome timed out")
open(out, "w", encoding="utf-8").write(done.stdout)
PY
    python3 -I - "${T}/dom.html" <<'PY'
import html, re, sys
found = re.search(r'<pre id="probe-result">(.*?)</pre>', open(sys.argv[1], encoding="utf-8").read(), re.S)
print(html.unescape(found.group(1)) if found else '{"error": "no probe result"}')
PY
}
open_names() { value "$1" '[b["name"] for b in d["branches"] if b["expanded"] == "true"]'; }
folded_names() { value "$1" '[b["name"] for b in d["branches"] if b["expanded"] == "false"]'; }

# --- 1, 2, 4: first load of a page inside the first folder ---------------------------------------
probe a ses_tab/model/a.html > "${T}/first.json"
check "the probe finds the sidebar" "None" "$(value "${T}/first.json" 'd.get("error")')"
check "every branch carries a fold mark" "True" "$(value "${T}/first.json" 'len(d["branches"]) >= 5 and all(b["twist"] for b in d["branches"])')"
check "the branches are the tier, both tabs and the folders that stand under an h3, by that name" \
    "['Fixture tier', 'Tab A', 'Models', 'Checks', 'Tab B', 'Others']" "$(value "${T}/first.json" '[b["name"] for b in d["branches"]]')"
check "only the branches that hold the current page start open" \
    "['Fixture tier', 'Tab A', 'Models']" "$(open_names "${T}/first.json")"
check "the other tab and the other folders start folded" "['Checks', 'Tab B', 'Others']" "$(folded_names "${T}/first.json")"
check "the newest pages are by day, one day in the order of the list, without the design page or an old one" "['Verify D', 'Top E', 'Model B']" "$(value "${T}/first.json" 'd["fresh"]')"
check "the new pages come above the tree" "True" "$(value "${T}/first.json" 'd["freshBeforeTree"]')"
check "folders under one h3 are one step, which holds the pages of both" "['3']" \
    "$(value "${T}/first.json" '[b["count"] for b in d["branches"] if b["name"] == "Checks"]')"
check "a tier without a design page shows no row for it" "(None, None)" "$(value "${T}/first.json" '(d["design"], d["entry"])')"
check "the other pages stand under their own caption, and a page with no sections has none for its own" \
    "['ほかのページ', '新しく足したページ']" "$(value "${T}/first.json" 'd["captions"]')"
check "the crumbs lead to where the page stands, on one line, without its own title" \
    "('Fixture tier›Tab A›Models', 'nowrap')" "$(value "${T}/first.json" '(d["crumbs"], d["crumbLines"])')"
check "the body makes room for the bar alone" "44px" "$(value "${T}/first.json" 'd["padding"]')"
check "no tier below is listed on a tab's page" "False" "$(value "${T}/first.json" '"Below" in d["rows"]')"

probe h ses_tab/plain/f.html > "${T}/folded.json"
check "the sections stand under the caption of this page, without what a closed details keeps off it" \
    "('このページの中', ['Top part', 'Folded'])" "$(value "${T}/folded.json" '(d["captions"][0], d["inPage"])')"
check "a folder under no h3 makes no step in the crumbs" "Fixture tier›Tab A" "$(value "${T}/folded.json" 'd["crumbs"]')"
probe h ses_tab/plain/f.html '#unfold' > "${T}/unfolded.json"
check "opening the details brings its headings in" "['Top part', 'Folded', 'Inside the fold']" "$(value "${T}/unfolded.json" 'd["inPage"]')"

# --- 3: open a folded branch, then load again in the same profile --------------------------------
probe a ses_tab/model/a.html '#click=Checks' > "${T}/clicked.json"
check "a click opens a folded branch" "True" "$(value "${T}/clicked.json" '"Checks" in [b["name"] for b in d["branches"] if b["expanded"] == "true"]')"
probe a ses_tab/model/a.html > "${T}/again.json"
check "a branch the reader opened stays open on the next load" "['Fixture tier', 'Tab A', 'Models', 'Checks']" "$(open_names "${T}/again.json")"

# --- the design page: the tier gets pages/design/ ------------------------------------------------
page design/index.html "Design map" '<h2>Boxes</h2><h2>Flows</h2><a href="detail/box.html">box</a>'
page design/detail/box.html "One box" '<h2>Inside</h2>'
tree='["Fixture tier", "Tab A", "Models", "Checks", "Tab B", "Others"]'
names() { value "$1" 'str([b["name"] for b in d["branches"]]).replace(chr(39), chr(34))'; }
row() { value "$1" '" ".join(str(d["design"][k]) for k in ("label", "href", "top", "here", "sections"))'; }

probe d ses_tab/model/a.html > "${T}/tab.json"
check "a tab page gets the design row at the very top, named after the tab" "Tab A の設計図 design/index.html True False 0" "$(row "${T}/tab.json")"
check "a tab page gets no link in its body" "None" "$(value "${T}/tab.json" 'd["entry"]')"
check "the tree does not list the design folder" "${tree}" "$(names "${T}/tab.json")"

probe e index.html > "${T}/tier.json"
check "the tier's top gets the row, named after the tier" "Fixture tier の設計図 design/index.html True False 0" "$(row "${T}/tier.json")"
check "the tier's top gets the same link after its h1" "design/index.html" "$(value "${T}/tier.json" 'd["entry"]')"
check "the tier's top lists the tiers below" "(True, True)" "$(value "${T}/tier.json" '("下の階層" in d["captions"], "Below" in d["rows"])')"

probe f design/index.html > "${T}/design.json"
check "on the design page the row is the current page and holds its sections" "Fixture tier の設計図 design/index.html True True 2" "$(row "${T}/design.json")"
check "the design page has the tree of the tier, with no design tab" "${tree}" "$(names "${T}/design.json")"
check "the design page has its sections once, and no new pages, pager or crumbs" "(1, [], False, '')" \
    "$(value "${T}/design.json" '(d["sectionLists"], d["fresh"], d["pager"], d["crumbs"])')"

probe g design/detail/box.html > "${T}/detail.json"
check "on a page under design/detail/ the row is the current page" "Fixture tier の設計図 design/index.html True True 1" "$(row "${T}/detail.json")"
check "a page under design/detail/ says where it is" "Fixture tier›設計図" "$(value "${T}/detail.json" 'd["crumbs"]')"

# --- a tier that holds one tab of nearly its own name ---------------------------------------------
python3 -I - "${PAGES}/_toc.json" <<'PY'
import json, sys
listed = json.load(open(sys.argv[1], encoding="utf-8"))
listed["title"] = "Tab A のページ"
listed["tabs"] = listed["tabs"][:1]
json.dump(listed, open(sys.argv[1], "w", encoding="utf-8"))
PY
probe i ses_tab/model/a.html > "${T}/one.json"
check "the tier and its one tab are one step" "(['Tab A', 'Models', 'Checks'], 'Tab A›Models')" \
    "$(value "${T}/one.json" '([b["name"] for b in d["branches"]], d["crumbs"])')"
cp "${T}/tier-list.json" "${PAGES}/_toc.json"

# --- the same 1 and 2 for a tier whose _toc.json is missing --------------------------------------
rm "${PAGES}/_toc.json"
probe b ses_tab/model/a.html > "${T}/nolist.json"
check "without _toc.json the sidebar is still built" "None" "$(value "${T}/nolist.json" 'd.get("error")')"
check "without _toc.json the folders still carry a fold mark" "True" \
    "$(value "${T}/nolist.json" '{"Models", "Checks"} <= {b["name"] for b in d["branches"] if b["twist"]} and "plain" not in str(d["branches"])')"
check "without _toc.json only the folder that holds the current page starts open" \
    "['Models']" "$(value "${T}/nolist.json" '[b["name"] for b in d["branches"] if b["name"] in ("Models", "Checks") and b["expanded"] == "true"]')"

# --- the faces of a tab's top page -----------------------------------------------------------------
cat > "${PAGES}/_toc.json" <<'JSON'
{"title": "Fixture tier", "design": {"purpose": "the purpose on the design page", "answer_count": 4}, "tabs": []}
JSON
cat > "${PAGES}/ses_tab/top.json" <<'JSON'
{"main": "m", "updated": "2027-01-01", "flow_title": "the order of the work", "flow": [{"name": "in"}, {"name": "work", "note": "x"}, {"name": "out", "href": "e.html"}],
 "numbers": [{"label": "pages", "value": "5"}], "waiting": ["answer me"], "done": ["one", {"text": "two", "href": "e.html"}], "open": [], "next": ["three"]}
JSON
probe c ses_tab/index.html > "${T}/top.json"
check "a tab's top page has the three faces and opens on the first" "(['今', '設計図', 'ページ一覧'], ['今'])" "$(value "${T}/top.json" '(d["faces"], d["current"])')"
check "neither the bar nor the lists stand on a tab's top page" "False" "$(value "${T}/top.json" 'd["bar"]')"
check "with no content of its own the first face shows what waits, then next and done, and no empty box" \
    "['あなたの返事を待っている事answer me', '次にやる事three', 'できた事onetwo']" "$(value "${T}/top.json" 'd["boxes"]')"
check "the first face shows the numbers" "['5']" "$(value "${T}/top.json" 'd["numbers"]')"
check "without --link the underline of the row and the frame of what waits take the text colour" "1" \
    "$(value "${T}/top.json" 'len(set(d["colours"]))')"
check "the pages are not on the first face" "False" "$(value "${T}/top.json" '"Model A" in d["visible"]')"
probe c ses_tab/index.html '#tt-design' > "${T}/top-design.json"
check "the address opens the design face: the purpose, and the flow under its own title" \
    "(['設計図'], ['何をする所か', 'the order of the work'], 'the purpose on the design page', ['in', 'work', 'out'], 'design/index.html')" \
    "$(value "${T}/top-design.json" '(d["current"], d["captions"], d["what"], d["flow"], d["design"])')"
probe c ses_tab/index.html '#tt-pages' > "${T}/top-pages.json"
check "the address opens the face of the pages" "(['ページ一覧'], True, [])" "$(value "${T}/top-pages.json" '(d["current"], "Model A" in d["visible"], d["boxes"])')"
page ses_other/index.html "Tab B" '<p id="own">what this tab is for</p><section data-toc-pages><a href="other/x.html">Other X</a></section>'
cp "${PAGES}/ses_tab/top.json" "${PAGES}/ses_other/top.json"
probe c ses_other/index.html > "${T}/own.json"
check "a page with its own content opens on it, with what waits for the reader over it" \
    "(['what this tab is for'], ['あなたの返事を待っている事answer me'])" \
    "$(value "${T}/own.json" '([t for t in d["visible"] if t not in d["faces"] and t != "answer me"], d["boxes"])')"
probe c ses_other/index.html '#tt-design' > "${T}/own-design.json"
check "and shows where it stands on the design face" "2" "$(value "${T}/own-design.json" 'len(d["boxes"])')"
check "the design face goes: the way to the design page, where the tab stands, the flow" "['way', 'standing', 'flow']" \
    "$(value "${T}/own-design.json" 'd["order"]')"
check "the boxes of the flow have one width and hold their names" "(1, 0, False)" "$(value "${T}/own-design.json" '(d["widths"], d["cut"], d["down"])')"
check "the way to the design page counts no answers" "False" "$(value "${T}/own-design.json" '"問いに答え" in d["card"]')"
echo '{"main": "m", "flow_title": "f", "flow": [{"name": "in"}, {"name": "internationalization-and-localization-of-everything"}, {"name": "c"}, {"name": "d"}, {"name": "e"}]}' > "${PAGES}/ses_other/top.json"
page ses_other/index.html "Tab B" '<style>main{max-width:760px}</style><p class="sub">階層: tiers/x</p><p class="sub">a line the tab wrote</p><p>words of the tab</p><section data-toc-pages><h2>Reports</h2><ul><li><a href="other/x.html">Other X</a></li></ul><ul><li><a href="../design/index.html">Design link</a></li></ul></section>'
probe long ses_other/index.html '#tt-design' > "${T}/long.json"
check "a word that does not fit stands the boxes one under another, all of one width" "(True, 1, 0)" \
    "$(value "${T}/long.json" '(d["down"], d["widths"], d["cut"])')"
check "a tab that wrote nothing of how far it is has no part for it" "([], [])" \
    "$(value "${T}/long.json" '([c for c in d["captions"] if c == "今の進み"], d["order"][1:-1])')"
probe lines ses_other/index.html > "${T}/lines.json"
check "only the line with the path of the tier is hidden" "(True, False)" \
    "$(value "${T}/lines.json" '("a line the tab wrote" in d["visible"], "階層: tiers/x" in d["visible"])')"
probe listed ses_other/index.html '#tt-pages' > "${T}/listed.json"
check "a heading of the list other than ページ stays, and the design page is not listed" "(['Reports'], False)" \
    "$(value "${T}/listed.json" '(d["headings"], "Design link" in d["visible"])')"
echo '{"main": "m", "flow_title": "f", "flow": [{"name": "頼みを出す"}, {"name": "係が読む"}, {"name": "比べる"}, {"name": "返すか決める"}, {"name": "終わった後にも見る"}]}' > "${PAGES}/ses_other/top.json"
probe phrases ses_other/index.html '#tt-design' > "${T}/phrases.json"
check "a long name breaks between its phrases, and the boxes stay in one row of one width" "(False, 1, 0, '終わった|後にも|見る')" \
    "$(value "${T}/phrases.json" '(d["down"], d["widths"], d["cut"], d["phrases"][-1])')"
page ses_other/index.html "Tab B" '<section data-toc-pages><h2>ページ</h2><ul><li><a href="../design/index.html">Design link</a></li></ul></section><ul></ul>'
rm "${PAGES}/ses_other/top.json"
probe hollow ses_other/index.html > "${T}/hollow.json"
check "an empty list is not content of the tab's own" "['今の進みはまだ書かれていません']" \
    "$(value "${T}/hollow.json" '[t for t in d["visible"] if t not in d["faces"]]')"
probe nopages ses_other/index.html '#tt-pages' > "${T}/no-pages.json"
check "a tab with no page says so under ページ一覧, without the heading ページ" "([], True)" \
    "$(value "${T}/no-pages.json" '(d["headings"], "このタブの説明のページは、まだありません" in d["visible"])')"
cp "${PAGES}/ses_tab/top.json" "${PAGES}/ses_other/top.json"
page ses_other/index.html "Tab B" '<div id="drawn-by-a-script"></div><section data-toc-pages></section>'
probe drawn ses_other/index.html > "${T}/drawn.json"
check "a place for a script to draw in is content of the tab's own" "1" "$(value "${T}/drawn.json" 'len(d["boxes"])')"
rm "${PAGES}/ses_other/top.json"
page ses_other/index.html "Tab B"
probe empty ses_other/index.html > "${T}/top-empty.json"
check "a tab that wrote nothing says so in one line" "([], ['今の進みはまだ書かれていません'])" \
    "$(value "${T}/top-empty.json" '(d["boxes"], [t for t in d["visible"] if t not in d["faces"]])')"
probe c ses_tab/e.html > "${T}/top-none.json"
check "a page that is not a tab's top has no faces" "None" "$(value "${T}/top-none.json" 'd.get("faces")')"

echo "test-toc-sidebar-fold: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
