"""Tests in a headless Chrome that the contents drawer (pages/_common/toc-sidebar.js) keeps readable colors
when a page defines only some of the color variables. Called by test-toc-sidebar-colors.sh.

Each fixture page loads the drawer, and a probe script writes the contrast ratios of the drawer's text, muted text and
marked row against its background into the page, which `--dump-dom` prints. The ratios must stay at or above
MIN_CONTRAST for pages that define only --fg (dark or light), the full set the template gives, and no variable at all.
"""
import functools
import html
import http.server
import json
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import threading

MIN_CONTRAST = 4.5
CHROME_WAIT_SECONDS = 60
VIRTUAL_TIME_MS = 8000
COMPONENT = pathlib.Path(__file__).resolve().parents[2] / "pages" / "_common" / "toc-sidebar.js"
CHROME_CANDIDATES = ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "google-chrome",
                     "google-chrome-stable", "chromium", "chromium-browser"]

PROBE = """
(function () {
  function rgb(color) {
    var c = document.createElement("canvas").getContext("2d");
    c.fillStyle = "#000"; c.fillStyle = color; c.fillRect(0, 0, 1, 1);
    return c.getImageData(0, 0, 1, 1).data;
  }
  function luminance(d) {
    var l = [0, 1, 2].map(function (i) { var v = d[i] / 255; return v <= .03928 ? v / 12.92 : Math.pow((v + .055) / 1.055, 2.4); });
    return .2126 * l[0] + .7152 * l[1] + .0722 * l[2];
  }
  function ratio(a, b) { var x = luminance(rgb(a)), y = luminance(rgb(b)); return (Math.max(x, y) + .05) / (Math.min(x, y) + .05); }
  function probe() {
    var side = document.querySelector(".tsb-left");
    if (!side) { return setTimeout(probe, 100); }
    var mark = document.createElement("a"); mark.className = "on"; mark.textContent = "x"; side.appendChild(mark);
    var count = document.createElement("span"); count.className = "tsb-count"; count.textContent = "2"; side.appendChild(count);
    var bg = getComputedStyle(side).backgroundColor, fg = getComputedStyle(side).color;
    var out = document.createElement("pre"); out.id = "probe-result";
    out.textContent = JSON.stringify({
      text: ratio(fg, bg), muted: ratio(getComputedStyle(count).color, bg),
      marked: ratio(getComputedStyle(mark).color, getComputedStyle(mark).backgroundColor), bg: bg });
    document.body.appendChild(out);
  }
  probe();
})();
"""

TOC = {"title": "Fixture", "tabs": [{"folder": "ses_tab", "title": "Tab A", "top": "ses_tab/index.html",
                                     "pages": [{"path": "ses_tab/m/a.html", "title": "Model A"}]}]}
TEMPLATE_VARIABLES = "--bg:#0d1117;--fg:#e6edf3;--muted:#8d96a0;--line:#30363d;--link:#58a6ff"
FIXTURES = {
    "dark_fg_only": "--fg:#e6edf3",
    "dark_fg_and_muted": "--fg:#e6edf3;--muted:#8d96a0",
    "light_fg_only": "--fg:#1f2328",
    "template_dark": TEMPLATE_VARIABLES,
    "template_light": "--bg:#ffffff;--fg:#1f2328;--muted:#656d76;--line:#d0d7de;--link:#0969da",
    "no_variables": "--unused:0",
}


class _QuietHandler(http.server.SimpleHTTPRequestHandler):
    """Serves the fixture without writing a line per request."""

    def log_message(self, format: str, *args: object) -> None:
        pass


def find_chrome() -> str | None:
    return next((c for c in CHROME_CANDIDATES if pathlib.Path(c).is_file() or shutil.which(c)), None)


def write_fixture(root: pathlib.Path) -> None:
    pages = root / "pages"
    (pages / "_common").mkdir(parents=True)
    (pages / "ses_tab" / "m").mkdir(parents=True)
    shutil.copy(COMPONENT, pages / "_common" / "toc-sidebar.js")
    (pages / "_common" / "probe.js").write_text(PROBE, encoding="utf-8")
    (pages / "_toc.json").write_text(json.dumps(TOC), encoding="utf-8")
    (pages / "ses_tab" / "m" / "a.html").write_text("<html><meta charset=utf-8><body>a</body></html>", encoding="utf-8")
    for name, variables in FIXTURES.items():
        (pages / "ses_tab" / f"{name}.html").write_text(
            f'<!doctype html><meta charset="utf-8"><style>:root{{{variables}}}body{{background:var(--bg,#0d1117);color:var(--fg,CanvasText)}}</style>'
            '<body><h1>fixture</h1><script src="../_common/toc-sidebar.js" defer></script>'
            '<script src="../_common/probe.js" defer></script></body>', encoding="utf-8")


def probe(chrome: str, profile: pathlib.Path, url: str) -> dict:
    command = [chrome, "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
               f"--user-data-dir={profile}", "--window-size=1280,900", f"--virtual-time-budget={VIRTUAL_TIME_MS}",
               "--dump-dom", url]
    done = subprocess.run(command, capture_output=True, text=True, timeout=CHROME_WAIT_SECONDS, check=False)
    found = re.search(r'<pre id="probe-result">(.*?)</pre>', done.stdout, re.S)
    return json.loads(html.unescape(found.group(1))) if found else {"error": "no probe result"}


def main() -> int:
    chrome = find_chrome()
    if chrome is None:
        print("test-toc-sidebar-colors: skipped (no Chrome found)")
        return 0
    failures = 0
    with tempfile.TemporaryDirectory() as temp:
        root = pathlib.Path(temp)
        write_fixture(root / "web")
        handler = functools.partial(_QuietHandler, directory=str(root / "web"))
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            for name in FIXTURES:
                url = f"http://127.0.0.1:{server.server_address[1]}/pages/ses_tab/{name}.html"
                result = probe(chrome, root / f"profile-{name}", url)
                ratios = {key: result.get(key) for key in ("text", "muted", "marked")}
                low = [key for key, value in ratios.items() if not isinstance(value, (int, float)) or value < MIN_CONTRAST]
                print(f"{'FAIL' if low else 'ok  '} {name}: {ratios} bg={result.get('bg')}")
                failures += bool(low)
            server.shutdown()
    print(f"test-toc-sidebar-colors: {len(FIXTURES) - failures} passed, {failures} failed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
