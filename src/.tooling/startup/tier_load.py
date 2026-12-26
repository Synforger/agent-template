#!/usr/bin/env python3
"""Print everything a tab reads when it starts, collected from the root of the agent down to its tier.

    python3 .tooling/startup/tier_load.py [--tier TIER] [--part K] [--agent-dir DIR]

Made for the SessionStart hook, which runs it once per `--part` 1..10, and for a run by hand without `--part`
(everything at once). The tier is `--tier`, else AGENT_TIER, else the root (`normal`). The agent folder is
`--agent-dir`, else the one this file sits in. Without `--agent-dir`, when the tier's folder is missing there and the
session works in another agent beside it that has the tier (`session_agent`), that agent is read instead and the
closing section says so: a hook that runs the copy of the wrong agent must not hand a tab another agent's rules.

Which files are read is declared in `load.txt`, one name per line, `#` for a comment (`lib/load_list.py` reads it):
- the root's `load.txt` names the files read in every tier of the chain, as paths from the tier folder
- a `profile <path>` line, in the root's `load.txt` only, names a file that introduces the operator, as a path from the
  agent folder; without one it is `profile/profile.md`, if the agent has it
- a `shared <path>` line, in the root's `load.txt` only, names a file every agent shares, as a path from the agent
  folder; it is read once, before the files of the tiers. A missing one is reported, unless the agent keeps it out with
  a `!<path>  # <reason>` line in `.synced-paths.txt`
- a tier's own `load.txt` adds files for that tier, and `repo <path>` lines whose last commit is shown
A file the root does not have is skipped without a word (the root has no `_README.md`). Below the root it is reported,
and so is a missing file of a `profile` line.
`hooks/fixed_cost.py` imports `tier_lists` to count the same files as part of the start.

The output, in this order:
  1. the time now
  2. the files a merge left in conflict and a stopped rebase (nothing when there are none)
  3. the files that introduce the operator, in the order of their `profile` lines
  4. the shared files, in the order of their `shared` lines
  5. the files of each tier, from the root down
  6. the skills of each tier git ignores (the harness does not look for skills there)
  7. the tier's journal: what journal_index.py prints with one line on that journal's auto-index (its count of
     records and its path, not its text), and the whole journal it names                     (not for a child tab)
  8. the end of the tier's `log.md` and of the `log.md` of every task the tab has in progress (the folder a row of
     `tabs deck mine` names in `work_path`): the last LOG_TAIL_ENTRIES entries of each, cut older first when they pass
     LOG_TAIL_LIMIT_CHARS             (not for a child tab; the journal above is read as well until its files are moved)
  9. the memo of the tab ($PWA_NOTE)
 10. the names in plans/ of each tier
 11. the startup checks (when the agent has `startup/startup-status.sh`): `tabs deck mine`, the lines measured now (load, operator_deck, remote_sync, pending_approvals, e2e_gate, children_done), the
     platform's resident lines this tier owns, what the last close of this tier left red, and the reactions they call for
     (built by `start_view.py`; the parts of one start share one copy, kept by `once_per_start.py`)
 12. the last commit of each `repo`
 13. the characters of every file read, the total of everything printed against READ_LIMIT_CHARS, how many of the
     PART_COUNT parts it fills, what could not be read, and the time taken
A file is printed without its frontmatter (the head between two `---` lines), and its line numbers stay those of the
file. The journal keeps its frontmatter: its description is part of the handover.
A child tab (AGENT_CHILD=1) also skips every vision.md. Its memo comes without the handed task while the handover
is still empty, because the first message of the tab holds the same words.
The memo of a tab that is not a child is read up to MEMO_LIMIT_CHARS characters; a longer one ends with a line that
gives its lines and characters and says to trim it.

With `--part K` the output is cut at line ends into parts of at most 9,000 characters, because the harness moves a
longer hook output into a file. Each part starts with `[tier-load K/N] <file>:<line>-`, and a K above N prints nothing.
When N is over 10, the tenth part ends with the files that did not fit. A SessionStart payload on stdin that says
`source: resume` prints nothing: the resumed conversation already holds the text.

It exits 0 whatever happens, so that a broken file never blocks a start.

Reading, cutting and the command line share this file: they serve one command, and the cutting functions touch no file.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import select
import subprocess
import sys
import time
from collections.abc import Sequence
from dataclasses import dataclass, replace
from datetime import datetime
from pathlib import Path

TOOL_ROOT = Path(__file__).resolve().parents[2]
JOURNAL_INDEX = Path(__file__).resolve().parent / "journal_index.py"
SKILL_LISTING = TOOL_ROOT / ".tooling" / "lib" / "skill-listing.py"
sys.path.insert(0, str(TOOL_ROOT / ".tooling" / "lib"))

from client_tabs import client_tabs  # noqa: E402
from load_list import (LOAD_FILE, PROFILE_WORD, REPO_WORD, SHARED_WORD, parse_load_list, profile_files,  # noqa: E402
                       root_list_path, shared_files)
from tier_paths import is_tier, lineage  # noqa: E402

sys.path.insert(0, str(Path(__file__).resolve().parent))
import once_per_start  # noqa: E402
import start_view  # noqa: E402

NORMAL_TIER = "normal"
# The variables the launcher gives a session: the folder of the tier it works in, and the folder of its agent.
WORK_FOLDER_ENV = "GUARD_WORK_FOLDER"
AGENT_ROOT_ENV = "AGENT_ROOT"
STATE_FILE = "vision.md"
PLANS_DIR = "plans"
SKILL_FILES = ".claude/skills/*/SKILL.md"
ARCHIVE_DIR = "_archive"
RESUME_SOURCE = "resume"
STATUS_SCRIPT = ".tooling/startup/startup-status.sh"
START_LABEL = "起動の検査"

PART_COUNT = 10
# The harness moves a hook output over 10,000 characters into a file; 9,000 leaves a margin.
PART_LIMIT_CHARS = 9_000
# Kept free in every part for the `elapsed:` line.
TAIL_RESERVE_CHARS = 30
# Kept free in every part for its header, on top of the longest label.
HEADER_EXTRA_CHARS = 40
# A longer line is cut inside, so that it fits a part together with the list of the files left out.
LINE_LIMIT_CHARS = 6_000
NOTICE_LIMIT_CHARS = 2_000
# What all the parts can hold: the yardstick the total printed is shown against.
READ_LIMIT_CHARS = PART_LIMIT_CHARS * PART_COUNT
# The total and the part count are printed inside the text they count, so they are found by repeating until both hold.
SETTLE_ROUNDS = 5
FRONTMATTER_FENCE = "---"
# The words of the memo of a child tab, as the client writes them.
HANDED_HEADING = "## 渡された仕事"
CARRY_HEADING = "## 引き継ぎ"
CARRY_EMPTY = "(まだ無し)"
TASK_OMITTED = "(最初の発話と同じ本文なので省いた。この file の全文は自分で読む)"
# The most characters of the memo of a tab that is not a child (a child's memo holds the task it was handed and its
# handover at the end, so it is read whole). Measured on the memos of both agents: 19 files, p95 3,203 characters
# (3,796 over the 9 that are not empty), longest 4,270; this is over twice the larger p95, and about 6k tokens.
MEMO_LIMIT_CHARS = 8_000
COMMAND_TIMEOUT_S = 30
STDIN_WAIT_S = 2.0
STDIN_CHUNK_BYTES = 65_536
LOG_FILE = "log.md"
LOG_ENTRY_HEADING = "## "
# What a tab reads of a log.md: its last entries (a log is read from the end), cut older first when they pass the limit.
LOG_TAIL_ENTRIES = 2
LOG_TAIL_LIMIT_CHARS = 2_000
LOG_HEADLESS_LINES = 40
DOING_STATE = "doing"
DECK_COMMAND_ENV = "DECK_TABS"
DECK_TIMEOUT_S = 15
LOG_FAILURE_MARK = "!"
JOURNAL_FULL_LINE = re.compile(r"^journal_full: (.+?)  \(", re.MULTILINE)


@dataclass(frozen=True)
class Section:
    """One stretch of the output under its own heading; `first_line` is the line of its file the text starts at."""

    label: str
    text: str
    is_file: bool = False
    first_line: int = 1


@dataclass(frozen=True)
class TierList:
    """What the lists declare for one tier of the chain (`""` is the root): the files it reads, its `repo` paths and, for
    the root, the files that introduce the operator and the ones every agent shares."""

    tier: str
    files: list[str]
    repos: list[str]
    profiles: list[str]
    shared: list[str]


@dataclass(frozen=True)
class Line:
    """One line of a section: the index of the section and the line number inside it."""

    section: int
    number: int
    text: str


def failure(what: str, reason: str) -> str:
    """The line that reports something that could not be read."""
    return f"読めなかった: {what} ({reason})"


def shown_path(root: Path, path: Path) -> str:
    """The path from the agent folder, or the whole path when it is outside."""
    return path.relative_to(root).as_posix() if path.is_relative_to(root) else str(path)


def session_agent(root: Path, tier: str) -> Path | None:
    """The agent folder beside `root` that the session works in and that holds `tier`, or None. The launcher names it
    (the tier's folder, the agent's folder) and a session starts with its agent's folder as the working folder."""
    work = os.environ.get(WORK_FOLDER_ENV, "")
    named = [work.removesuffix(f"/{tier}") if work.endswith(f"/{tier}") else "", os.environ.get(AGENT_ROOT_ENV, ""),
             os.getcwd()]
    for each in filter(None, named):
        folder = Path(each).expanduser().resolve()
        # only a folder next to this one: what is read from it includes startup scripts that are run
        if folder != root and folder.parent == root.parent and (folder / LOAD_FILE).is_file() and (folder / tier).is_dir():
            return folder
    return None


def read_text(path: Path, label: str, failures: list[str], *, is_optional: bool = False) -> str | None:
    """The text of a file, or None with a line added to `failures` (none for a missing optional file)."""
    try:
        return path.read_bytes().decode("utf-8")
    except FileNotFoundError:
        if not is_optional:
            failures.append(failure(label, "file が無い"))
    except UnicodeDecodeError:
        failures.append(failure(label, "UTF-8 でない"))
    except OSError as error:
        failures.append(failure(label, error.strerror or type(error).__name__))
    return None


def without_frontmatter(text: str) -> tuple[str, int]:
    """The text after its frontmatter and the blank lines behind it, and how many lines were cut."""
    lines = text.splitlines(keepends=True)
    if not lines or lines[0].rstrip() != FRONTMATTER_FENCE:
        return text, 0
    for end, line in enumerate(lines[1:], start=1):
        if line.rstrip() == FRONTMATTER_FENCE:
            cut = end + 1
            while cut < len(lines) and not lines[cut].strip():
                cut += 1
            return "".join(lines[cut:]), cut
    return text, 0


def without_handed_task(text: str) -> str:
    """The memo of a child tab without the task it was handed, while its handover is still empty."""
    before, found, after = text.partition(CARRY_HEADING)
    if not found or after.strip() != CARRY_EMPTY:
        return text
    head, handed, _task = before.partition(HANDED_HEADING)
    if not handed:
        return text
    return f"{head}{HANDED_HEADING}\n\n{TASK_OMITTED}\n\n{CARRY_HEADING}{after}"


def file_sections(root: Path, path: Path, failures: list[str], *, is_optional: bool = False,
                  keeps_frontmatter: bool = False) -> list[Section]:
    """The section of one file, or nothing when it cannot be read."""
    label = shown_path(root, path)
    text = read_text(path, label, failures, is_optional=is_optional)
    if text is None:
        return []
    body, cut = (text, 0) if keeps_frontmatter else without_frontmatter(text)
    return [Section(label, body, is_file=True, first_line=cut + 1)]


def run_command(command: Sequence[str], folder: Path) -> subprocess.CompletedProcess[str] | None:
    """The finished command, or None when it could not start or ran out of time."""
    try:
        return subprocess.run(command, cwd=folder, capture_output=True, encoding="utf-8", errors="replace",
                              timeout=COMMAND_TIMEOUT_S, check=False, env={**os.environ, "PYTHONIOENCODING": "utf-8"})
    except (OSError, subprocess.TimeoutExpired):
        return None


def conflict_sections(root: Path) -> list[Section]:
    """What the last pull of the agent left behind: files in conflict and a stopped rebase."""
    # The ten runs of the hook go side by side, so none of them may take the index lock.
    git = ["git", "--no-optional-locks", "-c", "core.quotepath=false"]
    unmerged = run_command([*git, "diff", "--name-only", "--diff-filter=U"], root)
    if unmerged is None or unmerged.returncode != 0:
        return []
    found: list[str] = []
    files = list(dict.fromkeys(unmerged.stdout.splitlines()))
    if files:
        found.append(f"衝突の印が付いた file: {', '.join(files)}")
    for name in ("rebase-merge", "rebase-apply"):
        state = run_command([*git, "rev-parse", "--git-path", name], root)
        if state is not None and state.returncode == 0 and (root / state.stdout.strip()).exists():
            found.append("rebase が止まったまま")
            break
    return [Section("取り込みの衝突", "\n".join(found))] if found else []


def tier_lists(root: Path, chain: Sequence[str], failures: list[str]) -> list[TierList]:
    """The files and repos of every tier in the chain, as the root's `load.txt` and the tier's own declare them."""
    common = parse_load_list(read_text(root_list_path(root), LOAD_FILE, failures) or "")
    lists: list[TierList] = []
    for tier in chain:
        added: list[str] = []
        repos = common.repos
        profiles: list[str] = []
        shared: list[str] = []
        if tier:
            text = read_text(root / tier / LOAD_FILE, f"{tier}/{LOAD_FILE}", failures, is_optional=True)
            own = parse_load_list(text or "")
            added, repos = own.files, own.repos
            failures += [failure(f"{tier}/{LOAD_FILE} の {word} {path}", f"{word} の行は根の {LOAD_FILE} にだけ書ける")
                         for word, paths in ((PROFILE_WORD, own.profiles), (SHARED_WORD, own.shared)) for path in paths]
        else:
            profiles = profile_files(root, common.profiles)
            shared = shared_files(root, common.shared)
        lists.append(TierList(tier, list(dict.fromkeys([*common.files, *added])), repos, profiles, shared))
    return lists


def tier_sections(root: Path, lists: Sequence[TierList], is_child: bool,
                  failures: list[str]) -> tuple[list[Section], list[tuple[Path, str]]]:
    """The files of every tier in the chain, and the (tier folder, repo path) pairs their lists name."""
    sections: list[Section] = []
    repos: list[tuple[Path, str]] = []
    for listed in lists:
        folder = root / listed.tier
        for name in listed.files:
            if is_child and Path(name).name == STATE_FILE:
                continue
            sections += file_sections(root, folder / name, failures, is_optional=not listed.tier)
        repos += [(folder, repo) for repo in listed.repos]
    return sections, repos


def ignored_skill_sections(root: Path, chain: Sequence[str], failures: list[str]) -> list[Section]:
    """The skill list of every tier in the chain that git ignores, because the harness does not find those skills."""
    listings: list[str] = []
    for tier in chain:
        if not tier or not any((root / tier).glob(SKILL_FILES)):
            continue
        ignored = run_command(["git", "--no-optional-locks", "check-ignore", "-q", f"{tier}/"], root)
        if ignored is None or ignored.returncode != 0:
            continue
        done = run_command([sys.executable, str(SKILL_LISTING), "--list", tier], root)
        if done is None or done.returncode != 0:
            failures.append(failure(f"{tier} の skill の一覧", "skill-listing.py が走らない"))
        else:
            listings.append(done.stdout.rstrip())
    return [Section("git の外の段の skill", "\n".join(listings))] if listings else []


def journal_sections(root: Path, tier: str, failures: list[str]) -> list[Section]:
    """The journal index of the tier with a line on that session's auto-index, and the journal it names in full."""
    done = run_command([sys.executable, str(JOURNAL_INDEX), "--tier", tier or NORMAL_TIER], root)
    if done is None or done.returncode != 0:
        said = done.stderr.strip().splitlines() if done is not None else []
        failures.append(failure("journal の索引", said[-1] if said else "journal_index.py が走らない"))
        return []
    # Its timing line differs between the ten runs of the hook and would move the cuts.
    index = "\n".join(line for line in done.stdout.splitlines() if not line.startswith("elapsed:"))
    named = JOURNAL_FULL_LINE.search(index)
    if not named or named.group(1) == "-":
        return [Section("journal の索引", index)]
    journal = root / named.group(1)
    auto_index = journal.with_name(f"{journal.stem}-auto-index.jsonl")
    records = read_text(auto_index, shown_path(root, auto_index), failures, is_optional=True)
    if records is not None:
        count = sum(1 for line in records.splitlines() if line.strip())
        index += f"\nauto-index: {count} 件 ({shown_path(root, auto_index)})。機械の出力なので起動では読まない"
    return [Section("journal の索引", index), *file_sections(root, journal, failures, keeps_frontmatter=True)]


def log_tail(text: str) -> tuple[str, int]:
    """The last LOG_TAIL_ENTRIES entries of a `log.md` (an entry starts at a `## ` line) and the line the text starts at.
    Older entries go first while the text passes LOG_TAIL_LIMIT_CHARS, but the last entry stays whole. A file with no entry is cut to its
    last LOG_HEADLESS_LINES lines."""
    lines = text.splitlines(keepends=True)
    starts = [number for number, line in enumerate(lines) if line.startswith(LOG_ENTRY_HEADING)]
    if not starts:
        first = max(0, len(lines) - LOG_HEADLESS_LINES)
        return "".join(lines[first:]), first + 1
    starts = starts[-LOG_TAIL_ENTRIES:]
    while len(starts) > 1 and len("".join(lines[starts[0]:])) > LOG_TAIL_LIMIT_CHARS:
        starts = starts[1:]
    return "".join(lines[starts[0]:]), starts[0] + 1


def log_section(root: Path, path: Path, failures: list[str], *, is_optional: bool = False) -> list[Section]:
    """The end of one `log.md` as a section whose line numbers are those of the file, or nothing when it cannot be read."""
    label = shown_path(root, path)
    text = read_text(path, label, failures, is_optional=is_optional)
    if text is None or not text.strip():
        return []
    tail, first_line = log_tail(text)
    return [Section(label, tail, is_file=True, first_line=first_line)]


def doing_log_folders(tabs: str) -> str:
    """The `work_path` of every row `tabs deck mine` lists as in progress, one per line (no repeat); a line that begins with
    LOG_FAILURE_MARK says why the list could not be read."""
    try:
        done = subprocess.run([tabs, "deck", "mine", "--json"], capture_output=True, text=True, timeout=DECK_TIMEOUT_S, check=False)
        rows = json.loads(done.stdout)["items"]
    except (OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError) as error:
        return f"{LOG_FAILURE_MARK}{type(error).__name__}"
    paths = [row["work_path"] for row in rows if isinstance(row, dict) and row.get("state") == DOING_STATE and row.get("work_path")]
    return "\n".join(dict.fromkeys(paths))


def work_log_sections(root: Path, tier: str, session_key: str, failures: list[str]) -> list[Section]:
    """The end of the tier's `log.md` and of the `log.md` of each task in progress. A folder outside the agent's folder is not read."""
    sections = log_section(root, root / tier / LOG_FILE, failures, is_optional=True)
    tabs = client_tabs(DECK_COMMAND_ENV)
    if tabs is None:
        return sections
    key = f"{session_key}-work-logs"
    listed = once_per_start.read_or_make(key, lambda: doing_log_folders(tabs)) if session_key else doing_log_folders(tabs)
    inside = root.resolve()
    for line in listed.splitlines():
        if line.startswith(LOG_FAILURE_MARK):
            failures.append(failure("進行中のタスクの log.md", f"tabs deck mine --json が読めない ({line[1:]})"))
            continue
        resolved = (root / line / LOG_FILE).resolve()
        if resolved.is_relative_to(inside):
            sections += log_section(root, root / resolved.relative_to(inside), failures, is_optional=True)
    return sections


def memo_head(text: str) -> str:
    """The first MEMO_LIMIT_CHARS characters of a memo with a line that says how long it is; a short memo as it is."""
    if len(text) <= MEMO_LIMIT_CHARS:
        return text
    notice = f"memo: {len(text.splitlines())} 行 / {len(text)} 字、先頭 {MEMO_LIMIT_CHARS} 字だけ読んだ。削る"
    return f"{text[:MEMO_LIMIT_CHARS]}\n{notice}\n"


def note_sections(root: Path, note: Path, is_child: bool, failures: list[str]) -> list[Section]:
    """The memo of the tab; a child's own first message already holds the task its memo starts with."""
    sections = file_sections(root, note, failures, is_optional=True)
    if is_child:
        return [replace(section, text=without_handed_task(section.text)) for section in sections]
    return [replace(section, text=memo_head(section.text)) for section in sections]


def plans_sections(root: Path, chain: Sequence[str]) -> list[Section]:
    """The names in plans/ of every tier in the chain, without the archive."""
    names: list[str] = []
    for tier in chain:
        try:
            entries = sorted((root / tier / PLANS_DIR).iterdir())
        except OSError:
            continue
        names += [shown_path(root, entry) + ("/" if entry.is_dir() else "") for entry in entries
                  if not entry.name.startswith(".") and entry.name != ARCHIVE_DIR]
    return [Section("plans の file", "\n".join(names))] if names else []


def repo_sections(repos: Sequence[tuple[Path, str]], failures: list[str]) -> list[Section]:
    """The last commit of every repo; a relative path starts at the tier folder."""
    commits: list[str] = []
    for folder, name in repos:
        done = run_command(["git", "-C", str(folder / Path(name).expanduser()), "log", "-1", "--oneline"], folder)
        if done is None or done.returncode != 0:
            failures.append(failure(f"{REPO_WORD} {name}", "git log が取れない"))
        else:
            commits.append(f"{name}: {done.stdout.strip()}")
    return [Section("repo の最後の commit", "\n".join(commits))] if commits else []


def total_line(total: int) -> str:
    """The characters printed, as a share of what all the parts hold."""
    return (f"合計 {total:,} 字 ({READ_LIMIT_CHARS:,} 字 = {PART_LIMIT_CHARS:,} 字 × {PART_COUNT} 本 の "
            f"{total / READ_LIMIT_CHARS:.1%})")


def parts_line(part_total: int) -> str:
    """How many of the PART_COUNT parts the output fills."""
    line = f"使った本 {min(part_total, PART_COUNT)} / {PART_COUNT} 本"
    return line if part_total <= PART_COUNT else f"{line} (全部で {part_total} 本。{part_total - PART_COUNT} 本分は入らない)"


def summary_section(sections: Sequence[Section], failures: Sequence[str], total: int, part_total: int) -> Section:
    """The closing section: the characters of every file read, the total, the parts used and what could not be read."""
    sizes = [f"- {section.label}: {len(section.text):,} 字" for section in sections if section.is_file]
    return Section("読んだ量", "\n".join([*sizes, total_line(total), parts_line(part_total), *failures]))


def closing_section(sections: Sequence[Section], failures: Sequence[str]) -> Section:
    """The closing section, whose total and part count include the closing section itself."""
    total = part_total = 0
    closing = summary_section(sections, failures, total, part_total)
    for _ in range(SETTLE_ROUNDS):
        counted = (len(whole_text([*sections, closing])), len(layout([*sections, closing], failures)[0]))
        if counted == (total, part_total):
            break
        total, part_total = counted
        closing = summary_section(sections, failures, total, part_total)
    return closing


def start_sections(root: Path, tier: str, is_child: bool, session_key: str, failures: list[str]) -> list[Section]:
    """The startup checks, for an agent that ships `startup-status.sh`. With a session key the one copy is shared by the parts."""
    if not (root / STATUS_SCRIPT).is_file():
        return []

    def make() -> str:
        return start_view.view(root, tier, is_child=is_child)

    try:
        text = once_per_start.read_or_make(session_key, make) if session_key else make()
    except Exception as error:  # noqa: BLE001  起動の検査が壊れても、 読む file の出力は止めない
        failures.append(failure(START_LABEL, f"{type(error).__name__}: {error}"))
        return []
    return [Section(START_LABEL, text)] if text.strip() else []


def collect_sections(root: Path, tier: str, is_child: bool, failures: list[str], session_key: str = "") -> list[Section]:
    """Everything the tab reads, in the order it is printed."""
    chain = list(reversed(lineage(tier)))
    sections = [Section("今の日時", datetime.now().astimezone().strftime("%Y-%m-%d %H:%M %Z (%a)"))]
    sections += conflict_sections(root)
    lists = tier_lists(root, chain, failures)
    for name in (name for listed in lists for name in (*listed.profiles, *listed.shared)):
        sections += file_sections(root, root / name, failures)
    of_tiers, repos = tier_sections(root, lists, is_child, failures)
    sections += of_tiers
    sections += ignored_skill_sections(root, chain, failures)
    if not is_child:
        sections += journal_sections(root, tier, failures)
        sections += work_log_sections(root, tier, session_key, failures)
    note = os.environ.get("PWA_NOTE", "")
    if note:
        sections += note_sections(root, Path(note), is_child, failures)
    sections += plans_sections(root, chain)
    sections += start_sections(root, tier, is_child, session_key, failures)
    sections += repo_sections(repos, failures)
    sections.append(closing_section(sections, failures))
    return sections


def heading(label: str, number: int) -> str:
    """The line above a stretch of a section: its label and the line it starts at."""
    return f"=== {label}:{number}- ==="


def whole_text(sections: Sequence[Section]) -> str:
    """Every section under its heading, uncut."""
    return "\n".join(f"{heading(section.label, section.first_line)}\n{section.text.rstrip()}" for section in sections)


def split_lines(sections: Sequence[Section]) -> list[Line]:
    """The lines of all sections; an overlong line becomes several with the same number."""
    lines: list[Line] = []
    for index, section in enumerate(sections):
        for number, text in enumerate(section.text.rstrip().splitlines() or [""], start=section.first_line):
            for start in range(0, max(len(text), 1), LINE_LIMIT_CHARS):
                lines.append(Line(index, number, text[start:start + LINE_LIMIT_CHARS]))
    return lines


def pack(sections: Sequence[Section], lines: Sequence[Line], room: int, last_room: int) -> list[list[Line]]:
    """The lines grouped into parts of `room` characters, the PART_COUNT-th one of `last_room`."""
    parts: list[list[Line]] = [[]]
    used = 0
    for line in lines:
        head_cost = len(heading(sections[line.section].label, line.number)) + 1
        starts_section = not parts[-1] or parts[-1][-1].section != line.section
        cost = len(line.text) + 1 + (head_cost if starts_section else 0)
        if parts[-1] and used + cost > (last_room if len(parts) == PART_COUNT else room):
            parts.append([])
            used = 0
            cost = len(line.text) + 1 + head_cost
        parts[-1].append(line)
        used += cost
    return parts


def part_body(sections: Sequence[Section], lines: Sequence[Line]) -> str:
    """The lines of one part, with a heading wherever a section begins or goes on."""
    out: list[str] = []
    current = None
    for line in lines:
        if line.section != current:
            current = line.section
            out.append(heading(sections[current].label, line.number))
        out.append(line.text)
    return "\n".join(out)


def left_out_notice(sections: Sequence[Section], left: Sequence[Line], part_total: int,
                    failures: Sequence[str]) -> str:
    """The end of the last part when the parts run out: the files, from which line on, that were not printed."""
    first_lines: dict[int, int] = {}
    for line in left:
        first_lines.setdefault(line.section, line.number)
    files = [f"- {sections[index].label}: {len(sections[index].text):,} 字 ({number} 行目から)"
             for index, number in first_lines.items() if sections[index].is_file]
    head = f"=== {PART_COUNT} 本に入らなかった物 (全部で {part_total} 本)。続きは自分で読む ==="
    return "\n".join([head, *files, total_line(len(whole_text(sections))), *failures])[:NOTICE_LIMIT_CHARS]


def layout(sections: Sequence[Section], failures: Sequence[str]) -> tuple[list[list[Line]], str]:
    """All the parts the output needs, even those past PART_COUNT, and the notice for the last printed one."""
    lines = split_lines(sections)
    room = PART_LIMIT_CHARS - max(len(section.label) for section in sections) - HEADER_EXTRA_CHARS - TAIL_RESERVE_CHARS
    notice = ""
    reserved = 0
    while True:
        parts = pack(sections, lines, room, room - reserved)
        if len(parts) <= PART_COUNT:
            break
        left = [line for part in parts[PART_COUNT:] for line in part]
        notice = left_out_notice(sections, left, len(parts), failures)
        if len(notice) + 1 <= reserved:
            break
        reserved = len(notice) + 1
    return parts, notice


def make_parts(sections: Sequence[Section], failures: Sequence[str]) -> list[str]:
    """The texts of the parts to print, at most PART_COUNT, each under its header."""
    parts, notice = layout(sections, failures)
    texts = [f"[tier-load {number}/{len(parts)}] {sections[part[0].section].label}:{part[0].number}-\n"
             f"{part_body(sections, part)}" for number, part in enumerate(parts[:PART_COUNT], start=1)]
    if len(parts) > PART_COUNT:
        texts[-1] += f"\n{notice}"
    return texts


def hook_payload() -> dict:
    """The SessionStart payload on stdin; empty for a terminal, no input or other text."""
    if sys.stdin is None or sys.stdin.isatty():
        return {}
    descriptor = sys.stdin.fileno()
    received = b""
    # A pipe nobody closes must not hang the start, so each read waits only so long.
    while select.select([descriptor], [], [], STDIN_WAIT_S)[0]:
        chunk = os.read(descriptor, STDIN_CHUNK_BYTES)
        if not chunk:
            break
        received += chunk
    try:
        payload = json.loads(received)
    except ValueError:
        return {}
    return payload if isinstance(payload, dict) else {}


def run(argv: Sequence[str]) -> None:
    """Read the arguments and print the whole load, or one part of it."""
    started = time.monotonic()
    parser = argparse.ArgumentParser(description="Print everything a tab reads when it starts")
    parser.add_argument("--tier", help="tier path from the agent folder, or normal (default: AGENT_TIER)")
    parser.add_argument("--part", type=int, choices=range(1, PART_COUNT + 1), help="print only this part")
    parser.add_argument("--agent-dir", type=Path, help="the agent folder (default: the one this file sits in)")
    args = parser.parse_args(argv)
    payload = hook_payload()
    if str(payload.get("source", "")) == RESUME_SOURCE:
        return

    root = (args.agent_dir or TOOL_ROOT).expanduser().resolve()
    failures: list[str] = []
    tier = (args.tier or os.environ.get("AGENT_TIER") or NORMAL_TIER).strip().strip("/")
    tier = "" if tier == NORMAL_TIER else tier
    if tier and args.agent_dir is None and is_tier(tier) and not (root / tier).is_dir():
        other = session_agent(root, tier)
        if other is not None:
            failures.append(failure(str(root / tier), f"この script の置き場の agent に段が無いので、 session の居る {other} を読んだ。 "
                                    "起動の hook が別の agent の script を呼んでいる"))
            root = other
    if tier and not (is_tier(tier) and (root / tier).is_dir()):
        failures.append(failure(tier, "段の folder が無いので根だけを読む"))
        tier = ""
    session_key = str(payload.get("session_id", "")) if args.part is not None else ""
    sections = collect_sections(root, tier, os.environ.get("AGENT_CHILD") == "1", failures, session_key)

    if args.part is None:
        print(whole_text(sections))
    else:
        parts = make_parts(sections, failures)
        if args.part > len(parts):
            return
        print(parts[args.part - 1])
        if args.part < len(parts):
            return
    print(f"elapsed: {time.monotonic() - started:.1f}s")


def main(argv: Sequence[str]) -> int:
    """Run, and exit 0 even when something breaks (the start goes on and the session reads by hand)."""
    try:
        sys.stdout.reconfigure(encoding="utf-8")
        run(argv)
    except SystemExit:
        pass  # argparse has already said what was wrong
    except Exception as error:
        print(f"tier-load が失敗した ({type(error).__name__}: {error})。起動の file は自分で読む")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
