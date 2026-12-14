#!/usr/bin/env python3
"""Decide whether the operator ordered a `/loop` and whether a ScheduleWakeup call may pass. Touches no file and no state.

Called by `hooks/schedule_wakeup_gate.py`. ScheduleWakeup paces a `/loop` the operator started; an agent that calls it
on its own to wait for something keeps waking up every hour and rebuilding the wait, because the harness already wakes
it when its background work ends. So a call passes only in a conversation where the operator typed `/loop`, and a call
with `stop: true` always passes, since ending a loop is never the harm.
A `/loop` counts when the operator's own text starts with it (`answer_only.operator_text`: not a message relayed from
another tab, not the client's envelope, not pasted content), or when the prompt is the harness's record of the typed
command (`<command-name>/loop</command-name>`).
Test: tests/test-schedule-wakeup-gate.sh
"""

from __future__ import annotations

import re

from answer_only import operator_text

TOOL_NAME = "ScheduleWakeup"
LOOP_TYPED = re.compile(r"/loop(?:\s|$)")
LOOP_COMMAND_RECORD = re.compile(r"\s*<command-name>/?loop</command-name>")
REASON = ("schedule-wakeup-gate: ScheduleWakeup is only for a /loop the operator typed in this conversation. To wait "
          "for background work, end the turn: the harness wakes you when it finishes. To wait for something outside "
          "(CI, a deploy), say what you wait for and let the operator start a /loop.")


def is_loop_order(prompt: str) -> bool:
    """Whether this prompt is the operator starting a `/loop`."""
    return bool(LOOP_TYPED.match(operator_text(prompt)) or LOOP_COMMAND_RECORD.match(prompt))


def is_stop(tool_input: object) -> bool:
    """Whether the ScheduleWakeup call ends the loop."""
    return isinstance(tool_input, dict) and tool_input.get("stop") is True


def refusal(tool_input: object, *, has_loop_order: bool) -> str:
    """The reason to deny a ScheduleWakeup call, or an empty string when it may pass."""
    if is_stop(tool_input) or has_loop_order:
        return ""
    return REASON
