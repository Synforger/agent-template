#!/usr/bin/env python3
"""merge した repo が、 器の取り込み (`platform update`) が追う道具かを、 器の設定から読む。

呼ぶのは `work/pr-land.sh` (= merge の直後に、 その機械の取り込みを 1 回すぐ起こすかを決めるため)。
追う道具とは、 次の 4 つが揃う物。
- 器の設定 (= `<根>/manifest/repos.toml` に `<根>/config/platform/repos.toml` を重ねた物。 同じ name は後者が欄ごとに上書き) に、
  `url` の末尾の repo の名前 (= `.git` を外した物) が merge した repo の名前と同じ道具が在る
- その道具の clone が、 器の根の下のその道具の `path` に在る (= 器の repo の `manifest` のように `tools/` の外の物も同じ)
- その道具の `auto_update` が true で、 `freeze` が無い (= `platform update` が動かす道具だけ)
- その道具の `branch` が merge した base と同じ

  python3 .tooling/lib/platform_tool.py --root <器の根> --repo <repo の名前> --base <merge した base の branch>
      (= 追う道具なら、 道具の名前を 1 行出して 0。 追わない・読めない時は、 理由を 1 行出して 1)

読めない設定は理由つきで 1 を返す (= 起こさない側に倒す。 起こしそびれは次の定期の取り込みが拾う)。 試験は tests/test-pr-land.sh。
"""

from __future__ import annotations

import argparse
import re
import sys
import tomllib
from pathlib import Path


class NotTracked(Exception):
    """この merge では取り込みを起こさない。 理由を 1 行持つ。"""


def read_entries(file: Path) -> list[dict]:
    """設定 file の `[[repo]]` を並べて返す (= file が無ければ空)。"""
    if not file.is_file():
        return []
    with file.open("rb") as handle:
        return tomllib.load(handle).get("repo", [])


def merged_entries(manifest_file: Path, personal_file: Path) -> list[dict]:
    """器の一覧に、 この機械の一覧を重ねた道具の並び (= 同じ name は欄ごとに後者が上書き)。"""
    personal = {entry["name"]: entry for entry in read_entries(personal_file)}
    merged = [{**entry, **personal.pop(entry["name"], {})} for entry in read_entries(manifest_file)]
    return merged + list(personal.values())


def repo_name_of(url: str) -> str:
    """道具の `url` の末尾の repo の名前 (= `.git` を外した物。 ssh・https・手元の path のどの書き方でも同じ)。"""
    return re.split(r"[/:]", url.rstrip("/"))[-1].removesuffix(".git")


def tracked_tool(root: Path, repo: str, base: str) -> str:
    """`repo` が `base` を追う道具なら道具の名前を返し、 そうでなければ NotTracked を上げる。"""
    try:
        entries = merged_entries(root / "manifest" / "repos.toml", root / "config" / "platform" / "repos.toml")
    except (OSError, KeyError, tomllib.TOMLDecodeError) as error:
        raise NotTracked(f"the platform's repos.toml is unreadable ({type(error).__name__})") from error
    for entry in entries:
        if repo_name_of(entry.get("url", "")) != repo:
            continue
        path = entry.get("path", "")
        if not path or not (root / path).is_dir():
            raise NotTracked(f"{entry['name']} has no clone at {root}/{path}")
        if entry.get("freeze"):
            raise NotTracked(f"{entry['name']} is frozen on this machine")
        if not entry.get("auto_update", False):
            raise NotTracked(f"{entry['name']} is not auto-updated")
        if entry.get("branch") != base:
            raise NotTracked(f"{entry['name']} follows {entry.get('branch')}, not {base}")
        return entry["name"]
    raise NotTracked(f"{repo} is not a tool of the platform")


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--base", required=True)
    arguments = parser.parse_args(argv)
    try:
        print(tracked_tool(arguments.root, arguments.repo, arguments.base))
    except NotTracked as reason:
        print(reason)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
