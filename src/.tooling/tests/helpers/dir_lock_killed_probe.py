#!/usr/bin/env python3
"""Take a lock with `lib/dir_lock.py` and be killed (SIGKILL) at the moment of the `rename` that gives it its name.

Called by tests/test-dir-lock.sh. It is the moment a close killed mid-take meets: the lock is made whole under another
name and has not got its own yet. The code sits in a file rather than in `python3 -c`, so the agent entry guard can read
what a test runs.

  python3 .tooling/tests/helpers/dir_lock_killed_probe.py <lock folder>
Prints its own pid, then dies; the exit status is the signal's.
"""

import os
import signal
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "lib"))

import dir_lock  # noqa: E402


def kill_self(*_arguments: object) -> None:
    os.kill(os.getpid(), signal.SIGKILL)


def main() -> None:
    print(os.getpid(), flush=True)
    os.rename = kill_self
    dir_lock.take(Path(sys.argv[1]), os.getpid())


if __name__ == "__main__":
    main()
