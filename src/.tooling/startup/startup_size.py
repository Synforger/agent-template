"""One line of the startup check: how much of the working rollover line this tier's conversations already hold right
after they start. startup-status.sh calls it; the judgement is startup_size_verdict.py.

  python3 .tooling/startup/startup_size.py --root <agent folder>     the tier is AGENT_TIER (none = normal)

It reads the sizes hooks/fixed_cost.py records, the client's config (the agent's `rollover`, as its tier replaces
it), the client's tab list (= the agent of the tab PWA_SID) and the statusline's records (= the window). All of them
lie under AGENT_PLATFORM_ROOT. It prints `startup_size: ok …`, `startup_size: WARN …` over the target,
`startup_size: UNKNOWN (cannot read the line: …)` without a percentage, or says that there is no record yet. Only the
records of the agent's own folder that hold a cut are counted.
"""
from __future__ import annotations

import json
import os
import sys
from collections.abc import Iterator
from pathlib import Path

from fixed_cost_summary import DAYS, group_of, is_counted, load, within_days
from startup_size_verdict import CLIENT_WINDOW_TOKENS, Line, own_starts, pick_agent, report, window_of, working_pct

# The share of the working rollover line a conversation may hold right after it starts. Change the target here.
TARGET_PCT = 25
# The statusline's records grow by about 2 MB a day: this much covers the days that are counted.
STATUSLINE_TAIL_BYTES = 16 * 1024 * 1024


def platform_path(*parts: str) -> Path:
    root = os.environ.get("AGENT_PLATFORM_ROOT", os.path.expanduser("~/agent-platform"))
    return Path(root, *parts)


def load_json(path: Path) -> object:
    """The file's JSON; None when it cannot be read."""
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def load_tab_agent(tab: str) -> str | None:
    tabs = load_json(platform_path("state", "claude-pwa-client", "data", "session_meta.json"))
    if not tab or not isinstance(tabs, list):
        return None
    return next((t.get("agent_id") for t in tabs if isinstance(t, dict) and t.get("id") == tab), None)


def list_statusline_records(path: Path) -> Iterator[dict]:
    """The records at the end of the statusline's log, newest first; none when it cannot be read."""
    try:
        with path.open("rb") as log:
            log.seek(max(0, os.fstat(log.fileno()).st_size - STATUSLINE_TAIL_BYTES))
            lines = log.read().split(b"\n")
    except OSError:
        return
    for raw in reversed(lines):
        try:
            record = json.loads(raw)
        except ValueError:
            continue
        if isinstance(record, dict):
            yield record


def resolved(folder: str) -> str:
    return os.path.realpath(os.path.expanduser(folder))


def load_line(root: str, tier: str, sessions: set[str]) -> tuple[Line | None, str]:
    """(the line, why there is none)."""
    path = platform_path("config", "claude-pwa-client", "config.json")
    config = load_json(path)
    agents = config.get("agents") if isinstance(config, dict) else None
    if not isinstance(agents, dict):
        return None, f"no agents in {path}"
    agents = {name: settings for name, settings in agents.items() if isinstance(settings, dict)}
    folders = {name: resolved(str(settings["cwd"])) for name, settings in agents.items() if settings.get("cwd")}
    agent = pick_agent(agents, folders, root, load_tab_agent(os.environ.get("PWA_SID", "")))
    if agent is None:
        return None, "not one agent of the config works in this folder"
    pct = working_pct(agents[agent], tier)
    if pct is None:
        return None, f"{agent} has no rollover.working.context_pct in {tier}"
    log = config.get("rate_limits_log") or str(platform_path("state", "statusline", "rate-limits.jsonl"))
    window = window_of(list_statusline_records(Path(log).expanduser()), sessions)
    return Line(agent, pct, window or CLIENT_WINDOW_TOKENS, window is not None), ""


def main(argv: list[str]) -> int:
    if len(argv) != 2 or argv[0] != "--root":
        print("usage: startup_size.py --root <agent folder>", file=sys.stderr)
        return 2
    rows = load()
    if not rows:
        print("startup_size: no record yet")
        return 0
    tier = (os.environ.get("AGENT_TIER") or "normal").strip("/")
    root = resolved(argv[1])
    starts = own_starts(within_days(rows), tier, os.path.basename(root))
    starts = [row for row in starts if group_of(row) in ("rollover", "boot")]
    cut = [row for row in starts if is_counted(row)]
    line, unreadable = load_line(root, tier, {row.get("session") for row in cut})
    rollovers = [row for row in cut if group_of(row) == "rollover"]
    new_starts = [row for row in cut if group_of(row) == "boot"]
    print(report(rollovers, new_starts, len(starts) - len(cut), line, unreadable, TARGET_PCT, DAYS))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
