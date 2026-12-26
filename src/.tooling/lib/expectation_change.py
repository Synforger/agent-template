#!/usr/bin/env python3
"""Says whether a PR titled `fix…` removes or rewrites what an existing test expects without saying why.

Called by `work/pr-land.sh` before it waits for the checks. The judgement is pure: title, body and unified diff in,
the lines at stake out. What was decided before stays decided while a bug is fixed, so such a change passes only with
a line `Expectation-change: <where it was decided, or why the old expectation was wrong>` in the PR body.

    PR_TITLE=... PR_BODY=... expectation_change.py < diff     exit 0 = pass, 1 = stop (the reason on stdout)
    PR_DIFF_UNREADABLE=1 marks a diff that could not be read: only the reason line lets the PR through.

A line counts as expected when it sits in a test file and belongs to an assertion (`assert`, `expect(`, `XCTAssert`,
a shell `check` or `[ … ]`, …), including the lines that continue it. A line the diff adds again in the same file, or
in a test file the PR creates, has moved and is not counted. A statement that begins above the hunk is not seen.
Tests: tests/test-pr-land.sh
"""
from __future__ import annotations

import os
import re
import sys
from collections import Counter
from typing import NamedTuple

FIX_TITLE = re.compile(r"^fix(\(|!|:|\s|$)")
REASON_LINE = re.compile(r"^Expectation-change:[ \t]*(?P<reason>\S.*?)[ \t\r]*$", re.M)
PLACEHOLDER = re.compile(r"^<.*>$")
LISTED_COUNT = 20

TEST_FOLDERS = ("tests", "test", "__tests__", "Tests")
CODE_SUFFIXES = (".py", ".sh", ".bash", ".bats", ".js", ".jsx", ".mjs", ".ts", ".tsx", ".rs", ".swift", ".go",
                 ".kt", ".java", ".c", ".cpp")
SHELL_SUFFIXES = (".sh", ".bash", ".bats")
TEST_NAME = re.compile(r"^(test[_-].*|.*[_.-](test|spec)\.\w+|.*Tests?\.(swift|kt|java)|conftest\.py|.*\.bats)$")

ASSERTION = re.compile(
    r"\bassert(_\w+|[A-Z]\w*)?\b"
    r"|(?<![.\w])expect\w*\s*\("
    r"|\bXCT(Assert\w*|Fail)\b|#(expect|require)\("
    r"|\bpytest\.(raises|warns|approx)\b"
    r"|\.to(Be|Equal|StrictEqual|Match|Contain|Throw|Have)\w*\("
    r"|\brequire\.\w+\(|\bt\.(Error|Fatal)f?\("
)
# a shell test states what it expects with its helpers or with a bare comparison at the head of a line
SHELL_ASSERTION = re.compile(r"^(!\s*)?((check|expect|has|lacks|ok|refute)\w*\s|\[\[?\s|test\s|grep\s+-\w*q|(diff|cmp)\s)")
COMMENT = re.compile(r"^(#(\s|$|!)|//|/\*|\*\s)")
PUNCTUATION_ONLY = re.compile(r"^[\[\](){},;\"'\s\\]*$")
PLAIN_STRING = re.compile(r"'[^'$]*'|\"[^\"$]*\"")
CONTINUES = ("\\", "&&", "||", "|")

FILE_HEAD = "diff --git "
HUNK_HEAD = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+\d+(?:,(\d+))? @@")
NO_FILE = "/dev/null"


class FileDiff(NamedTuple):
    """One file of a diff. A hunk is (first old line number, [(mark, text), …]) with mark ' ', '-' or '+'."""

    old_path: str
    new_path: str
    hunks: list[tuple[int, list[tuple[str, str]]]]


class Change(NamedTuple):
    """An expected line that is gone: where it stood before the PR and what it said."""

    path: str
    line: int
    text: str


def has_reason(body: str) -> bool:
    """Whether the body carries the reason line, filled in (the `<…>` of the example does not count)."""
    return any(not PLACEHOLDER.match(found.group("reason")) for found in REASON_LINE.finditer(body))


def is_test_path(path: str) -> bool:
    *folders, name = path.split("/")
    if not name.endswith(CODE_SUFFIXES):
        return False
    return any(folder in TEST_FOLDERS for folder in folders) or bool(TEST_NAME.match(name))


def _plain_path(word: str) -> str:
    """A path of a `---` / `+++` line without its `a/` or `b/`; git quotes a non-ASCII path with octal escapes."""
    word = word.rstrip("\t")
    if word.startswith('"') and word.endswith('"'):
        word = word[1:-1].encode("latin-1", "backslashreplace").decode("unicode_escape").encode("latin-1").decode(
            "utf-8", "replace")
    return word[2:] if word.startswith(("a/", "b/")) else word


def read_diff(diff: str) -> list[FileDiff]:
    """The files of a unified diff that have hunks."""
    files: list[FileDiff] = []
    old_path = new_path = ""
    old_left = new_left = 0
    lines: list[tuple[str, str]] = []
    for line in diff.split("\n"):
        if old_left > 0 or new_left > 0:
            mark, text = line[:1] or " ", line[1:]
            if mark == "\\":
                continue
            old_left -= mark != "+"
            new_left -= mark != "-"
            lines.append((mark, text))
            continue
        if line.startswith(FILE_HEAD):
            old_path = new_path = ""
        elif line.startswith("--- "):
            old_path = _plain_path(line[4:])
        elif line.startswith("+++ "):
            new_path = _plain_path(line[4:])
            files.append(FileDiff(old_path, new_path, []))
        elif (head := HUNK_HEAD.match(line)) and files:
            old_left = int(head.group(2) or 1)
            new_left = int(head.group(3) or 1)
            lines = []
            files[-1].hunks.append((int(head.group(1)), lines))
    return files


def _depth_of(text: str) -> int:
    bare = PLAIN_STRING.sub("", text)
    return sum(bare.count(mark) for mark in "([{") - sum(bare.count(mark) for mark in ")]}")


def _removed_expectations(path: str, hunks: list[tuple[int, list[tuple[str, str]]]]) -> list[Change]:
    """The removed lines of one test file that belong to an assertion."""
    shell = path.endswith(SHELL_SUFFIXES)
    found: list[Change] = []
    for first, lines in hunks:
        number, depth, inside = first, 0, False
        for mark, raw in lines:
            if mark == "+":
                continue
            text = raw.strip()
            comment = bool(COMMENT.match(text))
            starts = not comment and bool(ASSERTION.search(text) or (shell and SHELL_ASSERTION.match(text)))
            if mark == "-" and (inside or starts) and not comment and not PUNCTUATION_ONLY.match(text):
                found.append(Change(path, number, text))
            if inside or starts:
                depth += _depth_of(text)
                inside = depth > 0 or text.endswith(CONTINUES)
                depth = depth if inside else 0
            number += 1
    return found


def changed_expectations(diff: str) -> list[Change]:
    """The expected lines of existing tests that the diff removes or rewrites."""
    files = [each for each in read_diff(diff) if is_test_path(each.old_path if each.old_path != NO_FILE else each.new_path)]

    def added(each: FileDiff) -> Counter:
        return Counter(text.strip() for _, lines in each.hunks for mark, text in lines if mark == "+")

    in_new_files: Counter = sum((added(each) for each in files if each.old_path == NO_FILE), Counter())
    changes: list[Change] = []
    for each in files:
        if each.old_path == NO_FILE:
            continue
        here = added(each)
        for change in _removed_expectations(each.old_path, each.hunks):
            for pool in (here, in_new_files):
                if pool[change.text] > 0:
                    pool[change.text] -= 1
                    break
            else:
                changes.append(change)
    return changes


def stop_reason(title: str, body: str, diff: str | None) -> str | None:
    """Why the PR must not be merged, or None. `diff` is None when it could not be read."""
    if not FIX_TITLE.match(title) or has_reason(body):
        return None
    if diff is None:
        head = "could not read the diff, so what its tests expect could not be compared"
        listed: list[str] = []
    else:
        changes = changed_expectations(diff)
        if not changes:
            return None
        head = "is titled fix and changes what an existing test expects"
        listed = [f"  {change.path}:{change.line}: {change.text}" for change in changes[:LISTED_COUNT]]
        if len(changes) > LISTED_COUNT:
            listed.append(f"  and {len(changes) - LISTED_COUNT} more line(s)")
    return "\n".join([
        head, *listed,
        "A fix keeps what was decided before. If the change was decided, or the old expectation was wrong, add this line",
        "to the PR body and run pr-land again:",
        "  Expectation-change: <where it was decided, or why the old expectation was wrong>",
    ])


def main() -> int:
    diff = None if os.environ.get("PR_DIFF_UNREADABLE") else sys.stdin.buffer.read().decode("utf-8", "replace")
    reason = stop_reason(os.environ.get("PR_TITLE", ""), os.environ.get("PR_BODY", ""), diff)
    if reason is None:
        return 0
    print(reason)
    return 1


if __name__ == "__main__":
    sys.exit(main())
