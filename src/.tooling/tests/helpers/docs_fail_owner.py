"""Print the owner tier that startup/owner_routing.py gives one docs-check FAIL line.

Called by tests/test-startup-owners.sh. The code sits in a file rather than in `python3 -c`, so the agent entry guard
can read what a test runs.

  python3 .tooling/tests/helpers/docs_fail_owner.py <FAIL line> <tier>...
"""
import sys
from pathlib import Path

TOOLING = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(TOOLING / "lib"), str(TOOLING / "startup")]

from owner_routing import docs_fail_owner  # noqa: E402


def main(argv: list[str]) -> int:
    print(docs_fail_owner(argv[0], frozenset(argv[1:])))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
