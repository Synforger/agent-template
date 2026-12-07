"""Judge which lines of the template's shipped files lean on a path carrying the `@machine-wide` mark, without
touching a file. Called by `machine_wide_deps.py`, which reads the tree with `shipped_tree.py`.

A derivation that writes `!@machine-wide` keeps every marked path out, so an unmarked file that imports a marked
module or names a marked path breaks there. A listed code file (`.py`, `.sh`, or a file whose first line starts a
shell or Python) is read with its comments and docstrings left out, and a line leans on a marked path when it

- imports it: `import <stem>`, `from <stem>[.<name>] import`, `import_module("<stem>")` or `__import__("<stem>")`,
  where the stem is a marked `.py` file's;
- names it: the marked file's name, at a boundary, in any form of its path (`.tooling/hooks/x.py`, `hooks/x.py`,
  `"${HOOKS}/x.py"`); a marked folder (a listed path ending in `/`) is named by its last folder and the `/`.

The two declaration tables the template ships are read too, since the derivation's declaration check
(`.tooling/docs-check/check-declarations.py`) reads them where the marked paths are missing:

- a row of `.tooling/contracts.base.txt` leans on a marked path when it has no `?` and its guarded thing or its test
  is marked (the check calls the missing one missing), or when it has a `?` and only one of the two is marked (the
  row stays, as the other is there, and the check calls the marked one missing);
- a name of `.tooling/layout.base.txt` without `?` that is a marked path leans on it (nothing matches it there).

A line that names a marked file and, on the same line, tests that the file is there (`[ -f <path> ]`,
`f=<path>; [ -f "$f" ]`, `os.path.isfile(<path>)`, `(<path>).is_file()`) does without it and is not named.
"""

import io
import keyword
import re
import tokenize
from pathlib import Path

# The same reading as `machine_wide()` in .tooling/distribute/sync-from-base.sh
MARK = re.compile(r"#\s*@machine-wide")
# The folder the rows of the contracts table are written from
CONTRACTS_FOLDER = ".tooling/"
OPTIONAL = "?"
GLOB_CHARS = set("*?[")
CODE_SUFFIXES = (".py", ".sh")
SHEBANG = re.compile(r"^#!.*\b(?:ba|z)?sh\b|^#!.*\bpython")
DOCSTRING_BEFORE = {tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT, tokenize.ENCODING}


def listed_entries(text: str) -> list[tuple[str, bool]]:
    """The listed paths of `.synced-paths.txt`, each with whether it carries the mark. `!` lines are not shipped."""
    entries = []
    for line in text.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith(("#", "!")):
            continue
        path = stripped.split("#", 1)[0].strip()
        entries.append((path, bool(MARK.search(line))))
    return entries


def is_code(path: str, first_line: str) -> bool:
    """Whether a shipped file is a script this check reads."""
    return path.endswith(CODE_SUFFIXES) or bool(SHEBANG.match(first_line))


def code_lines(path: str, text: str) -> list[str] | None:
    """The code lines of a shipped file, with comments (and Python's docstrings) blanked; None when it is no script."""
    first_line = text.split("\n", 1)[0]
    if not is_code(path, first_line):
        return None
    return python_code(text) if path.endswith(".py") or "python" in first_line else shell_code(text)


def python_code(text: str) -> list[str]:
    """The lines of a Python file with its comments and docstrings blanked, so that only code is matched."""
    lines = text.splitlines()
    try:
        tokens = list(tokenize.generate_tokens(io.StringIO(text).readline))
    except (tokenize.TokenError, SyntaxError):
        return lines
    previous = tokenize.ENCODING
    for index, token in enumerate(tokens):
        following = tokens[index + 1].type if index + 1 < len(tokens) else tokenize.ENDMARKER
        is_docstring = token.type == tokenize.STRING and previous in DOCSTRING_BEFORE and following == tokenize.NEWLINE
        if token.type == tokenize.COMMENT or is_docstring:
            _blank(lines, token.start, token.end)
        if token.type not in (tokenize.NL, tokenize.COMMENT):
            previous = token.type
    return lines


def _blank(lines: list[str], start: tuple[int, int], end: tuple[int, int]) -> None:
    for row in range(start[0], end[0] + 1):
        line = lines[row - 1]
        left = start[1] if row == start[0] else 0
        right = end[1] if row == end[0] else len(line)
        lines[row - 1] = line[:left] + " " * (right - left) + line[right:]


def shell_code(text: str) -> list[str]:
    """The lines of a shell file with each `#` comment cut off, read one line at a time.

    A `#` starts a comment at the start of a word and outside quotes. The quotes are followed within a line only,
    so a line inside a multi-line string or a here-document keeps more than its code, never less.
    """
    return [_without_comment(line) for line in text.splitlines()]


def _without_comment(line: str) -> str:
    quote = ""
    for index, char in enumerate(line):
        if quote:
            if char == quote:
                quote = ""
            elif char == "\\" and quote == '"':
                continue
        elif char in ("'", '"'):
            quote = char
        elif char == "#" and (index == 0 or line[index - 1] in " \t;|&("):
            return line[:index]
    return line


def use_patterns(marked: list[str]) -> list[tuple[re.Pattern[str], str, str]]:
    """One pattern per way a line can lean on a marked path, each with the path and the file name a test of its
    presence would name (empty for an import, which no test on the line makes optional)."""
    patterns = []
    for path in marked:
        if path.endswith("/"):
            folder = Path(path).name + "/"
            patterns.append((re.compile(rf"(?<![\w.-]){re.escape(folder)}"), path, folder))
            continue
        name = Path(path).name
        patterns.append((re.compile(rf"(?<![\w-]){re.escape(name)}(?![\w-])"), path, name))
        stem = Path(path).stem
        if path.endswith(".py") and stem.isidentifier() and not keyword.iskeyword(stem):
            module = re.escape(stem)
            patterns.append((re.compile(rf"^\s*from\s+{module}(?:\.\w+)*\s+import\b"), path, ""))
            earlier_names = r"(?:[\w.]+(?:\s+as\s+\w+)?\s*,\s*)*"
            patterns.append((re.compile(rf"^\s*import\s+{earlier_names}{module}\b(?!\.py)"), path, ""))
            patterns.append((re.compile(rf"(?:import_module|__import__)\(\s*['\"]{module}['\"]"), path, ""))
    return patterns


def is_tested_for(line: str, name: str) -> bool:
    """Whether the line tests that the file `name` is there, directly or through a variable it assigns the path to."""
    quoted = r"\\?[\"']?"
    shell_test = rf"(?:\[\[?|\btest)\s+-[ef]\s+{quoted}"
    if re.search(rf"{shell_test}[^\s\"'\]]*{re.escape(name)}", line):
        return True
    for assignment in re.finditer(rf"(\w+)={quoted}[^\s\"';]*{re.escape(name)}", line):
        if re.search(rf"{shell_test}\$\{{?{assignment.group(1)}\b", line):
            return True
    return bool(
        re.search(rf"os\.path\.(?:exists|isfile|isdir)\([^)]*{re.escape(name)}", line)
        or re.search(rf"{re.escape(name)}[\"']?\s*\)*\.(?:exists|is_file|is_dir)\(\)", line)
    )


def uses(lines: list[str], patterns: list[tuple[re.Pattern[str], str, str]]) -> list[tuple[int, str]]:
    """The (line number, marked path) pairs a file's code lines lean on, one per pair."""
    found = []
    for number, line in enumerate(lines, start=1):
        named = {
            path
            for pattern, path, name in patterns
            if pattern.search(line) and not (name and is_tested_for(line, name))
        }
        found.extend((number, path) for path in sorted(named))
    return found


def marked_path(path: str, marked: list[str]) -> str | None:
    """The marked listed path that holds `path` (itself, or a marked folder it is in), or None."""
    for entry in marked:
        if path == entry or path.rstrip("/") + "/" == entry or (entry.endswith("/") and path.startswith(entry)):
            return entry
    return None


def contract_uses(text: str, marked: list[str]) -> list[tuple[int, str]]:
    """The (line number, marked path) pairs of the contracts table's rows that a derivation without the marked paths
    reads as missing."""
    found = []
    for number, line in enumerate(text.splitlines(), start=1):
        body = line.strip()
        parts = [part.strip() for part in body.split("|")]
        if body.startswith(("#", "!")) or len(parts) != 3 or not parts[0]:
            continue
        is_optional = parts[0].startswith(OPTIONAL)
        target = marked_path(CONTRACTS_FOLDER + parts[0].lstrip(OPTIONAL), marked)
        has_test = not parts[1].startswith("-")
        test = marked_path(CONTRACTS_FOLDER + parts[1], marked) if has_test else None
        named = [path for path in (target, test) if path]
        if named and (not is_optional or len(named) == 1):
            found.extend((number, path) for path in named)
    return found


def layout_uses(text: str, marked: list[str]) -> list[tuple[int, str]]:
    """The (line number, marked path) pairs of the layout table's names, without `?`, that are marked paths."""
    found = []
    for number, line in enumerate(text.splitlines(), start=1):
        body = line.split("#", 1)[0]
        if ":" not in body or body.lstrip().startswith("!"):
            continue
        folder, names = (part.strip() for part in body.split(":", 1))
        for name in names.split():
            # A `?x` name (one some machines lack) has a glob character too, so it is left out here as well
            if GLOB_CHARS & set(name):
                continue
            path = name if folder == "." else f"{folder}/{name}"
            used = marked_path(path, marked)
            if used:
                found.append((number, used))
    return found
