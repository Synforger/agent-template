"""起動の検査の行が何回の起動で続けて赤かを決める判定 (= file にも外の命令にも触らない)。

入口は `startup/unresolved.py`、 記録の読み書きは `unresolved_store.py`。 鍵は頭の行の名前で、 括弧が続けば括弧まで
(= `unchecked_repos`、 `tool_actions(repo)`)。 `others:` の行・字下げの詳細の行・操作者の手を待つ印の決まりにだけ当たる行は数えない。
試験は tests/test-unresolved.sh。
"""
from __future__ import annotations

import re
from collections.abc import Iterable

KEPT_STARTS = 20
LINE_HEAD = "unresolved:"
OTHERS_HEAD = "others:"
CLOSED_STATE = "closed"
UNKNOWN_STATE = "state unknown"
MIN_STREAK = 2
ROW_KEY = re.compile(r"[A-Za-z][\w-]*(?:\([^)]*\))?")
TICKET_HEAD = re.compile(r"^票 \S+ \((?P<state>[^)\s/]+)")


def hit_keys(status: list[str], entries: Iterable[tuple[str, re.Pattern[str], bool]]) -> list[str]:
    """検査の行のうち決まりに当たった頭の行の鍵を、 出た順に重なり無しで。

    `entries` は決まりの (行の頭, 正規表現, 操作者の手を待つ印)。 印の決まりは数えない。"""
    counted = [(prefix, pattern) for prefix, pattern, waits_on_operator in entries if not waits_on_operator]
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


def ticket_state(show_output: str | None) -> str:
    """`tabs ticket show` の出力 → 票の状態。 読めなければ `state unknown`。"""
    found = TICKET_HEAD.match(show_output or "")
    return found.group("state") if found else UNKNOWN_STATE


def routed_tickets(starts: list[dict], routes: dict[str, str]) -> set[str]:
    """今回の起動で続く鍵のうち、 票に結んだ物の票の id (= 状態を訊く票)。"""
    keys = starts[-1].get("keys", []) if starts else []
    return {routes[key] for key in keys if key in routes and len(streak(starts, key)) >= MIN_STREAK}


def unresolved_lines(starts: list[dict], routes: dict[str, str], states: dict[str, str]) -> list[str]:
    """今回の起動 (= `starts` の最後) で 2 回以上続く鍵の行。 `states` は結んだ票の状態 (= 票の id ごと)。"""
    if not starts:
        return []
    lines: list[str] = []
    for key in starts[-1].get("keys", []):
        run = streak(starts, key)
        if len(run) < MIN_STREAK:
            continue
        ticket = routes.get(key)
        state = states.get(ticket, UNKNOWN_STATE) if ticket else None
        if ticket and state != CLOSED_STATE:
            lines.append(f"{LINE_HEAD} {key} routed {ticket} ({state})")
        else:
            first = run[0].get("at", "")[5:10] or "?"
            lines.append(f"{LINE_HEAD} {key} {len(run)} 回の起動で続く (最初 {first})")
    return lines


def tier_file_stem(tier: str) -> str:
    """階層 → 記録の file 名の頭 (= `projects/AP` → `projects--AP`)。"""
    return tier.replace("/", "--")
