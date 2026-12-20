#!/usr/bin/env python3
"""Say at every start which of the platform's clones hold an older copy of the repo template's files.

Called by startup-status.sh. A repository made from the repo template takes the template's files in only when somebody
runs its sync, so a fix to the template stays out of it until then, and nothing in that repository says so.

The clones looked at are those of the platform's repo list (`<root>/manifest/repos.toml` with the machine's own
`<root>/config/platform/repos.toml` laid over it by name, as `platform` reads them) that hold a lock. Each lock is
compared with `develop` of the machine's clone of the repo template (`<root>/tools/personal-template`); nothing is
fetched. A file the sync writes for the repository (the choices written into ci.yml) is locked as written: it
counts as current while the template's file is the same as at the commit the lock names (`# template: <commit>`). The root is AGENT_PLATFORM_ROOT (else ~/agent-platform). The lines:

  template_lag: ok (...)              every repository with a lock holds what that develop ships
  template_lag(<name>): BEHIND ...    that repository holds <n> file(s) in another state
  template_lag(<name>): UNKNOWN (...) that repository's lock cannot be read
  template_lag: not checked (...)     no clone holds a lock, so nothing was compared
  template_lag: UNKNOWN (...)         the repo list or the repo template cannot be read
  (nothing)                           a machine without a platform

It is a notice: the exit code is 0 whatever the lines say. The judgement is in template_lag_verdict.py.

Test: .tooling/tests/test-template-lag.sh
"""
from __future__ import annotations

import os
import subprocess
import sys
import tomllib
from collections.abc import Callable
from pathlib import Path

from template_lag_verdict import FileState, left_out_paths, lock_commit, parse_lock, paths_behind, shipped_paths

# The product's list first: a later entry of the same name lays its keys over it.
REPO_LISTS = ("manifest/repos.toml", "config/platform/repos.toml")
TEMPLATE_CLONE = "tools/personal-template"
TEMPLATE_REF = "refs/heads/develop"
# The folder of the repo template whose files a derived repository holds at its own root.
TEMPLATE_CONTENT = "_core/"
SHIPPED_LIST = TEMPLATE_CONTENT + ".tooling/template/paths.base.txt"
LOCK_FILE = ".tooling/repo/template-lock.txt"
LEFT_OUT_FILE = ".tooling/repo/template-paths.txt"
# Each call reads local objects only and takes milliseconds; the limit keeps a stuck git from holding the start.
GIT_TIMEOUT_SECONDS = 10
SHORT_ID_LENGTH = 7


class Unreadable(Exception):
    """Something the whole check needs cannot be read; the message is the reason its line gives."""


def load_repos(root: Path) -> list[tuple[str, Path]]:
    """(name, folder) of every repository the platform's lists place on this machine."""
    entries: dict[str, dict[str, object]] = {}
    for relative in REPO_LISTS:
        file = root / relative
        if not file.is_file():
            continue
        try:
            with file.open("rb") as handle:
                for table in tomllib.load(handle).get("repo", []):
                    entries.setdefault(table["name"], {}).update(table)
        except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
            raise Unreadable(f"could not read {file}: {error!r}") from error
    return [(name, root / str(entry["path"])) for name, entry in entries.items() if "path" in entry]


def read_git(clone: Path, arguments: list[str], failure: str) -> bytes:
    """The output of one git command in `clone`; `failure` is the reason given when it exits with an error."""
    try:
        done = subprocess.run(["git", "-C", str(clone), *arguments], capture_output=True,
                              timeout=GIT_TIMEOUT_SECONDS, check=False)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise Unreadable(f"git could not read {clone}: {type(error).__name__}") from error
    if done.returncode != 0:
        raise Unreadable(failure)
    return done.stdout


def load_template(clone: Path) -> tuple[str, dict[str, FileState]]:
    """The short id of the template's develop, and the state there of every file it ships."""
    commit = read_git(clone, ["rev-parse", "--verify", "--quiet", TEMPLATE_REF + "^{commit}"],
                      f"no develop branch in {clone}").decode().strip()
    return commit[:SHORT_ID_LENGTH], shipped_at(clone, commit)


def taken_by(clone: Path) -> Callable[[str | None], dict[str, FileState] | None]:
    """The shipped files at the commit a lock names, read once a commit; None for no commit or one not in the clone."""
    read: dict[str, dict[str, FileState] | None] = {}

    def taken(commit: str | None) -> dict[str, FileState] | None:
        if commit is None:
            return None
        if commit not in read:
            try:
                read[commit] = shipped_at(clone, commit)
            except Unreadable:
                read[commit] = None
        return read[commit]

    return taken


def shipped_at(clone: Path, commit: str) -> dict[str, FileState]:
    """The state at `commit` of every file the template ships there."""
    listed = shipped_paths(read_git(clone, ["cat-file", "blob", f"{commit}:{SHIPPED_LIST}"],
                                    f"no {SHIPPED_LIST} on develop of {clone}").decode("utf-8", "replace"))
    tree = read_git(clone, ["ls-tree", "-r", "-z", commit, "--", TEMPLATE_CONTENT],
                    f"could not list develop of {clone}")
    shipped: dict[str, FileState] = {}
    for entry in tree.split(b"\0"):
        if not entry:
            continue
        meta, raw_path = entry.split(b"\t", 1)
        mode, _kind, blob = meta.decode().split()
        path = raw_path.decode("utf-8", "replace").removeprefix(TEMPLATE_CONTENT)
        if path in listed:
            shipped[path] = (mode, blob)
    return shipped


def repo_line(name: str, repo: Path, commit: str, shipped: dict[str, FileState],
              taken: Callable[[str | None], dict[str, FileState] | None] = lambda _commit: None) -> str | None:
    """The line of one repository with a lock, or None when it holds what the template ships."""
    left_out_file = repo / LEFT_OUT_FILE
    try:
        lock_text = (repo / LOCK_FILE).read_text(encoding="utf-8")
        lock = parse_lock(lock_text)
        left_out = left_out_paths(left_out_file.read_text(encoding="utf-8")) if left_out_file.is_file() else set()
    except (OSError, UnicodeDecodeError) as error:
        return f"template_lag({name}): UNKNOWN (could not read its lock or left-out paths: {type(error).__name__})"
    if lock is None:
        return f"template_lag({name}): UNKNOWN ({LOCK_FILE} is not lines of '<mode> <blob> <path>')"
    behind = paths_behind(shipped, lock, left_out, taken(lock_commit(lock_text)))
    if not behind:
        return None
    return f"template_lag({name}): BEHIND {len(behind)} file(s) vs develop {commit} of the repo template"


def check(root: Path) -> list[str]:
    """The lines of the check for the platform at `root`; none for a machine without a platform."""
    if not (root / REPO_LISTS[0]).is_file():
        return []
    repos = load_repos(root)
    template = root / TEMPLATE_CLONE
    if not (template / ".git").exists():
        raise Unreadable(f"no repo template clone at {template}")
    clones = [(name, folder) for name, folder in repos if (folder / ".git").exists()]
    locked = [(name, folder) for name, folder in clones if (folder / LOCK_FILE).is_file()]
    if not locked:
        return [f"template_lag: not checked (none of the {len(clones)} clone(s) in the platform's repo list "
                f"holds {LOCK_FILE})"]
    commit, shipped = load_template(template)
    taken = taken_by(template)
    lines = [line for name, folder in locked if (line := repo_line(name, folder, commit, shipped, taken))]
    return lines or [f"template_lag: ok ({len(locked)} repo(s) with a lock hold what develop {commit} "
                     "of the repo template ships)"]


def main() -> int:
    """Print the lines. Whatever cannot be read is said, and the start is never stopped."""
    root = Path(os.environ.get("AGENT_PLATFORM_ROOT") or Path.home() / "agent-platform")
    try:
        lines = check(root)
    except Unreadable as error:
        lines = [f"template_lag: UNKNOWN ({error})"]
    for line in lines:
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
