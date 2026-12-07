"""Name every shipped file without the `@machine-wide` mark that leans on a path carrying it, and every row of the
shipped declaration tables that a derivation without the marked paths reads as missing. Run by
`synced-paths-check.sh` (`task synced-paths`, a step of `task ci`).

The entry only: `shipped_tree.py` reads the listing and the shipped files, `machine_wide_uses.py` judges which
lines lean on a marked path (the forms it names are written there). A marked file that leans on another marked
file is not named. Prints `<file>:<line> uses <marked path>` per finding, after all of them exit 1; 0 when there
is none, 2 when `.synced-paths.txt` is missing.
"""

import sys

from machine_wide_uses import code_lines, contract_uses, layout_uses, listed_entries, use_patterns, uses
from shipped_tree import expand, load_listing, load_shipped, load_table

CONTRACTS_TABLE = ".tooling/contracts.base.txt"
LAYOUT_TABLE = ".tooling/layout.base.txt"


def main() -> int:
    listing = load_listing()
    if listing is None:
        print("error: .synced-paths.txt not found at the repo root", file=sys.stderr)
        return 2
    entries = listed_entries(listing)
    marked = [path for path, is_marked in entries if is_marked]
    marked_files = {f for path in marked for f in expand(path)}
    patterns = use_patterns(marked)
    unmarked_files = sorted({f for path, is_marked in entries if not is_marked for f in expand(path)} - marked_files)
    findings = []
    for path in unmarked_files:
        lines = code_lines(path, load_shipped(path))
        if lines is not None:
            findings.extend(f"{path}:{number} uses {used}" for number, used in uses(lines, patterns))
    for table, read in ((CONTRACTS_TABLE, contract_uses), (LAYOUT_TABLE, layout_uses)):
        text = load_table(table)
        if text is not None:
            findings.extend(f"{table}:{number} uses {used}" for number, used in read(text, marked))
    for finding in findings:
        print(f"  FAIL: {finding}")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
