#!/usr/bin/env python3
"""手元の e2e の関所の読み書き (= 受付の命令の claim を読み、 記録に 1 行足し、 子を止めた時に親へ知らせる)。

呼ぶのは `hooks/test_time_gate.py`。 判定と文は `lib/e2e_gate.py`。 置き場は器の根 (`$AGENT_PLATFORM_ROOT`、 無ければ `~/agent-platform`):
  - claim: `state/platform/heavy-claims/<pid>.json` (= 受付の命令が走っている間だけ在る。 `command_pid` が走らせている命令の process)
  - 記録: `state/platform/e2e-gate.jsonl` (= 止めた時と通した時を 1 行ずつ。 起動の検査 `startup/e2e_gate_line.py` が直近 24 時間を読む)
  - 親への知らせの本文: `state/platform/e2e-gate-notices/` (= `tabs send` が読む間だけ要る。 1 日より古い物は次に書く時に消す)
読めない・書けない・送れない時は、 何も無かった事にして通す (= 判定は変えない)。 試験 = tests/test-e2e-gate.sh
"""

from __future__ import annotations

import json
import os
import subprocess
from pathlib import Path

CLAIMS_PATH = ("state", "platform", "heavy-claims")
LOG_PATH = ("state", "platform", "e2e-gate.jsonl")
NOTICES_PATH = ("state", "platform", "e2e-gate-notices")
CLAIM_SUFFIX = ".json"
PS_TIMEOUT_SECONDS = 5
NOTICE_KEEP_SECONDS = 24 * 60 * 60
TABS_COMMAND = "tabs"


class E2eGateStore:
    """器の根の下の、 関所が読み書きする 3 つの置き場。"""

    def __init__(self, root: Path) -> None:
        self.root = root

    @classmethod
    def from_environment(cls) -> E2eGateStore:
        """`AGENT_PLATFORM_ROOT` (無ければ `~/agent-platform`) の置き場。"""
        return cls(Path(os.environ.get("AGENT_PLATFORM_ROOT") or Path.home() / "agent-platform"))

    def claim_command_lines(self) -> list[str]:
        """生きている claim (= `pid` の process が居る物) の `command_pid` の命令行 (= 読めない・居ない物は数えない)。"""
        lines: list[str] = []
        for path in sorted(self.root.joinpath(*CLAIMS_PATH).glob(f"*{CLAIM_SUFFIX}")):
            command_pid = _live_command_pid(path)
            line = _command_line(command_pid) if command_pid else ""
            if line:
                lines.append(line)
        return lines

    def add_row(self, row: dict) -> None:
        """記録の末尾に 1 行足す (= 書けなくても何も言わない)。"""
        try:
            path = self.root.joinpath(*LOG_PATH)
            path.parent.mkdir(parents=True, exist_ok=True)
            with open(path, "a", encoding="utf-8") as log:
                log.write(json.dumps(row, ensure_ascii=False) + "\n")
        except OSError:
            return

    def notify_parent(self, parent: str, text: str, *, now: float) -> None:
        """親のタブへ `tabs send <親> <本文の file> --no-work` を切り離した process で打つ (= 待たない。 失敗は無視)。"""
        try:
            folder = self.root.joinpath(*NOTICES_PATH)
            folder.mkdir(parents=True, exist_ok=True)
            _remove_old(folder, now)
            body = folder / f"{int(now * 1000)}-{os.getpid()}.md"
            body.write_text(text, encoding="utf-8")
            subprocess.Popen(
                [TABS_COMMAND, "send", parent, str(body), "--no-work"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        except (OSError, ValueError):
            return


def _live_command_pid(path: Path) -> int | None:
    """claim の `command_pid` (= claim の `pid` の process が居る時だけ。 読めない・欄が無い・居ない時は None)。"""
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
        pid, command_pid = document.get("pid"), document.get("command_pid")
    except (OSError, ValueError, AttributeError):
        return None
    if not isinstance(pid, int) or not isinstance(command_pid, int) or not _is_alive(pid):
        return None
    return command_pid


def _is_alive(pid: int) -> bool:
    """この id の process が居るか (= 別の user の物も居る)。"""
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def _command_line(pid: int) -> str:
    """process の命令行 (= 居なければ空)。"""
    try:
        done = subprocess.run(
            ["ps", "-o", "command=", "-p", str(pid)], capture_output=True, text=True, timeout=PS_TIMEOUT_SECONDS, check=False)
    except (OSError, subprocess.SubprocessError):
        return ""
    return done.stdout.strip()


def _remove_old(folder: Path, now: float) -> None:
    """知らせの本文のうち、 1 日より古い物を消す。"""
    for path in folder.glob("*.md"):
        try:
            if now - path.stat().st_mtime > NOTICE_KEEP_SECONDS:
                path.unlink()
        except OSError:
            continue
