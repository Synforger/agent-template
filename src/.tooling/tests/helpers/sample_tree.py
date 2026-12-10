#!/usr/bin/env python3
"""Build the sample agent tree that the tier tests share, so every test reads the same shape of tiers.

Called by the tests of lib/tier_paths.py and of the tools that walk tiers (the launcher, the startup checks). Python
tests import `build`, `tiers` and `ignored`; shell tests run

  python3 .tooling/tests/helpers/sample_tree.py <empty folder> [--git] [--form new|old|both]

`--git` makes the folder a git repo with one commit, so the two ignored tiers are really ignored by git.
`--form` picks how the same ten tiers are spelled (`new` when left out):

- `new`: every tier in `tiers/`
- `old`: the tiers at the root in `projects/`, the ones below in `subprojects/`
- `both`: the tree of `solo` as in `old` and the rest as in `new`, plus folders left behind at the old places of the
  moved tiers, which hold files but no `_README.md` and so are no tiers

Copy this shape when a test of another repo (the client, the guard) needs the same tree:

  <root>/                                  the root tier (`normal`): CLAUDE.md, rules/always.md, a root skill
  ├── .gitignore                           ignores vault and acme's contract/client
  ├── .claude/skills/root-skill/SKILL.md
  └── tiers/
      ├── _template-tier/                  a template, not a tier
      ├── acme/                            .claude/skills/acme-skill/, pages/ses_acme/index.html
      │   └── tiers/
      │       ├── contract/
      │       │   └── tiers/client/        a tier git ignores (a boundary of its own)
      │       └── inhouse/                 .claude/skills/inhouse-skill/
      │           └── tiers/widget/        .claude/skills/widget-skill/, pages/ses_widget/index.html
      │               └── tiers/gear/      a tier at the fourth depth
      ├── solo/                            pages/ses_solo/index.html
      │   └── tiers/part/
      └── vault/                           a tier git ignores
          └── tiers/lab/                   a tier under the ignored one

Every tier holds the five things a tab reads at start: `_README.md`, `vision.md`, `rules/always.md`, `plans/` and
`journal/` (the last two empty).
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

FORMS = ("new", "old", "both")
#: Every tier as the names from the root down, parents first and by name.
NAMES = (
    "acme",
    "acme/contract",
    "acme/contract/client",
    "acme/inhouse",
    "acme/inhouse/widget",
    "acme/inhouse/widget/gear",
    "solo",
    "solo/part",
    "vault",
    "vault/lab",
)
#: The tiers git ignores (each one holds every tier below it too).
IGNORED_NAMES = ("vault", "acme/contract/client")
#: The tiers that hold a skill, with the skill's name.
SKILL_NAMES = {"": "root-skill", "acme": "acme-skill", "acme/inhouse": "inhouse-skill",
               "acme/inhouse/widget": "widget-skill"}
#: The tiers that hold a page of a tab, with the tab's id.
PAGE_NAMES = {"solo": "ses_solo", "acme": "ses_acme", "acme/inhouse/widget": "ses_widget"}
#: The tree of `both` spelled the old way.
OLD_TREE_IN_BOTH = "solo"
#: Files left at the old places of moved tiers in `both`: none of these folders holds a `_README.md`.
LEFTOVERS = (
    "projects/acme/_scratch/note.txt",
    "projects/acme/subprojects/inhouse/pages/ses_gone/memo.md",
    "projects/vault/journal/2026-01-01/session-01-auto-index.jsonl",
)

GIT_IDENTITY = ("-c", "user.name=sample", "-c", "user.email=sample@example.invalid")


def spelled(names: str, form: str = "new") -> str:
    """The path from the root of the tier `names` (`acme/inhouse`) in a tree of `form`; `""` is the root."""
    if not names:
        return ""
    parts = names.split("/")
    old = form == "old" or (form == "both" and parts[0] == OLD_TREE_IN_BOTH)
    top, below = ("projects", "subprojects") if old else ("tiers", "tiers")
    return "/".join([top, parts[0], *(f"{below}/{part}" for part in parts[1:])])


def tiers(form: str = "new") -> tuple[str, ...]:
    """Every tier of the tree, in the order lib/tier_paths.py lists them (`tiers/` before `projects/`)."""
    found = [spelled(names, form) for names in NAMES]
    return tuple(sorted(found, key=lambda tier: not tier.startswith("tiers/")))


def ignored(form: str = "new") -> tuple[str, ...]:
    """The paths of the tiers git ignores."""
    return tuple(spelled(names, form) for names in IGNORED_NAMES)


def templates(form: str = "new") -> tuple[str, ...]:
    """The folders that start with `_` and look like tiers, but are templates."""
    return {"new": ("tiers/_template-tier",), "old": ("projects/_template-project",),
            "both": ("tiers/_template-tier", "projects/_template-project")}[form]


def write(path: Path, text: str) -> None:
    """Write `text` to `path`, making its folders."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def build_tier(folder: Path, name: str) -> None:
    """Give one tier folder the five things a tab reads at start."""
    write(folder / "_README.md", f"# {name}\n")
    write(folder / "vision.md", f"# {name} now\n")
    write(folder / "rules" / "always.md", f"# {name} rules\n")
    (folder / "plans").mkdir(exist_ok=True)
    (folder / "journal").mkdir(exist_ok=True)


def build(root: Path, *, git: bool = False, form: str = "new") -> None:
    """Build the sample tree in `root` (an empty or missing folder); with `git`, commit it as a repo."""
    write(root / "CLAUDE.md", "# sample agent\n")
    build_tier(root, "root")
    for tier in (*tiers(form), *templates(form)):
        build_tier(root / tier, tier.rsplit("/", 1)[-1])
    for names, skill in SKILL_NAMES.items():
        write(root / spelled(names, form) / ".claude" / "skills" / skill / "SKILL.md", f"---\nname: {skill}\n---\n")
    for names, tab in PAGE_NAMES.items():
        write(root / spelled(names, form) / "pages" / tab / "index.html", f"<title>{tab}</title>\n")
    if form == "both":
        for leftover in LEFTOVERS:
            write(root / leftover, "left behind\n")
    write(root / ".gitignore", "".join(f"{tier}/\n" for tier in ignored(form)))
    if git:
        subprocess.run(["git", "init", "-q", str(root)], check=True)
        subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
        subprocess.run(["git", "-C", str(root), *GIT_IDENTITY, "commit", "-qm", "sample tree"], check=True)


def main(argv: list[str]) -> int:
    form = argv[argv.index("--form") + 1] if "--form" in argv else "new"
    if form not in FORMS:
        raise SystemExit(f"unknown form: {form}")
    build(Path(argv[0]), git="--git" in argv[1:], form=form)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
