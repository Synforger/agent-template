"""1 回の起動のうちに何度呼ばれても、 中身を 1 回だけ作って同じ文字列を返す部品。

起動の hook は `tier_load.py --part 1..10` を別々の process で呼ぶ。 起動の検査の出力 (= 取り込みの確認・負荷の測り) は
呼ぶたびに値が変わるので、 10 回作ると本の切れ目が食い違い、 fetch も 10 回走る。 そこで起動ごとの鍵 (= hook が渡す session の
id) で一時 file に置き、 先に来た 1 本が lock を持って作り、 残りは lock を待って同じ file を読む。 file は一定の秒数より古ければ
作り直す (= 同じ session の次の起動に古い中身を渡さない)。 呼ぶのは `tier_load.py`。 試験は tests/test-startup-entries.sh。
"""

import fcntl
import re
import tempfile
import time
from collections.abc import Callable
from pathlib import Path

FRESH_SECONDS = 120
KEPT_SECONDS = 60 * 60
KEY_UNSAFE = re.compile(r"[^A-Za-z0-9_.-]")
FILE_PREFIX = "tier-load-start-"


def _remove_old(folder: Path, now: float) -> None:
    """KEPT_SECONDS より古い起動の置き file を消す。"""
    for path in folder.glob(f"{FILE_PREFIX}*"):
        try:
            if now - path.stat().st_mtime > KEPT_SECONDS:
                path.unlink(missing_ok=True)
        except OSError:
            continue


def read_or_make(key: str, make: Callable[[], str], *, folder: Path | None = None) -> str:
    """鍵の起動の中身を返す。 無いか古ければ `make` で作って置く。 置けない時は作った中身をそのまま返す。"""
    folder = folder or Path(tempfile.gettempdir())
    stem = KEY_UNSAFE.sub("_", key)
    cache = folder / f"{FILE_PREFIX}{stem}.txt"
    try:
        with (folder / f"{FILE_PREFIX}{stem}.lock").open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            now = time.time()
            if cache.is_file() and now - cache.stat().st_mtime <= FRESH_SECONDS:
                return cache.read_text(encoding="utf-8")
            text = make()
            temporary = cache.with_name(cache.name + ".tmp")
            temporary.write_text(text, encoding="utf-8")
            temporary.replace(cache)
            _remove_old(folder, now)
            return text
    except OSError:
        return make()
