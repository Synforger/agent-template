#!/usr/bin/env python3
"""入っている Claude Code の版が、公開の最新の版に追いついているかを見る (= 常駐の測りの 1 行 `claude_code:`)。

自動の更新は止めてあり (設定の型の `DISABLE_AUTOUPDATER`)、版は変更の記録を読んでから手で上げる。止めたままだと
新しい版 (新しい model の別名・直し) が出ても誰も気づかないので、出た事をこの行で知らせ、読んで上げる手順へ渡す。

  claude_code: ok (<版> = latest)
  claude_code: BEHIND (installed <版>, latest <版>)
  claude_code: UNKNOWN (<理由>)      = 入っている版か最新の版が取れなかった (ネットが無い・claude が無い)

最新の版は npm の公開の台帳の `latest` (Claude Code の公式の配布と同じ版の並び) から取る。

  python3 .tooling/startup/check_claude_version.py
  (= 試験は CLAUDE_BIN で claude の代わりの命令を、 CLAUDE_LATEST_URL で台帳の代わりの URL か file を渡す)
"""
import json
import os
import re
import subprocess
import urllib.request

ROW = "claude_code"
LATEST_URL = "https://registry.npmjs.org/@anthropic-ai/claude-code/latest"
TIMEOUT_S = 10
VERSION = re.compile(r"\d+\.\d+\.\d+")


def installed_version(claude: str) -> str | None:
    """`claude --version` の頭の版。 命令が無い・版が読めない時は None。"""
    try:
        done = subprocess.run([claude, "--version"], capture_output=True, text=True, timeout=TIMEOUT_S, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return None
    found = VERSION.search(done.stdout)
    return found.group(0) if found else None


def latest_version(url: str) -> str | None:
    """台帳の `version`。 取れない・読めない時は None。"""
    try:
        with urllib.request.urlopen(url, timeout=TIMEOUT_S) as answer:
            version = json.load(answer).get("version", "")
    except (OSError, ValueError):
        return None
    return version if VERSION.fullmatch(version) else None


def as_tuple(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split("."))


def main() -> int:
    installed = installed_version(os.environ.get("CLAUDE_BIN", "claude"))
    if installed is None:
        print(f"{ROW}: UNKNOWN (no version from 'claude --version')")
        return 0
    latest = latest_version(os.environ.get("CLAUDE_LATEST_URL", LATEST_URL))
    if latest is None:
        print(f"{ROW}: UNKNOWN (installed {installed}; the latest version could not be read from the registry)")
        return 0
    if as_tuple(installed) >= as_tuple(latest):
        print(f"{ROW}: ok ({installed} = latest)")
    else:
        print(f"{ROW}: BEHIND (installed {installed}, latest {latest})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
