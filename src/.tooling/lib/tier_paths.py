#!/usr/bin/env python3
"""The one place that knows the grammar of a tier, so checks and tools never fix the depth of the tree.

A tier is a folder an agent tab can start in. The tiers right under the agent root are in `tiers/`, and a tier holds the
tiers below it in its own `tiers/`, to any depth:

    tiers/<A>[/tiers/<B>...]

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


def is_tier_name(name: str, *, with_templates: bool = False) -> bool:
    """Whether a folder name can be a tier: not a `.` backup, and not a `_` template unless `with_templates`."""
    return not name.startswith(("." if with_templates else ("_", ".")))


def direct_tiers(root: Path, tier: str, *, with_templates: bool = False) -> list[Path]:
    """The tiers right under `tier` (`""` for the root), by name."""
    holder = (root / tier if tier else root) / TIERS_DIR
    try:
        return sorted(d for d in holder.iterdir() if d.is_dir() and is_tier_name(d.name, with_templates=with_templates))
    except OSError:
        return []


def tiers_under(root: Path, tier: str, *, with_templates: bool = False) -> list[Path]:
    """Every tier below `tier` (not the tier itself), each parent before its children."""
    found: list[Path] = []
    for child in direct_tiers(root, tier, with_templates=with_templates):
        found.append(child)
        found.extend(tiers_under(child, "", with_templates=with_templates))
    return found


def tier_folders(root: Path, *, with_templates: bool = False) -> list[Path]:
    """Every tier of the agent at `root`, at any depth, each parent before its children.

    `with_templates` also counts `_` folders such as `_template-tier` (to check the templates too)."""
    return tiers_under(root, "", with_templates=with_templates)


def tier_files(root: Path, pattern: str, *, with_templates: bool = False) -> list[Path]:
    """The paths that match `pattern` from each tier folder, tier by tier and by name within a tier."""
    folders = tier_folders(root, with_templates=with_templates)
    return [path for folder in folders for path in sorted(folder.glob(pattern))]


def tier_prefix(parts: Sequence[str]) -> tuple[str, ...]:
    """The parts of the deepest tier that holds the file whose path from the root is `parts` (empty outside every tier).

    It reads the spelling only and does not look at the disk. The last part is read as the file name, so do not pass the
    path of a tier folder itself."""
    end = 0
    while end + 2 < len(parts) and parts[end] == TIERS_DIR and is_tier_name(parts[end + 1]):
        end += 2
    return tuple(parts[:end])


def is_tier(tier: str) -> bool:
    """Whether `tier` (a path from the root, `""` for the root) follows the grammar of a tier from end to end."""
    parts = tuple(tier.split("/")) if tier else ()
    return tier_prefix((*parts, "file")) == parts


def lineage(tier: str) -> list[str]:
    """The chain from a tier up to the root: the tier, the tier one above, ..., the top tier, then `""`.

    A session reads registries and rules only from this chain. Every tier path is pairs of `tiers` and a name,
    so cutting two parts at a time walks up one tier."""
    parts = tier.split("/") if tier else []
    chain = ["/".join(parts[:end]) for end in range(len(parts), 1, -2)]
    return [*chain, ""]


def tier_depth(tier: str) -> int:
    """How many tiers down `tier` is: 0 for the root, 1 for a tier right under it.

    A path off the grammar (a broken `tier` field of an old record) is at least 1."""
    if not tier:
        return 0
    # `tiers` sits every two parts, counted back from the name; the first part is the one at the root
    return 1 + sum(part == TIERS_DIR for part in tier.split("/")[-2:0:-2])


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
