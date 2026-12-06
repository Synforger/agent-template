#!/usr/bin/env python3
"""Names the tiers whose `plans/` or `research/` holds more than BARE_FILES_MAX loose `*.md` files (called by docs-check).

Files of one theme that sit side by side in the folder cannot be told apart from the rest, and the operator stops
opening the folder. The layout declaration (`layout.base.txt`) allows any number of `*.md` there, so the count is made here.
It counts the root and every tier (sub-projects at any depth): the `*.md` files directly under `plans/` and `research/`.
Files starting with `_` (`_README.md`, `_template.md`) and files inside a folder are not counted.

Run: python3 .tooling/docs-check/check-bare-files.py [<root folder>]
Output: one TSV line (path <TAB> message) for each folder over the limit, nothing when none is. The exit code is always 0;
the caller decides.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "lib"))
from tier_paths import tier_folders  # noqa: E402

BARE_FILES_MAX = 8
CHECKED_FOLDERS = ("plans", "research")
HELD_BACK_PREFIX = "_"


def bare_markdown_names(folder: Path) -> list[str]:
    """Names of the `*.md` files directly under folder, sorted, without those starting with `_`. Empty when folder is missing."""
    try:
        return sorted(f.name for f in folder.glob("*.md") if f.is_file() and not f.name.startswith(HELD_BACK_PREFIX))
    except OSError:
        return []


def findings(root: Path) -> list[tuple[str, str]]:
    """(path from root, message) for each `plans/` or `research/` of the root and the tiers that is over BARE_FILES_MAX."""
    found = []
    for tier in [root, *tier_folders(root)]:
        for name in CHECKED_FOLDERS:
            names = bare_markdown_names(tier / name)
            if len(names) > BARE_FILES_MAX:
                path = (tier / name).relative_to(root).as_posix()
                found.append((path + "/", f"bare files: {len(names)} *.md directly under it (limit {BARE_FILES_MAX}); "
                              f"move the files of one theme into a <theme>/ folder"))
    return found


def main() -> None:
    """Checks the root given as the argument (the current folder when none) and prints each folder over the limit."""
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(".")
    for path, message in findings(root):
        print(f"{path}\t{message}")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # a fault in this check must not stop docs-check
        print(f"check-bare-files: {exc}", file=sys.stderr)
