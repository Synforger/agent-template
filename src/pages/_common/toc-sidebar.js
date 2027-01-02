/*
 * 説明のページを、API の説明書 (Sphinx) のような 3 段の形にする。ページは `</body>` の前に、この file を読む
 * `<script src="../_common/toc-sidebar.js" defer></script>` を 1 行置くだけ (根の階層のタブの folder のページの場合)。
 * 真値はエージェントの根の pages/_common/ のこの 1 本で、各階層へは写さず、ページが根のこの file を相対 path で直に読む
 * (その 1 行は .claude/skills/explainer-pages/scripts/install_toc.py が足す)。
 *   上のバー: 左の開け閉め (☰)・「ページ › 今の節」・右の開け閉め。下へ読み進む間は隠れ、上へ戻すと出る
 *   The head of a page: the way to it, "tier › tab › folder", on one line that is cut at its end. The page's own title is
 *       not part of it (it stands in the bar and the heading).
 *   左: 今のページの節を「このページの中」に、階層のページの木「階層 → タブ → (folder) → ページ」を「ほかのページ」に分けて出す。
 *       木の出どころは階層の `pages/_toc.json`
 *       (.claude/skills/explainer-pages/scripts/install_toc.py が書く)。タブの名前はタブのトップの題、ページの名前はページの題。
 *       1 つのタブの中で同じ folder のページが FOLDER_FOLD_MIN 本以上あれば、その folder を段にする。The step is named by
 *       the h3 over the first link into the folder inside `data-toc-pages`; folders under one name are one step, and a
 *       folder under no h3 makes no step.
 *       A tier that holds one tab of nearly its own name (the same without "のページ" and "の階層") is one step with it.
 *       枝は畳んで出し、横に中のページの数を添える。今のタブと今のページを持つ枝は開く。
 *       人が開け閉めした枝は、階層ごとに localStorage に覚える (今のページを持つ枝は覚えより優先して開く)。
 *       `_toc.json` は git に載せない生成物で、読めない時は、タブのトップへの行と、タブのトップページ index.html の
 *       リンクを同じ folder の段で並べる (名前はリンクの文)
 *       トップの中に `data-toc-pages` の付いた要素が在れば、その中のリンクだけを読む (無ければ main の中の全部)
 *       On the top page of a tier the tiers directly below are listed too.
 *   新しく足したページ: トップページのリンクに `data-added="YYYY-MM-DD"` (時刻まで書いてもよい) が在れば、新しい順に
 *       NEW_PAGE_COUNT 件を左の一覧の枝より上に出す。同じ日は一覧の順。トップページに `data-toc-new` の付いた要素が在れば、そこにも出す。
 *       出したページも木の中に残る。日付の無いリンクは新しい物に数えない
 *   右: このページの中の節 (h2・h3)。今読んでいる節に印。幅 RIGHT_MIN_PX 以上で出す
 *       Neither side lists a heading that a closed <details> keeps off the page; opening it brings it in.
 *   下: 前のページ・次のページ (タブの中のページだけ、タブのトップページの並び順)
 * The design page: when the tier has `pages/design/index.html`, one row leading to it sits at the very top of the left
 * list, named after the tab (after the tier where the page has no tab), and the tier's top `pages/index.html` gets the same link after its h1. The pages under `pages/design/` are not a
 * tab: that row is their current page, and they have no new-page list and no previous and next.
 * The top page of a tab has neither the bar nor the lists: tab-top.js, which this file loads there, gives it a row of faces.
 * タブのトップは、ページ自身の URL から決める。ページの URL の最後の `/pages/` の次の 1 段をタブの folder とし、
 * ページがその下に在れば、枝の folder の中 (`<タブ>/model/x.html` など) でも `<タブ>/index.html` がトップで、
 * 枝の中のページもタブの中として前と次に並ぶ。この file の置き場には依らない。`/pages/` の下に無いページと、
 * `pages/` 直下のページは、ページの隣の index.html をトップにする。
 * 狭い画面では左が引き出しになり、右は左の今のページの下に入る。開け閉めは localStorage に覚える (使えない時は毎回開いた形)。
 * 閉じた <details> の中の見出しへ移る時は、その <details> を開く。
 * 見出しの id が無い物には `toc-<番号>` を振る。色はページの --bg・--fg・--line・--link・--card・--muted を使う。
 */
(function () {
  "use strict";

  /** 左を横に固定で出す画面の幅の下限 [px] (= これより狭い時は引き出し) */
  var WIDE_MIN_PX = 1200;
  /** 右の「このページの中」を出す画面の幅の下限 [px] */
  var RIGHT_MIN_PX = 1500;
  var LEFT_WIDTH_PX = 280;
  var RIGHT_WIDTH_PX = 240;
  var BAR_HEIGHT_PX = 44;
  /** 画面の上 (バーの下) からこの距離までに頭が来た見出しを「今読んでいる節」とする [px] */
  var ACTIVE_OFFSET_PX = BAR_HEIGHT_PX + 56;
  var STORE_LEFT = "toc-sidebar:left";
  var STORE_RIGHT = "toc-sidebar:right";
  /** a move of the page shorter than this does not hide or bring back the bar [px] */
  var TURN_PX = 12;
  /** 枝の開け閉めを覚える鍵の頭 (後ろに階層の pages/ の URL を付ける。pages/ の外のページはトップの URL) */
  var STORE_BRANCHES = "toc-sidebar:branches:";
  /** 「新しく足したページ」に出す数の上限 */
  var NEW_PAGE_COUNT = 3;
  /** タブの中で、同じ folder のページがこの数以上なら folder を段にする */
  var FOLDER_FOLD_MIN = 2;
  /** リンクに付ける、ページを足した日の属性 */
  var ADDED_ATTRIBUTE = "data-added";
  /** a page added longer ago than this is not a new one [days] */
  var NEW_DAYS = 14;
  var ADDED_PATTERN = /^\d{4}-\d{2}-\d{2}/;
  /** トップページの中で、新しく足したページを出す要素の印 */
  var NEW_MARK = "data-toc-new";
  var INDEX_PAGE = "index.html";
  /** the tier's fixed place for the design page, not a tab's folder (DESIGN_FOLDER of .tooling/startup/pages_orphans.py) */
  var DESIGN_FOLDER = "design";
  var DESIGN_LABEL = "設計図";
  var IN_PAGE_LABEL = "このページの中";
  var OTHERS_LABEL = "ほかのページ";
  var BELOW_LABEL = "下の階層";
  /** what a tier or a tab is often called after its name */
  var NAME_TAIL = /\s*の\s*(ページ|階層)$/;
  /** the head of a tab's top page (what it is for, its state now, the way to the design page), next to this file */
  var TOP_HEAD_FILE = "tab-top.js";
  /** the URL of this file, read while the script itself runs (it is empty later) */
  var SELF_URL = document.currentScript ? document.currentScript.src : "";
  /** 階層の pages/ の直下の、ページの一覧の file */
  var LIST_FILE = "_toc.json";
  /** ページの URL の中で、階層の説明のページの置き場を指す段。この次の 1 段がタブの folder */
  var PAGES_FOLDER = "/pages/";
  /** トップページの中で、左の一覧の元にする範囲の印 (本文の文中のリンクを一覧から外すため) */
  var PAGES_MARK = "data-toc-pages";

  var CSS = [
    "body.tsb{padding-top:" + BAR_HEIGHT_PX + "px!important;}",
    "h2[id],h3[id],h4[id]{scroll-margin-top:" + (BAR_HEIGHT_PX + 12) + "px;}",
    /* 字・背景・薄い字・強調の地は 1 つの組。ページが --fg だけを持つ時は、背景を --fg の明るさの反対側 (暗い字なら明るく、明るい字なら暗く) から取り、白に落とさない */
    ".tsb-bar,.tsb-side{--tsb-fg:var(--fg,CanvasText);--tsb-bg:var(--card,var(--bg,oklch(from var(--tsb-fg) clamp(.12, calc((.62 - l) * 100), .97) 0 0)));",
    "--tsb-muted:var(--muted,color-mix(in srgb,var(--tsb-fg) 70%,var(--tsb-bg)));--tsb-mark:color-mix(in srgb,var(--tsb-fg) 14%,var(--tsb-bg));}",
    ".tsb-bar{position:fixed;top:0;left:0;right:0;height:" + BAR_HEIGHT_PX + "px;z-index:60;display:flex;align-items:center;gap:8px;padding:0 10px;",
    "background:var(--tsb-bg);color:var(--tsb-fg);border-bottom:1px solid var(--line,GrayText);font:14px/1.4 system-ui,sans-serif;box-sizing:border-box;}",
    // read downwards the bar is out of the way, and a turn back up brings it again
    ".tsb-bar,.tsb-side{transition:transform .2s,top .2s;} body.tsb-reading:not(.tsb-drawer) .tsb-bar{transform:translateY(-100%);} body.tsb-reading:not(.tsb-drawer) .tsb-side{top:0;}",
    ".tsb-bar button{flex:none;font:inherit;background:none;border:1px solid var(--line,GrayText);color:inherit;border-radius:6px;padding:4px 10px;cursor:pointer;}",
    ".tsb-bar button[aria-pressed=true]{background:var(--tsb-mark);font-weight:600;}",
    ".tsb-where{flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}",
    ".tsb-where b{font-weight:700;} .tsb-where span{color:var(--tsb-muted);}",
    ".tsb-crumbs{margin:8px 0 14px;max-width:100%;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font:13px/1.6 system-ui,sans-serif;color:var(--muted,GrayText);}",
    ".tsb-crumbs a{color:var(--link,LinkText);text-decoration:none;} .tsb-crumbs a:hover{text-decoration:underline;}",
    ".tsb-crumbs .tsb-sep{margin:0 6px;}",
    ".tsb-side{position:fixed;top:" + BAR_HEIGHT_PX + "px;bottom:0;overflow-y:auto;z-index:55;box-sizing:border-box;padding:12px 10px 48px;",
    "background:var(--tsb-bg);color:var(--tsb-fg);font:14px/1.5 system-ui,sans-serif;}",
    ".tsb-left{left:0;width:" + LEFT_WIDTH_PX + "px;border-right:1px solid var(--line,GrayText);}",
    ".tsb-right{right:0;width:" + RIGHT_WIDTH_PX + "px;border-left:1px solid var(--line,GrayText);display:none;}",
    ".tsb-side h6{margin:14px 8px 4px;font-size:12px;font-weight:700;color:var(--tsb-muted);letter-spacing:.02em;}",
    ".tsb-side ol{list-style:none;margin:0;padding:0;} .tsb-side li{margin:0;}",
    ".tsb-side a{display:block;padding:3px 8px;border-radius:5px;border-left:3px solid transparent;color:var(--tsb-fg);text-decoration:none;}",
    ".tsb-side a:hover{background:var(--tsb-mark);}",
    ".tsb-side a.tsb-here{font-weight:700;background:var(--tsb-mark);}",
    ".tsb-side a.tsb-out::after{content:' ↗';color:var(--tsb-muted);}",
    ".tsb-design{margin:0 0 8px;} .tsb-design>ol>li>a{font-weight:700;}",
    ".tsb-design-entry{margin:0 0 12px;} .tsb-design-entry a{color:var(--link,LinkText);font-weight:600;}",
    ".tsb-new{margin:10px 0 12px;padding-bottom:8px;border-bottom:1px solid var(--line,GrayText);} .tsb-new h6{margin-top:0;}",
    ".tsb-new small{margin-left:6px;color:var(--tsb-muted);font-size:11.5px;font-weight:400;}",
    ".tsb-branch{margin:2px 0;} .tsb-head{display:flex;align-items:center;gap:2px;}",
    ".tsb-side button{display:flex;align-items:center;gap:4px;font:inherit;color:inherit;background:none;border:0;border-radius:5px;padding:3px 4px;cursor:pointer;text-align:left;}",
    ".tsb-side button:hover{background:var(--tsb-mark);}",
    ".tsb-toggle{flex:1;min-width:0;}",
    ".tsb-twist{flex:none;display:inline-block;width:14px;text-align:center;color:var(--tsb-muted);transition:transform .15s;}",
    "[aria-expanded=true] .tsb-twist{transform:rotate(90deg);}",
    ".tsb-caption{font-weight:700;}",
    // 入口のある枝の名前は、入口の無い枝の名前と同じ位置から始める (開け閉めの印の幅 18px + 間 2px + 2px)
    ".tsb-head a{flex:1;min-width:0;font-weight:700;padding-left:2px;border-left:0;}",
    ".tsb-head button:not(.tsb-toggle){padding-right:0;} .tsb-spacer{flex:none;width:18px;}",
    ".tsb-count{flex:none;margin-left:auto;padding:0 6px;font-size:11.5px;color:var(--tsb-muted);border:1px solid var(--line,GrayText);border-radius:999px;}",
    ".tsb-inside{margin-left:10px;padding-left:6px;border-left:1px solid var(--line,GrayText);}",
    ".tsb-local{margin:2px 0 6px 10px;border-left:1px solid var(--line,GrayText);}",
    ".tsb-local a{font-size:13px;color:var(--tsb-muted);}",
    ".tsb-local .tsb-h3 a{padding-left:20px;font-size:12.5px;}",
    ".tsb-side a.on{border-left-color:var(--link,LinkText);color:var(--tsb-fg);font-weight:700;background:var(--tsb-mark);}",
    ".tsb-side a.in{color:var(--tsb-fg);font-weight:600;}",
    ".tsb-backdrop{position:fixed;inset:0;z-index:54;background:rgba(0,0,0,.35);display:none;}",
    ".tsb-pager{display:flex;justify-content:space-between;gap:12px;margin:48px 0 0;padding-top:12px;border-top:1px solid var(--line,GrayText);font-size:15px;}",
    ".tsb-pager a{display:block;max-width:48%;text-decoration:none;} .tsb-pager small{display:block;color:var(--muted,GrayText);}",
    ".tsb-pager .tsb-next{margin-left:auto;text-align:right;}",
    "@media (min-width:" + WIDE_MIN_PX + "px){body.tsb.tsb-left-on{padding-left:" + (LEFT_WIDTH_PX + 16) + "px!important;}",
    "body.tsb:not(.tsb-left-on) .tsb-left{display:none;} .tsb-backdrop{display:none!important;}}",
    "@media (max-width:" + (WIDE_MIN_PX - 1) + "px){.tsb-left{width:min(86vw,340px);transform:translateX(-102%);transition:transform .2s;}",
    "body.tsb-drawer .tsb-left{transform:none;box-shadow:0 0 24px rgba(0,0,0,.35);} body.tsb-drawer .tsb-backdrop{display:block;} .tsb-right-toggle{display:none;}}",
    "@media (min-width:" + RIGHT_MIN_PX + "px){body.tsb.tsb-right-on{padding-right:" + (RIGHT_WIDTH_PX + 16) + "px!important;}",
    "body.tsb-right-on .tsb-right{display:block;} body.tsb-right-on .tsb-left .tsb-inpage{display:none;}}",
    "@media (max-width:" + (RIGHT_MIN_PX - 1) + "px){.tsb-right-toggle{display:none;}}"
  ].join("");

  /** localStorage から開け閉めを読む (= 読めなければ既定の「開く」)。 */
  function loadOpen(key) {
    try { return window.localStorage.getItem(key) !== "closed"; } catch (error) { return true; }
  }

  /** 開け閉めを localStorage に書く (= 書けなければ何もしない)。 */
  function saveOpen(key, isOpen) {
    try { window.localStorage.setItem(key, isOpen ? "open" : "closed"); } catch (error) { /* 覚えられないだけで、画面は動く */ }
  }

  /** localStorage から枝の開け閉め {枝の道: 開いているか} を読む (= 読めなければ空)。 */
  function loadBranches(key) {
    try { return JSON.parse(window.localStorage.getItem(key)) || {}; } catch (error) { return {}; }
  }

  /** 枝の開け閉めを localStorage に書く (= 書けなければ何もしない)。 */
  function saveBranches(key, states) {
    try { window.localStorage.setItem(key, JSON.stringify(states)); } catch (error) { /* 覚えられないだけで、画面は動く */ }
  }

  function text(node) {
    return node.textContent.replace(/\s+/g, " ").trim();
  }

  function element(tag, className, content) {
    var node = document.createElement(tag);
    if (className) { node.className = className; }
    if (content !== undefined) { node.textContent = content; }
    return node;
  }

  /** href の、ページの file の部分 (= # と ? を外した物) を、今のページから見た絶対の URL にする。 */
  function pageUrl(href, base) {
    var url = new URL(href, base);
    url.hash = "";
    url.search = "";
    return url.href;
  }

  /** ページのタブのトップ {url, isTab}。isTab は、ページが `/pages/<タブ>/` の下に在り、枝の folder も
   *  タブの中に数える時に真。`/pages/` の下に無いページと `pages/` 直下のページは、隣の index.html で isTab は偽。 */
  function topPage(here) {
    var at = here.lastIndexOf(PAGES_FOLDER);
    if (at >= 0) {
      var pagesRoot = here.slice(0, at + PAGES_FOLDER.length);
      var inside = here.slice(pagesRoot.length).split("/");
      if (inside.length > 1) { return { url: pagesRoot + inside[0] + "/" + INDEX_PAGE, isTab: true }; }
    }
    return { url: pageUrl(INDEX_PAGE, here), isTab: false };
  }

  /** 目次に載せる見出しを集め、id の無い物に id を振って返す。 */
  function collectHeadings() {
    var root = document.querySelector("main") || document.body;
    var headings = Array.prototype.slice.call(root.querySelectorAll("h2, h3"));
    headings.forEach(function (heading, index) {
      if (!heading.id) { heading.id = "toc-" + (index + 1); }
    });
    return { root: root, headings: headings };
  }

  /** 見出しの並びから、h2 の下に h3 を並べた節の目次 (ol) と、見出しごとのリンク・親のリンクを作る。 */
  function localList(headings) {
    var list = element("ol");
    var links = [];
    var parents = [];
    var parent = null;
    headings.forEach(function (heading) {
      var item = element("li");
      var link = element("a", "", text(heading));
      link.href = "#" + heading.id;
      item.appendChild(link);
      if (heading.tagName === "H3" && parent) {
        item.className = "tsb-h3";
        list.appendChild(item);
        parents.push(parent);
      } else {
        list.appendChild(item);
        parent = link;
        parents.push(null);
      }
      links.push(link);
    });
    return { list: list, links: links, parents: parents };
  }

  /** タブのトップページの文書から、ページのリンク [{href, title, inTab, added, heading}] をトップに書いた順で読む (同じ行き先は 1 つ)。
   *  inTab は、トップの folder の下のページか (nested が偽なら直下だけ)。added はページを足した日で、無ければ空。
   *  heading is the h3 over the link inside the marked element, and empty under no h3. */
  function readLinks(indexDocument, indexUrl, nested) {
    var root = indexDocument.querySelector("main") || indexDocument.body;
    var selector = "a[href]";
    if (indexDocument.querySelector("[" + PAGES_MARK + "]")) {
      root = indexDocument;
      selector = "[" + PAGES_MARK + "] :is(h2, h3, a[href])";
    }
    var folder = indexUrl.replace(/[^/]*$/, "");
    var pages = [];
    var seen = {};
    var added = {};
    var heading = "";
    root.querySelectorAll(selector).forEach(function (node) {
      // 新しく足したページを出す要素の中は、この部品が書き込む物なので読まない
      if (node.closest("[" + NEW_MARK + "]")) { return; }
      if (node.tagName !== "A") {
        heading = node.tagName === "H3" ? text(node) : "";
        return;
      }
      var href = node.getAttribute("href");
      if (!/\.html?(#|$|\?)/.test(href) || /^[a-z]+:/i.test(href)) { return; }
      var absolute = pageUrl(href, indexUrl);
      // リンクに足した日が在れば、行き先ごとに一番新しい値を覚える
      var date = node.getAttribute(ADDED_ATTRIBUTE) || "";
      if (ADDED_PATTERN.test(date) && !(added[absolute] >= date)) { added[absolute] = date; }
      if (seen[absolute]) { return; }
      seen[absolute] = true;
      var inTab = absolute.indexOf(folder) === 0 && (nested || absolute.slice(folder.length).indexOf("/") === -1);
      pages.push({ href: absolute, title: text(node), inTab: inTab, heading: heading });
    });
    pages.forEach(function (page) { page.added = added[page.href] || ""; });
    return pages;
  }

  /** NEW_DAYS 日以内に足したページを日付の新しい順に NEW_PAGE_COUNT 件まで返す。同じ日なら、トップページに書いた順。 */
  function newestPages(pages) {
    var oldest = new Date(Date.now() - NEW_DAYS * 24 * 3600 * 1000).toISOString().slice(0, 10);
    var dated = pages.filter(function (page) { return page.added && page.added.slice(0, 10) >= oldest; });
    return dated.map(function (page, order) { return { page: page, order: order }; }).sort(function (a, b) {
      var first = a.page.added.slice(0, 10);
      var second = b.page.added.slice(0, 10);
      if (first !== second) { return first < second ? 1 : -1; }
      return a.order - b.order;
    }).slice(0, NEW_PAGE_COUNT).map(function (entry) { return entry.page; });
  }

  /** URL の道の 1 段を、読める名前にする (= 戻せない時はそのまま)。 */
  function readableName(segment) {
    try { return decodeURIComponent(segment); } catch (error) { return segment; }
  }

  /** URL を比べる形にする (= 道の段の書き方の違い (%xx か生の字か) を越えて、同じ物を同じ文字列にする)。 */
  function comparable(url) {
    return url.split("/").map(readableName).join("/");
  }

  /** 2 つの URL が同じページを指すか。 */
  function isSamePage(a, b) {
    return comparable(a) === comparable(b);
  }

  /** url が folder の URL (末尾は /) の下か。 */
  function isUnder(url, folderUrl) {
    return comparable(url).indexOf(comparable(folderUrl)) === 0;
  }

  /** The folder directly under the tab's folder that holds the page, as it reads; "" for a page in none. */
  function folderOf(page, tabUrl) {
    if (!page.inTab) { return ""; }
    var rest = page.href.slice(tabUrl.length).split("/");
    return rest.length > 1 ? readableName(rest[0]) : "";
  }

  /** The name of each folder from the links of the tab's top page: the h3 over the first link into it. */
  function folderCaptions(pages, tabUrl) {
    var captions = Object.create(null);
    pages.forEach(function (page) {
      var folder = folderOf(page, tabUrl);
      if (folder && captions[folder] === undefined) { captions[folder] = page.heading; }
    });
    return captions;
  }

  /** タブのページの並びを、木の行 [{page} か {branch}] にする。folder はタブの folder (tabUrl) の直下の 1 段で数え、
   *  captions の名前が同じ folder は 1 つの枝にする。FOLDER_FOLD_MIN 本以上ある名前だけを枝にして、その最初のページの
   *  位置に置く。keyHead は枝の覚えの鍵の頭。 */
  function folderItems(pages, tabUrl, keyHead, captions) {
    function nameOf(page) { return captions[folderOf(page, tabUrl)] || ""; }
    var counts = Object.create(null);
    pages.forEach(function (page) {
      var name = nameOf(page);
      if (name) { counts[name] = (counts[name] || 0) + 1; }
    });
    var branches = Object.create(null);
    var items = [];
    pages.forEach(function (page) {
      var name = nameOf(page);
      if (!name || counts[name] < FOLDER_FOLD_MIN) {
        items.push({ page: page });
        return;
      }
      if (!branches[name]) {
        branches[name] = { caption: name, key: keyHead + name, href: "", folderUrls: [], items: [] };
        items.push({ branch: branches[name] });
      }
      var folderUrl = tabUrl + encodeURIComponent(folderOf(page, tabUrl)) + "/";
      if (branches[name].folderUrls.indexOf(folderUrl) === -1) { branches[name].folderUrls.push(folderUrl); }
      branches[name].items.push({ page: page });
    });
    return items;
  }

  /** 一覧の中の path (pages/ からの相対) を URL にする。 */
  function listedUrl(pagesUrl, path) {
    return pagesUrl + path.split("/").map(encodeURIComponent).join("/");
  }

  /** 階層の一覧 (_toc.json の中身) を、階層の枝にする。枝は {caption, key, href, folderUrls, items}。 */
  function tierBranch(list, pagesUrl) {
    var tabs = list.tabs.map(function (tab) {
      var tabUrl = listedUrl(pagesUrl, tab.folder) + "/";
      var pages = tab.pages.map(function (page) {
        return { href: listedUrl(pagesUrl, page.path), title: page.title, inTab: true };
      });
      return { branch: { caption: tab.title, key: tab.folder, href: tab.top ? listedUrl(pagesUrl, tab.top) : "",
                         folderUrls: [tabUrl], items: folderItems(pages, tabUrl, tab.folder + "/", tab.folders || {}) } };
    });
    var tier = { caption: list.title, key: "", href: pagesUrl + INDEX_PAGE, folderUrls: [pagesUrl], items: tabs };
    // the top of a tier with one tab of nearly its own name only sends the reader on: the step leads to the tab itself
    var only = tabs.length === 1 ? tabs[0].branch : null;
    if (only && plainName(only.caption) === plainName(list.title)) {
      tier.caption = only.caption;
      tier.href = only.href || tier.href;
      tier.items = only.items;
    }
    return tier;
  }

  /** The name without the words that only say it is a page or a tier. */
  function plainName(title) {
    return title.replace(NAME_TAIL, "").trim();
  }

  /** Whether the page at url lies in one of the folders of the branch. */
  function holds(branch, url) {
    return branch.folderUrls.some(function (folderUrl) { return isUnder(url, folderUrl); });
  }

  /** 木の行の中で、url を下に持つ枝を外から順に並べて返す。 */
  function branchTrail(items, url) {
    for (var i = 0; i < items.length; i += 1) {
      var branch = items[i].branch;
      if (branch && holds(branch, url)) { return [branch].concat(branchTrail(branch.items, url)); }
    }
    return [];
  }

  /** 枝の下に在るページの数 (= 子の枝の入口は数え、枝自身の入口は数えない)。 */
  function pageCount(branch) {
    return branch.items.reduce(function (sum, item) {
      if (item.page) { return sum + 1; }
      return sum + pageCount(item.branch) + (item.branch.href ? 1 : 0);
    }, 0);
  }

  /** ページへのリンク 1 本 (タブの外のページには ↗ の印の class を付ける)。 */
  function pageLink(page) {
    var link = element("a", page.inTab ? "" : "tsb-out", page.title);
    link.href = page.href;
    return link;
  }

  /** 新しく足したページの一覧。日付は月と日だけを添える。 */
  function newList(pages) {
    var list = element("ol");
    pages.forEach(function (page) {
      var item = element("li");
      var link = pageLink(page);
      link.appendChild(element("small", "", page.added.slice(5, 10)));
      item.appendChild(link);
      list.appendChild(item);
    });
    return list;
  }

  /** 左の一覧に木の行を足し、今のページの行に印を付ける。返すのは今のページの行のリンク (= 一覧に無ければ null)。 */
  function appendItems(panel, items, here, storeKey) {
    var states = loadBranches(storeKey);
    var hereLink = null;
    function markHere(link) {
      link.classList.add("tsb-here");
      hereLink = link;
    }
    function pageRow(page) {
      var row = element("li");
      var link = pageLink(page);
      row.appendChild(link);
      if (!hereLink && isSamePage(page.href, here)) { markHere(link); }
      return row;
    }
    /** 続くページは 1 つの <ol> にまとめ、枝は間に挟んで holder に足す。 */
    function fill(holder, rows) {
      var list = null;
      rows.forEach(function (item) {
        if (item.branch) {
          list = null;
          holder.appendChild(branchNode(item.branch));
          return;
        }
        if (!list) { list = element("ol"); holder.appendChild(list); }
        list.appendChild(pageRow(item.page));
      });
    }
    function branchNode(branch) {
      var node = element("div", "tsb-branch");
      var head = element("div", "tsb-head");
      var inside = element("div", "tsb-inside");
      var count = pageCount(branch);
      var isOpen = holds(branch, here) || states[branch.key] === true;
      var button = element("button", count && branch.href ? "" : "tsb-toggle");
      button.type = "button";
      button.appendChild(element("span", "tsb-twist", "▸"));
      node.appendChild(head);
      if (branch.href) {
        var entry = element("a", "", branch.caption);
        entry.href = branch.href;
        if (count) {
          button.setAttribute("aria-label", branch.caption + " の中を開け閉めする");
          head.appendChild(button);
        } else {
          head.appendChild(element("span", "tsb-spacer"));
        }
        head.appendChild(entry);
        if (!hereLink && isSamePage(branch.href, here)) { markHere(entry); }
      } else {
        button.appendChild(element("span", "tsb-caption", branch.caption));
        head.appendChild(button);
      }
      if (!count) { return node; }
      (branch.href ? head : button).appendChild(element("span", "tsb-count", String(count)));
      function apply() {
        inside.hidden = !isOpen;
        button.setAttribute("aria-expanded", String(isOpen));
      }
      button.addEventListener("click", function () {
        isOpen = !isOpen;
        states[branch.key] = isOpen;
        saveBranches(storeKey, states);
        apply();
      });
      fill(inside, branch.items);
      node.appendChild(inside);
      apply();
      return node;
    }
    fill(panel, items);
    return hereLink;
  }

  /** href の # が指す要素が閉じた <details> の中に在れば開いて、その要素まで送る。 */
  function revealTarget(hash) {
    var target = hash.length > 1 ? document.getElementById(readableName(hash.slice(1))) : null;
    if (!target) { return; }
    var isOpened = false;
    for (var node = target.parentElement; node; node = node.parentElement) {
      // <summary> の中の要素は閉じていても見えるので、開けない
      if (node.tagName === "DETAILS" && !node.open && !target.closest("summary")) {
        node.open = true;
        isOpened = true;
      }
    }
    if (isOpened) { target.scrollIntoView(); }
  }

  /** Whether a closed <details> keeps the node off the page (what stands in its <summary> stays on it). */
  function isFolded(node) {
    for (var box = node.closest("details"); box; box = box.parentElement.closest("details")) {
      var summary = box.querySelector(":scope > summary");
      if (!box.open && !(summary && summary.contains(node))) { return true; }
    }
    return false;
  }

  /** 画面に出ているか (= 閉じた枝や <details> の中の物は偽)。 */
  function isShown(node) {
    return node.getClientRects().length > 0;
  }

  /** トップページを読んでリンクの一覧を返す (= 今のページがトップならその文書を使う。読めなければ空の一覧)。 */
  function loadLinks(indexUrl, nested) {
    if (pageUrl(location.href, location.href) === indexUrl) {
      return Promise.resolve(readLinks(document, indexUrl, nested));
    }
    return fetch(indexUrl).then(function (response) {
      return response.ok ? response.text() : Promise.reject(response.status);
    }).then(function (html) {
      return readLinks(new DOMParser().parseFromString(html, "text/html"), indexUrl, nested);
    }).catch(function () { return []; });
  }

  /** 階層のページの一覧を読む。pagesUrl が空 (= `/pages/` の下に無いページ) か、読めない時は null。 */
  function loadList(pagesUrl) {
    if (!pagesUrl) { return Promise.resolve(null); }
    return fetch(pagesUrl + LIST_FILE, { cache: "no-cache" }).then(function (response) {
      return response.ok ? response.json() : Promise.reject(response.status);
    }).then(function (list) {
      return Array.isArray(list.tabs) ? list : null;
    }).catch(function () { return null; });
  }

  /** Resolves to whether the server has the page. It asks with GET and drops the body, because the page server of the
   *  client answers HEAD with 405. */
  function pageExists(url) {
    return fetch(url, { cache: "no-cache" }).then(function (response) {
      if (response.body) { response.body.cancel(); }
      return response.ok;
    }).catch(function () { return false; });
  }

  /** 今読んでいる見出しの番号 (= 頭がバーの下 ACTIVE_OFFSET_PX までに来た最後の見出し。無ければ -1) を返す。
   *  ページの一番下まで送った時は、上まで上がれない最後の見出しを選ぶ。 */
  function activeIndex(headings) {
    var page = document.documentElement;
    var isBottom = window.scrollY > 0 && window.innerHeight + window.scrollY >= page.scrollHeight - 2;
    var index = -1;
    for (var i = 0; i < headings.length; i += 1) {
      if (!isShown(headings[i])) { continue; }
      if (isBottom || headings[i].getBoundingClientRect().top <= ACTIVE_OFFSET_PX) { index = i; } else { break; }
    }
    return index;
  }

  /** 目次の欄の中で、印の付いた行が見える所まで欄を送る。 */
  function keepVisible(panel, link) {
    // 固定の欄は offsetParent が常に null なので、出ているかは箱の有無で見る
    if (!link || !isShown(panel) || !isShown(link)) { return; }
    var box = panel.getBoundingClientRect();
    var row = link.getBoundingClientRect();
    if (row.top < box.top + 40 || row.bottom > box.bottom - 40) {
      panel.scrollTop += row.top - box.top - box.height / 3;
    }
  }

  function start() {
    var collected = collectHeadings();
    var headings = collected.headings;
    var here = pageUrl(location.href, location.href);
    var top = topPage(here);
    var indexUrl = top.url;
    var pagesAt = here.lastIndexOf(PAGES_FOLDER);
    var pagesUrl = pagesAt < 0 ? "" : here.slice(0, pagesAt + PAGES_FOLDER.length);
    var designUrl = pagesUrl ? pagesUrl + DESIGN_FOLDER + "/" + INDEX_PAGE : "";
    var isDesign = !!pagesUrl && isUnder(here, pagesUrl + DESIGN_FOLDER + "/");
    // the folder of the design page is not a tab: its index.html is its top, and its links are not a tab's pages
    if (isDesign) { indexUrl = designUrl; }
    var style = element("style");
    style.textContent = CSS;
    document.head.appendChild(style);

    var body = document.body;
    var bar = element("div", "tsb-bar");
    var leftToggle = element("button", "tsb-left-toggle", "☰ ページ");
    leftToggle.type = "button";
    leftToggle.setAttribute("aria-label", "ページの一覧を開け閉めする");
    var where = element("div", "tsb-where");
    var rightToggle = element("button", "tsb-right-toggle", IN_PAGE_LABEL);
    rightToggle.type = "button";
    bar.appendChild(leftToggle);
    bar.appendChild(where);
    bar.appendChild(rightToggle);

    var left = element("nav", "tsb-side tsb-left");
    left.setAttribute("aria-label", "ページの一覧");
    var right = element("nav", "tsb-side tsb-right");
    right.setAttribute("aria-label", IN_PAGE_LABEL);
    var backdrop = element("div", "tsb-backdrop");

    var leftLocal = localList(headings);
    var rightLocal = localList(headings);
    leftLocal.list.classList.add("tsb-local");
    var inPage = element("div", "tsb-inpage");
    inPage.appendChild(element("h6", "", IN_PAGE_LABEL));
    inPage.appendChild(leftLocal.list);
    right.appendChild(element("h6", "", IN_PAGE_LABEL));
    right.appendChild(rightLocal.list);

    /** Lists on both sides only the headings that are not folded away. */
    function listUnfolded() {
      var folded = headings.map(isFolded);
      [leftLocal, rightLocal].forEach(function (local) {
        local.links.forEach(function (link, i) { link.parentNode.hidden = folded[i]; });
      });
      inPage.hidden = folded.indexOf(false) === -1;
    }

    /** 左に新しく足したページとページの木を並べ、下に前と次のページを置き、頭に道しるべを置く。
     *  links はタブのトップのリンク、list は階層のページの一覧 (読めなければ null)。 */
    function fillPages(links, list) {
      var order = links.filter(function (page) { return page.inTab; });
      // the design page has its own row, so it is not a new page of the list
      var newest = newestPages(links.filter(function (page) {
        return !pagesUrl || !isUnder(page.href, pagesUrl + DESIGN_FOLDER + "/");
      }));
      left.appendChild(inPage);
      left.appendChild(element("h6", "", OTHERS_LABEL));
      if (newest.length) {
        var fresh = element("div", "tsb-new");
        fresh.appendChild(element("h6", "", "新しく足したページ"));
        fresh.appendChild(newList(newest));
        left.appendChild(fresh);
        if (here === indexUrl) {
          document.querySelectorAll("[" + NEW_MARK + "]").forEach(function (slot) {
            slot.textContent = "";
            slot.appendChild(element("p", "", "新しく足したページ"));
            slot.appendChild(newList(newest));
          });
        }
      }
      var items;
      if (list) {
        items = [{ branch: tierBranch(list, pagesUrl) }];
      } else if (isDesign) {
        items = [{ page: { href: pagesUrl + INDEX_PAGE, title: "階層のトップ", inTab: true } }];
      } else {
        // 一覧が無い時は木のタブの段も無いので、タブのトップへの行を先頭に置く
        var others = links.filter(function (page) { return page.href !== indexUrl; });
        items = [{ page: { href: indexUrl, title: "このタブのトップ", inTab: true } }]
          .concat(folderItems(others, indexUrl.replace(/[^/]*$/, ""), "",
                              folderCaptions(others, indexUrl.replace(/[^/]*$/, ""))));
      }
      var hereLink = appendItems(left, items, here, STORE_BRANCHES + (list ? pagesUrl : indexUrl));
      if (list && isTierTop()) { addTiersBelow(list.tiers || []); }
      addPager(order);
      if (isDesign) {
        addCrumbs(items, [], [{ caption: DESIGN_LABEL, href: designUrl }]);
      } else {
        addCrumbs(items, list ? [] : [{ caption: "タブのトップ", href: indexUrl }], []);
      }
      keepVisible(left, hereLink);
    }

    function isTierTop() {
      return !!pagesUrl && (isSamePage(here, pagesUrl + INDEX_PAGE) || isSamePage(here, pagesUrl));
    }

    function addTiersBelow(tiers) {
      if (!tiers.length) { return; }
      var rows = element("ol");
      tiers.forEach(function (tier) {
        var link = element("a", "", tier.title);
        link.href = new URL(listedUrl(pagesUrl, tier.path)).href;
        rows.appendChild(element("li")).appendChild(link);
      });
      left.appendChild(element("h6", "", BELOW_LABEL));
      left.appendChild(rows);
    }

    /** ページの頭に「階層 › タブ › folder」を置く (一覧が読めない時は「タブのトップ › folder」)。
     *  トップページ自身には置かない。head goes before the branches that hold the page, tail after them. */
    function addCrumbs(items, head, tail) {
      if (here === indexUrl) { return; }
      var nav = element("nav", "tsb-crumbs");
      nav.setAttribute("aria-label", "このページの場所");
      var steps = head.concat(branchTrail(items, here), tail);
      if (!steps.length) { return; }
      steps.forEach(function (step, index) {
        if (index) { nav.appendChild(element("span", "tsb-sep", "›")); }
        if (step.href && !isSamePage(step.href, here)) {
          var link = element("a", "", step.caption);
          link.href = step.href;
          nav.appendChild(link);
        } else {
          nav.appendChild(element("span", "", step.caption));
        }
      });
      collected.root.insertBefore(nav, collected.root.firstChild);
    }

    /** Whose design page the row leads to: the tab of the current page, or the tier where it has none. */
    function designLabel(list) {
      if (!list) { return DESIGN_LABEL; }
      var tab = list.tabs.filter(function (each) {
        return isSamePage(listedUrl(pagesUrl, each.folder) + "/" + INDEX_PAGE, indexUrl);
      })[0];
      return plainName(tab ? tab.title : list.title) + " の" + DESIGN_LABEL;
    }

    /** Puts the row of the design page at the top of the left list, and on the tier's top also a link after its h1. */
    function addDesignEntry(list) {
      var row = element("div", "tsb-design");
      var item = element("li");
      var link = element("a", isDesign ? "tsb-here" : "", designLabel(list));
      link.href = designUrl;
      item.appendChild(link);
      row.appendChild(element("ol")).appendChild(item);
      left.insertBefore(row, left.firstChild);
      if (!isTierTop()) { return; }
      var entry = element("p", "tsb-design-entry");
      var entryLink = element("a", "", DESIGN_LABEL);
      entryLink.href = designUrl;
      entry.appendChild(entryLink);
      var heading = collected.root.querySelector("h1");
      if (heading) { heading.insertAdjacentElement("afterend", entry); }
      else { collected.root.insertBefore(entry, collected.root.firstChild); }
    }

    function addPager(order) {
      var position = -1;
      order.forEach(function (page, i) { if (page.href === here) { position = i; } });
      if (position < 0) { return; }
      var pager = element("nav", "tsb-pager");
      pager.setAttribute("aria-label", "前と次のページ");
      [[order[position - 1], "← 前のページ", "tsb-prev"], [order[position + 1], "次のページ →", "tsb-next"]].forEach(function (entry) {
        if (!entry[0]) { return; }
        var link = element("a", entry[2]);
        link.href = entry[0].href;
        link.appendChild(element("small", "", entry[1]));
        link.appendChild(document.createTextNode(entry[0].title));
        pager.appendChild(link);
      });
      collected.root.appendChild(pager);
    }

    var isWide = function () { return window.matchMedia("(min-width: " + WIDE_MIN_PX + "px)").matches; };
    var leftOpen = loadOpen(STORE_LEFT);
    var rightOpen = loadOpen(STORE_RIGHT);
    function applyState() {
      body.classList.toggle("tsb-left-on", leftOpen);
      body.classList.toggle("tsb-right-on", rightOpen);
      leftToggle.setAttribute("aria-pressed", String(isWide() ? leftOpen : body.classList.contains("tsb-drawer")));
      rightToggle.setAttribute("aria-pressed", String(rightOpen));
    }
    /** 開け閉めで本文の幅が変わっても、読んでいた見出しが画面の同じ高さに残るように送り直す。 */
    function keepReading(change) {
      var anchor = headings[Math.max(activeIndex(headings), 0)];
      var before = anchor ? anchor.getBoundingClientRect().top : 0;
      change();
      applyState();
      if (anchor) { window.scrollBy(0, anchor.getBoundingClientRect().top - before); }
    }
    leftToggle.addEventListener("click", function () {
      if (isWide()) {
        keepReading(function () { leftOpen = !leftOpen; saveOpen(STORE_LEFT, leftOpen); });
      } else {
        body.classList.toggle("tsb-drawer");
        applyState();
      }
    });
    rightToggle.addEventListener("click", function () {
      keepReading(function () { rightOpen = !rightOpen; saveOpen(STORE_RIGHT, rightOpen); });
    });
    backdrop.addEventListener("click", function () { body.classList.remove("tsb-drawer"); applyState(); });
    left.addEventListener("click", function (event) {
      if (event.target.closest("a") && !isWide()) { body.classList.remove("tsb-drawer"); applyState(); }
    });
    [left, right].forEach(function (panel) {
      panel.addEventListener("click", function (event) {
        var link = event.target.closest("a");
        // 同じ # をもう一度押した時は hashchange が起きないので、押した所でも開ける
        if (link && link.getAttribute("href").charAt(0) === "#") { revealTarget(link.getAttribute("href")); }
      });
    });
    window.addEventListener("hashchange", function () { revealTarget(location.hash); });

    // the top page of a tab has its own row of faces (tab-top.js): neither the bar nor the lists stand there
    var isTabTop = top.isTab && !isDesign && SELF_URL && isSamePage(here, indexUrl);
    if (!isTabTop) {
      body.appendChild(bar);
      body.appendChild(left);
      body.appendChild(right);
      body.appendChild(backdrop);
      body.classList.add("tsb");
    }
    applyState();

    var pageTitle = document.title || "";
    var shown = -2;
    function update() {
      var index = activeIndex(headings);
      if (index === shown) { return; }
      shown = index;
      [leftLocal, rightLocal].forEach(function (local) {
        local.links.forEach(function (link, i) {
          link.classList.toggle("on", i === index);
          link.classList.toggle("in", index >= 0 && local.parents[index] === link);
        });
      });
      where.textContent = "";
      where.appendChild(element("b", "", pageTitle));
      if (index >= 0) { where.appendChild(element("span", "", " › " + text(headings[index]))); }
      keepVisible(left, leftLocal.links[index]);
      keepVisible(right, rightLocal.links[index]);
    }
    var turnedAt = window.scrollY;
    function moveBar() {
      var at = Math.max(window.scrollY, 0);
      if (at > BAR_HEIGHT_PX && Math.abs(at - turnedAt) < TURN_PX) { return; }
      body.classList.toggle("tsb-reading", at > BAR_HEIGHT_PX && at > turnedAt);
      turnedAt = at;
    }
    var pending = false;
    window.addEventListener("scroll", function () {
      if (!pending) {
        pending = true;
        window.requestAnimationFrame(function () { pending = false; update(); moveBar(); });
      }
    }, { passive: true });
    window.addEventListener("resize", function () { applyState(); shown = -2; update(); });
    // `toggle` does not bubble, so it is caught on the way down
    document.addEventListener("toggle", function () { listUnfolded(); shown = -2; update(); }, true);
    listUnfolded();
    update();
    revealTarget(location.hash);

    var links = isDesign ? Promise.resolve([]) : loadLinks(indexUrl, top.isTab);
    var loaded = Promise.all([links, loadList(pagesUrl)]);
    loaded.then(function (read) { fillPages(read[0], read[1]); });
    if (isTabTop) {
      var topHead = element("script");
      topHead.src = new URL(TOP_HEAD_FILE, SELF_URL).href;
      document.head.appendChild(topHead);
    }
    // asked for on its own, so that the list above does not wait for it; the row is named from the list
    if (designUrl) {
      Promise.all([isDesign || pageExists(designUrl), loaded]).then(function (answers) {
        if (answers[0]) { addDesignEntry(answers[1][1]); }
      });
    }
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", start);
  } else {
    start();
  }
})();
