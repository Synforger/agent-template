"""計画の file の単位の表と波の表を読み解き、波ごとの進みの木に組む。

file にも時計にも触らない判定だけの file で、呼ぶのは work/plan_run.py。表は Markdown の `|` 区切りで、
列は見出しの名前で引く (列の順が変わっても読める)。済みの印は状態の欄の頭の ✅ で、ほかは全部まだ。
単位の実績 (始まりと終わりの記録の行。読み書きは lib/unit_runs.py) から、単位ごとの最後の実績と、まだの単位に添える
同じ種類 (持つタブ) の済んだ単位の実績の中央値も出す。実績の無い種類は「無し」で、手の見積もりや 0 で埋めない。
上限としてしか言えない実績 (呼ぶ側が口座で決める) と、それを含む中央値には「≤」を付ける。
"""

import re
import statistics
from dataclasses import dataclass

DONE_MARK = "✅"
OPEN_MARK = "⬜"
COLUMN_ID = "単位"
COLUMN_BODY = "中身"
COLUMN_OWNER = "持つタブ"
COLUMN_AFTER = "何の後か"
COLUMN_ESTIMATE = "見積もり"
COLUMN_STATE = "状態"
NO_PREDECESSOR = "-"
TITLE_ENDS = re.compile(r"[:：。(]")
TITLE_MAX_CHARS = 40
NOTE_MAX_CHARS = 30
CELL_BORDER = re.compile(r"(?<!\\)\|")
SEPARATOR_ROW = re.compile(r"^[\s|:-]+$")
ESTIMATE_PCT = re.compile(r"(\d+(?:\.\d+)?)\s*%")
WAVE_OF_NAME = re.compile(r"^(W\d+)\s+(.+)$")
EVENT_START = "start"
EVENT_END = "end"
NO_ACTUAL = "実績 無し"
UPPER_BOUND_MARK = "≤"


@dataclass(frozen=True)
class Unit:
    """単位の表の 1 行。"""

    unit_id: str
    wave: str
    title: str
    owner: str
    after: str
    estimate_pct: float | None
    is_done: bool
    note: str


def parse_units(text: str, heading: str) -> list[Unit]:
    """`heading` で始まる見出しの節の最初の表から、単位を表の順に返す。節か表が無ければ空。"""
    rows = _table_rows(text, heading)
    if not rows:
        return []
    columns = {name: index for index, name in enumerate(rows[0])}
    if COLUMN_ID not in columns or COLUMN_STATE not in columns:
        return []
    units: list[Unit] = []
    for cells in rows[1:]:
        unit_id = cell(cells, columns, COLUMN_ID)
        if not unit_id:
            continue
        state = cell(cells, columns, COLUMN_STATE)
        estimate = ESTIMATE_PCT.search(cell(cells, columns, COLUMN_ESTIMATE))
        units.append(
            Unit(
                unit_id=unit_id,
                wave=unit_id.split("-", 1)[0],
                title=TITLE_ENDS.split(cell(cells, columns, COLUMN_BODY), 1)[0].strip()[:TITLE_MAX_CHARS],
                owner=cell(cells, columns, COLUMN_OWNER),
                after=cell(cells, columns, COLUMN_AFTER),
                estimate_pct=float(estimate.group(1)) if estimate else None,
                is_done=state.startswith(DONE_MARK),
                note=state.removeprefix(OPEN_MARK).strip()[:NOTE_MAX_CHARS],
            )
        )
    return units


def parse_wave_names(text: str, heading: str) -> dict[str, str]:
    """`heading` で始まる見出しの節の最初の表の 1 列目 (`W0 <名前>`) から、波の id → 名前を返す。"""
    names: dict[str, str] = {}
    for cells in _table_rows(text, heading)[1:]:
        found = WAVE_OF_NAME.match(cells[0]) if cells else None
        if found:
            names[found.group(1)] = found.group(2)
    return names


def runs_of_plan(runs: list[dict], plan: str, default_plan: str) -> list[dict]:
    """`plan` (agent の folder からの相対 path) の計画の行だけを、古い順のまま返す。`plan` の欄の無い行は設定の計画 (`default_plan`) の行。"""
    return [row for row in runs if (row.get("plan") or default_plan) == plan]


def last_start(runs: list[dict], unit_id: str) -> dict | None:
    """その単位の最後の始まりの行 (= 後に終わりの行が無い物)。無ければ None。"""
    found = None
    for row in runs:
        if row.get("unit") != unit_id:
            continue
        found = row if row.get("event") == EVENT_START else None
    return found


def actual_pcts(runs: list[dict]) -> dict[str, float]:
    """単位ごとの、最後の終わりの行の実績 (公式の %)。% に直せなかった終わりは数えない。"""
    actuals: dict[str, float] = {}
    for row in runs:
        if row.get("event") == EVENT_END and isinstance(row.get("pct"), (int, float)):
            actuals[row["unit"]] = float(row["pct"])
    return actuals


def upper_bound_units(runs: list[dict], accounts: list[str]) -> set[str]:
    """`actual_pcts` が返す実績が、`accounts` の口座の物である単位。"""
    last_accounts = {row["unit"]: row.get("account") for row in runs
                     if row.get("event") == EVENT_END and isinstance(row.get("pct"), (int, float))}
    return {unit_id for unit_id, account in last_accounts.items() if account in accounts}


def kind_medians(units: list[Unit], actuals: dict[str, float]) -> dict[str, tuple[float, int]]:
    """持つタブごとの、済んだ単位の実績の中央値と本数。"""
    by_owner: dict[str, list[float]] = {}
    for unit in units:
        if unit.is_done and unit.unit_id in actuals:
            by_owner.setdefault(unit.owner, []).append(actuals[unit.unit_id])
    return {owner: (statistics.median(values), len(values)) for owner, values in by_owner.items()}


def status_lines(
    units: list[Unit], wave_names: dict[str, str], actuals: dict[str, float] | None = None, upper_bounds: set[str] | None = None
) -> list[str]:
    """数の 1 行と、波ごとの ✅/⬜ の木を返す。まだの単位には持つタブ・見積もり・実績の中央値・何の後かを、
    済んだ単位には実績を添える。`upper_bounds` の単位の実績と、それを含む中央値には「≤」を付ける。"""
    actuals = actuals or {}
    upper_bounds = upper_bounds or set()
    medians = kind_medians(units, actuals)
    bounded_owners = {unit.owner for unit in units if unit.is_done and unit.unit_id in actuals and unit.unit_id in upper_bounds}
    open_units = [unit for unit in units if not unit.is_done]
    left_pct = sum(unit.estimate_pct or 0.0 for unit in open_units)
    lines = [f"plan_status: {DONE_MARK} {len(units) - len(open_units)} / {OPEN_MARK} {len(open_units)} (単位 {len(units)}・残りの見積もり {left_pct:.1f}%)"]
    waves: dict[str, list[Unit]] = {}
    for unit in units:
        waves.setdefault(unit.wave, []).append(unit)
    for wave, members in waves.items():
        done_count = sum(unit.is_done for unit in members)
        mark = DONE_MARK if done_count == len(members) else OPEN_MARK
        name = f" {wave_names[wave]}" if wave in wave_names else ""
        lines.append(f"{mark} {wave}{name} {done_count}/{len(members)}")
        lines.extend(f"  {_unit_line(unit, actuals, medians, upper_bounds, bounded_owners)}" for unit in members)
    return lines


def _unit_line(
    unit: Unit, actuals: dict[str, float], medians: dict[str, tuple[float, int]], upper_bounds: set[str], bounded_owners: set[str]
) -> str:
    if unit.is_done:
        bound = UPPER_BOUND_MARK if unit.unit_id in upper_bounds else ""
        actual = f" [実績 {bound}{actuals[unit.unit_id]:.2f}%]" if unit.unit_id in actuals else ""
        return f"{DONE_MARK} {unit.unit_id} {unit.title}{actual}"
    median = medians.get(unit.owner)
    bound = UPPER_BOUND_MARK if unit.owner in bounded_owners else ""
    facts = [
        unit.owner,
        f"{unit.estimate_pct:g}%" if unit.estimate_pct is not None else "",
        f"実績の中央値 {bound}{median[0]:.2f}% ({median[1]} 本)" if median else NO_ACTUAL,
    ]
    if unit.after and unit.after != NO_PREDECESSOR:
        facts.append(f"{unit.after} の後")
    if unit.note:
        facts.append(unit.note)
    return f"{OPEN_MARK} {unit.unit_id} {unit.title} [{'・'.join(fact for fact in facts if fact)}]"


def _table_rows(text: str, heading: str) -> list[list[str]]:
    """見出しが `heading` で始まる節の最初の表を、行ごとの欄の並びで返す (頭の行を含み、区切りの行は除く)。"""
    rows: list[list[str]] = []
    in_section = False
    for line in text.splitlines():
        if line.startswith("#"):
            if in_section:
                break
            in_section = line.lstrip("#").strip().startswith(heading)
            continue
        if not in_section:
            continue
        if line.startswith("|"):
            if not SEPARATOR_ROW.match(line):
                rows.append([cell.strip() for cell in CELL_BORDER.split(line.strip())[1:-1]])
        elif rows:
            break
    return rows


def cell(cells: list[str], columns: dict[str, int], name: str) -> str:
    index = columns.get(name)
    return cells[index] if index is not None and index < len(cells) else ""
