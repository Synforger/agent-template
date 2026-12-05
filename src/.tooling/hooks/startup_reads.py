"""Decide where the startup of a conversation ends, so its cost is counted without the work that follows it.

The startup ends when the agent has read what the startup steps name (the `## 開始時` steps of the agent's
`CLAUDE.md`, and each tier's `## 起動時の追加読み` list in its `_README.md`). The answer that takes in the result
of the last such read is the last answer of the startup. Reads after the first writing hand (an edit, a commit, a
message to another tab) belong to the work, even when they open a startup file again. A conversation that reads
none of them (one the operator opened with a plain request) counts only its first answer. Pure: callers pass the
answers they read from the transcript. Called by `fixed_cost.py`.
"""

import re
from collections.abc import Sequence

STARTUP_FILE_NAMES = (
    "CLAUDE.md",
    "vision.md",
    "operator-words.md",
    "profile.md",
    "always.md",
    "_README.md",
    "memo.md",
    "journal/",
    "journal_index.py",
    "startup-status.sh",
    "skills/child-tab/SKILL.md",
    "skills/tabs-children/SKILL.md",
)
STARTUP_SKILLS = ("child-tab", "pwa-client:tabs-children")
WRITING_TOOLS = ("Edit", "Write", "NotebookEdit")
WRITING_COMMAND = re.compile(
    r"\bgit\s+(?:-C\s+\S+\s+)?(?:commit|push|worktree\s+add)\b"
    r"|\btabs\s+(?:send|new|ticket\s+(?:new|add|pass|close|ask))\b"
    r"|\bgh\s+pr\s+(?:create|merge)\b"
)
NOTE_VARIABLE = re.compile(r"\$\{?PWA_NOTE\b")
LISTED_READS_HEADING = "## 起動時の追加読み"
BACKTICKED = re.compile(r"`([^`\s]+)`")
FILE_LIKE = re.compile(r"/|\.[A-Za-z0-9]+$")
READS_TO_THE_CONSUMER = 2

Call = tuple[str, str]


def names_pattern(names: Sequence[str]) -> re.Pattern[str]:
    """A pattern that finds any of `names` as a whole path part (so `vision.md` does not hit `revision.md`)."""
    alternatives = "|".join(re.escape(name) for name in sorted(set(names), key=len, reverse=True))
    return re.compile(rf"(?<![\w.-])(?:{alternatives})")


def listed_reads(readme_text: str) -> list[str]:
    """The files a tier's `_README.md` lists under `## 起動時の追加読み`, each as its last path part.

    Only items that look like a file path count (a `/` in them, or a file extension at the end). The section often
    says there is nothing to read and names skills in backticks to say where the steps are instead; a skill name
    would otherwise hit every path that contains it (`claude-pwa-client` hits `claude-pwa-client.worktrees/...`)."""
    found: list[str] = []
    inside = False
    for line in readme_text.splitlines():
        if line.startswith("## "):
            inside = line.strip() == LISTED_READS_HEADING
            continue
        if inside:
            found += [item.rstrip("/").rsplit("/", 1)[-1] for item in BACKTICKED.findall(line) if FILE_LIKE.search(item)]
    return [name for name in found if name]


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
        if any(is_writing(call) for call in calls):
            break
        if any(is_startup_read(call, startup_files) for call in calls):
            last_read = index
    if last_read is None:
        return 1
    return min(last_read + READS_TO_THE_CONSUMER, len(answers))
