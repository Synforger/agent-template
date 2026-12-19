"""client の `GET /capacity` (= `tabs capacity --json`) の 3 つの鍵を、起動の検査の 3 行にする。

startup-status.sh の `step_client_capacity` が呼ぶ。出すのは次の 3 行:
  - same_login: 同じログインに入った口座の組。組が在れば WARN (= 使用量は 1 口座分で、逃がしても得が無い)
  - compacted_first: 直近 7 日に、入れ替えの設定を持つタブで入れ替えより先に自動の要約が走った件数
  - load: 機械の部分 (`machine_load`。`machine` は機械の名前) の負荷の線の state と値。線の上 (narrow・stop) か、設定の
    `age_minutes` を超えて走るタブの重い束が在れば WARN (= 束のタブの id を並べ、命令の頭はこのタブの束だけに出す)。`age_minutes` は器の設定の file (A)
    の値で、無ければ既定。state が `unknown` (= 見張りが新しい状態の file を書いていない) なら、その理由の UNKNOWN に値を続ける。
    末尾に、通す口 (= 操作者の許可の窓) で通し始めた直近 7 日の数 `passes7d=<数>` (読めなければ `?`)
口が答えない・JSON が読めない・鍵が無い (= 古い client) 時は、その行を `UNKNOWN (<理由>)` にする (= clean とは言わない)。
`tabs` の命令が無い機械 (= client の外) では何も出さない。

3 行は出る場所が違う (= `load` は起動、 `same_login` は常駐、 `compacted_first` は締めの集計) ので、 `--only <行の名前>...` で
名指した行だけを出せる。 名前の無い呼びは 3 行とも出す。

  python3 .tooling/startup/client_capacity.py [--only <行の名前>...]
試験は環境変数 `CLIENT_CAPACITY_JSON` に答えの file を渡す (= あれば `tabs` を呼ばずにその中身を読む)。
"""

import json
import os
import subprocess
import sys
import time
from typing import Any

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))

from client_tabs import client_tabs  # noqa: E402
from load_line import PASS_RECORD_DAYS, SECONDS_PER_DAY, STATE_UNDER, STATES, LoadLineConfig  # noqa: E402
from load_line_store import LoadLineStore  # noqa: E402

CAPACITY_TIMEOUT_SECONDS = 15
MINUTE_PREFIX_LENGTH = len("2026-12-06T10:00")
SAME_LOGIN_NOTE = "one login; the usage is one account's, a fallback gains nothing"
SECONDS_PER_MINUTE = 60
#: 線の上の時に名指す束の数
LOAD_TOP_COUNT = 3
BUNDLE_COMMAND_CHARACTERS = 60
LINE_NAMES = ("same_login", "compacted_first", "load")
#: client の答えの中の機械の部分の鍵 (= `machine` は機械の名前の文字列)
MACHINE_LOAD_KEY = "machine_load"
#: 見張りが状態の file を書いていない (= 無い・古い) 時に client が返す state
STATE_UNKNOWN = "unknown"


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


def bundle_text(bundle: dict, own_tab: str | None) -> str:
    """束 1 つの短い名前。 命令の頭まで出すのはこのタブ (own_tab) の束だけで、 ほかのタブの束はタブの id と量、
    タブの外の物は名前と量だけ。 答えの名前・階層・作業の場所・命令は、 このタブの知らない境界の物でありうるため。"""
    tab = bundle.get("tab")
    if bundle.get("outside"):
        head = f"{bundle.get('name') or '?'} (outside tabs)"
    elif own_tab and tab == own_tab:
        head = f"this tab ({tab}) `{str(bundle.get('command') or '')[:BUNDLE_COMMAND_CHARACTERS]}`"
    else:
        head = f"tab {tab or '?'}"
    age = bundle.get("age_seconds")
    minutes = f" {int(age // SECONDS_PER_MINUTE)}m" if isinstance(age, (int, float)) else ""
    orphaned = " orphaned" if bundle.get("orphaned") else ""
    return f"{head} {_number(bundle.get('cpu_percent'))}%{minutes}{orphaned}"


def load_line(capacity: dict[str, Any], config: LoadLineConfig, passes: str, own_tab: str | None = None) -> str:
    """`machine_load` の鍵から 1 行を作る。線の上なら上位の束、 age_minutes を超えたタブの束が在ればその束を WARN で名指す。
    state が `unknown` なら見張りが書いていない理由の UNKNOWN に値を続け、 鍵が無い・知らない state なら古い client の UNKNOWN。
    passes は末尾に付ける通す口の数の欄 (= `passes7d=<数>`)。"""
    machine = capacity.get(MACHINE_LOAD_KEY)
    state = machine.get("state") if isinstance(machine, dict) else None
    if state not in (*STATES, STATE_UNKNOWN):
        return f"load: UNKNOWN (the answer has no {MACHINE_LOAD_KEY} part with a state; an older client) {passes}"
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
    if state not in (STATE_UNDER, STATE_UNKNOWN):
        parts.append("top: " + ", ".join(bundle_text(bundle, own_tab) for bundle in top[:LOAD_TOP_COUNT]) if top else "top: none")
    parts += parts_for_long(long, config, own_tab)
    if state == STATE_UNKNOWN:
        head = f"load: UNKNOWN (the load watch wrote no fresh state) {values}"
    elif parts:
        head = f"load: WARN {state} {values}"
    else:
        head = f"load: {state} {values}"
    return "; ".join([head, *parts]) + f" {passes}"


def parts_for_long(long: list[dict], config: LoadLineConfig, own_tab: str | None) -> list[str]:
    """age_minutes を超えたタブの束を名指す欄 (= 無ければ空)。"""
    return [f"long>{config.age_minutes:.0f}m: " + ", ".join(bundle_text(bundle, own_tab) for bundle in long)] if long else []


def passes_field() -> str:
    """通す口で通し始めた直近 7 日の数の欄 (= 器の外か印の folder が読めなければ `?`)。"""
    store = LoadLineStore.from_environment()
    count = store.count_passes_since(time.time() - PASS_RECORD_DAYS * SECONDS_PER_DAY) if store else None
    return f"passes7d={'?' if count is None else count}"


def load_config() -> LoadLineConfig:
    """器の設定の file (A) の値 (= 器の外か file が無ければ既定)。"""
    store = LoadLineStore.from_environment()
    tables = store.load_tables() if store else None
    return LoadLineConfig.from_tables(tables) if tables is not None else LoadLineConfig()


def capacity_lines(text: str, config: LoadLineConfig, passes: str, own_tab: str | None = None) -> list[str]:
    """答えの JSON の文字列から 3 行を作る。読めない時は 3 行とも UNKNOWN。"""
    try:
        capacity = json.loads(text)
    except ValueError:
        capacity = None
    if not isinstance(capacity, dict):
        return unknown_lines("the answer is not a JSON object", passes)
    return [same_login_line(capacity), compacted_first_line(capacity), load_line(capacity, config, passes, own_tab)]


def unknown_lines(reason: str, passes: str) -> list[str]:
    """3 行とも UNKNOWN にした行 (= `load:` の行の末尾には通す口の数の欄)。"""
    return [f"{name}: UNKNOWN ({reason})" + (f" {passes}" if name == "load" else "") for name in LINE_NAMES]


def read_capacity_text(tabs: str | None) -> str:
    """答えの JSON の文字列を読む。`CLIENT_CAPACITY_JSON` があればその file、無ければ `tabs` (= client の `tabs` の path) の `capacity --json`。"""
    fixture = os.environ.get("CLIENT_CAPACITY_JSON")
    if fixture:
        with open(fixture, encoding="utf-8") as fh:
            return fh.read()
    if tabs is None:
        raise FileNotFoundError("tabs")
    done = subprocess.run(
        [tabs, "capacity", "--json"],
        capture_output=True,
        text=True,
        timeout=CAPACITY_TIMEOUT_SECONDS,
        check=True,
    )
    return done.stdout


def only_lines(lines: list[str], names: list[str]) -> list[str]:
    """名指した名前の行だけ (= 名前が空なら全部)。"""
    return [line for line in lines if not names or line.split(":", 1)[0] in names]


def main(argv: list[str]) -> int:
    names = argv[1:] if argv[:1] == ["--only"] else []
    tabs = client_tabs()
    if not os.environ.get("CLIENT_CAPACITY_JSON") and tabs is None:
        return 0
    passes = passes_field()
    try:
        lines = capacity_lines(read_capacity_text(tabs), load_config(), passes, os.environ.get("PWA_SID") or None)
    except (OSError, subprocess.SubprocessError) as exc:
        lines = unknown_lines(f"the capacity answer could not be read: {type(exc).__name__}", passes)
    shown = only_lines(lines, names)
    if shown:
        print("\n".join(shown))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
