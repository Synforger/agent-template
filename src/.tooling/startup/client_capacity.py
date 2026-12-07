"""client の `GET /capacity` (= `tabs capacity --json`) の 3 つの鍵を、起動の検査の 3 行にする。

startup-status.sh の `step_client_capacity` が呼ぶ。出すのは次の 3 行:
  - same_login: 同じログインに入った口座の組。組が在れば WARN (= 使用量は 1 口座分で、逃がしても得が無い)
  - compacted_first: 直近 7 日に、入れ替えの設定を持つタブで入れ替えより先に自動の要約が走った件数
  - load: 機械の部分 (`machine`) の負荷の線の state と値。線の上 (narrow・stop) か、設定の `age_minutes` を超えて走る
    タブの重い束が在れば WARN (= 束の持ち主と命令の頭を並べる)。`age_minutes` は器の設定の file (A) の値で、無ければ既定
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

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))

from load_line import STATE_UNDER, STATES, LoadLineConfig  # noqa: E402
from load_line_store import LoadLineStore  # noqa: E402

CAPACITY_TIMEOUT_SECONDS = 15
MINUTE_PREFIX_LENGTH = len("2026-12-06T10:00")
SAME_LOGIN_NOTE = "one login; the usage is one account's, a fallback gains nothing"
SECONDS_PER_MINUTE = 60
#: 線の上の時に名指す束の数
LOAD_TOP_COUNT = 3
BUNDLE_COMMAND_CHARACTERS = 60
LINE_NAMES = ("same_login", "compacted_first", "load")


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


def _number(value: object) -> str:
    """数を 1 桁の小数で書く (= 数でなければ `?`)。"""
    return f"{value:.1f}" if isinstance(value, (int, float)) and not isinstance(value, bool) else "?"


def bundle_text(bundle: dict) -> str:
    """束 1 つの短い名前 (= 持ち主・命令の頭・CPU%・経過)。"""
    owner = f"{bundle.get('name') or '?'} (outside tabs)" if bundle.get("outside") else (
        f"{bundle.get('name') or '?'} ({bundle.get('tab') or '?'})")
    age = bundle.get("age_seconds")
    minutes = f" {int(age // SECONDS_PER_MINUTE)}m" if isinstance(age, (int, float)) else ""
    command = str(bundle.get("command") or "")[:BUNDLE_COMMAND_CHARACTERS]
    orphaned = " orphaned" if bundle.get("orphaned") else ""
    return f"{owner} `{command}` {_number(bundle.get('cpu_percent'))}%{minutes}{orphaned}"


def load_line(capacity: dict[str, Any], config: LoadLineConfig) -> str:
    """`machine` の鍵から 1 行を作る。線の上なら上位の束、 age_minutes を超えたタブの束が在ればその束を WARN で名指す。"""
    machine = capacity.get("machine")
    if not isinstance(machine, dict) or machine.get("state") not in STATES:
        return "load: UNKNOWN (the answer has no machine part with a state; an older client)"
    state = machine["state"]
    values = (
        f"1m={_number(machine.get('load1'))} cores={machine.get('cores', '?')} tab_load={_number(machine.get('tab_load'))}"
        f" outside={_number(machine.get('outside_load'))} pressure={machine.get('pressure', '?')}"
        f" heavy_bundles={machine.get('tab_heavy_bundles', '?')}"
    )
    top = [bundle for bundle in machine.get("top") or [] if isinstance(bundle, dict)]
    long_seconds = config.age_minutes * SECONDS_PER_MINUTE
    long = [bundle for bundle in top if not bundle.get("outside")
            and isinstance(bundle.get("age_seconds"), (int, float)) and bundle["age_seconds"] > long_seconds]
    parts = []
    if state != STATE_UNDER:
        parts.append("top: " + ", ".join(bundle_text(bundle) for bundle in top[:LOAD_TOP_COUNT]) if top else "top: none")
    if long:
        parts.append(f"long>{config.age_minutes:.0f}m: " + ", ".join(bundle_text(bundle) for bundle in long))
    if not parts:
        return f"load: {state} {values}"
    return f"load: WARN {state} {values}; " + "; ".join(parts)


def load_config() -> LoadLineConfig:
    """器の設定の file (A) の値 (= 器の外か file が無ければ既定)。"""
    store = LoadLineStore.from_environment()
    tables = store.load_tables() if store else None
    return LoadLineConfig.from_tables(tables) if tables is not None else LoadLineConfig()


def capacity_lines(text: str, config: LoadLineConfig) -> list[str]:
    """答えの JSON の文字列から 3 行を作る。読めない時は 3 行とも UNKNOWN。"""
    try:
        capacity = json.loads(text)
    except ValueError:
        capacity = None
    if not isinstance(capacity, dict):
        return unknown_lines("the answer is not a JSON object")
    return [same_login_line(capacity), compacted_first_line(capacity), load_line(capacity, config)]


def unknown_lines(reason: str) -> list[str]:
    """3 行とも UNKNOWN にした行。"""
    return [f"{name}: UNKNOWN ({reason})" for name in LINE_NAMES]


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
        lines = capacity_lines(read_capacity_text(), load_config())
    except (OSError, subprocess.SubprocessError) as exc:
        lines = unknown_lines(f"the capacity answer could not be read: {type(exc).__name__}")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
