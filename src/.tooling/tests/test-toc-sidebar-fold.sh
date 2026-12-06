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
cat > "${PAGES}/_common/probe.js" <<'JS'
/* Writes what the sidebar built into the page: its branches (name, fold mark, open or folded) and the new-page list. */
(function () {
  var TRIES = 60;
  var WAIT_MS = 100;
  function collect() {
    var nav = document.querySelector(".tsb-left");
    var branches = [].map.call(nav.querySelectorAll(".tsb-branch"), function (node) {
      var head = node.querySelector(":scope > .tsb-head");
      var button = head.querySelector("button");
      var name = head.querySelector(".tsb-caption") || head.querySelector("a");
      return { name: name ? name.textContent.trim() : "", twist: !!(button && button.querySelector(".tsb-twist")),
               expanded: button ? button.getAttribute("aria-expanded") : null };
    });
    var fresh = nav.querySelector(".tsb-new");
    var firstBranch = nav.querySelector(".tsb-branch");
    return {
      branches: branches,
      fresh: fresh ? [].map.call(fresh.querySelectorAll("a"), function (a) { return a.firstChild.textContent.trim(); }) : [],
      freshBeforeTree: !!(fresh && firstBranch && (fresh.compareDocumentPosition(firstBranch) & Node.DOCUMENT_POSITION_FOLLOWING))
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
    if (!document.querySelector(".tsb-left .tsb-branch") && tries < TRIES) { return; }
    clearInterval(timer);
    if (!document.querySelector(".tsb-left")) { write({ error: "no sidebar" }); return; }
    var click = /click=(.+)/.exec(decodeURIComponent(location.hash));
    if (click) { clickBranch(click[1]); }
    write(collect());
  }, WAIT_MS);
})();
JS

# a page: <path under the tier> <title> <body>; it loads the sidebar and the probe by the path from its own folder
page() {
    local path="${PAGES}/$1" up=""
    mkdir -p "$(dirname "${path}")"
    local depth
    depth="$(printf '%s' "$1" | awk -F/ '{print NF - 1}')"
    for _ in $(seq 1 "${depth}"); do up="${up}../"; done
    printf '<html><head><title>%s</title></head><body>\n<main><h1>%s</h1>%s</main>\n<script src="%s_common/toc-sidebar.js" defer></script>\n<script src="%s_common/probe.js" defer></script>\n</body></html>\n' \
        "$2" "$2" "${3:-}" "${up}" "${up}" > "${path}"
}

page index.html "Fixture tier"
page ses_tab/index.html "Tab A" '<section data-toc-pages>
<a href="model/a.html" data-added="2026-12-01">Model A</a>
<a href="model/b.html" data-added="2026-12-02">Model B</a>
<a href="verify/c.html" data-added="2026-12-03">Verify C</a>
<a href="verify/d.html" data-added="2026-12-04">Verify D</a>
<a href="e.html">Top E</a></section>'
page ses_tab/model/a.html "Model A"
page ses_tab/model/b.html "Model B"
page ses_tab/verify/c.html "Verify C"
page ses_tab/verify/d.html "Verify D"
page ses_tab/e.html "Top E"
page ses_other/index.html "Tab B" '<section data-toc-pages><a href="other/x.html">Other X</a><a href="other/y.html">Other Y</a></section>'
page ses_other/other/x.html "Other X"
page ses_other/other/y.html "Other Y"
cat > "${PAGES}/_toc.json" <<'JSON'
{"title": "Fixture tier", "tabs": [
 {"folder": "ses_tab", "title": "Tab A", "top": "ses_tab/index.html", "pages": [
  {"path": "ses_tab/model/a.html", "title": "Model A"}, {"path": "ses_tab/model/b.html", "title": "Model B"},
  {"path": "ses_tab/verify/c.html", "title": "Verify C"}, {"path": "ses_tab/verify/d.html", "title": "Verify D"},
  {"path": "ses_tab/e.html", "title": "Top E"}]},
 {"folder": "ses_other", "title": "Tab B", "top": "ses_other/index.html", "pages": [
  {"path": "ses_other/other/x.html", "title": "Other X"}, {"path": "ses_other/other/y.html", "title": "Other Y"}]}]}
JSON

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
check "the branches are the tier, both tabs and the three folders" \
    "['Fixture tier', 'Tab A', 'model', 'verify', 'Tab B', 'other']" "$(value "${T}/first.json" '[b["name"] for b in d["branches"]]')"
check "only the branches that hold the current page start open" \
    "['Fixture tier', 'Tab A', 'model']" "$(open_names "${T}/first.json")"
check "the other tab and the other folders start folded" "['verify', 'Tab B', 'other']" "$(folded_names "${T}/first.json")"
check "the newest three dated pages are listed, newest first" "['Verify D', 'Verify C', 'Model B']" "$(value "${T}/first.json" 'd["fresh"]')"
check "the new pages come above the tree" "True" "$(value "${T}/first.json" 'd["freshBeforeTree"]')"

# --- 3: open a folded branch, then load again in the same profile --------------------------------
probe a ses_tab/model/a.html '#click=verify' > "${T}/clicked.json"
check "a click opens a folded branch" "True" "$(value "${T}/clicked.json" '"verify" in [b["name"] for b in d["branches"] if b["expanded"] == "true"]')"
probe a ses_tab/model/a.html > "${T}/again.json"
check "a branch the reader opened stays open on the next load" "['Fixture tier', 'Tab A', 'model', 'verify']" "$(open_names "${T}/again.json")"

# --- the same 1 and 2 for a tier whose _toc.json is missing --------------------------------------
rm "${PAGES}/_toc.json"
probe b ses_tab/model/a.html > "${T}/nolist.json"
check "without _toc.json the sidebar is still built" "None" "$(value "${T}/nolist.json" 'd.get("error")')"
check "without _toc.json the folders still carry a fold mark" "True" \
    "$(value "${T}/nolist.json" '{"model", "verify"} <= {b["name"] for b in d["branches"] if b["twist"]}')"
check "without _toc.json only the folder that holds the current page starts open" \
    "['model']" "$(value "${T}/nolist.json" '[b["name"] for b in d["branches"] if b["name"] in ("model", "verify") and b["expanded"] == "true"]')"

[ "${fail}" -eq 0 ] || true
echo "test-toc-sidebar-fold: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
