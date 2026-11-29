// 画面なしの Chrome を、開発者用の口に Browser.close を送って閉じる．
// 使い方: node close-chrome.mjs <port> (check-page.sh の片付けが呼ぶ。閉じたら 0、口に繋がらない・返事が無い時は 1)
// 親の process を止めるだけだと、手伝いの process が親のいないまま数分残るので、Chrome 自身に全部を閉じさせる
const [port] = process.argv.slice(2);
const REPLY_TIMEOUT_MS = 5000;

async function browserSocket() {
  const response = await fetch(`http://127.0.0.1:${port}/json/version`);
  return (await response.json()).webSocketDebuggerUrl;
}

async function close() {
  const ws = new WebSocket(await browserSocket());
  await new Promise((resolve, reject) => {
    ws.addEventListener("open", resolve, { once: true });
    ws.addEventListener("error", reject, { once: true });
  });
  const replied = new Promise((resolve) => {
    ws.addEventListener("message", resolve, { once: true });
    ws.addEventListener("close", resolve, { once: true });
  });
  ws.send(JSON.stringify({ id: 1, method: "Browser.close" }));
  const timedOut = new Promise((_, reject) => setTimeout(() => reject(new Error("no reply")), REPLY_TIMEOUT_MS));
  await Promise.race([replied, timedOut]);
}

try {
  await close();
  process.exit(0);
} catch {
  process.exit(1);
}
