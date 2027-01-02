/*
 * The top page of a tab, in three faces behind one row of words: 今 (what is looked at every day), 設計図 (what the tab is
 * for, how the work goes round, the way to the design page) and ページ一覧 (every page of the tab). The name and that row
 * are all that every tab shares, and they scroll away with the page. A page does not name this file: toc-sidebar.js, which
 * every page reads, loads it on the top page of a tab.
 * 今 shows the page's own content. A page with none of its own (no words, no drawing, table, field, frame or element with
 * an id for a script to draw into) shows where the tab stands (done / not yet / next) there, and a page that has its own
 * shows that standing under 設計図. What waits for the reader stands at the head of 今 on every tab.
 * ページ一覧 leaves out the design page when 設計図 leads there, and says so when the tab has no other page.
 * What it reads:
 *   `<tab>/top.json`          written by the tab: {"what", "flow", "flow_title", "waiting", "next", "open", "done", "numbers", "updated"}
 *                             (the form and its check: .claude/skills/explainer-pages/scripts/tab_top.py)
 *   `pages/_toc.json`         its `design`: the purpose written on the tier's design page, used when `what` is left out, so
 *                             that the sentence stands in one place (the page server lets a page read this list, not the
 *                             design page's own file)
 * The nodes of the page stay where they are and are only hidden, so that a page's own scripts find what they look for.
 * The face is kept in the address (`#tt-design`), so that the way back and a link to a face work.
 * Changing the face replaces the address after `#`, so a page that keeps its own state there remembers it itself.
 * Nothing is written back. What is not written is left out; a tab with nothing of its standing says so in one line on 今.
 * Colours are the page's own --bg, --fg, --line, --link, --card and --muted; without --link the underline of the row and
 * the frame of what waits are drawn from the text colour.
 */
(function () {
  "use strict";

  var DESIGN_PAGE = "design/index.html";
  var LIST_FILE = "_toc.json";
  /** the boxes of the state, what the reader has to answer first: the key in top.json and the caption */
  var WAITING = ["waiting", "あなたの返事を待っている事"];
  var COLUMNS = [["next", "次にやる事"], ["open", "まだの事"], ["done", "できた事"]];
  var FLOW_CAPTION = "仕事の流れ";
  /** a tab with no more pages than this shows them once, in its list, and not again as the newest */
  var FEW_PAGES_MAX = 6;
  /** the faces, in the order of the row: the key (also the end of its address) and the word pressed */
  var FACES = [["now", "今"], ["design", "設計図"], ["pages", "ページ一覧"]];
  var ADDRESS = "#tt-";
  var FACE_MARK = "data-tt-face";
  /** the page that lists the tabs of the tier, as a tab's top page names it */
  var TIER_TOP = "../index.html";
  /** the heading of the list of pages that only repeats the name of the face */
  var LIST_HEADING = "ページ";
  /** the line under the title that tab pages were once made with: the path of the tier */
  var TIER_PATH_LINE = /^\s*階層\s*[::]/;
  /** what shows something with no words of its own: a drawing, a table, a field, a frame, or where a script draws */
  var DRAWN = "img,svg,canvas,video,audio,picture,object,embed,iframe,table,input,select,textarea,button,[id]";
  var PAGE_HREF = /\.html?(#|$|\?)/;
  /** a line of a name may break after kana, a space or a mark ... */
  var BREAK_AFTER = /[\u3041-\u3096\s、。・」』)）]$/;
  /** ... unless what follows belongs to the word before it */
  var STICKS = /^[\u3041-\u3096\u30fc\s、。・」』)）]/;
  var NO_PAGES = "このタブの説明のページは、まだありません";
  /** on a screen this narrow the boxes of the flow stand one under another [px] */
  var PHONE_MAX_PX = 640;
  var NOT_WRITTEN = "まだ書かれていません";

  var CSS = [
    ".tt{--tt-fg:var(--fg,CanvasText);--tt-muted:var(--muted,color-mix(in srgb,var(--tt-fg) 65%,transparent));--tt-line:var(--line,color-mix(in srgb,var(--tt-fg) 22%,transparent));",
    "--tt-card:var(--card,color-mix(in srgb,var(--tt-fg) 4%,transparent));--tt-link:var(--link,LinkText);--tt-accent:var(--link,var(--tt-fg));margin:12px 0 32px;font:15px/1.65 system-ui,sans-serif;color:var(--tt-fg);}",
    // the panel of what waits stands right under the row, close to what follows it
    ".tt.tt-first{margin:0 0 16px;}",
    ".tt:empty{display:none;} .tt *{box-sizing:border-box;} .tt a{color:var(--tt-link);}",
    ".tt-what{margin:0 0 16px;font-size:16px;}",
    ".tt-cap{margin:0 0 6px;font-size:12.5px;font-weight:700;color:var(--tt-muted);}",
    // one row of boxes of one width, the arrows in the gaps between them
    ".tt-flow{display:grid;grid-auto-flow:column;grid-auto-columns:minmax(0,1fr);gap:0 26px;margin:0 0 18px;padding:0;list-style:none;}",
    ".tt-flow li{display:flex;position:relative;margin:0;min-width:0;}",
    ".tt-box{flex:1;min-width:0;display:flex;flex-direction:column;justify-content:center;padding:10px 12px;border:1px solid var(--tt-line);border-radius:10px;background:var(--tt-card);text-align:center;}",
    "a.tt-box{text-decoration:none;color:inherit;border-color:var(--tt-link);} a.tt-box b{color:var(--tt-link);}",
    ".tt-box b{font-size:14.5px;word-break:keep-all;} .tt-box small{display:block;font-size:12.5px;line-height:1.45;color:var(--tt-muted);text-wrap:balance;}",
    ".tt-flow li+li::before{content:\"→\";position:absolute;right:100%;top:50%;transform:translateY(-50%);width:26px;text-align:center;color:var(--tt-muted);font-size:17px;}",
    // on a phone, and where a phrase of a name would not fit its box, the steps stand one under another
    ".tt-flow.tt-down{grid-auto-flow:row;} .tt-down li{flex-direction:column;} .tt-down .tt-box b{word-break:normal;}",
    ".tt-flow.tt-down li+li::before{content:\"↓\";position:static;transform:none;width:auto;line-height:1.5;}",
    ".tt-numbers{display:flex;flex-wrap:wrap;gap:10px;margin:0 0 18px;padding:0;list-style:none;}",
    ".tt-numbers li{flex:1 1 130px;margin:0;padding:8px 12px;border:1px solid var(--tt-line);border-radius:10px;background:var(--tt-card);}",
    ".tt-numbers b{display:block;font-size:21px;line-height:1.3;} .tt-numbers small{color:var(--tt-muted);font-size:12.5px;}",
    ".tt-now{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,220px),1fr));gap:10px;margin:0 0 10px;}",
    ".tt-col{padding:10px 14px;border:1px solid var(--tt-line);border-radius:10px;background:var(--tt-card);}",
    ".tt-col ul{margin:0;padding-left:18px;} .tt-col li{margin:4px 0;} .tt-col p{margin:0;color:var(--tt-muted);}",
    ".tt-design{display:flex;align-items:baseline;gap:10px;margin:0 0 18px;padding:12px 16px;border:1.5px solid var(--tt-link);border-radius:10px;text-decoration:none;background:var(--tt-card);}",
    ".tt-design b{font-size:16px;flex:none;} .tt-design span{color:var(--tt-muted);font-size:13.5px;}",
    ".tt-waiting{margin:0 0 10px;border:2px solid var(--tt-accent);} .tt-waiting .tt-cap{color:var(--tt-accent);}",
    ".tt-date{margin:0 0 22px;text-align:right;font-size:12.5px;color:var(--tt-muted);}",
    ".tt-row{display:flex;gap:4px;margin:0 0 20px;border-bottom:1px solid var(--line,GrayText);font:15px/1.4 system-ui,sans-serif;}",
    ".tt-row a{padding:11px 14px;margin-bottom:-1px;border-bottom:3px solid transparent;color:var(--muted,inherit);text-decoration:none;white-space:nowrap;}",
    ".tt-row a[aria-current]{border-bottom-color:var(--link,var(--fg,CanvasText));color:var(--fg,CanvasText);font-weight:700;}",
    ".tt-away,.tt-few [data-toc-new]{display:none!important;}",
    /* the list of pages below the head reads the same on every tab */
    "[data-toc-pages]{font:15px/1.65 system-ui,sans-serif;} [data-toc-pages] h2{font-size:18px;margin:28px 0 8px;padding-bottom:4px;border-bottom:1px solid var(--line,GrayText);}",
    "[data-toc-pages] h3{font-size:15.5px;margin:16px 0 4px;} [data-toc-pages] ul{margin:0;padding-left:20px;} [data-toc-pages] li{margin:4px 0;}",
    "[data-toc-new] p{font-size:13px;font-weight:700;margin:8px 0 2px;} [data-toc-new] small{margin-left:8px;color:var(--muted,GrayText);}",
    "[data-toc-new] ol{list-style:none;margin:0 0 8px;padding-left:20px;}"
  ].join("");

  function element(tag, className, content) {
    var node = document.createElement(tag);
    if (className) { node.className = className; }
    if (content !== undefined) { node.textContent = content; }
    return node;
  }

  /** The JSON at url, or null when it is not there or does not read. */
  function readJson(url) {
    return fetch(url, { cache: "no-cache" })
      .then(function (answer) { return answer.ok ? answer.json() : null; })
      .catch(function () { return null; });
  }

  /** One line of top.json: a string, or {"text", "href"} for a line that leads to a page. */
  function lineNode(line) {
    if (typeof line === "string") { return document.createTextNode(line); }
    var link = element("a", "", line.text);
    link.href = line.href;
    return link;
  }

  /** An element of the name, which a line may break between its phrases only, never inside a word. */
  function phrased(tag, name) {
    var node = element(tag);
    var phrases = [];
    Array.from(new Intl.Segmenter("ja", { granularity: "word" }).segment(name)).forEach(function (part) {
      var last = phrases.length - 1;
      if (last >= 0 && (!BREAK_AFTER.test(phrases[last]) || STICKS.test(part.segment))) { phrases[last] += part.segment; }
      else { phrases.push(part.segment); }
    });
    phrases.forEach(function (phrase, index) {
      if (index) { node.appendChild(element("wbr")); }
      node.appendChild(document.createTextNode(phrase));
    });
    return node;
  }

  function flowList(flow) {
    var list = element("ol", "tt-flow");
    flow.forEach(function (step) {
      var box = element(step.href ? "a" : "div", "tt-box");
      if (step.href) { box.href = step.href; }
      box.appendChild(phrased("b", String(step.name)));
      if (step.note) { box.appendChild(element("small", "", step.note)); }
      list.appendChild(element("li")).appendChild(box);
    });
    return list;
  }

  function numberList(numbers) {
    var list = element("ul", "tt-numbers");
    numbers.forEach(function (number) {
      var item = element("li");
      item.appendChild(element("b", "", number.value));
      item.appendChild(element("small", "", number.label));
      list.appendChild(item);
    });
    return list;
  }

  function stateBox(caption, lines) {
    var box = element("div", "tt-col");
    box.appendChild(element("div", "tt-cap", caption));
    var list = element("ul");
    lines.forEach(function (line) { list.appendChild(element("li")).appendChild(lineNode(line)); });
    box.appendChild(list);
    return box;
  }

  function hasLines(top, key) { return (top[key] || []).length > 0; }

  function waitingBox(top) {
    var box = stateBox(WAITING[1], top[WAITING[0]]);
    box.classList.add("tt-waiting");
    return box;
  }

  /** Where the tab stands. A box with no lines is left out, and with no box at all one line says so. */
  function stateBoxes(top) {
    var row = element("div", "tt-now");
    COLUMNS.forEach(function (column) {
      if (hasLines(top, column[0])) { row.appendChild(stateBox(column[1], top[column[0]])); }
    });
    if (!row.children.length) { row.appendChild(element("p", "tt-date", "今の進みは" + NOT_WRITTEN)); }
    return row;
  }

  /** Whether the tab wrote anything of how far it is: a line of a box, or a number. */
  function hasProgress(top) {
    return hasLines(top, "numbers") || COLUMNS.some(function (column) { return hasLines(top, column[0]); });
  }

  function designCard(url) {
    var card = element("a", "tt-design");
    card.href = url;
    card.appendChild(element("b", "", "くわしい設計図 ›"));
    card.appendChild(element("span", "", "どう出来ていて、どこが弱いか"));
    return card;
  }

  function caption(words) { return element("div", "tt-cap", words); }

  /** Whether the node puts anything on the screen: words, or something drawn. An empty list or wrapper does not. */
  function hasContent(node) {
    if (node.matches(DRAWN) || node.querySelector(DRAWN)) { return true; }
    var walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
    for (var words = walker.nextNode(); words; words = walker.nextNode()) {
      if (words.textContent.trim() && !words.parentElement.closest("script,style,template")) { return true; }
    }
    return false;
  }

  /** Stands the boxes of each flow one under another on a phone, and where a phrase of a name does not fit its box. */
  function fitFlows() {
    document.querySelectorAll(".tt-flow").forEach(function (list) {
      list.classList.remove("tt-down");
      var isCramped = [].some.call(list.querySelectorAll(".tt-box b"), function (name) { return name.scrollWidth > name.clientWidth; });
      list.classList.toggle("tt-down", isCramped || window.matchMedia("(max-width:" + PHONE_MAX_PX + "px)").matches);
    });
  }

  /** The links of the list of pages that lead to a page: those of the marked element, or of the whole page without one. */
  function pageLinks(root, folder) {
    var selector = document.querySelector("[data-toc-pages]") ? "[data-toc-pages] a[href]" : "a[href]";
    var own = [new URL("index.html", folder).pathname, new URL(TIER_TOP, folder).pathname];
    return [].filter.call(root.querySelectorAll(selector), function (link) {
      var href = link.getAttribute("href");
      if (link.closest("[data-toc-new], .tt, .tt-row") || !PAGE_HREF.test(href) || /^[a-z]+:/i.test(href)) { return false; }
      return own.indexOf(new URL(href, folder).pathname) === -1;
    });
  }

  /** Takes a link out of the list with its row, and with it the list and the branch that held nothing else. */
  function leaveOut(link) {
    var row = link.closest("li");
    if (!row || row.querySelectorAll("a[href]").length > 1) { row = link; }
    row.classList.add("tt-away");
    var list = row.parentElement;
    if (!/^(UL|OL)$/.test(list.tagName) || list.querySelector(":scope > :not(.tt-away)")) { return; }
    list.classList.add("tt-away");
    var head = list.previousElementSibling;
    if (head && head.tagName === "H3") { head.classList.add("tt-away"); }
    if (head && head.tagName === "SUMMARY") { list.parentElement.classList.add("tt-away"); }
  }

  /** Which face a child of the page's root belongs to, or null for what stands above the row or is not shown. */
  function faceOf(node, title) {
    if (node === title || /^(SCRIPT|STYLE|TEMPLATE)$/.test(node.tagName)) { return null; }
    if (node.hasAttribute("data-toc-pages") || node.querySelector("[data-toc-pages]")) { return "pages"; }
    return "now";
  }

  function start() {
    var folder = new URL(".", location.href);
    var style = element("style");
    style.textContent = CSS;
    document.head.appendChild(style);

    var root = document.querySelector("main") || document.body;
    var title = root.querySelector("h1");
    // the path of the tier is a word of the machine, not of the reader; the way to the other tabs goes with the list of pages
    var others = root.querySelector(':scope > nav a[href="' + TIER_TOP + '"]');
    root.querySelectorAll(":scope > p.sub").forEach(function (line) {
      if (TIER_PATH_LINE.test(line.textContent)) { line.classList.add("tt-away"); }
    });
    root.querySelectorAll("[data-toc-pages] > h2:first-child").forEach(function (heading) {
      if (heading.textContent.trim() === LIST_HEADING) { heading.classList.add("tt-away"); }
    });
    if (others) { others.closest("nav").classList.add("tt-away"); }
    var hasOwn = false;
    Array.prototype.forEach.call(root.children, function (node) {
      var face = node.classList.contains("tt-away") ? null : faceOf(node, title);
      if (face) { node.setAttribute(FACE_MARK, face); }
      if (face === "now" && hasContent(node)) { hasOwn = true; }
    });

    var row = element("nav", "tt-row");
    row.setAttribute("aria-label", "このタブの面");
    FACES.forEach(function (face) {
      var link = element("a", "", face[1]);
      link.href = ADDRESS + face[0];
      row.appendChild(link);
    });
    if (title) { title.insertAdjacentElement("afterend", row); } else { root.insertBefore(row, root.firstChild); }

    function panel(face) {
      var node = element("section", "tt");
      node.setAttribute(FACE_MARK, face);
      root.appendChild(node);
      return node;
    }
    var waiting = panel("now");
    waiting.classList.add("tt-first");
    row.insertAdjacentElement("afterend", waiting);
    var design = panel("design");
    var pages = panel("pages");
    if (others) {
      var way = element("a", "", "ほかのタブのページ ›");
      way.href = TIER_TOP;
      pages.appendChild(element("p")).appendChild(way);
    }
    var standing = hasOwn ? element("div") : panel("now");

    /** Shows the face of the address: its own, or the one that holds the place the address names. */
    function show() {
      var named = location.hash.indexOf(ADDRESS) === 0 ? location.hash.slice(ADDRESS.length) : "";
      var target = !named && location.hash.length > 1 && document.getElementById(decodeURIComponent(location.hash.slice(1)));
      var holder = target && target.closest("[" + FACE_MARK + "]");
      var face = named || (holder && holder.getAttribute(FACE_MARK)) || "now";
      root.querySelectorAll(":scope > [" + FACE_MARK + "]").forEach(function (node) {
        node.classList.toggle("tt-away", node.getAttribute(FACE_MARK) !== face);
      });
      row.querySelectorAll("a").forEach(function (link) {
        if (link.getAttribute("href") === ADDRESS + face) { link.setAttribute("aria-current", "page"); }
        else { link.removeAttribute("aria-current"); }
      });
      // a drawing that measures its place could not while it was hidden
      window.dispatchEvent(new Event("resize"));
    }
    window.addEventListener("hashchange", show);
    window.addEventListener("resize", fitFlows);
    show();

    Promise.all([readJson(new URL("top.json", folder)), readJson(new URL("../" + LIST_FILE, folder))]).then(function (read) {
      var top = read[0] || {};
      var listed = read[1] && read[1].design;
      if (hasLines(top, WAITING[0])) { waiting.appendChild(waitingBox(top)); }
      if (!hasOwn || hasProgress(top)) {
        if (hasOwn) { standing.appendChild(caption("今の進み")); }
        if (hasLines(top, "numbers")) { standing.appendChild(numberList(top.numbers)); }
        // a tab with content of its own and only numbers has no line to say about its boxes
        if (!hasOwn || COLUMNS.some(function (column) { return hasLines(top, column[0]); })) { standing.appendChild(stateBoxes(top)); }
        if (top.updated) { standing.appendChild(element("p", "tt-date", top.updated + " に確かめた")); }
      }

      design.appendChild(caption("何をする所か"));
      design.appendChild(element("p", "tt-what", top.what || (listed && listed.purpose) || NOT_WRITTEN));
      if (listed) { design.appendChild(designCard(new URL("../" + DESIGN_PAGE, folder).href)); }
      if (hasOwn) { design.appendChild(standing); }
      if (top.flow && top.flow.length) {
        design.appendChild(caption(top.flow_title || FLOW_CAPTION));
        design.appendChild(flowList(top.flow));
        fitFlows();
      }

      var links = pageLinks(root, folder);
      if (listed) {
        var designFolder = new URL("../design/", folder).pathname;
        links = links.filter(function (link) {
          var isDesign = new URL(link.getAttribute("href"), folder).pathname.indexOf(designFolder) === 0;
          if (isDesign) { leaveOut(link); }
          return !isDesign;
        });
      }
      root.classList.toggle("tt-few", links.length <= FEW_PAGES_MAX);
      if (!links.length) { pages.insertBefore(element("p", "", NO_PAGES), pages.firstChild); }
    });
  }

  start();
})();
