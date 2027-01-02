"""Decide where the startup of a conversation ends, so its cost is counted without the work that follows it.

The startup ends when the agent has read what the startup names: what the `## 開始時` steps of the agent's
`CLAUDE.md` say to run or read, and the files the `load.txt` lists name for the tier (`startup/tier_load.py` puts
them into the context from a SessionStart hook, so a start that has them reads fewer by itself). The answer that takes
in the result of the last such read is the last answer of the startup. The reads of a startup follow one another: from
the first answer whose calls read none of these, or write something (an edit, a commit, a message to another tab), the
conversation is at work, and what it reads later belongs to the work even when it opens a startup file again or looks
through the old journals. An answer with no call (a line of text between two reads) ends nothing. A conversation that
reads none of them (one the operator opened with a plain request, or one that had everything from the hook) counts only
its first answer. Pure: callers pass the answers they read from the transcript and the names the lists add. Called by
`fixed_cost.py`.
"""

import re
from collections.abc import Sequence

STARTUP_FILE_NAMES = (
    "CLAUDE.md",
    "vision.md",
    "profile.md",
    "always.md",
    "rules/base.md",
    "_README.md",
    "memo.md",
    "journal/",
    "journal_index.py",
    "tier_load.py",
    "skills/child-tab/SKILL.md",
    "skills/tabs-children/SKILL.md",
)
STARTUP_SKILLS = ("child-tab", "pwa-client:tabs-children")
WRITING_TOOLS = ("Edit", "Write", "NotebookEdit")
WRITING_COMMAND = re.compile(
    r"\bgit\s+(?:-C\s+\S+\s+)?(?:commit|push|worktree\s+add)\b"
    r"|\btabs\s+(?:send|new|deck\s+(?:add|set|start|done|wait|todo|someday|cancel|ask|answer))\b"
    r"|\bgh\s+pr\s+(?:create|merge)\b"
)
NOTE_VARIABLE = re.compile(r"\$\{?PWA_NOTE\b")
READS_TO_THE_CONSUMER = 2

Call = tuple[str, str]


def names_pattern(names: Sequence[str]) -> re.Pattern[str]:
    """A pattern that finds any of `names` as a whole path part (so `vision.md` does not hit `revision.md`)."""
    alternatives = "|".join(re.escape(name) for name in sorted(set(names), key=len, reverse=True))
    return re.compile(rf"(?<![\w.-])(?:{alternatives})")


def is_writing(call: Call) -> bool:
    """Whether a tool call changes something (a file, git, another tab, a pull request)."""
    name, text = call
    return name in WRITING_TOOLS or (name == "Bash" and WRITING_COMMAND.search(text) is not None)


def is_startup_read(call: Call, startup_files: re.Pattern[str]) -> bool:
    """Whether a tool call reads one of the things the startup steps name."""
    name, text = call
    if name == "Skill" and text.strip() in STARTUP_SKILLS:
        return True
    return startup_files.search(text) is not None or NOTE_VARIABLE.search(text) is not None


def startup_answer_count(answers: Sequence[Sequence[Call]], extra_names: Sequence[str] = ()) -> int:
    """How many answers from the head of the conversation are the startup.

    `answers` holds, for each answer in order, its tool calls as (tool name, the text of its input)."""
    if not answers:
        return 0
    startup_files = names_pattern([*STARTUP_FILE_NAMES, *extra_names])
    last_read = None
    for index, calls in enumerate(answers):
        if not calls:
            continue
        if any(is_writing(call) for call in calls) or not any(is_startup_read(call, startup_files) for call in calls):
            break
        last_read = index
    if last_read is None:
        return 1
    return min(last_read + READS_TO_THE_CONSUMER, len(answers))
