"""Judge which of the repo template's files a repository's lock holds in an older state (no files, no commands).

Called by template_lag.py. The three texts it reads have the repo template's formats:

  the list the template ships     one path a line; `!<path>  # <reason>` (never copied) and
                                  `?<path>  # <reason>` (added only where it is missing) are not kept in step
  the lock of a repository        `<mode> <blob> <path>` a line, written by the template's sync; `#` lines are notes
  the paths a repository leaves   `!<path>  # <reason>` a line
"""
from __future__ import annotations

# A file as git holds it: (mode, blob id).
FileState = tuple[str, str]


def shipped_paths(list_text: str) -> set[str]:
    """The paths of the template's list that a derived repository keeps equal to the template."""
    paths = (line.split("#", 1)[0].strip() for line in list_text.splitlines())
    return {path for path in paths if path and not path.startswith(("!", "?"))}


def left_out_paths(text: str) -> set[str]:
    """The paths a repository declares it does not take from the template."""
    paths = (line.split("#", 1)[0].strip() for line in text.splitlines())
    return {path[1:].strip() for path in paths if path.startswith("!")}


def parse_lock(text: str) -> dict[str, FileState] | None:
    """path -> state as the lock holds it; None when a line has another shape or the lock holds no file."""
    held: dict[str, FileState] = {}
    for line in text.splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        fields = line.split(maxsplit=2)
        if len(fields) != 3 or not fields[0].isdigit():
            return None
        mode, blob, path = fields
        held[path] = (mode, blob)
    return held or None


def lock_commit(text: str) -> str | None:
    """The template commit a lock names on its `# template: <commit>` line; None when it names none."""
    for line in text.splitlines():
        if line.startswith("# template:"):
            value = line.split(":", 1)[1].strip()
            return value if len(value) >= 7 and all(char in "0123456789abcdef" for char in value) else None
    return None


def paths_behind(template: dict[str, FileState], lock: dict[str, FileState], left_out: set[str],
                 taken: dict[str, FileState] | None = None) -> list[str]:
    """The paths a sync would change: shipped in another state, not in the lock yet, or no longer shipped.

    `template` holds the shipped files only (= the listed paths with their state on the template's branch).
    `taken` holds them at the commit the lock names (None when it names none or that commit cannot be read). A file
    the sync writes for the repository (the choices written into ci.yml) is locked as written, so its blob differs
    from the template's: it is not behind while the template's file is the same as at that commit.
    """
    paths = (template.keys() | lock.keys()) - left_out
    return sorted(path for path in paths if template.get(path) != lock.get(path)
                  and not (path in lock and path in template and taken is not None
                           and taken.get(path) == template.get(path)))
