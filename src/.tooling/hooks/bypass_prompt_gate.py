#!/usr/bin/env python3
"""Refuse a Bash prompt that would wait for the operator in a session that skips prompts (a PermissionRequest hook).

With every check off (`bypassPermissions`), Claude Code still stops to ask about a few commands, such as an
`rm` whose target it cannot resolve before the run (a glob under a variable, a relative glob after `cd`, a
target ending in `/*/`). Nobody watches those prompts, so the tab sits until the operator answers. This hook
answers them at once with a refusal whose message says how to rewrite the command, so Claude rewrites it and
goes on. Which commands prompt stays Claude Code's own judgement: the hook runs only when it was about to ask.

A prompt that a PreToolUse hook asked for on purpose (the guard's `permissionDecision: "ask"`, which the client
lifts to the operator's screen) is the operator's to answer, so it passes. The PermissionRequest payload does not
say why the prompt came, so the asking hook leaves a mark first: an empty file named by `ask_mark_name()` in
`$AGENT_PLATFORM_ROOT/state/guard/asks/`. A prompt whose mark is there passes once and the mark is removed. The
payload carries no `tool_use_id`, so the mark is keyed by session, prompt and the tool input; an input another hook
rewrote no longer matches and is refused, which is the safe side. `bypass_prompt_gate.py --mark-name <session id>
<prompt id> <tool input JSON>` prints the name, for the asking hook's tests to check theirs against.

Other modes, where a prompt is the operator's to answer, and other tools pass silently. An unreadable payload
passes silently too (fail-open: the prompt then shows as before).
Called from the agent's Claude Code settings (PermissionRequest, matcher Bash). Test: .tooling/tests/test-bypass-prompt-gate.sh
"""
import hashlib
import json
import os
import re
import sys
from pathlib import Path

BYPASS_MODE = "bypassPermissions"
GATED_TOOLS = {"Bash"}
REMOVAL = re.compile(r"(^|[\s;&|(`])(rm|rmdir)\s")
ASK_MARKS = ("state", "guard", "asks")

PREFIX = ("bypass-prompt-gate: this session skips permission prompts, yet Claude Code stopped to ask about "
          "this command, so it would wait for the operator. It was refused instead: rewrite it and run it again. ")
REMOVAL_FIX = ("Claude Code asks when it cannot tell before the run what an rm or rmdir reaches. Name every target "
               "as a literal absolute path; guard a variable as \"${DIR:?}\"/* instead of $DIR/*; write the absolute "
               "path instead of cd before a relative glob; leave out a trailing /*/; run a $(...) substitution on "
               "its own first and remove the literal paths it prints.")
OTHER_FIX = ("Split it into single commands, write absolute paths instead of cd, and run each part on its own.")


def refusal(command: str) -> str:
    """The message that tells Claude how to rewrite the refused command."""
    return PREFIX + (REMOVAL_FIX if REMOVAL.search(command) else OTHER_FIX)


def ask_mark_name(session_id: str, prompt_id: str, tool_input: object) -> str:
    """The file name of the mark an asking hook leaves: sha256 of the three values as one compact sorted JSON list."""
    key = json.dumps([session_id, prompt_id, tool_input], sort_keys=True, ensure_ascii=False, separators=(",", ":"))
    return hashlib.sha256(key.encode("utf-8")).hexdigest()


def take_ask_mark(event: dict) -> bool:
    """Remove the mark of this prompt and say whether it was there (no root, no ids or no mark: False)."""
    root = os.environ.get("AGENT_PLATFORM_ROOT")
    session_id = event.get("session_id")
    prompt_id = event.get("prompt_id")
    if not root or not session_id or not prompt_id:
        return False
    mark = Path(root).joinpath(*ASK_MARKS) / ask_mark_name(session_id, prompt_id, event.get("tool_input"))
    try:
        mark.unlink()
    except OSError:
        return False
    return True


def main() -> int:
    if sys.argv[1:2] == ["--mark-name"] and len(sys.argv) == 5:
        print(ask_mark_name(sys.argv[2], sys.argv[3], json.loads(sys.argv[4])))
        return 0
    try:
        event = json.load(sys.stdin)
    except ValueError:
        return 0
    if event.get("permission_mode") != BYPASS_MODE or event.get("tool_name") not in GATED_TOOLS:
        return 0
    if take_ask_mark(event):
        return 0
    command = (event.get("tool_input") or {}).get("command") or ""
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PermissionRequest",
        "decision": {"behavior": "deny", "message": refusal(command)}}}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
