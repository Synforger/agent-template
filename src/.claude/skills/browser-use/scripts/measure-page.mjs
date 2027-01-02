// 画面なしの Chrome の開発者用の口に繋ぎ、幅ごとにページを開いて、はみ出しと JS の error を測り、画面を撮る．
// 使い方: node measure-page.mjs <port> <url> <出力の folder> [<撮る物>]... (check-page.sh が呼ぶ。読み込みが終わらない・幅が切り替わらない時は値を出さずに 1 で終わる。
// 中身が広くて表示の幅が広がった時は WIDE の 1 行を出し、広がった幅のまま測って次の幅へ進む)
// 撮る物は「<名前>=<幅>x<高さ>[#<節の id>][!bottom][@<押す物の CSS セレクタ>]」。開いて、節まで (か一番下まで) 送り、押して、
// 見えている画面だけを <名前>.png に撮り、位置の表示・印の付いた目次の行・はみ出しを 1 行で出す (固定のバーや引き出しを見る用)
import { mkdirSync, writeFileSync } from "node:fs";

const [port, url, outDir, ...shotArgs] = process.argv.slice(2);
mkdirSync(outDir, { recursive: true });
const WIDTHS = [390, 1280];
const VIEWPORT_HEIGHT = 900;
const MOBILE_BELOW_WIDTH = 500;
const LOAD_TIMEOUT_MS = 30000;
const BLANK_URL = "about:blank";
const ICON_PATH = "/favicon.ico";
// 読み込みの後に、ページの JS が描き終えるのを待つ時間
const SETTLE_MS = 1500;
const WIDTH_CHECK_TIMEOUT_MS = 10000;
// 幅が広がった時に、越えた文字を何か所まで・何字まで出すか
const OVERFLOW_TEXT_LIMIT = 5;
const OVERFLOW_TEXT_CHARS = 60;
const POLL_INTERVAL_MS = 200;
// 送る・押すの後に、描き直しが済むのを待つ時間
const ACTION_SETTLE_MS = 600;
// 全体の絵の画素数の上限。幅 390 × 高さ 800000 (3.1 億画素) は撮れ、幅 1280 × 高さ 800000 (10.2 億画素) は
// Chrome が「Unable to capture screenshot」と返したので、撮れた方の半分に置く。超えるページは上から撮れる高さまでを撮る
const SHOT_PIXELS_LIMIT = (390 * 800000) / 2;
// 全体の絵の高さの上限。撮った絵は sips で切って読むが、sips は高さ 200000 の PNG を開け、262144 の PNG を開けなかった
const SHOT_HEIGHT_LIMIT = 200000;
const SHOT_PATTERN = /^([\w.-]+)=(\d+)x(\d+)(?:#([^@!]+))?(!bottom)?(?:@(.+))?$/;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function pageSocket() {
  for (let i = 0; i < 50; i++) {
    try {
      const list = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
      const page = list.find((t) => t.type === "page");
      if (page) return page.webSocketDebuggerUrl;
    } catch {}
    await sleep(POLL_INTERVAL_MS);
  }
  throw new Error("Chrome の口に繋がらない");
}

const ws = new WebSocket(await pageSocket());
await new Promise((r) => ws.addEventListener("open", r, { once: true }));
let nextId = 1;
const waiting = new Map();
const errors = [];
let currentWidth = null;
let loadWaiter = null;
ws.addEventListener("message", (event) => {
  const message = JSON.parse(event.data);
  if (message.id && waiting.has(message.id)) { waiting.get(message.id)(message); waiting.delete(message.id); }
  if (message.method === "Runtime.exceptionThrown") {
    // text は「Uncaught」だけのことが多く、何の error かは exception.description の 1 行目にある
    const details = message.params.exceptionDetails;
    const what = details.exception?.description?.split("\n")[0];
    errors.push(`${currentWidth} ${details.text}${what ? ` ${what}` : ""}${details.url ? ` ${details.url}:${details.lineNumber + 1}` : ""}`);
  }
  if (message.method === "Log.entryAdded" && message.params.entry.level === "error") {
    const entry = message.params.entry;
    // the browser asks for the icon by itself, and a folder of pages has none
    if (entry.url?.endsWith(ICON_PATH)) return;
    errors.push(`${currentWidth} ${entry.text}${entry.url ? ` ${entry.url}` : ""}`);
  }
  if (message.method === "Page.loadEventFired" && loadWaiter) { loadWaiter(); loadWaiter = null; }
});
const send = (method, params = {}) => new Promise((resolve) => {
  const id = nextId++;
  waiting.set(id, resolve);
  ws.send(JSON.stringify({ id, method, params }));
});

function fail(text) {
  console.log("FAIL", text);
  console.log("errors", JSON.stringify(errors));
  ws.close();
  process.exit(1);
}

// 待ち受けを先に置いてから開く。開いた返事より先に読み込みの終わりが届いても取りこぼさない
async function openAndWaitForLoad(width, address) {
  const loaded = new Promise((resolve) => { loadWaiter = resolve; });
  const navigated = await send("Page.navigate", { url: address });
  if (navigated.result?.errorText) fail(`${width} ページを開けない: ${navigated.result.errorText}`);
  const timedOut = sleep(LOAD_TIMEOUT_MS).then(() => "timeout");
  if (await Promise.race([loaded, timedOut]) === "timeout") fail(`${width} ${LOAD_TIMEOUT_MS} ms で読み込みが終わらない`);
}

// Going from a page to the same page with `#…` loads nothing, so a blank page goes in between
async function navigateAndWaitForLoad(width) {
  await openAndWaitForLoad(width, BLANK_URL);
  await openAndWaitForLoad(width, url);
}

// 前の幅のまま測った値を、この幅の値として出さないための確かめ
async function waitForWidth(width) {
  const deadline = Date.now() + WIDTH_CHECK_TIMEOUT_MS;
  while (Date.now() < deadline) {
    const probe = await send("Runtime.evaluate", { returnByValue: true, expression: "({ width: innerWidth, ready: document.readyState })" });
    const value = probe.result.result.value;
    if (value.width === width && value.ready === "complete") return;
    await sleep(POLL_INTERVAL_MS);
  }
  const why = await widenedBy(width);
  if (why.width > width) {
    // 合否は 1280 の幅で決めるので、狭い幅が広がったことは 1 行で知らせ、広がった幅のまま測りを続ける
    console.log("WIDE", `${width} 中身が幅 ${width} より広く、表示の幅が ${why.width} に広がった (scrollWidth ${why.scrollWidth})。`
      + `幅 ${width} を越える文字: ${why.texts.length ? why.texts.join(" / ") : "見つからない (要素の箱か余白が広い)"}`);
    return;
  }
  fail(`${width} ${WIDTH_CHECK_TIMEOUT_MS} ms 待っても幅が ${width} に切り替わらない (innerWidth ${why.width})`);
}

// 携帯の見立てでは、中身が頼んだ幅より広いと Chrome が表示の幅そのものを広げる。その時の幅と、
// 頼んだ幅を越えている文字 (要素の箱ははみ出さず、折り返せない文字だけがはみ出す形も拾う) の場所を返す
async function widenedBy(width) {
  const probe = await send("Runtime.evaluate", { returnByValue: true, expression: `(() => {
    const texts = [];
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node && texts.length < ${OVERFLOW_TEXT_LIMIT}; node = walker.nextNode()) {
      if (!node.textContent.trim()) continue;
      const range = document.createRange();
      range.selectNodeContents(node);
      if (range.getBoundingClientRect().right > ${width} + 1) {
        const parent = node.parentElement;
        const name = parent.tagName + "." + (parent.getAttribute("class") || "");
        texts.push(name + " 「" + node.textContent.trim().slice(0, ${OVERFLOW_TEXT_CHARS}) + "」");
      }
    }
    return { width: innerWidth, scrollWidth: document.documentElement.scrollWidth, texts };
  })()` });
  return probe.result.result.value;
}

// 今の画面を <名前>.png に撮る。Chrome が撮れないと返した時は理由を 1 行出して進み、残りの測りと error の行を出す
async function saveShot(name) {
  const shot = await send("Page.captureScreenshot", { format: "png" });
  if (!shot.result?.data) {
    console.log(name, `絵を撮れない: ${shot.error?.message ?? "Chrome の答えに絵が無い"}`);
    return;
  }
  writeFileSync(`${outDir}/${name}.png`, Buffer.from(shot.result.data, "base64"));
}

await send("Runtime.enable");
await send("Log.enable");
await send("Page.enable");
for (const width of WIDTHS) {
  currentWidth = width;
  const mobile = width < MOBILE_BELOW_WIDTH;
  await send("Emulation.setDeviceMetricsOverride", { width, height: VIEWPORT_HEIGHT, deviceScaleFactor: 1, mobile });
  await navigateAndWaitForLoad(width);
  await sleep(SETTLE_MS);
  await waitForWidth(width);
  const measured = await send("Runtime.evaluate", { returnByValue: true, expression: `(() => {
    const doc = document.documentElement;
    const wide = [...document.querySelectorAll("body *")]
      .filter((el) => !el.closest(".table-wrap, .figure-scroll") && el.getBoundingClientRect().right > doc.clientWidth + 1)
      .map((el) => el.tagName + "." + (el.getAttribute("class") || "")).slice(0, 10);
    return { scrollWidth: doc.scrollWidth, clientWidth: doc.clientWidth, height: doc.scrollHeight, wide };
  })()` });
  const result = measured.result.result.value;
  console.log(width, JSON.stringify(result));
  const shotHeight = Math.min(result.height, Math.floor(SHOT_PIXELS_LIMIT / width), SHOT_HEIGHT_LIMIT);
  if (shotHeight < result.height) console.log(`w${width}`, `ページの高さ ${result.height} のうち、上から ${shotHeight} だけを撮る`);
  await send("Emulation.setDeviceMetricsOverride", { width, height: shotHeight, deviceScaleFactor: 1, mobile });
  await saveShot(`w${width}`);
}
for (const arg of shotArgs) {
  const parsed = SHOT_PATTERN.exec(arg);
  if (!parsed) fail(`撮る物の書き方が違う: ${arg} (<名前>=<幅>x<高さ>[#<節の id>][!bottom][@<CSS セレクタ>])`);
  const [, name, widthText, heightText, section, bottom, click] = parsed;
  const width = Number(widthText);
  currentWidth = name;
  await send("Emulation.setDeviceMetricsOverride", { width, height: Number(heightText), deviceScaleFactor: 1, mobile: width < MOBILE_BELOW_WIDTH });
  await navigateAndWaitForLoad(name);
  await sleep(SETTLE_MS);
  await waitForWidth(width);
  const steps = [];
  if (section) steps.push(`(() => { const el = document.getElementById(${JSON.stringify(section)}); if (!el) return "節が無い: ${section}"; el.scrollIntoView(); return ""; })()`);
  if (bottom) steps.push(`(() => { window.scrollTo(0, document.documentElement.scrollHeight); return ""; })()`);
  if (click) steps.push(`(() => { const el = document.querySelector(${JSON.stringify(click)}); if (!el) return "押す物が無い: ${click.replace(/"/g, "")}"; el.click(); return ""; })()`);
  for (const step of steps) {
    const problem = (await send("Runtime.evaluate", { returnByValue: true, expression: step })).result.result.value;
    if (problem) fail(`${name} ${problem}`);
    await sleep(ACTION_SETTLE_MS);
  }
  const state = (await send("Runtime.evaluate", { returnByValue: true, expression: `({
    where: document.querySelector(".tsb-where")?.textContent ?? null,
    on: [...document.querySelectorAll(".tsb-side a.on")].map((a) => a.textContent),
    overflow: document.documentElement.scrollWidth - document.documentElement.clientWidth })` })).result.result.value;
  console.log(name, JSON.stringify(state));
  await saveShot(name);
}
console.log("errors", JSON.stringify(errors));
ws.close();
