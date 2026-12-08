"""長い前の命令の記録の読み書き (= この機械だけの物。 git には載せない)。

呼ぶのは `hooks/long_run_gate.py`。 設定 (`hooks/long-run.toml`) を読み、 作業の folder の git の根と script の更新時刻を引く。
置き場は `$AGENT_PLATFORM_ROOT/state/long-runs/` (無ければ `~/.local/state/agent-long-runs/`)。
中身は 記録 (`records.json` = 鍵 → 秒・時刻・script の path・命令)・測り直しに通した呼び出しの印
(`remeasure/<tool-use-id>` = 中身は鍵)・設定の写し (`config-cache.json` = toml の更新時刻と表)。 読めない・書けない時は、 何も無かった事にして通す (= fail-open)。
git の根は `git` を呼ばずに `.git` を上へ探し、 lock の `fcntl` と設定の `tomllib` は使う時だけ読む
(= 記録の無い命令に足す時間を数 ms に保つ。 `typing` と `contextlib` は読むだけで数 ms かかるので使わない)。
判定は `long_run.py`。 試験 = tests/test-long-run-gate.sh
"""

from __future__ import annotations

import json
import os
import re
import time
from collections.abc import Callable

from long_run import LongRunConfig

CONFIG_PATH = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "hooks", "long-run.toml")
RECORDS_NAME = "records.json"
#: 設定の toml の写し (= 更新時刻と表)
CONFIG_CACHE_NAME = "config-cache.json"
REMEASURE_FOLDER = "remeasure"
#: 終わりの hook が来なかった (= ほかの hook が断った) 測り直しの印を捨てるまでの秒
REMEASURE_KEEP_SECONDS = 24 * 60 * 60
UNSAFE_NAME = re.compile(r"[^A-Za-z0-9_.-]")


def default_directory() -> str:
    """記録の置き場。 `AGENT_PLATFORM_ROOT` が在ればその下の `state/long-runs/`、 無ければ `~/.local/state/agent-long-runs/`。"""
    root = os.environ.get("AGENT_PLATFORM_ROOT")
    if root:
        return os.path.join(root, "state", "long-runs")
    return os.path.join(os.path.expanduser("~"), ".local", "state", "agent-long-runs")


def current_time() -> float:
    """今の時刻 (秒)。 試験は `LONG_RUN_NOW` で差し替える。"""
    override = os.environ.get("LONG_RUN_NOW")
    try:
        return float(override) if override else time.time()
    except ValueError:
        return time.time()


def load_config(path: str = CONFIG_PATH, directory: str | None = None) -> LongRunConfig | None:
    """設定を読む (= 無い・読めない・値が壊れている時は None)。 toml の更新時刻が写しと同じなら、 状態の置き場の写しを読む
    (= 線の下で終わった命令ごとに `tomllib` を読む 1 ms を払わない)。 真値は toml で、 写しは toml が変わると読み直す。"""
    try:
        mtime = os.path.getmtime(path)
    except OSError:
        return None
    cache_path = os.path.join(directory if directory is not None else default_directory(), CONFIG_CACHE_NAME)
    cache = _read_json(cache_path, None)
    if isinstance(cache, dict) and cache.get("path") == path and cache.get("mtime") == mtime and isinstance(cache.get("table"), dict):
        return LongRunConfig.from_table(cache["table"])
    import tomllib

    try:
        with open(path, "rb") as handle:
            table = tomllib.load(handle)
    except (OSError, tomllib.TOMLDecodeError):
        return None
    _write_json(cache_path, {"path": path, "mtime": mtime, "table": table})
    return LongRunConfig.from_table(table)


def repo_root(folder: str) -> str | None:
    """folder を含む git の repo の根 (= `.git` の在る一番近い folder。 git の外なら None)。"""
    current = os.path.abspath(folder)
    while True:
        if os.path.exists(os.path.join(current, ".git")):
            return current
        parent = os.path.dirname(current)
        if parent == current:
            return None
        current = parent


def file_mtime(path: str) -> float | None:
    """file の更新時刻 (= 無い・読めない時は None)。"""
    try:
        return os.path.getmtime(path)
    except OSError:
        return None


def _safe_name(name: str) -> str:
    return UNSAFE_NAME.sub("_", name)[:120] or "_"


def _read_json(path: str, default: object) -> object:
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return default


def _write_json(path: str, value: object) -> None:
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        temporary = path + ".tmp"
        with open(temporary, "w", encoding="utf-8") as handle:
            json.dump(value, handle, ensure_ascii=False)
        os.replace(temporary, path)
    except OSError:
        pass


class LongRunStore:
    """長い前の命令の記録の置き場 1 つ。 `directory` を渡さなければ既定の置き場。"""

    def __init__(self, directory: str | None = None) -> None:
        self.directory = directory if directory is not None else default_directory()

    # ---- 記録 -------------------------------------------------------------------------------

    def load_all(self) -> dict:
        """全部の記録 (= 無い・読めない時は空)。"""
        records = _read_json(os.path.join(self.directory, RECORDS_NAME), {})
        return records if isinstance(records, dict) else {}

    def save(self, key: str, record: dict, *, kept: Callable[[dict], dict] | None = None) -> None:
        """鍵の記録を書く。 `kept` (= 記録の全部を受けて残す物を返す関数) を渡すと、 書く前に古い物を一緒に捨てる。"""
        with self._locked():
            records = self.load_all()
            records[key] = record
            _write_json(os.path.join(self.directory, RECORDS_NAME), kept(records) if kept else records)

    def remove(self, key: str, *, at: float | None = None) -> None:
        """鍵の記録を消す。 `at` を渡すと、 記録の時刻がそれと同じ時だけ消す (= 間に書かれた新しい記録は残す)。"""
        with self._locked():
            records = self.load_all()
            record = records.get(key)
            if record is None or (at is not None and isinstance(record, dict) and record.get("at") != at):
                return
            del records[key]
            _write_json(os.path.join(self.directory, RECORDS_NAME), records)

    # ---- 測り直しの印 -------------------------------------------------------------------------

    def add_remeasure(self, tool_use_id: str, key: str, now: float) -> None:
        """測り直しに通した呼び出しの印を残す。 終わりの hook が来ずに残った古い印も捨てる。"""
        folder = os.path.join(self.directory, REMEASURE_FOLDER)
        try:
            os.makedirs(folder, exist_ok=True)
            for name in os.listdir(folder):
                path = os.path.join(folder, name)
                if now - os.path.getmtime(path) > REMEASURE_KEEP_SECONDS:
                    os.unlink(path)
            with open(os.path.join(folder, _safe_name(tool_use_id)), "w", encoding="utf-8") as handle:
                handle.write(key)
        except OSError:
            pass

    def take_remeasure(self, tool_use_id: str) -> str | None:
        """呼び出しの測り直しの印を取り出して消す (= 無ければ None)。"""
        path = os.path.join(self.directory, REMEASURE_FOLDER, _safe_name(tool_use_id))
        try:
            with open(path, encoding="utf-8") as handle:
                key = handle.read()
            os.unlink(path)
        except OSError:
            return None
        return key or None

    # ---- 中の物 -----------------------------------------------------------------------------

    def _locked(self) -> _StoreLock:
        return _StoreLock(os.path.join(self.directory, ".lock"))


class _StoreLock:
    """機械の中の全 session の hook が、 読む → 足す → 書くを 1 本ずつ通す lock。 lock の file を開けない時は lock なしで通す。"""

    def __init__(self, path: str) -> None:
        self.path = path
        self._handle = None

    def __enter__(self) -> _StoreLock:
        import fcntl

        try:
            os.makedirs(os.path.dirname(self.path), exist_ok=True)
            self._handle = open(self.path, "a")
        except OSError:
            return self
        fcntl.flock(self._handle, fcntl.LOCK_EX)
        return self

    def __exit__(self, *_: object) -> None:
        if self._handle is not None:
            self._handle.close()
