"""Judge how large a tier's conversations are right after they start, against the client's working rollover line
(no files, no commands). Called by startup_size.py.

The inputs have these formats:

  the client's config      `agents.<agent>` with `cwd`, `child_agent`, `ask`, `rollover.working.context_pct` and
                           `tiers.<tier>`, whose `rollover` replaces the agent's whole section
  a row of the fixed cost  what hooks/fixed_cost.py writes for one start (`tier`, `kind`, `child`, `agent_dir`,
                           `context_tokens`, `session`)
  a statusline record      `session_id`, the context's `input_tokens` and the whole percentage `context_pct`
"""
from __future__ import annotations

import statistics
from collections.abc import Iterable
from dataclasses import dataclass

# The windows a conversation can have. The client assumes the larger one when the statusline says nothing.
WINDOWS_TOKENS = (200_000, 1_000_000)
CLIENT_WINDOW_TOKENS = 1_000_000
# A record holds a whole percentage: under this one the window worked back from it is more than 20% off.
WINDOW_MIN_PCT = 5


@dataclass(frozen=True)
class Line:
    """The working rollover line of one agent in one tier."""

    agent: str
    pct: float
    window_tokens: int
    is_window_recorded: bool

    @property
    def tokens(self) -> float:
        return self.window_tokens * self.pct / 100


def pick_agent(agents: dict[str, dict], folders: dict[str, str], root: str, tab_agent: str | None) -> str | None:
    """The agent whose line the tabs of the folder `root` that are no child tabs follow.

    `tab_agent` is the agent of the tab asking (= how the client picks one). A child's agent, an agent answering
    programs (`ask`) and an unknown tab leave it to the folder: the one remaining agent whose folder is `root`,
    None when there is none or more than one."""
    child_agents = {settings.get("child_agent") for settings in agents.values()}
    own = [name for name, settings in agents.items() if name not in child_agents and not settings.get("ask")]
    if tab_agent in own:
        return tab_agent
    here = [name for name in own if folders.get(name) == root]
    return here[0] if len(here) == 1 else None


def working_pct(settings: dict, tier: str) -> float | None:
    """`rollover.working.context_pct` as the client reads it for a tab of `tier`; None when no such line is set."""
    tiers = settings.get("tiers")
    section = tiers.get(tier) if isinstance(tiers, dict) else None
    replaced = isinstance(section, dict) and "rollover" in section
    rollover = section["rollover"] if replaced else settings.get("rollover")
    working = rollover.get("working") if isinstance(rollover, dict) else None
    pct = working.get("context_pct") if isinstance(working, dict) else None
    return pct if isinstance(pct, (int, float)) and not isinstance(pct, bool) and pct > 0 else None


def own_starts(rows: Iterable[dict], tier: str, folder_name: str) -> list[dict]:
    """The starts of `tier`'s own tabs: only the agent's folder (two agents share the tier name `normal`), no child
    tabs (they follow another line), none without a size."""
    return [row for row in rows
            if row.get("phase") == "startup" and row.get("tier") == tier and not row.get("child")
            and row.get("agent_dir") == folder_name and row.get("context_tokens")]


def window_of(records: Iterable[dict], sessions: set[str]) -> int | None:
    """The window of the first record (= give them newest first) of one of `sessions` that tells it; None if none."""
    for record in records:
        tokens, pct = record.get("input_tokens"), record.get("context_pct")
        if record.get("session_id") not in sessions or not tokens or not pct or pct < WINDOW_MIN_PCT:
            continue
        estimate = tokens * 100 / pct
        return min(WINDOWS_TOKENS, key=lambda window: abs(window - estimate))
    return None


def _thousands(tokens: float) -> str:
    return f"{tokens / 1000:.0f}k"


def _share(tokens: float, line: Line) -> float:
    return tokens * 100 / line.tokens


def _counted(name: str, rows: list[dict], line: Line | None) -> str:
    if not rows:
        return f"{name} 0"
    median = statistics.median(row["context_tokens"] for row in rows)
    share = f" = {_share(median, line):.1f}%" if line else ""
    return f"{name} {len(rows)}, median {_thousands(median)}{share}"


def report(rollovers: list[dict], new_starts: list[dict], uncut_count: int, line: Line | None, unreadable: str,
           target_pct: float, days: int) -> str:
    """The startup check's line. Only the starts at a rollover are judged; new starts stand beside them, and the
    records that hold no cut (= their size includes the work after the startup) are only counted."""
    counted = (f"{days}d: {_counted('rollover starts', rollovers, line)} / {_counted('new starts', new_starts, line)}"
               f" / records without a cut {uncut_count}, left out")
    if line is None:
        return f"startup_size: UNKNOWN (cannot read the line: {unreadable}) [{counted}]"
    window = "" if line.is_window_recorded else ", window not recorded: the client's default"
    source = f"line {line.agent} {line.pct:g}% of {_thousands(line.window_tokens)}{window}"
    if not rollovers:
        return f"startup_size: none yet (no rollover start with a cut in {days} days) [{counted} · {source}]"
    median = statistics.median(row["context_tokens"] for row in rollovers)
    verdict = "WARN" if _share(median, line) > target_pct else "ok"
    return (f"startup_size: {verdict} {_share(median, line):.1f}% (a rollover start holds {_thousands(median)} of the "
            f"{_thousands(line.tokens)} working line, target {target_pct:g}%) [{counted} · {source}]")
