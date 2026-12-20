"""Judge how large a tier's conversations are right after they start, against the context window (no files, no
commands). Called by startup_size.py. The rollover line of the client is shown beside the verdict and not judged.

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
class Window:
    """The context window the sizes are measured against."""

    tokens: int
    is_recorded: bool


@dataclass(frozen=True)
class Closing:
    """The working rollover line of one agent in one tier. Shown, never judged."""

    agent: str
    pct: float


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


def _share(tokens: float, window: Window) -> float:
    return tokens * 100 / window.tokens


def _counted(name: str, rows: list[dict], window: Window) -> str:
    if not rows:
        return f"{name} 0"
    median = statistics.median(row["context_tokens"] for row in rows)
    return f"{name} {len(rows)}, median {_thousands(median)} = {_share(median, window):.1f}%"


def report(rollovers: list[dict], new_starts: list[dict], uncut_count: int, window: Window, closing: Closing | None,
           target_pct: float, days: int) -> str:
    """The startup check's line. Only the starts at a rollover are judged, by their share of the window; new starts
    stand beside them, and the records that hold no cut (= their size includes the work after the startup) are only
    counted."""
    counted = (f"{days}d: {_counted('rollover starts', rollovers, window)} / {_counted('new starts', new_starts, window)}"
               f" / records without a cut {uncut_count}, left out")
    recorded = "" if window.is_recorded else ", not recorded: the client's default"
    source = f"window {_thousands(window.tokens)}{recorded}"
    if closing:
        source += f"; rollover line {closing.agent} {closing.pct:g}% (not judged)"
    if not rollovers:
        return f"startup_size: none yet (no rollover start with a cut in {days} days) [{counted} · {source}]"
    median = statistics.median(row["context_tokens"] for row in rollovers)
    share = _share(median, window)
    verdict = "WARN" if share > target_pct else "ok"
    return (f"startup_size: {verdict} {share:.1f}% of the window (a rollover start holds {_thousands(median)} of "
            f"{_thousands(window.tokens)}, target {target_pct:g}%) [{counted} · {source}]")
