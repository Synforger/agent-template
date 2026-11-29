#!/usr/bin/env python3
"""画面の確かめの間だけ folder を loopback に配る。check-page.sh が呼ぶ。

Host が自分の名前でない要求は断る (別の名前を 127.0.0.1 に向けた外のページに、配った folder を読ませない)。

使い方: python3 -I serve_loopback.py <port> <配る folder>
"""

from __future__ import annotations

import functools
import sys
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

LOOPBACK_ADDRESS = "127.0.0.1"
OWN_NAMES = (LOOPBACK_ADDRESS, "localhost")


class _OwnHostHandler(SimpleHTTPRequestHandler):
    def parse_request(self) -> bool:
        if not super().parse_request():
            return False
        port = self.server.server_address[1]
        if self.headers.get("Host") in {f"{name}:{port}" for name in OWN_NAMES}:
            return True
        self.send_error(HTTPStatus.FORBIDDEN)
        return False


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print("usage: serve_loopback.py <port> <folder>", file=sys.stderr)
        return 2
    handler = functools.partial(_OwnHostHandler, directory=argv[1])
    with ThreadingHTTPServer((LOOPBACK_ADDRESS, int(argv[0])), handler) as server:
        server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
