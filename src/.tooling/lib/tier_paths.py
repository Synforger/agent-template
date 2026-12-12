#!/usr/bin/env python3
"""The one place that knows the grammar of a tier, so checks and tools never fix the depth of the tree.

A tier is a folder an agent tab can start in. The tiers right under the agent root are in `tiers/`, and a tier holds the
tiers below it in its own `tiers/`, to any depth:

    tiers/<A>[/tiers/<B>...]

Names that start with `_` (templates) or `.` (backups, git) are not tiers.
The root itself is the tier `""` (`normal` in AGENT_TIER). The folders are the list of tiers: there is no table of them.

Python callers import it (docs-check, session-end, the rule registry, the startup checks, the launcher). Shell callers
run `python3 tier_paths.py [--root DIR] [--with-templates]`, which prints every tier folder from the root, one per line,
or with `--refused` the tiers the guard refuses (the topmost folder of each), for a `find` to leave out.
Tests: tests/test-tier-paths.sh, tests/test-tier-readable.sh.

The walk asks the entry guard before it goes into a tier (`area-guard.py may-read`) and leaves out the tiers it refuses,
because the guard cannot see a walk made inside a Python tool. The question sits in this file because every walk of the
tiers passes through it, and a second file would have to be imported by the same callers.
"""

from __future__ import annotations

import os
import subprocess
import sys
from collections.abc import Sequence
from pathlib import Path

TIERS_DIR = "tiers"
# The one place the guard's location is swapped (the same variable as lib/guard-may-write.py)
GUARD_HOOK_ENV = "AREA_GUARD_HOOK"
DEFAULT_GUARD_HOOK = Path.home() / ".git-hooks/agent-hooks/claude-code/area-guard.py"
# When the guard cannot answer (no file, an older guard, no reply), a tier that holds this file is not read
BOUNDARY_FILE = "boundary.txt"
ASK_TIMEOUT_SEC = 60
GUARD_REFUSED = 1

# The answers so far, so one process never asks about the same tier twice
_readable_answers: dict[Path, bool] = {}


def is_tier_name(name: str, *, with_templates: bool = False) -> bool:
    """Whether a folder name can be a tier: not a `.` backup, and not a `_` template unless `with_templates`."""
    return not name.startswith(("." if with_templates else ("_", ".")))


def _ask_guard(folders: Sequence[Path]) -> dict[Path, bool]:
    """Whether each folder may be read: the guard's answer, or `boundary.txt` when the guard cannot answer."""
    hook = Path(os.environ.get(GUARD_HOOK_ENV, DEFAULT_GUARD_HOOK))
    answer = None
    if hook.is_file():
        try:
            answer = subprocess.run([sys.executable, str(hook), "may-read", *map(str, folders)],
                                    stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=ASK_TIMEOUT_SEC)
        except (OSError, subprocess.TimeoutExpired):
            answer = None
    if answer is None or answer.returncode not in (0, GUARD_REFUSED):
        return {folder: not (folder / BOUNDARY_FILE).exists() for folder in folders}
    if answer.returncode == 0:
        return dict.fromkeys(folders, True)
    refused = set(answer.stderr.splitlines())
    named = {folder for folder in folders if str(folder) in refused}
    # A refusal that names no tier means the guard could not read its boundary table, so none is read
    return {folder: bool(named) and folder not in named for folder in folders}


def readable_folders(folders: Sequence[Path]) -> list[Path]:
    """The folders of `folders` this session may read, in the given order, asked of the entry guard in one call."""
    unknown = [folder for folder in dict.fromkeys(folders) if folder not in _readable_answers]
    if unknown:
        _readable_answers.update(_ask_guard(unknown))
    return [folder for folder in folders if _readable_answers[folder]]


def _listed_tiers(parent: Path, *, with_templates: bool) -> list[Path]:
    """The folders right under `parent`'s `tiers/` that are named like tiers, by name, before the guard is asked."""
    try:
        return sorted(d for d in (parent / TIERS_DIR).iterdir()
                      if d.is_dir() and is_tier_name(d.name, with_templates=with_templates))
    except OSError:
        return []


def direct_tiers(root: Path, tier: str, *, with_templates: bool = False) -> list[Path]:
    """The tiers right under `tier` (`""` for the root) that this session may read, by name."""
    return readable_folders(_listed_tiers(root / tier if tier else root, with_templates=with_templates))


def _walk_tiers(start: Path, *, with_templates: bool) -> tuple[dict[Path, list[Path]], list[Path]]:
    """The readable tiers below `start` by parent, and the tiers the guard refused (each the top of what it hides).

    The guard is asked once for each depth, with every tier of that depth, before the walk goes into them."""
    children: dict[Path, list[Path]] = {}
    refused: list[Path] = []
    level = [start]
    while level:
        listed = {parent: _listed_tiers(parent, with_templates=with_templates) for parent in level}
        asked = [child for kids in listed.values() for child in kids]
        readable = set(readable_folders(asked))
        refused += [child for child in asked if child not in readable]
        children.update({parent: [kid for kid in kids if kid in readable] for parent, kids in listed.items()})
        level = [kid for parent in level for kid in children[parent]]
    return children, refused


def tiers_under(root: Path, tier: str, *, with_templates: bool = False) -> list[Path]:
    """Every tier below `tier` (not the tier itself) that this session may read, each parent before its children."""
    start = root / tier if tier else root
    return _parent_first(_walk_tiers(start, with_templates=with_templates)[0], start)


def refused_tiers(root: Path, *, with_templates: bool = False) -> list[Path]:
    """The tiers of the agent at `root` that the entry guard refuses, each the topmost folder of what it hides.

    What is under a refused tier is not asked about, so only its top is here. A walk of the tree that does not go
    through `tier_folders` (an `os.walk`, a `find`, a `**` glob) leaves these folders out, and what is under them."""
    return _walk_tiers(root, with_templates=with_templates)[1]


def _parent_first(children: dict[Path, list[Path]], parent: Path) -> list[Path]:
    """The tiers below `parent` in `children`, each tier followed by its own children."""
    return [path for kid in children[parent] for path in (kid, *_parent_first(children, kid))]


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
    list_tiers = refused_tiers if "--refused" in argv else tier_folders
    for folder in list_tiers(root, with_templates="--with-templates" in argv):
        print(folder.relative_to(root).as_posix())
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
