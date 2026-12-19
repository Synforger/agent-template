"""計画の md の単位の表 (見積もりの列を持つ表) から、単位ごとの 見込み・実績・状態 と、計と、見積もりのずれを行に組む。

file にも時計にも触らない判定だけの file で、呼ぶのは work/plan_run.py の `status <計画の md>`。表は見出しの行に `単位` と
`見積もり` の列を持つ最初の表で、列は名前で引く。見込みは見積もりの欄の `%` の値で、読めない行 (単位が空・% が無い) は
数えずに本数だけを出す。状態は単位の始まりと終わりの記録 (lib/unit_runs.py) の最後の行で決める (無い = 始めていない、
始まり = 走っている、終わり = 終わった)。実績は 7 日枠の % (呼ぶ側が測って渡す。ドルは扱わない)。上限としてしか言えない実績と、
それを含む計には「≤」を付ける。
"""

import re
from dataclasses import dataclass

from plan_units import (
    CELL_BORDER,
    COLUMN_BODY,
    COLUMN_ESTIMATE,
    COLUMN_ID,
    ESTIMATE_PCT,
    EVENT_END,
    EVENT_START,
    SEPARATOR_ROW,
    TITLE_MAX_CHARS,
    UPPER_BOUND_MARK,
    cell,
)

STATE_NOT_STARTED = "始めていない"
STATE_RUNNING = "走っている"
STATE_DONE = "終わった"
DRIFT_LIMIT = 2.0
DRIFT_MARK = "⚠"
PCT_UNKNOWN = "% に直せない"
TITLE_ENDS = re.compile(r"[。(（]")
FENCE = re.compile(r"^\s*(```|~~~)")


@dataclass(frozen=True)
class CostUnit:
    """見積もりの表の読めた 1 行。"""

    unit_id: str
    title: str
    estimate_pct: float


@dataclass(frozen=True)
class Actual:
    """単位の実績。`pct` は 7 日枠の % (% に直せない時は None)。`is_bound` は上限としてしか言えない時。"""

    pct: float | None
    is_bound: bool = False


def read_units(text: str) -> tuple[list[CostUnit], int]:
    """見積もりの表から、読めた単位 (表の順) と、読めなかった行の数を返す。表が無ければ ([], 0)。"""
    rows = _estimate_table(text)
    if not rows:
        return [], 0
    columns = {name: index for index, name in enumerate(rows[0])}
    units: list[CostUnit] = []
    unreadable = 0
    for cells in rows[1:]:
        unit_id = cell(cells, columns, COLUMN_ID)
        estimate = ESTIMATE_PCT.search(cell(cells, columns, COLUMN_ESTIMATE))
        if not unit_id or estimate is None:
            unreadable += 1
            continue
        title = TITLE_ENDS.split(cell(cells, columns, COLUMN_BODY), 1)[0].strip()[:TITLE_MAX_CHARS]
        units.append(CostUnit(unit_id, title, float(estimate.group(1))))
    return units, unreadable


def unit_states(runs: list[dict]) -> dict[str, str]:
    """単位ごとの状態。記録に在る単位だけを返す (在らない単位は呼ぶ側が「始めていない」と読む)。最後の行が始まりなら走っている。"""
    states: dict[str, str] = {}
    for row in runs:
        event = row.get("event")
        if event in (EVENT_START, EVENT_END) and "unit" in row:
            states[row["unit"]] = STATE_RUNNING if event == EVENT_START else STATE_DONE
    return states


def drift_ratios(units: list[CostUnit], states: dict[str, str], actuals: dict[str, Actual]) -> list[tuple[CostUnit, float]]:
    """終わった単位の 実績 ÷ 見込み (表の順)。実績が % に直せていない単位と、見込みが 0 の単位は入れない。"""
    ratios: list[tuple[CostUnit, float]] = []
    for unit in units:
        actual = actuals.get(unit.unit_id)
        if states.get(unit.unit_id) == STATE_DONE and actual is not None and actual.pct is not None and unit.estimate_pct > 0:
            ratios.append((unit, actual.pct / unit.estimate_pct))
    return ratios


def cost_lines(
    units: list[CostUnit], unreadable: int, states: dict[str, str], actuals: dict[str, Actual], cap_line: str
) -> list[str]:
    """単位ごとの 1 行・計・上限までの残り (`cap_line` をそのまま)・見積もりのずれ・読めなかった行の数を、この順に返す。"""
    lines = [_unit_line(unit, states.get(unit.unit_id, STATE_NOT_STARTED), actuals.get(unit.unit_id)) for unit in units]
    lines.append(_total_line(units, states, actuals))
    lines.append(cap_line)
    lines.append(_drift_line(drift_ratios(units, states, actuals)))
    lines.append(f"読めなかった行: {unreadable} 行 (単位が空か、見積もりに % が無い行は数えていない)")
    return lines


def _unit_line(unit: CostUnit, state: str, actual: Actual | None) -> str:
    return f"  {unit.unit_id} [{state}] 見込み {unit.estimate_pct:.2f}%・実績 {_actual_text(state, actual)}・{unit.title}"


def _actual_text(state: str, actual: Actual | None) -> str:
    if state == STATE_NOT_STARTED:
        return "無し"
    if actual is None or actual.pct is None:
        return PCT_UNKNOWN
    bound = UPPER_BOUND_MARK if actual.is_bound else ""
    return f"{bound}{actual.pct:.2f}%" + ("(途中)" if state == STATE_RUNNING else "")


def _total_line(units: list[CostUnit], states: dict[str, str], actuals: dict[str, Actual]) -> str:
    counts = {state: sum(1 for unit in units if states.get(unit.unit_id, STATE_NOT_STARTED) == state)
              for state in (STATE_DONE, STATE_RUNNING, STATE_NOT_STARTED)}
    known = [actuals[unit.unit_id] for unit in units if unit.unit_id in actuals and actuals[unit.unit_id].pct is not None]
    bound = UPPER_BOUND_MARK if any(actual.is_bound for actual in known) else ""
    unknown = sum(1 for unit in units if unit.unit_id in actuals and actuals[unit.unit_id].pct is None)
    unknown_note = f"・{PCT_UNKNOWN}単位 {unknown} 本は足していない" if unknown else ""
    spent = sum(actual.pct or 0.0 for actual in known)
    return (f"計: 見込み {sum(unit.estimate_pct for unit in units):.2f}% / 実績 {bound}{spent:.2f}%"
            f" (単位 {len(units)}・{STATE_DONE} {counts[STATE_DONE]}・{STATE_RUNNING} {counts[STATE_RUNNING]}"
            f"・{STATE_NOT_STARTED} {counts[STATE_NOT_STARTED]}{unknown_note})")


def _drift_line(ratios: list[tuple[CostUnit, float]]) -> str:
    if not ratios:
        return "見積もりのずれ (終わった単位の 実績 ÷ 見込み): 終わった単位に実績が無い"
    shown = " / ".join(f"{unit.unit_id} {ratio:.2f} 倍{' ' + DRIFT_MARK if ratio > DRIFT_LIMIT else ''}" for unit, ratio in ratios)
    over = sum(1 for _, ratio in ratios if ratio > DRIFT_LIMIT)
    return f"見積もりのずれ (終わった単位の 実績 ÷ 見込み。{DRIFT_LIMIT:g} 倍を超えた物に {DRIFT_MARK}): {shown}・超えた {over} 本 / {len(ratios)} 本"


def _estimate_table(text: str) -> list[list[str]]:
    """見出しの行に `単位` と `見積もり` を持つ最初の表を、行ごとの欄の並びで返す (頭の行を含み、区切りの行は除く)。無ければ空。"""
    table: list[list[str]] = []
    in_fence = False
    for line in [*text.splitlines(), ""]:
        if FENCE.match(line):
            in_fence = not in_fence
        if not in_fence and line.startswith("|"):
            if not SEPARATOR_ROW.match(line):
                table.append([cell.strip() for cell in CELL_BORDER.split(line.strip())[1:-1]])
            continue
        if table and COLUMN_ID in table[0] and COLUMN_ESTIMATE in table[0]:
            return table
        table = []
    return []

