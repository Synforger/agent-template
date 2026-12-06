"""client の `GET /capacity` (= `tabs capacity --json`) の 2 つの鍵を、起動の検査の 2 行にする。

startup-status.sh の `step_client_capacity` が呼ぶ。出すのは次の 2 行:
  - same_login: 同じログインに入った口座の組。組が在れば WARN (= 使用量は 1 口座分で、逃がしても得が無い)
  - compacted_first: 直近 7 日に、入れ替えの設定を持つタブで入れ替えより先に自動の要約が走った件数
口が答えない・JSON が読めない・鍵が無い (= 古い client) 時は、その行を `UNKNOWN (<理由>)` にする (= clean とは言わない)。
`tabs` の命令が無い機械 (= client の外) では何も出さない。

  python3 .tooling/startup/client_capacity.py
試験は環境変数 `CLIENT_CAPACITY_JSON` に答えの file を渡す (= あれば `tabs` を呼ばずにその中身を読む)。
"""

import json
import os
import shutil
import subprocess
import sys
from typing import Any

CAPACITY_TIMEOUT_SECONDS = 15
MINUTE_PREFIX_LENGTH = len("2026-12-06T10:00")
SAME_LOGIN_NOTE = "one login; the usage is one account's, a fallback gains nothing"


def same_login_line(capacity: dict[str, Any]) -> str:
    """`same_login` の鍵から 1 行を作る。"""
    groups = capacity.get("same_login")
    if not isinstance(groups, list):
        return "same_login: UNKNOWN (the answer has no same_login list)"
    if not groups:
        return "same_login: none"
    names = "; ".join("=".join(str(account) for account in group) for group in groups if isinstance(group, list))
    return f"same_login: WARN {names} ({SAME_LOGIN_NOTE})"


def compacted_first_line(capacity: dict[str, Any]) -> str:
    """`compacted_first` の鍵 (= 新しい順の行) から 1 行を作る。"""
    rows = capacity.get("compacted_first")
    if not isinstance(rows, list):
        return "compacted_first: UNKNOWN (the answer has no compacted_first list; an older client)"
    if not rows:
        return "compacted_first: none (7d)"
    latest = rows[0] if isinstance(rows[0], dict) else {}
    at = str(latest.get("at", "?"))[:MINUTE_PREFIX_LENGTH]
    line_pct = latest.get("line_pct")
    line = f"line {line_pct}%" if line_pct is not None else "line ?"
    return (
        f"compacted_first: WARN {len(rows)} in 7d "
        f"(latest {at} {latest.get('session', '?')} pre_tokens={latest.get('pre_tokens', '?')} {line})"
    )


def capacity_lines(text: str) -> list[str]:
    """答えの JSON の文字列から 2 行を作る。読めない時は 2 行とも UNKNOWN。"""
    try:
        capacity = json.loads(text)
    except ValueError:
        capacity = None
    if not isinstance(capacity, dict):
        reason = "the answer is not a JSON object"
        return [f"same_login: UNKNOWN ({reason})", f"compacted_first: UNKNOWN ({reason})"]
    return [same_login_line(capacity), compacted_first_line(capacity)]


def read_capacity_text() -> str:
    """答えの JSON の文字列を読む。`CLIENT_CAPACITY_JSON` があればその file、無ければ `tabs capacity --json`。"""
    fixture = os.environ.get("CLIENT_CAPACITY_JSON")
    if fixture:
        with open(fixture, encoding="utf-8") as fh:
            return fh.read()
    done = subprocess.run(
        ["tabs", "capacity", "--json"],
        capture_output=True,
        text=True,
        timeout=CAPACITY_TIMEOUT_SECONDS,
        check=True,
    )
    return done.stdout


def main() -> int:
    if not os.environ.get("CLIENT_CAPACITY_JSON") and shutil.which("tabs") is None:
        return 0
    try:
        lines = capacity_lines(read_capacity_text())
    except (OSError, subprocess.SubprocessError) as exc:
        reason = f"the capacity answer could not be read: {type(exc).__name__}"
        lines = [f"same_login: UNKNOWN ({reason})", f"compacted_first: UNKNOWN ({reason})"]
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
