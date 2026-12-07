#!/usr/bin/env python3
"""The one place that knows the grammar of a tier, so checks and tools never fix the depth of the tree.

A tier is a folder an agent tab can start in. Its path from the agent root has one of two heads:

    projects/<P>[/subprojects/<S>...]                      a project at the root (the root is an org with no name)
    orgs/<O>[/projects/<P>[/subprojects/<S>...]]           an org, a project in it, and its subprojects

`subprojects/` repeats to any depth, and an org holds no `subprojects/` of its own. An agent may have both heads, one of
them or none. Names that start with `_` (templates) or `.` (backups, git) are not tiers.
The root itself is the tier `""` (`normal` in AGENT_TIER).

Python callers import it (docs-check, session-end, the rule registry, the startup checks, the launcher). Shell callers
run `python3 tier_paths.py [--root DIR] [--with-templates]`, which prints every tier folder from the root, one per line.
Tests: tests/test-tier-paths.sh.
"""

from __future__ import annotations

import sys
from collections.abc import Sequence
from pathlib import Path

ORGS_DIR = "orgs"
PROJECTS_DIR = "projects"
SUBPROJECTS_DIR = "subprojects"

ROOT_KIND = "root"
ORG_KIND = "org"
PROJECT_KIND = "project"
SUBPROJECT_KIND = "subproject"

# The folders that hold the child tiers of each kind, in the order the children are listed.
CHILD_DIRS = {
    ROOT_KIND: (PROJECTS_DIR, ORGS_DIR),
    ORG_KIND: (PROJECTS_DIR,),
    PROJECT_KIND: (SUBPROJECTS_DIR,),
    SUBPROJECT_KIND: (SUBPROJECTS_DIR,),
}
KIND_OF_DIR = {ORGS_DIR: ORG_KIND, PROJECTS_DIR: PROJECT_KIND, SUBPROJECTS_DIR: SUBPROJECT_KIND}


def is_tier_name(name: str, *, with_templates: bool = False) -> bool:
    """Whether a folder name can be a tier: not a `.` backup, and not a `_` template unless `with_templates`."""
    return not name.startswith(("." if with_templates else ("_", ".")))


def kind_of_parts(parts: Sequence[str]) -> str:
    """The kind of the tier whose path from the root is `parts`, read from the kind folder just above its name.

    A path off the grammar (a broken `tier` field of an old record) reads as a project, as it did before orgs."""
    if not parts:
        return ROOT_KIND
    return KIND_OF_DIR.get(parts[-2], PROJECT_KIND) if len(parts) > 1 else PROJECT_KIND


def tier_kind(tier: str) -> str:
    """The kind of a tier: `root` for `""`, then `org`, `project` or `subproject`."""
    return kind_of_parts(tier.split("/") if tier else [])


def child_tiers(parent: Path, *, with_templates: bool = False) -> list[Path]:
    """The tier folders right under `parent` (a `projects/`, `orgs/` or `subprojects/` folder), by name."""
    try:
        return sorted(d for d in parent.iterdir() if d.is_dir() and is_tier_name(d.name, with_templates=with_templates))
    except OSError:
        return []


def tiers_under(root: Path, tier: str, *, with_templates: bool = False) -> list[Path]:
    """Every tier below `tier` (not the tier itself), each parent before its children.

    Under the root the projects at the root come first, then each org followed by its projects."""
    found: list[Path] = []

    def walk(folder: Path, kind: str) -> None:
        for child_dir in CHILD_DIRS[kind]:
            for child in child_tiers(folder / child_dir, with_templates=with_templates):
                found.append(child)
                walk(child, KIND_OF_DIR[child_dir])

    walk(root / tier if tier else root, tier_kind(tier))
    return found


def tier_folders(root: Path, *, with_templates: bool = False) -> list[Path]:
    """Every tier of the agent at `root` (orgs, projects and subprojects at any depth), each parent before its children.

    `with_templates` also counts `_` folders such as `_template-project` (to check the templates too)."""
    return tiers_under(root, "", with_templates=with_templates)


def tier_files(root: Path, pattern: str, *, with_templates: bool = False) -> list[Path]:
    """The paths that match `pattern` from each tier folder, tier by tier and by name within a tier."""
    folders = tier_folders(root, with_templates=with_templates)
    return [path for folder in folders for path in sorted(folder.glob(pattern))]


def tier_prefix(parts: Sequence[str]) -> tuple[str, ...]:
    """The parts of the deepest tier that holds the file whose path from the root is `parts` (empty outside every tier).

    The last part is read as the file name, so do not pass the path of a tier folder itself."""
    end = 0
    while (end + 2 < len(parts) and parts[end] in CHILD_DIRS[kind_of_parts(parts[:end])]
           and is_tier_name(parts[end + 1])):
        end += 2
    return tuple(parts[:end])


def is_tier(tier: str) -> bool:
    """Whether `tier` (a path from the root, `""` for the root) follows the grammar of a tier from end to end."""
    parts = tuple(tier.split("/")) if tier else ()
    return tier_prefix((*parts, "file")) == parts


def lineage(tier: str) -> list[str]:
    """The chain from a tier up to the root: the tier, the tier one above, ..., the org or project, then `""`.

    A session reads registries and rules only from this chain. Every tier path is pairs of a kind folder and a name,
    so cutting two parts at a time walks up through subprojects, the project and the org alike."""
    parts = tier.split("/") if tier else []
    chain = ["/".join(parts[:end]) for end in range(len(parts), 1, -2)]
    return [*chain, ""]


def id_letter(tier: str) -> str:
    """The head letter of a rule id in that tier: root `R`, org `O`, project `P`, first subproject `S`, then `S2`, `S3`...

    An id is `<letter>-<4 digits>`. The letters down to the first subproject never change, deeper levels add the depth."""
    kind = tier_kind(tier)
    if kind != SUBPROJECT_KIND:
        return {ROOT_KIND: "R", ORG_KIND: "O", PROJECT_KIND: "P"}[kind]
    depth = tier.split("/").count(SUBPROJECTS_DIR)
    return "S" if depth == 1 else f"S{depth}"


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    for folder in tier_folders(root, with_templates="--with-templates" in argv):
        print(folder.relative_to(root).as_posix())
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
