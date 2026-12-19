"""client の `tabs` の path を返す口 (= 呼び手は全部ここを通す。 shell からは `python3 lib/client_tabs.py` が path を 1 行出す)。

macOS には client と関係の無い `/usr/bin/tabs` (端末のタブ幅の命令) が在るので、 PATH に `tabs` が在るだけでは client の中と決められない。
PATH を前から見て、 OS の folder (`OS_FOLDERS`) の外に在る最初の実行できる `tabs` を client の物とする。 無ければ None (= shell では
何も出さずに終了コード 1)。 呼び手ごとに命令を差し替える環境変数 (試験が作り物を渡すため) の名前を渡すと、 その値 (絶対 path か名前) を
そのまま使い、 OS の folder の見分けはしない。 試験は tests/test-client-tabs.sh。
"""

from __future__ import annotations

import os
import shutil
import sys
from collections.abc import Iterable

COMMAND_NAME = "tabs"
#: client の `tabs` ではない同名の命令が入る、 OS の folder
OS_FOLDERS: tuple[str, ...] = ("/usr/bin", "/bin", "/usr/sbin", "/sbin")


def client_tabs(replacing_env: str | None = None, *, search_path: str | None = None,
                os_folders: Iterable[str] = OS_FOLDERS) -> str | None:
    """client の `tabs` の path。 無ければ None。 `replacing_env` の環境変数に値が在れば、 その値が指す実行できる物。"""
    replaced = os.environ.get(replacing_env) if replacing_env else None
    if replaced:
        return shutil.which(replaced)
    skipped = {os.path.realpath(folder) for folder in os_folders}
    path = os.environ.get("PATH", os.defpath) if search_path is None else search_path
    for folder in path.split(os.pathsep):
        if not folder or os.path.realpath(folder) in skipped:
            continue
        candidate = os.path.join(folder, COMMAND_NAME)
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return None


def main() -> int:
    found = client_tabs()
    if found is None:
        return 1
    print(found)
    return 0


if __name__ == "__main__":
    sys.exit(main())
