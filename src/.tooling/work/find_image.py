"""返事に置く図や写真を、公開の画像の検索 (Wikimedia Commons) から秒で探す命令。呼ぶのはエージェント (図が要る返事の時だけ)。

  python3 .tooling/work/find_image.py "<語>" [--count 3] [--width 640]

候補ごとに、返事へそのまま置ける `![題](URL)` の行と、その下に置く出どころの行 (題・ライセンス・ページ) を出す。語は
英語の方が当たりやすい。百科に在る図と写真 (解剖図・地図・建物・動植物など) 向けで、商品やニュースの画像は無い。
鍵の要らない API を呼んだ時だけ 1 回引き、常駐も覚えも持たない。User-Agent は道具の名前と公開の repo の URL だけで、
個人の名前や住所は入れない (Wikimedia の User-Agent の決まり)。
入口と、網への 1 回の読みを同じ file に置く (読みは urllib の 1 回だけで、部品に割るほどの量が無い)。判定は lib/image_hits.py。
"""

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))

import image_hits  # noqa: E402

USER_AGENT = "agent-template-find-image-bot/1.0 (https://github.com/Synforger/agent-template) python-urllib"
TIMEOUT_SECONDS = 10
DEFAULT_COUNT = 3
DEFAULT_WIDTH = 640
MAX_COUNT = 10


def main() -> int:
    parser = argparse.ArgumentParser(description="Find a public image (Wikimedia Commons) to put in a reply.")
    parser.add_argument("words")
    parser.add_argument("--count", type=int, default=DEFAULT_COUNT)
    parser.add_argument("--width", type=int, default=DEFAULT_WIDTH)
    parser.add_argument("--from-file", help="read the API response from this file instead of the network (tests)")
    args = parser.parse_args()
    if not args.words.strip() or not 1 <= args.count <= MAX_COUNT or args.width < 1:
        print(f"find_image: 語は空にせず、--count は 1〜{MAX_COUNT}、--width は 1 以上")
        return 2
    started = time.monotonic()
    try:
        response = _load(args.from_file) if args.from_file else _fetch(image_hits.search_url(args.words, count=args.count, width=args.width))
    except (OSError, ValueError, urllib.error.URLError) as error:
        print(f"find_image: 取れない ({type(error).__name__}: {error})")
        return 1
    hits = image_hits.read_hits(response)
    if not hits:
        print(f"find_image: 0 件 ({args.words})")
    for index, hit in enumerate(hits, 1):
        print(f"{index}. {hit.title} | {hit.license}")
        for line in image_hits.markdown_lines(hit):
            print(f"   {line}")
    print(f"elapsed: {time.monotonic() - started:.1f}s")
    return 0


def _fetch(url: str) -> dict:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=TIMEOUT_SECONDS) as answer:
        return json.load(answer)


def _load(path: str) -> dict:
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


if __name__ == "__main__":
    sys.exit(main())
