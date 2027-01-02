#!/bin/bash
# 手元のサーバと画面なしの Chrome を立て、measure-page.mjs で測って撮り、両方を止める．
# 使い方: bash check-page.sh <配る folder> <ページの file 名> <撮った絵を置く folder> [<撮る物>]... (= 幅 390 と 1280 の w390.png・w1280.png と，はみ出しと JS の error を出す)
# 撮る物「<名前>=<幅>x<高さ>[#<節の id>][!bottom][@<押す物の CSS>]」を足すと、見えている画面だけも撮る (書き方は measure-page.mjs の頭)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
serve_dir="$1"
page="$2"
out_dir="$3"
shift 3
# port は毎回空いている物を OS に選ばせる (決め打ちだと、同時に回した別のタブのサーバに当たる)
free_port() { python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
http_port="$(free_port)"
debug_port="$(free_port)"
profile="$(mktemp -d)"
python3 -I "$here/serve_loopback.py" "$http_port" "$serve_dir" >/dev/null 2>&1 &
server=$!
# Chrome cannot build its own sandbox inside another one (a tab may run its commands in one), so it goes without.
# It opens only the pages of the local server, in a profile made for this run
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --no-sandbox --disable-gpu --hide-scrollbars \
  --remote-debugging-port="$debug_port" --user-data-dir="$profile" about:blank >/dev/null 2>&1 &
chrome=$!
# Chrome は開発者用の口に Browser.close を送って閉じる (親だけを止めると、手伝いの process が数分残る)．
# 口に繋がらない時だけ親を止める。手伝いの process は閉じた後も少しの間 profile に書くので、消し損ねたら待って消し直す．
# 終わりの状態は測りの結果のままにする (後片付けの失敗で赤にしない)
cleanup() {
  local status=$?
  node "$here/close-chrome.mjs" "$debug_port" 2>/dev/null || kill "$chrome" 2>/dev/null || true
  kill "$server" 2>/dev/null || true
  wait 2>/dev/null || true
  rm -rf "$profile" 2>/dev/null || { sleep 1; rm -rf "$profile" 2>/dev/null || true; }
  exit "$status"
}
trap cleanup EXIT
sleep 1
node "$here/measure-page.mjs" "$debug_port" "http://127.0.0.1:$http_port/$page" "$out_dir" "$@"
