"""client の設定 (`config/claude-pwa-client/config.json`) を読む口。 呼ぶのは `hooks/close_announce_gate.py` と `lib/usage_records.py`。

呼び手ごとに path を差し替える環境変数 (試験が作り物を渡すため) の名前を渡す。 無ければ器の設定を読む。
"""
from __future__ import annotations

import json
import os
import socket
from pathlib import Path

CONFIG_PATH = Path("config") / "claude-pwa-client" / "config.json"
MACHINE_KEY = "machine_name"


def load_client_config(replacing_env: str | None = None) -> dict | None:
    """client の設定。 読めない時は None。"""
    replaced = os.environ.get(replacing_env) if replacing_env else None
    platform = Path(os.environ.get("AGENT_PLATFORM_ROOT") or Path.home() / "agent-platform")
    try:
        config = json.loads(Path(replaced or platform / CONFIG_PATH).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    return config if isinstance(config, dict) else None


def client_machine(config: dict | None) -> str:
    """client がこの機械を呼ぶ名前。 設定に無ければ、 client と同じく hostname の最初の `.` までにする。"""
    named = (config or {}).get(MACHINE_KEY)
    return named.strip() if isinstance(named, str) and named.strip() else socket.gethostname().split(".")[0]
