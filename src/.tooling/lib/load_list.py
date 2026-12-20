#!/usr/bin/env python3
"""How `load.txt` is written, and which files introduce the operator.

`startup/tier_load.py` reads the lists with it, `startup/route_by_owner.py` asks for the files of the capacity count,
and `startup/check-static-capacity.sh` runs it:

    python3 .tooling/lib/load_list.py [--root DIR]    one file that introduces the operator per line, from the root

One line of a list is a file name, `repo <path>` or `profile <path>`; `#` starts a comment line. A `profile` line
counts in the root's list only, and its path starts at the agent folder. Without any such line the file is
`DEFAULT_PROFILE`, if the agent has it.

Reading and judging share this file: the list and the files it names are one declaration, read the same way by all
three callers.
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path

TOOL_ROOT = Path(__file__).resolve().parents[2]
LOAD_FILE = "load.txt"
REPO_WORD = "repo"
PROFILE_WORD = "profile"
DEFAULT_PROFILE = "profile/profile.md"


@dataclass(frozen=True)
class LoadList:
    """What one `load.txt` declares, each kind in the order written."""

    files: list[str]
    repos: list[str]
    profiles: list[str]


def parse_load_list(text: str) -> LoadList:
    """The file names, the `repo` paths and the `profile` paths of a `load.txt`."""
    listed = LoadList([], [], [])
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        words = line.split(maxsplit=1)
        if words[0] == REPO_WORD and len(words) == 2:
            listed.repos.append(words[1])
        elif words[0] == PROFILE_WORD and len(words) == 2:
            listed.profiles.append(words[1])
        else:
            listed.files.append(line)
    return listed


def root_list_path(root: Path) -> Path:
    """The root's list: an agent folder without its own reads the one that ships with this tool."""
    own = root / LOAD_FILE
    return own if own.exists() else TOOL_ROOT / LOAD_FILE


def profile_files(root: Path, declared: Sequence[str] | None = None) -> list[str]:
    """The files that introduce the operator, as paths from the agent folder.

    `declared` is the `profile` paths of the root's list, for a caller that has read it. Without it the list is read
    here, and OSError or UnicodeDecodeError is raised when it cannot be, so a count never goes on with a guess.
    A declared file is returned also when it is missing, for the caller to report; the default one only if it exists."""
    if declared is None:
        try:
            text = root_list_path(root).read_bytes().decode("utf-8")
        except FileNotFoundError:
            text = ""
        declared = parse_load_list(text).profiles
    if declared:
        return list(dict.fromkeys(declared))
    return [DEFAULT_PROFILE] if (root / DEFAULT_PROFILE).is_file() else []


def main(argv: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(description="Print the files that introduce the operator, one per line")
    parser.add_argument("--root", type=Path, default=TOOL_ROOT, help="the agent folder")
    args = parser.parse_args(argv)
    try:
        names = profile_files(args.root)
    except (OSError, UnicodeDecodeError) as error:
        print(f"load_list: cannot read {root_list_path(args.root)} ({type(error).__name__})", file=sys.stderr)
        return 1
    for name in names:
        print(name)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
