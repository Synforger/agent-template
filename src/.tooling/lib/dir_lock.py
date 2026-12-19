#!/usr/bin/env python3
"""Take and release a lock that is a folder, so a lock held by nobody cannot stay behind empty.

Called by `session-end/close-push.sh` (the push of a close, which waits) and by the startup checks that commit in the same
repo (which try once: `--wait 0`). One lock folder per repo, `<git common dir>/close-push.lock`.

  python3 .tooling/lib/dir_lock.py take <lock> --pid <owner pid> [--wait <seconds>]
      exit 0 once taken. Exit 1 when the wait ran out, with the holder's pid (or `unknown`) as the only line on stdout.
  python3 .tooling/lib/dir_lock.py release <lock> --pid <owner pid>
      removes the lock only when it holds that pid. Exit 0 either way.

The lock is made whole before it has its name: a folder `<lock>.new.<pid>` is made, the owner's pid is written in it, and
`rename` gives it the lock's name. A process killed anywhere in that order leaves no folder under the lock's name, only a
`.new.` folder of its own pid, which the next taker removes once that pid is gone. A folder under the lock's name that has
no pid still turns up when the taker does not follow this order (a bare `mkdir`); it is waited for until it is
`STALE_SECONDS` old (`dir_lock_judge.py`), then removed. A folder whose pid is dead is removed at once.
`rename` onto an empty folder succeeds, so a bare-`mkdir` folder that is younger than that is looked at first and left
alone; the moment between that look and the `rename` is the one gap, and only a taker that does not follow this order can
fall into it.
Tests: tests/test-dir-lock.sh.
"""

from __future__ import annotations

import argparse
import errno
import os
import shutil
import sys
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from pathlib import Path

from dir_lock_judge import LockVerdict, judge_lock, parse_pid

PID_FILE_NAME = "pid"
NEW_SUFFIX = ".new."
STALE_SUFFIX = ".stale."
POLL_SECONDS = 1.0
EXIT_TAKEN = 0
EXIT_NOT_TAKEN = 1
UNKNOWN_HOLDER = "unknown"
#: `rename` answers these when the name is already a folder with something in it
_OCCUPIED_ERRNOS = (errno.ENOTEMPTY, errno.EEXIST)


@dataclass(frozen=True)
class TakeResult:
    """How a `take` ended: whether the lock is ours, and the pid that held it when it was not."""

    is_taken: bool
    holder_pid: int | None = None


def take(
    lock: Path,
    owner_pid: int,
    *,
    wait_seconds: float = 0,
    sleep: Callable[[float], None] = time.sleep,
    now: Callable[[], float] = time.time,
) -> TakeResult:
    """Take the lock for `owner_pid`, waiting up to `wait_seconds` for another holder."""
    _remove_dead_leftovers(lock)
    made = _make_whole_lock(lock, owner_pid)
    deadline = now() + wait_seconds
    try:
        while True:
            holder_pid = _clear_if_leftover(lock, owner_pid, now)
            if not lock.exists() and _try_name(made, lock):
                return TakeResult(is_taken=True)
            if now() >= deadline:
                return TakeResult(is_taken=False, holder_pid=holder_pid)
            sleep(POLL_SECONDS)
    finally:
        if made.exists():
            shutil.rmtree(made, ignore_errors=True)


def release(lock: Path, owner_pid: int) -> bool:
    """Remove the lock if it is `owner_pid`'s; return whether it was removed."""
    if _read_pid(lock) != owner_pid:
        return False
    aside = _beside(lock, STALE_SUFFIX, owner_pid)
    try:
        os.rename(lock, aside)
    except OSError:
        return False
    shutil.rmtree(aside, ignore_errors=True)
    return True


def _make_whole_lock(lock: Path, owner_pid: int) -> Path:
    made = _beside(lock, NEW_SUFFIX, owner_pid)
    shutil.rmtree(made, ignore_errors=True)
    made.mkdir()
    (made / PID_FILE_NAME).write_text(f"{owner_pid}\n")
    return made


def _try_name(made: Path, lock: Path) -> bool:
    try:
        os.rename(made, lock)
    except OSError as error:
        if error.errno in _OCCUPIED_ERRNOS or error.errno == errno.ENOENT:
            return False
        raise
    return True


def _clear_if_leftover(lock: Path, owner_pid: int, now: Callable[[], float]) -> int | None:
    """Remove the folder in the way when its holder is gone; return the holder's pid while it is still waited for."""
    holder_pid = _read_pid(lock)
    try:
        age_seconds = now() - lock.stat().st_mtime
    except FileNotFoundError:
        return None
    verdict = judge_lock(holder_pid, holder_pid is not None and _is_alive(holder_pid), age_seconds)
    if verdict is LockVerdict.WAIT:
        return holder_pid
    if holder_pid is None:
        _remove_empty_or_unreadable(lock, owner_pid)
    else:
        _remove_dead_holder(lock, owner_pid, holder_pid)
    return None


def _remove_empty_or_unreadable(lock: Path, owner_pid: int) -> None:
    try:
        lock.rmdir()
        return
    except OSError:
        pass
    # a folder that holds something but no readable pid: set it aside whole, as one that is dead
    _remove_dead_holder(lock, owner_pid, None)


def _remove_dead_holder(lock: Path, owner_pid: int, judged_pid: int | None) -> None:
    """Rename the folder away (of two callers that find it, one rename succeeds), then check it was the one judged."""
    aside = _beside(lock, STALE_SUFFIX, owner_pid)
    shutil.rmtree(aside, ignore_errors=True)
    try:
        os.rename(lock, aside)
    except OSError:
        return
    if _read_pid(aside) != judged_pid:
        # another taker replaced it between the judgement and the rename: put theirs back
        try:
            os.rename(aside, lock)
            return
        except OSError:
            pass
    shutil.rmtree(aside, ignore_errors=True)


def _remove_dead_leftovers(lock: Path) -> None:
    """Remove `.new.` and `.stale.` folders of processes that no longer exist."""
    for suffix in (NEW_SUFFIX, STALE_SUFFIX):
        for leftover in lock.parent.glob(f"{lock.name}{suffix}*"):
            pid = parse_pid(leftover.name.removeprefix(f"{lock.name}{suffix}"))
            if pid is not None and not _is_alive(pid):
                shutil.rmtree(leftover, ignore_errors=True)


def _beside(lock: Path, suffix: str, pid: int) -> Path:
    return lock.with_name(f"{lock.name}{suffix}{pid}")


def _read_pid(lock: Path) -> int | None:
    try:
        return parse_pid((lock / PID_FILE_NAME).read_text())
    except OSError:
        return None


def _is_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def main(argv: Sequence[str] | None = None) -> int:
    """Run `take` or `release` from the command line."""
    parser = argparse.ArgumentParser(description=(__doc__ or "").splitlines()[0])
    parser.add_argument("action", choices=("take", "release"))
    parser.add_argument("lock", type=Path)
    parser.add_argument("--pid", type=int, required=True)
    parser.add_argument("--wait", type=int, default=0)
    args = parser.parse_args(argv)
    if args.action == "release":
        release(args.lock, args.pid)
        return EXIT_TAKEN
    result = take(args.lock, args.pid, wait_seconds=args.wait)
    if result.is_taken:
        return EXIT_TAKEN
    print(result.holder_pid if result.holder_pid is not None else UNKNOWN_HOLDER)
    return EXIT_NOT_TAKEN


if __name__ == "__main__":
    sys.exit(main())
