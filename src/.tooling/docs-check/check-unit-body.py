#!/usr/bin/env python3
"""Names each table of work units under `plans/` that lacks a column or breaks the rule of the columns (called by docs-check).

A unit whose body is not written is read as a child tab's, so a table of units must have the column for the reader to
see which units a head keeps and why (`.claude/skills/implementation-plan/SKILL.md`). A unit that the end of the plan
does not need must not hold a unit that does, so the table also has the column `終わり` (`要る` when the end condition
of the plan needs the unit, `後から載る` when it can land after the end) and the column `待つ` (the units it waits for,
joined by `・`, each with the reason written beside it as `名前 (中身: <what of that unit this one cannot be written
without>)`, or `—` for none). A unit is waited for only when its content is needed: a name and a shape that are fixed
are used under that name and not waited for, so a wait without the reason (`T1` alone) is not a wait. A table is a table of units when a cell of its header row is `単位` or
`作業単位`; it has the column when a cell is `体` or `手を動かす体` (and `終わり`, `待つ`). A cell is compared without `*`
and backquotes and without a trailing `(…)`, so `**作業単位**` and `体 (model)` count, and so does a value `要る (理由)`.
One TSV line is named for each of:
  - a table of units without the 体 column, and a table without the 終わり or the 待つ column (the line of the header row);
  - a row whose 終わり is neither `要る` nor `後から載る` (the line of the row);
  - a row whose 待つ names a unit without `(中身: <reason>)` beside it (the line of the row; `—` passes as before);
  - a row whose 終わり is `要る` and whose 待つ names a unit whose 終わり is `後から載る` (the line of the row).
A unit is named in 待つ by the head of its 単位 cell (the first word: `2b`, `U3`, `W1-2`); a name that no unit has is not
read for the later-unit rule (it still needs its reason). The reason may hold `・`: the cell is split at the `・`
outside parentheses. The rows `計` and `合計` are totals, not units, so they are not read.
It reads every `*.md` under `plans/` of the root and of every tier (sub-projects at any depth), at any depth inside
`plans/`, except under folders starting with `_` or `.` (`_archive/` holds finished plans). Tables inside a fenced code
block are not read.
The file is named check-*.py like the other docs-check steps, which docs-check runs by path and nothing imports.

Run: python3 .tooling/docs-check/check-unit-body.py [<root folder>]
Output: one TSV line (path:line <TAB> message) for each finding above, nothing when none is. The exit code is always 0;
the caller decides.
"""

import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "lib"))
from tier_paths import tier_folders  # noqa: E402

PLANS_FOLDER = "plans"
UNIT_HEADERS = ("単位", "作業単位")
BODY_HEADERS = ("体", "手を動かす体")
END_HEADER = "終わり"
WAIT_HEADER = "待つ"
END_NEEDED = "要る"
END_LATER = "後から載る"
NO_WAIT_MARKS = ("—", "-", "")
WAIT_SEPARATOR = "・"
TOTAL_LABELS = ("計", "合計")
HELD_BACK_PREFIXES = ("_", ".")
FENCE = re.compile(r"^\s*(```|~~~)")
SEPARATOR_CELL = re.compile(r"^:?-{1,}:?$")
TRAILING_PARENTHESES = re.compile(r"\s*[(（][^()（）]*[)）]\s*$")
WAIT_REASON_MARK = "中身"
WAIT_REASON = re.compile(rf"^{WAIT_REASON_MARK}\s*[:：]\s*\S")
OPEN_PARENTHESES = "(（"
CLOSE_PARENTHESES = ")）"


def compare_form(cell: str) -> str:
    """A cell without `*` and backquotes and without a trailing `(…)`, stripped."""
    return TRAILING_PARENTHESES.sub("", cell.replace("*", "").replace("`", "")).strip()


def header_cells(line: str) -> list[str]:
    """The cells of a table row, compared form: stripped, without `*` and backquotes and without a trailing `(…)`."""
    return [compare_form(cell) for cell in line.strip().strip("|").split("|")]


def row_cells(line: str) -> list[str]:
    """The cells of a table row split at the `|` outside backquotes, stripped."""
    cells = []
    current = []
    is_in_code = False
    for char in line.strip().strip("|"):
        if char == "`":
            is_in_code = not is_in_code
        if char == "|" and not is_in_code:
            cells.append("".join(current).strip())
            current = []
        else:
            current.append(char)
    cells.append("".join(current).strip())
    return cells


def is_separator_row(line: str) -> bool:
    """True when line is the row under a header (`|---|:--:|`)."""
    stripped = line.strip()
    if not stripped.startswith("|"):
        return False
    return all(SEPARATOR_CELL.match(cell.strip()) for cell in stripped.strip("|").split("|"))


@dataclass(frozen=True)
class UnitTable:
    """A table of units: its header cells (compared form), the 1-based line of the header and its rows (line, cells)."""

    header_line: int
    headers: list[str]
    rows: list[tuple[int, list[str]]]


def unit_tables(lines: list[str]) -> list[UnitTable]:
    """The tables of units of a file (a header cell `単位` or `作業単位`), outside code blocks."""
    found = []
    is_in_code_block = False
    for index, line in enumerate(lines):
        if FENCE.match(line):
            is_in_code_block = not is_in_code_block
            continue
        if is_in_code_block or not line.strip().startswith("|"):
            continue
        if index + 1 >= len(lines) or not is_separator_row(lines[index + 1]):
            continue
        if index > 0 and lines[index - 1].strip().startswith("|"):
            continue
        headers = header_cells(line)
        if not any(cell in UNIT_HEADERS for cell in headers):
            continue
        rows = []
        for row_index in range(index + 2, len(lines)):
            if not lines[row_index].strip().startswith("|"):
                break
            rows.append((row_index + 1, row_cells(lines[row_index])))
        found.append(UnitTable(index + 1, headers, rows))
    return found


def cell_at(cells: list[str], index: int) -> str:
    """The cell at index, an empty string when the row is shorter."""
    return cells[index] if index < len(cells) else ""


def unit_head(cell: str) -> str:
    """The name of a unit: the first word of its 単位 cell without `*` and backquotes."""
    words = cell.replace("*", "").replace("`", "").split()
    return words[0] if words else ""


def wait_entries(cell: str) -> list[str]:
    """The entries of a 待つ cell: split at the `・` outside parentheses, stripped, without the marks that mean none."""
    entries = []
    current = []
    depth = 0
    for char in cell:
        if char in OPEN_PARENTHESES:
            depth += 1
        elif char in CLOSE_PARENTHESES:
            depth = max(depth - 1, 0)
        if char == WAIT_SEPARATOR and depth == 0:
            entries.append("".join(current).strip())
            current = []
        else:
            current.append(char)
    entries.append("".join(current).strip())
    return [entry for entry in entries if compare_form(entry) not in NO_WAIT_MARKS]


def split_entry(entry: str) -> tuple[str, str | None]:
    """(unit name, reason) of one 待つ entry `T1 (中身: …)`; the reason is None when no parentheses close the entry."""
    match = re.match(r"^(?P<name>[^(（]*?)\s*[(（](?P<reason>.*)[)）]$", entry)
    if not match:
        return entry.replace("*", "").replace("`", "").strip(), None
    return match["name"].replace("*", "").replace("`", "").strip(), match["reason"].strip()


def has_wait_reason(reason: str | None) -> bool:
    """True when the reason of a wait says which content is needed (`中身: …` with some text)."""
    return reason is not None and WAIT_REASON.match(reason) is not None


def table_findings(table: UnitTable) -> list[tuple[int, str]]:
    """(line, message) for each finding of one table of units."""
    found = []
    if not any(cell in BODY_HEADERS for cell in table.headers):
        found.append((table.header_line, "unit table without a 体 column; write the body of each unit "
                      "(子 (model・同時の数) / 頭 (理由) / 持ち主のタブ <名>)"))
    missing = [name for name in (END_HEADER, WAIT_HEADER) if name not in table.headers]
    if missing:
        found.append((table.header_line, f"unit table without a {END_HEADER} or {WAIT_HEADER} column "
                      f"(missing: {', '.join(missing)}); add 終わり "
                      f"({END_NEEDED} / {END_LATER}) and 待つ (the units it waits for joined by {WAIT_SEPARATOR}, "
                      "or —)"))
        return found
    unit_index = next(i for i, cell in enumerate(table.headers) if cell in UNIT_HEADERS)
    end_index = table.headers.index(END_HEADER)
    wait_index = table.headers.index(WAIT_HEADER)
    unit_rows = [(line, cells) for line, cells in table.rows if unit_head(cell_at(cells, unit_index)) not in TOTAL_LABELS]
    ends = {unit_head(cell_at(cells, unit_index)): compare_form(cell_at(cells, end_index)) for _, cells in unit_rows}
    for line, cells in unit_rows:
        name = unit_head(cell_at(cells, unit_index))
        end = compare_form(cell_at(cells, end_index))
        if end not in (END_NEEDED, END_LATER):
            found.append((line, f"unit {name}: 終わり is `{end}`, not {END_NEEDED} or {END_LATER}"))
            continue
        waits = [split_entry(entry) for entry in wait_entries(cell_at(cells, wait_index))]
        bare = [wait for wait, reason in waits if not has_wait_reason(reason)]
        if bare:
            found.append((line, f"unit {name}: 待つ names {WAIT_SEPARATOR.join(bare)} without the reason; write "
                          f"`{bare[0]} ({WAIT_REASON_MARK}: <what of {bare[0]} this unit cannot be written without>)`, "
                          "or — when only its name and shape are used (a name and a shape that are fixed are not waited for)"))
        if end != END_NEEDED:
            continue
        later = [wait for wait, _ in waits if ends.get(wait) == END_LATER]
        if later:
            found.append((line, f"unit {name} (終わり {END_NEEDED}) waits for {WAIT_SEPARATOR.join(later)} "
                          f"(終わり {END_LATER}); the end of the plan must not wait for a unit that can land after it"))
    return found


def plan_files(plans: Path) -> list[Path]:
    """The `*.md` files under plans at any depth, sorted, skipping folders that start with `_` or `.`."""
    files = []
    for folder, subfolders, names in os.walk(plans):
        subfolders[:] = sorted(name for name in subfolders if not name.startswith(HELD_BACK_PREFIXES))
        files.extend(Path(folder) / name for name in names if name.endswith(".md"))
    return sorted(files)


def findings(root: Path) -> list[tuple[str, str]]:
    """(path:line from root, message) for each finding in the tables of units of the plans of root and the tiers."""
    found = []
    for tier in [root, *tier_folders(root)]:
        for path in plan_files(tier / PLANS_FOLDER):
            try:
                lines = path.read_text(encoding="utf-8").splitlines()
            except (OSError, UnicodeDecodeError):
                continue
            relative = path.relative_to(root).as_posix()
            for table in unit_tables(lines):
                found.extend((f"{relative}:{line}", message) for line, message in table_findings(table))
    return found


def main() -> None:
    """Checks the root given as the argument (the current folder when none) and prints each finding."""
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(".")
    if not root.is_dir():
        # a file named here would walk nothing and print nothing, which reads as a pass
        sys.exit(f"check-unit-body: {root} is not a folder; give the root of the agent (it checks every plan under it)")
    for path, message in findings(root):
        print(f"{path}\t{message}")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # a fault in this check must not stop docs-check
        print(f"check-unit-body: {exc}", file=sys.stderr)
