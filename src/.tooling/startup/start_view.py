"""起動の hook (`tier_load.py`) が出す「起動の検査」の節を組み立てる。 タブは起動で別に命令を打たず、 この節を読むだけで済む。

節に入れる物は 4 つ。
  1. `tabs deck mine` の出力 (= 命令が無い機械では出さない。 子のタブはこれだけ)
  2. `startup-status.sh` の行 (= load・operator_deck・remote_sync・pending_approvals・e2e_gate・children_done だけを今測る)
  3. 器の更新が置いた常駐の測り `resident.txt` のうち、 起動した段が持ち主の行 (= `route_by_owner.py` で振る) と、 測りが
     失敗・未着・古い時の `resident_checks:` の行
  4. 前の締めがその段で直せずに残した赤の file の中身
2〜4 の行には、 起動の場所 (`start`) の反応の決まりを当てる。 続いて当たる行は `unresolved.py` が名指す。
出る場所と持ち主の考え方は `resident-checks.sh`・`close-checks.sh`・`startup-status.sh` の頭書き。 試験は tests/test-startup-entries.sh。

呼ぶのは `tier_load.py`。 エージェントの folder の `.tooling/startup/` の道具を、 その folder を cwd にして呼ぶ。
"""

import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "lib"))
from client_tabs import client_tabs  # noqa: E402
from startup_state import NORMAL_TIER, close_file, resident_file  # noqa: E402

STARTUP_DIR = ".tooling/startup"
STATUS_SCRIPT = f"{STARTUP_DIR}/startup-status.sh"
RESIDENT_SCRIPT = f"{STARTUP_DIR}/resident-checks.sh"
STATUS_TIMEOUT_S = 60
COMMAND_TIMEOUT_S = 30
SECONDS_PER_MINUTE = 60
#: 器の更新は常駐の測りを 60 分より古ければ測り直すので、 その 3 倍を超えて古ければ更新が止まっている
STALE_AFTER_MINUTES = 3 * 60
RESIDUE_HEAD = "close_residue:"


def run_text(command: list[str], root: Path, tier: str, timeout_s: int = COMMAND_TIMEOUT_S) -> list[str]:
    """命令の標準出力の行。 動かせない・終わらない時は空 (= 起動は止めない)。 段は環境変数で渡す。"""
    environment = {**os.environ, "AGENT_TIER": tier}
    try:
        done = subprocess.run(command, cwd=root, env=environment, capture_output=True, text=True,
                              timeout=timeout_s, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return []
    return done.stdout.splitlines()


def deck_mine_lines(root: Path, tier: str) -> list[str]:
    """`tabs deck mine` の出力の行。 `tabs` の命令が無い機械では空。"""
    tabs = client_tabs()
    return run_text([tabs, "deck", "mine"], root, tier) if tabs else []


def resident_lines(root: Path, tier: str) -> list[str]:
    """常駐の測りのうち、 この段が持ち主の行 (= ほかの段の分は `others:` の行)。 測りの置き場の無い機械と、 測りを配らない
    エージェントでは空。 file が無い・古い時はそう名乗る行を頭に足す。"""
    path = resident_file(root)
    if path is None or not (root / RESIDENT_SCRIPT).is_file():
        return []
    if not path.is_file():
        return [f"resident_checks: UNKNOWN (no {path.name}: the platform's update has not written it yet)"]
    age_minutes = int((time.time() - path.stat().st_mtime) // SECONDS_PER_MINUTE)
    stale = [f"resident_checks: STALE ({age_minutes} minutes old: the platform's update has stopped measuring)"] \
        if age_minutes > STALE_AFTER_MINUTES else []
    routed = run_text([sys.executable, f"{STARTUP_DIR}/route_by_owner.py", "--root", str(root), str(path)], root, tier)
    return [*stale, *routed]


def close_lines(root: Path, tier: str) -> list[str]:
    """前の締めが直せずに残した赤の行。 無ければ空。 あれば頭に、 いつの締めかを名乗る行を足す。"""
    path = close_file(root, tier)
    if not path.is_file():
        return []
    closed_at = time.strftime("%m-%d %H:%M", time.localtime(path.stat().st_mtime))
    body = path.read_text(encoding="utf-8").splitlines()
    return [f"{RESIDUE_HEAD} {tier} (closed {closed_at}, {len(body)} line(s))", *body]


def policy_lines(lines: list[str], root: Path, tier: str) -> list[str]:
    """行に続いて当たる未解決の行と、 当たった反応の決まりの本文。"""
    with tempfile.TemporaryDirectory() as folder:
        status = Path(folder) / "status"
        status.write_text("\n".join(lines) + "\n", encoding="utf-8")
        unresolved = run_text([sys.executable, f"{STARTUP_DIR}/unresolved.py", "record", str(status),
                               "--root", str(root), "--place", "start"], root, tier)
        status.write_text("\n".join([*lines, *unresolved]) + "\n", encoding="utf-8")
        policy = run_text([sys.executable, f"{STARTUP_DIR}/action_policy.py", "start", str(status), str(root)], root, tier)
    return [*unresolved, *policy]


def view(root: Path, tier: str, *, is_child: bool) -> str:
    """節の本文。 `tier` は段の path (= 根なら空)。 子のタブは `tabs deck mine` だけ。"""
    tier = tier or NORMAL_TIER
    deck = deck_mine_lines(root, tier)
    parts = [["[tabs deck mine]", *deck]] if deck else []
    if not is_child:
        status = run_text(["bash", STATUS_SCRIPT], root, tier, STATUS_TIMEOUT_S)
        checked = [*status, *resident_lines(root, tier), *close_lines(root, tier)]
        parts.append(["[startup checks: load, operator_deck, remote_sync, pending_approvals, e2e_gate and children_done measured now, the machine's resident state, what the last close left]",
                      *checked, *policy_lines(checked, root, tier)])
    return "\n\n".join("\n".join(part) for part in parts)
