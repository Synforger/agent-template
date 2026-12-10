#!/usr/bin/env python3
"""The one place that knows the grammar of a tier, so checks and tools never fix the depth of the tree.

A tier is a folder an agent tab can start in. The tiers right under the agent root are in `tiers/`, and a tier holds the
tiers below it in its own `tiers/`, to any depth. `projects/` right under the root and `subprojects/` under a tier hold
tiers too:

    tiers/<A>[/tiers/<B>...]
    projects/<P>[/subprojects/<S>...]

In `projects/` and `subprojects/` a folder is a tier only when it holds `_README.md`, so a folder left with nothing but
files git does not carry is not counted; the tiers below such a folder are still found.
Names that start with `_` (templates) or `.` (backups, git) are not tiers.
The root itself is the tier `""` (`normal` in AGENT_TIER). The folders are the list of tiers: there is no table of them.

Python callers import it (docs-check, session-end, the rule registry, the startup checks, the launcher). Shell callers
run `python3 tier_paths.py [--root DIR] [--with-templates]`, which prints every tier folder from the root, one per line.
Tests: tests/test-tier-paths.sh.
"""

from __future__ import annotations

import sys
from collections.abc import Sequence
from pathlib import Path

TIERS_DIR = "tiers"
PROJECTS_DIR = "projects"
SUBPROJECTS_DIR = "subprojects"
#: The folders that hold the tiers right under the root, and under a tier, in the order the tiers are listed.
ROOT_HOLDERS = (TIERS_DIR, PROJECTS_DIR)
NESTED_HOLDERS = (TIERS_DIR, SUBPROJECTS_DIR)
#: The holders in which a folder is a tier only when it holds `TIER_README`.
README_HOLDERS = (PROJECTS_DIR, SUBPROJECTS_DIR)
TIER_README = "_README.md"


def is_tier_name(name: str, *, with_templates: bool = False) -> bool:
    """Whether a folder name can be a tier: not a `.` backup, and not a `_` template unless `with_templates`."""
    return not name.startswith(("." if with_templates else ("_", ".")))


def holders_of(tier: str) -> tuple[str, ...]:
    """The names of the folders that can hold the tiers right under `tier` (`""` for the root)."""
    return NESTED_HOLDERS if tier else ROOT_HOLDERS


def holds_tier(folder: Path) -> bool:
    """Whether a folder that sits in a holder counts as a tier on disk (see `README_HOLDERS`)."""
    return folder.parent.name not in README_HOLDERS or (folder / TIER_README).is_file()


def _named_folders(holder: Path, *, with_templates: bool) -> list[Path]:
    """The folders right under `holder` whose name can be a tier, by name, counted or not."""
    try:
        return sorted(d for d in holder.iterdir() if d.is_dir() and is_tier_name(d.name, with_templates=with_templates))
    except OSError:
        return []


def child_tiers(holder: Path, *, with_templates: bool = False) -> list[Path]:
    """The tier folders right under `holder` (a `tiers/`, `projects/` or `subprojects/` folder), by name."""
    return [folder for folder in _named_folders(holder, with_templates=with_templates) if holds_tier(folder)]


def direct_tiers(root: Path, tier: str, *, with_templates: bool = False) -> list[Path]:
    """The tiers right under `tier` (`""` for the root), those in `tiers/` first."""
    folder = root / tier if tier else root
    return [child for holder in holders_of(tier) for child in child_tiers(folder / holder, with_templates=with_templates)]


def tiers_under(root: Path, tier: str, *, with_templates: bool = False, with_uncounted: bool = False) -> list[Path]:
    """Every tier below `tier` (not the tier itself), each parent before its children.

    `with_uncounted` also lists the folders `holds_tier` leaves out."""
    found: list[Path] = []

    def walk(folder: Path, holders: tuple[str, ...]) -> None:
        for holder in holders:
            for child in _named_folders(folder / holder, with_templates=with_templates):
                if with_uncounted or holds_tier(child):
                    found.append(child)
                walk(child, NESTED_HOLDERS)

    walk(root / tier if tier else root, holders_of(tier))
    return found


def tier_folders(root: Path, *, with_templates: bool = False, with_uncounted: bool = False) -> list[Path]:
    """Every tier of the agent at `root`, at any depth, each parent before its children.

    `with_templates` also counts `_` folders such as `_template-tier` (to check the templates too), and
    `with_uncounted` also lists the folders `holds_tier` leaves out."""
    return tiers_under(root, "", with_templates=with_templates, with_uncounted=with_uncounted)


def tier_files(root: Path, pattern: str, *, with_templates: bool = False) -> list[Path]:
    """The paths that match `pattern` from each tier folder, tier by tier and by name within a tier."""
    folders = tier_folders(root, with_templates=with_templates)
    return [path for folder in folders for path in sorted(folder.glob(pattern))]


def tier_prefix(parts: Sequence[str]) -> tuple[str, ...]:
    """The parts of the deepest tier that holds the file whose path from the root is `parts` (empty outside every tier).

    It reads the spelling only and does not look at the disk. The last part is read as the file name, so do not pass the
    path of a tier folder itself."""
    end = 0
    while (end + 2 < len(parts) and parts[end] in (NESTED_HOLDERS if end else ROOT_HOLDERS)
           and is_tier_name(parts[end + 1])):
        end += 2
    return tuple(parts[:end])


def is_tier(tier: str) -> bool:
    """Whether `tier` (a path from the root, `""` for the root) follows the grammar of a tier from end to end."""
    parts = tuple(tier.split("/")) if tier else ()
    return tier_prefix((*parts, "file")) == parts


def lineage(tier: str) -> list[str]:
    """The chain from a tier up to the root: the tier, the tier one above, ..., the top tier, then `""`.

    A session reads registries and rules only from this chain. Every tier path is pairs of a holder and a name,
    so cutting two parts at a time walks up one tier."""
    parts = tier.split("/") if tier else []
    chain = ["/".join(parts[:end]) for end in range(len(parts), 1, -2)]
    return [*chain, ""]


def tier_depth(tier: str) -> int:
    """How many tiers down `tier` is: 0 for the root, 1 for a tier right under it.

    A path off the grammar (a broken `tier` field of an old record) is at least 1."""
    if not tier:
        return 0
    # the holders sit two parts apart, counted back from the name; the first part is the holder at the root
    return 1 + sum(part in NESTED_HOLDERS for part in tier.split("/")[-2:0:-2])


def id_letter(tier: str) -> str:
    """The head letter of a rule id in that tier, by depth: root `R`, then `P`, `S`, `S2`, `S3`...

    An id is `<letter>-<4 digits>`."""
    depth = tier_depth(tier)
    if depth < 3:
        return ("R", "P", "S")[depth]
    return f"S{depth - 1}"


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    for folder in tier_folders(root, with_templates="--with-templates" in argv):
        print(folder.relative_to(root).as_posix())
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
