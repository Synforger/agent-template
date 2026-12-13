#!/usr/bin/env python3
"""Stop, with work/merge_full_run.py's `stop_group`, a process group whose leader has already exited and is not reaped.

Called by tests/test-merge-full-run.sh. This is the moment a run meets when `task` ends on the same SIGTERM before the
run stops its group: on macOS `killpg` answers EPERM for a group that holds only a zombie. The leader is waited for
with `WNOWAIT`, so it stays unreaped without a race. The code sits in a file rather than in `python3 -c`, so the agent
entry guard can read what a test runs.

  python3 .tooling/tests/helpers/stop_exited_group.py
Prints `exit <code>` once the group is stopped, or the error that `stop_group` raised (exit 1).
"""
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "work"))

from merge_full_run import stop_group  # noqa: E402

LEADER_EXIT_CODE = 143


def main() -> int:
    with subprocess.Popen(["sh", "-c", f"exit {LEADER_EXIT_CODE}"], start_new_session=True) as process:
        os.waitid(os.P_PID, process.pid, os.WEXITED | os.WNOWAIT)
        try:
            stop_group(process)
        except OSError as error:
            print(f"{type(error).__name__}: {error.strerror}")
            return 1
    print(f"exit {process.returncode}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
