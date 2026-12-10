#!/usr/bin/env python3
"""Print what one function of lib/tier_paths.py answers, one answer per argument on a line, for tests/test-tier-paths.sh.

The code sits in a file rather than in `python3 -c`, so the agent entry guard can read what a test runs. An empty
answer (the root tier, a path outside every tier) prints as `-`.

  python3 .tooling/tests/helpers/tier_paths_probe.py depth|letter|is-tier <tier>...
  python3 .tooling/tests/helpers/tier_paths_probe.py prefix <file path from the root>...
  python3 .tooling/tests/helpers/tier_paths_probe.py lineage <tier>
  python3 .tooling/tests/helpers/tier_paths_probe.py under <root> <tier>
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "lib"))

from tier_paths import id_letter, is_tier, lineage, tier_depth, tier_prefix, tiers_under  # noqa: E402


def shown(value: str) -> str:
    """The answer as printed: `-` for an empty one."""
    return value or "-"


def answers(command: str, args: list[str]) -> list[str]:
    """The answers of `command` for its arguments."""
    if command == "depth":
        return [str(tier_depth(tier)) for tier in args]
    if command == "letter":
        return [id_letter(tier) for tier in args]
    if command == "is-tier":
        return ["yes" if is_tier(tier) else "no" for tier in args]
    if command == "prefix":
        return ["/".join(tier_prefix(path.split("/"))) for path in args]
    if command == "lineage":
        return lineage(args[0])
    if command == "under":
        root = Path(args[0])
        return [folder.relative_to(root).as_posix() for folder in tiers_under(root, args[1])]
    raise SystemExit(f"unknown command: {command}")


def main(argv: list[str]) -> int:
    print(" ".join(shown(answer) for answer in answers(argv[0], argv[1:])))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
