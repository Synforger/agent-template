#!/usr/bin/env python3
"""Build the sample agent tree that the tier tests share, so every test reads the same shape of orgs and projects.

Called by the tests of lib/tier_paths.py and of the tools that walk tiers (the launcher, the startup checks). Python
tests import `build`, `TIERS` and `IGNORED`; shell tests run

  python3 .tooling/tests/helpers/sample_tree.py <empty folder> [--git]

`--git` makes the folder a git repo with one commit, so the two ignored tiers are really ignored by git.
Copy this shape when a test of another repo (the client, the guard) needs the same tree:

  <root>/                                       the root tier (`normal`): CLAUDE.md, rules/always.md, a root skill
  ├── .gitignore                                ignores orgs/vault/ and orgs/acme/projects/contract/subprojects/client/
  ├── .claude/skills/root-skill/SKILL.md
  ├── projects/                                 projects at the root: the head of an agent with no org
  │   ├── _template-project/                    a template, not a tier
  │   └── solo/                                 project, pages/ses_solo/index.html
  │       └── subprojects/part/                 subproject
  └── orgs/
      ├── _template-org/                        a template, not a tier
      ├── acme/                                 org, .claude/skills/acme-skill/, pages/ses_acme/index.html
      │   └── projects/
      │       ├── contract/                     project
      │       │   └── subprojects/client/       subproject that git ignores (a boundary of its own)
      │       └── inhouse/                      project, .claude/skills/inhouse-skill/
      │           └── subprojects/widget/       subproject, .claude/skills/widget-skill/, pages/ses_widget/index.html
      │               └── subprojects/gear/     subproject at the second depth
      └── vault/                                org that git ignores
          └── projects/lab/                     project under the ignored org

Every tier holds the five things a tab reads at start: `_README.md`, `vision.md`, `rules/always.md`, `plans/` and
`journal/` (the last two empty).
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

#: Every tier of the sample tree, in the order lib/tier_paths.py lists them (parents first, root projects first).
TIERS = (
    "projects/solo",
    "projects/solo/subprojects/part",
    "orgs/acme",
    "orgs/acme/projects/contract",
    "orgs/acme/projects/contract/subprojects/client",
    "orgs/acme/projects/inhouse",
    "orgs/acme/projects/inhouse/subprojects/widget",
    "orgs/acme/projects/inhouse/subprojects/widget/subprojects/gear",
    "orgs/vault",
    "orgs/vault/projects/lab",
)
#: The tiers git ignores (each one holds every tier below it too).
IGNORED = ("orgs/vault", "orgs/acme/projects/contract/subprojects/client")
#: The folders that start with `_` and look like tiers, but are templates.
TEMPLATES = ("projects/_template-project", "orgs/_template-org")
#: The tiers that hold a skill, with the skill's name.
SKILLS = {
    "": "root-skill",
    "orgs/acme": "acme-skill",
    "orgs/acme/projects/inhouse": "inhouse-skill",
    "orgs/acme/projects/inhouse/subprojects/widget": "widget-skill",
}
#: The tiers that hold a page of a tab, with the tab's id.
PAGES = {
    "projects/solo": "ses_solo",
    "orgs/acme": "ses_acme",
    "orgs/acme/projects/inhouse/subprojects/widget": "ses_widget",
}

GIT_IDENTITY = ("-c", "user.name=sample", "-c", "user.email=sample@example.invalid")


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


def build(root: Path, *, git: bool = False) -> None:
    """Build the sample tree in `root` (an empty or missing folder); with `git`, commit it as a repo."""
    write(root / "CLAUDE.md", "# sample agent\n")
    build_tier(root, "root")
    for tier in (*TIERS, *TEMPLATES):
        build_tier(root / tier, tier.rsplit("/", 1)[-1])
    for tier, skill in SKILLS.items():
        write(root / tier / ".claude" / "skills" / skill / "SKILL.md", f"---\nname: {skill}\n---\n")
    for tier, tab in PAGES.items():
        write(root / tier / "pages" / tab / "index.html", f"<title>{tab}</title>\n")
    write(root / ".gitignore", "".join(f"{tier}/\n" for tier in IGNORED))
    if git:
        subprocess.run(["git", "init", "-q", str(root)], check=True)
        subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
        subprocess.run(["git", "-C", str(root), *GIT_IDENTITY, "commit", "-qm", "sample tree"], check=True)


def main(argv: list[str]) -> int:
    build(Path(argv[0]), git="--git" in argv[1:])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
