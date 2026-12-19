"""起動の検査の行が何回の起動で続けて赤かを決める判定 (= file にも外の命令にも触らない)。

入口は `startup/unresolved.py`、 記録の読み書きは `unresolved_store.py`。 鍵は頭の行の名前で、 括弧が続けば括弧まで
(= `unchecked_repos`、 `tool_actions(repo)`)。 `others:` の行・字下げの詳細の行・印のある決まりにだけ当たる行は数えない。
試験は tests/test-unresolved.sh。
"""
from __future__ import annotations

import json
import re
from collections.abc import Iterable

KEPT_STARTS = 20
LINE_HEAD = "unresolved:"
START_UNIT = "起動"
CLOSE_UNIT = "締め"
OTHERS_HEAD = "others:"
CLOSED_STATE = "closed"
# Deck の行の状態のうち、 閉じた物 (= `closed` の 1 語に寄せる)
DECK_CLOSED_STATES = frozenset({"done", "cancelled"})
UNKNOWN_STATE = "state unknown"
MIN_STREAK = 2
ROW_KEY = re.compile(r"[A-Za-z][\w-]*(?:\([^)]*\))?")


def hit_keys(status: list[str], entries: Iterable[tuple[str, re.Pattern[str], bool]]) -> list[str]:
    """検査の行のうち決まりに当たった頭の行の鍵を、 出た順に重なり無しで。

    `entries` は決まりの (行の頭, 正規表現, 印があるか)。 印の決まりは数えない。"""
    counted = [(prefix, pattern) for prefix, pattern, is_marked in entries if not is_marked]
    keys: list[str] = []
    for line in status:
        if not line or line[0].isspace() or line.startswith(OTHERS_HEAD):
            continue
        if not any(line.startswith(prefix) and pattern.search(line) for prefix, pattern in counted):
            continue
        found = ROW_KEY.match(line)
        if found and found.group(0) not in keys:
            keys.append(found.group(0))
    return keys


def streak(starts: list[dict], key: str) -> list[dict]:
    """最新の起動から遡って、 その鍵が続けて当たった起動 (= 古い順)。"""
    run: list[dict] = []
    for start in reversed(starts):
        if key not in start.get("keys", []):
            break
        run.insert(0, start)
    return run


def row_state(show_output: str | None) -> str:
    """`tabs deck show <id> --json` の出力 → Deck の行の状態 (= 済と取りやめは `closed`)。 読めなければ `state unknown`。"""
    try:
        state = json.loads(show_output or "")["item"]["state"]
    except (ValueError, KeyError, TypeError):
        return UNKNOWN_STATE
    if not isinstance(state, str) or not state:
        return UNKNOWN_STATE
    return CLOSED_STATE if state in DECK_CLOSED_STATES else state


def routed_rows(starts: list[dict], routes: dict[str, str]) -> set[str]:
    """今回の起動で続く鍵のうち、 Deck の行に結んだ物の行の id (= 状態を訊く行)。"""
    keys = starts[-1].get("keys", []) if starts else []
    return {routes[key] for key in keys if key in routes and len(streak(starts, key)) >= MIN_STREAK}


def unresolved_lines(starts: list[dict], routes: dict[str, str], states: dict[str, str], unit: str = START_UNIT) -> list[str]:
    """今回の起動 (= `starts` の最後) で 2 回以上続く鍵の行。 `states` は結んだ行の状態 (= 行の id ごと)。
    `unit` は続いた回の数え方の語 (= 起動の記録なら `起動`、 締めの記録なら `締め`)。"""
    if not starts:
        return []
    lines: list[str] = []
    for key in starts[-1].get("keys", []):
        run = streak(starts, key)
        if len(run) < MIN_STREAK:
            continue
        row = routes.get(key)
        state = states.get(row, UNKNOWN_STATE) if row else None
        if row and state != CLOSED_STATE:
            lines.append(f"{LINE_HEAD} {key} routed {row} ({state})")
        else:
            first = run[0].get("at", "")[5:10] or "?"
            lines.append(f"{LINE_HEAD} {key} {len(run)} 回の{unit}で続く (最初 {first})")
    return lines


def tier_file_stem(tier: str) -> str:
    """階層 → 記録の file 名の頭 (= `tiers/AP` → `tiers--AP`)。"""
    return tier.replace("/", "--")
