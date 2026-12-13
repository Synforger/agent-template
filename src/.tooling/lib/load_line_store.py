#!/usr/bin/env python3
"""機械の負荷の線の読み書き (= 設定の A・状態の B を読み、 止めた記録の C に足し、 hook だけの印を残す)。

呼ぶのは `hooks/test_time_gate.py`・`startup/client_capacity.py`・`work/load-pass.py`。 判定は `load_line.py`。
置き場は器の根 (`$AGENT_PLATFORM_ROOT`) の下で、 根が無い機械では何も読まず何も書かない (= 線で止めない):
  - A: `manifest/load-line.toml` に `config/platform/load-line.toml` を重ねた表 (= 両方無ければ None で、 止めない)
  - B: `state/platform/load-line.json` (= client の見張りが毎分書く。 無い・壊れていれば None で、 止めない)
  - C: `state/platform/load-blocked.jsonl` (= 止めた呼び出しを 1 行ずつ足す。 見張りが読んで消す)
  - hook だけの印: `state/platform/load-gate/` の `notes/<会話>` (= `[load]` の行を出した時刻)・`passes/<会話>`
    (= 操作者の許可で通し始めた時刻。 起動の行が直近 7 日の数を出す)・`passes-tab/<タブの id>` (= タブの許可の始まりの時刻と、
    改行の後に渡したタブの id。 窓で自分で得た許可は 2 行目が空。 起動の行の数には入れない)・`asks/<呼び出しの id>`
    (= 許可の窓を出した時刻と、 その呼び出しの会話)。 `passes/` と `asks/` に書く時に、 7 日より前の許可 (会話とタブ) と
    30 分より古い窓の印を消す
  - 許可の窓の前の番人の印: `state/guard/asks/<名前>` (= `hooks/bypass_prompt_gate.py` が読んで消す空の file)
状態の file が古い時に呼び手が使う今の機械の CPU も、 ここが `ps` で読む。
読めない・書けない時は、 何も無かった事にして通す (= fail-open)。 機械の CPU は `LOAD_LINE_CPU` で差し替える (= 試験)。
試験 = tests/test-load-line.sh、 hook を通す試験 = tests/test-load-gate.sh
"""

from __future__ import annotations

import fcntl
import json
import os
import re
import subprocess
import time
import tomllib
from pathlib import Path

from load_line import (
    ASK_RECORD_MINUTES,
    PASS_RECORD_DAYS,
    SECONDS_PER_DAY,
    SECONDS_PER_MINUTE,
    STATE_UNDER,
    LoadLineConfig,
    TabPass,
    machine_state,
    merged_tables,
)

MANIFEST_PATH = ("manifest", "load-line.toml")
OVERRIDE_PATH = ("config", "platform", "load-line.toml")
SNAPSHOT_PATH = ("state", "platform", "load-line.json")
BLOCKED_PATH = ("state", "platform", "load-blocked.jsonl")
GATE_DIRECTORY = ("state", "platform", "load-gate")
GUARD_ASKS = ("state", "guard", "asks")
NOTES, PASSES, TAB_PASSES, ASKS = "notes", "passes", "passes-tab", "asks"
UNSAFE_NAME = re.compile(r"[^A-Za-z0-9_.-]")
#: 全部の process の CPU% を 1 行ずつ出す命令
PROCESS_CPU_COMMAND = ("ps", "-A", "-o", "%cpu=")
#: `ps` を待つ上限 (= hook は命令の前に走るので、 返らない時は読めなかった物にする)
PROCESS_CPU_TIMEOUT_SECONDS = 5
CPU_PERCENT_PER_CORE = 100


class LoadLineStore:
    """器の根の下の、 負荷の線の file の読み書き。"""

    def __init__(self, root: Path) -> None:
        self.root = root

    @classmethod
    def from_environment(cls) -> LoadLineStore | None:
        """`AGENT_PLATFORM_ROOT` の器 (= 無ければ None)。"""
        root = os.environ.get("AGENT_PLATFORM_ROOT")
        return cls(Path(root)) if root else None

    def load_snapshot(self) -> dict | None:
        """状態の file (B)。 無い・壊れている・JSON の object でなければ None。"""
        try:
            snapshot = json.loads(self.root.joinpath(*SNAPSHOT_PATH).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return None
        return snapshot if isinstance(snapshot, dict) else None

    def load_tables(self) -> dict | None:
        """設定の file (A) の表 = 製品の file に機械ごとの上書きを重ねた物 (= 両方無い・読めなければ None)。 読めない片方は無い物として重ねる。"""
        found = [self._toml(self.root.joinpath(*path)) for path in (MANIFEST_PATH, OVERRIDE_PATH)]
        if all(tables is None for tables in found):
            return None
        return merged_tables(found[0] or {}, found[1] or {})

    def add_blocked(self, row: dict) -> None:
        """止めた記録 (C) に 1 行足す (= 見張りの読みと消しとぶつからないよう、 file を lock して足す)。"""
        path = self.root.joinpath(*BLOCKED_PATH)
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            with open(path, "a", encoding="utf-8") as handle:
                fcntl.flock(handle, fcntl.LOCK_EX)
                handle.write(json.dumps(row, ensure_ascii=False) + "\n")
        except OSError:
            return

    def load_noted_at(self, session_id: str) -> float | None:
        """その会話に `[load]` の行を最後に出した時刻。"""
        return self._load_time(NOTES, session_id)

    def save_noted_at(self, session_id: str, at: float) -> None:
        """その会話に `[load]` の行を出した時刻を残す。"""
        self._save_text(NOTES, session_id, str(at))

    def load_pass_granted_at(self, session_id: str) -> float | None:
        """その会話が操作者の許可で通り始めた時刻。"""
        return self._load_time(PASSES, session_id)

    def save_ask(self, tool_use_id: str, session_id: str, at: float) -> None:
        """許可の窓を出した呼び出しと、 その会話を残す (= 終わりの hook が来れば、 操作者が「はい」と言った)。 古い印も消す。"""
        self._remove_old(at)
        self._save_text(ASKS, tool_use_id, f"{at}\n{session_id}")

    def take_ask(self, tool_use_id: str, at: float, *, tab: str | None = None) -> bool:
        """許可の窓を出した呼び出しが走ったなら、 その会話の許可の時間を at から始めて真を返す (= 窓を出していなければ偽)。
        tab (= hook の環境の `PWA_SID`) が在れば、 そのタブの許可も自分で得た物として at から始める。"""
        path = self._gate_path(ASKS, tool_use_id)
        try:
            session_id = path.read_text(encoding="utf-8").partition("\n")[2].strip()
            path.unlink()
        except OSError:
            return False
        if not session_id:
            return False
        self._save_text(PASSES, session_id, str(at))
        if tab:
            self.save_tab_pass(tab, TabPass(at))
        self._remove_old(at)
        return True

    def load_tab_pass(self, tab: str) -> TabPass | None:
        """そのタブの許可の印 (= 無い・時刻が読めなければ None)。"""
        try:
            first, _, rest = self._gate_path(TAB_PASSES, tab).read_text(encoding="utf-8").partition("\n")
            return TabPass(float(first), rest.strip())
        except (OSError, ValueError):
            return None

    def save_tab_pass(self, tab: str, tab_pass: TabPass) -> bool:
        """そのタブの許可の印を書く (= 書けなければ偽)。"""
        return self._save_text(TAB_PASSES, tab, f"{tab_pass.granted_at}\n{tab_pass.given_by}")

    def count_passes_since(self, since: float) -> int | None:
        """since より後に始まった許可の数 (= 印が 1 つも無ければ 0、 folder が読めなければ None)。"""
        folder = self.root.joinpath(*GATE_DIRECTORY, PASSES)
        try:
            names = [path.name for path in folder.iterdir()]
        except FileNotFoundError:
            return 0
        except OSError:
            return None
        return sum(1 for name in names if (self._load_time(PASSES, name) or 0) > since)

    def save_guard_ask_mark(self, name: str) -> bool:
        """番人の印 (= 許可の窓を、 操作者の画面に上げてよい印) を残す。 残せなければ偽。"""
        path = self.root.joinpath(*GUARD_ASKS) / name
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch()
        except OSError:
            return False
        return True

    def _remove_old(self, now: float) -> None:
        """7 日より前に始まった許可 (会話とタブ) の印と、 30 分より前に出した窓の印と、 時刻の読めない印を消す (= 消せない物は残す)。"""
        pass_cutoff = now - PASS_RECORD_DAYS * SECONDS_PER_DAY
        cutoffs = {PASSES: pass_cutoff, TAB_PASSES: pass_cutoff, ASKS: now - ASK_RECORD_MINUTES * SECONDS_PER_MINUTE}
        for kind, cutoff in cutoffs.items():
            try:
                paths = list(self.root.joinpath(*GATE_DIRECTORY, kind).iterdir())
            except OSError:
                continue
            for path in paths:
                try:
                    started = self._load_time(kind, path.name)
                    if started is None or started < cutoff:
                        path.unlink()
                except OSError:
                    continue

    def _gate_path(self, kind: str, name: str) -> Path:
        """hook だけの印の path (= 名前の中の安全でない字は `_` にする)。"""
        return self.root.joinpath(*GATE_DIRECTORY, kind, UNSAFE_NAME.sub("_", name))

    def _load_time(self, kind: str, name: str) -> float | None:
        """印の 1 行目の時刻 (= 無い・読めなければ None)。"""
        try:
            return float(self._gate_path(kind, name).read_text(encoding="utf-8").partition("\n")[0])
        except (OSError, ValueError):
            return None

    def _save_text(self, kind: str, name: str, text: str) -> bool:
        """印を書く (= 書けなければ何もせず偽)。"""
        path = self._gate_path(kind, name)
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
        except OSError:
            return False
        return True

    @staticmethod
    def _toml(path: Path) -> dict | None:
        """toml の file の表 (= 無い・読めない・壊れていれば None)。"""
        try:
            with open(path, "rb") as handle:
                return tomllib.load(handle)
        except (OSError, tomllib.TOMLDecodeError):
            return None


def current_machine_cpu() -> float | None:
    """今の機械の CPU = 全部の process の CPU% の和 ÷ 100 (= コア数で数える値。 読めなければ None)。
    試験は `LOAD_LINE_CPU` で差し替える。"""
    override = os.environ.get("LOAD_LINE_CPU")
    if override:
        try:
            return float(override)
        except ValueError:
            pass
    try:
        listed = subprocess.run(PROCESS_CPU_COMMAND, capture_output=True, text=True, check=True,
                                timeout=PROCESS_CPU_TIMEOUT_SECONDS, env={**os.environ, "LC_ALL": "C"})
        return sum(float(value) for value in listed.stdout.split()) / CPU_PERCENT_PER_CORE
    except (OSError, subprocess.SubprocessError, ValueError):
        return None


def machine_cores() -> int:
    """機械のコア数 (= 読めなければ 1)。"""
    return os.cpu_count() or 1


def current_machine_state() -> str:
    """機械が負荷の線のどこに在るか (= `under`・`narrow`・`stop`)。 hook の負荷の関所と同じ判定で、
    器の外と、 線の設定 (A) か状態 (B) の無い機械は `under` (= 線で止めない)。"""
    store = LoadLineStore.from_environment()
    snapshot = store.load_snapshot() if store else None
    tables = store.load_tables() if store and snapshot is not None else None
    if snapshot is None or tables is None:
        return STATE_UNDER
    config = LoadLineConfig.from_tables(tables)
    return machine_state(snapshot, time.time(), config, cpu_reader=current_machine_cpu, cores=machine_cores()).state
