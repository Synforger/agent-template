"""起動の検査が器の state に置く file の場所 (= 常駐の測り・締めの残り・集計の時刻)。

置き場は `<器の根>/state/startup/<エージェントの名前>/` で、 エージェントの名前は folder の名前。 常駐の測り
(`resident.txt`) は器の更新が書く物なので、 器の `state/` が在る機械でだけ場所が決まる。 締めの残りと集計の時刻は、 器が
無い機械では `~/.local/state/startup/<名前>/` に置く (= 記録の置き場は `lib/unresolved_store.py` と同じ決め方)。

呼ぶのは `start_view.py` (起動の hook の組み立て)・`close_report.py` (締めの残りを書く)・`aggregate_due.py` (集計の時刻)。
試験は tests/test-startup-entries.sh。
"""

import os
from pathlib import Path

PLATFORM_ROOT_ENV = "AGENT_PLATFORM_ROOT"
DEFAULT_PLATFORM_FOLDER = "agent-platform"
STATE_FOLDER = "state"
STARTUP_FOLDER = "startup"
RESIDENT_FILE_NAME = "resident.txt"
CLOSE_FOLDER = "close"
AGGREGATE_FOLDER = "aggregate"
NORMAL_TIER = "normal"
TIER_SEPARATOR = "_"


def platform_state() -> Path | None:
    """器の `state/` の folder。 器の根は `AGENT_PLATFORM_ROOT`、 無ければ `~/agent-platform`。 `state/` が無ければ `None`。"""
    root = Path(os.environ.get(PLATFORM_ROOT_ENV) or Path.home() / DEFAULT_PLATFORM_FOLDER)
    state = root / STATE_FOLDER
    return state if state.is_dir() else None


def agent_state(root: Path) -> Path:
    """このエージェントの起動の検査の state の folder。 器が無い機械では `~/.local/state` の下。"""
    state = platform_state() or Path.home() / ".local" / STATE_FOLDER
    return state / STARTUP_FOLDER / root.name


def tier_stem(tier: str) -> str:
    """段の path を `_` でつないだ名 (= `tiers/AP/tiers/Deck` → `tiers_AP_tiers_Deck`)。 根は `normal`。"""
    parts = [part for part in tier.strip("/").split("/") if part]
    return TIER_SEPARATOR.join(parts) if parts and tier != NORMAL_TIER else NORMAL_TIER


def resident_file(root: Path) -> Path | None:
    """器の更新が置く常駐の測りの file。 器の `state/` が無い機械では `None`。"""
    return agent_state(root) / RESIDENT_FILE_NAME if platform_state() else None


def close_file(root: Path, tier: str) -> Path:
    """その段の締めが直せずに残した赤の file。"""
    return agent_state(root) / CLOSE_FOLDER / f"{tier_stem(tier)}.txt"


def aggregate_stamp(root: Path, tier: str) -> Path:
    """その段の締めが集計を最後に流した時刻を、 file の更新時刻で持つ file。"""
    return agent_state(root) / AGGREGATE_FOLDER / f"{tier_stem(tier)}.stamp"
