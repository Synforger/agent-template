#!/usr/bin/env python3
"""Tells a turn that ends with a question to an operator who is not there, from the rows of its conversation record.
Pure: no file, no state, no command.

Called by `hooks/close_announce_gate.py`, the agent's Stop hook. A turn opened by another tab's message or by a notice
is one the operator is not watching: a question left at its end is seen by nobody unless a row of Deck waits on them.
Tests: tests/test-close-announce-gate.sh
"""
from __future__ import annotations

import re

from operator_words import utterance_text

# what the operator types that is not prose: a slash command and a shell line of the prompt
TYPED_HEADS = ("<command-", "<bash-input>")

FENCE = re.compile(r"```.*?```", re.S)
INLINE_CODE = re.compile(r"`[^`\n]*`")
QUOTE = re.compile(r"「[^」]*」|『[^』]*』")
# the choices listed under a question do not end the question
LIST_LINE = re.compile(r"^([-*・|>]|\d+[.)]|[A-Za-zＡ-Ｚ]\s*案?[.):：])")
TRAILING_ASIDE = re.compile(r"\s*[（(][^（()）]*[)）]\s*$")
QUESTION_END = re.compile(
    r"([?？]"
    r"|(です|ます|でしょう|ません|ました|でした|ましょう|よい|いい)(か|かね)[。.]?"
    r"|どうする[。.]?"
    r"|(選んで|決めて|教えて|答えて|判断して|返事を)(ください|もらえますか)[。.!！]?)$"
)

#: the row states that wait on the operator besides `waiting_on` and `assignee`: a row put forward as a proposal
PROPOSED = "provisional"
OPERATOR = "operator"


def ends_with_question(text: str) -> bool:
    """Whether the last sentence of an answer asks its reader to answer or to choose."""
    text = QUOTE.sub("", INLINE_CODE.sub("", FENCE.sub("", text)))
    lines = [line.strip() for line in text.split("\n") if line.strip()]
    while lines and LIST_LINE.match(lines[-1].lstrip("*_ ")):
        lines.pop()
    if not lines:
        return False
    last = TRAILING_ASIDE.sub("", lines[-1].rstrip("*_ ")).rstrip("*_ ")
    return bool(QUESTION_END.search(last))


def _typed_by_operator(row: dict, client_openings: tuple[str, ...]) -> bool:
    if utterance_text(row, client_openings) is not None:
        return True
    if row.get("type") != "user" or row.get("isMeta"):
        return False
    content = (row.get("message") or {}).get("content")
    return isinstance(content, str) and content.lstrip().startswith(TYPED_HEADS)


def operator_took_part(rows: list[dict], client_openings: tuple[str, ...]) -> bool:
    """Whether the operator opened the turn or typed into it while it ran."""
    return any(_typed_by_operator(row, client_openings) for row in rows)


def waits_on_operator(items: list[dict], tab: str, machine: str) -> bool:
    """Whether a row of Deck that this tab put in front of the operator is still open: its question (`waiting_on`),
    a thing for their hands (`assignee`) or a proposal. A book kept by another machine names this tab `<machine>:<tab>`."""
    own_names = (tab, f"{machine}:{tab}")
    return any(
        item.get("counterpart_tab") in own_names
        and (OPERATOR in (item.get("waiting_on"), item.get("assignee")) or item.get("state") == PROPOSED)
        for item in items
    )
