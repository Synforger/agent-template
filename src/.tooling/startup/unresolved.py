#!/usr/bin/env python3
"""起動の検査で反応の決まりに当たった行が、 続く起動でも当たり続けていたら名指す入口 (= startup-status.sh が呼ぶ)。

起動の検査の出力を「前から在る」と journal に書き写して次へ送ると、 誰も直さないまま毎回出続ける。 ここは起動ごとに、
反応の決まり (= `action-policy.txt`、 当て方は `action_policy.py`) に当たった行の鍵を 1 行で貯め、 今回と前回の両方で
当たった鍵を 1 行ずつ出す。 鍵は行頭の名前で、 括弧が続けば括弧まで (= `unchecked_repos`、 `tool_actions(repo)`)。
`others:` の行 (= ほかの階層の持ち物) は数えない。 字下げの行は頭の行に付く詳細なので数えない。

  python3 .tooling/startup/unresolved.py record <検査の出力の file> [--root <agent の folder>]
  python3 .tooling/startup/unresolved.py route <鍵> <票の id> [--root <agent の folder>]

出す行 (`record`):
  unresolved: <鍵> <N> 回の起動で続く (最初 <MM-DD>)     N は今回を含めて続けて当たった起動の数 (= 2 以上だけ)
  unresolved: <鍵> routed <票の id> (<票の状態>)          `route` で結んだ票が閉じていない間、 上の行の代わりに出す
  unresolved: UNKNOWN (<理由>)                            記録を読めない・書けない時 (= 起動は止めない)

`route` は鍵を票に結ぶ。 票の状態は `tabs ticket show <id>` の頭の行 `票 <id> (<状態>…` から読み、 命令が無い・答えない時は
`state unknown` と出す。 票が `closed` になった後も当たり続ければ、 結ぶ前の行に戻る。

記録の置き場は `$AGENT_PLATFORM_ROOT/state/startup-unresolved/<agent の名前>/<機械の名前>/` (= 器が無ければ
`~/.local/state/` の下)。 機械と階層 (= `AGENT_TIER`、 無ければ `normal`) ごとに、 起動の記録 `<階層>.jsonl` (= 直近
`KEPT_STARTS` 回) と、 結んだ票 `<階層>.routes.json` を持つ。 階層の `/` は file 名では `--` にする。
試験は `UNRESOLVED_NOW` (今の時刻) と `UNRESOLVED_MACHINE` (機械の名前) で差し替える。 試験は tests/test-unresolved.sh。
"""
from __future__ import annotations

import json
import os
import re
import socket
import subprocess
import sys
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from action_policy import POLICY_FILE, load_policy  # noqa: E402

NORMAL = "normal"
KEPT_STARTS = 20
LINE_HEAD = "unresolved:"
OTHERS_HEAD = "others:"
CLOSED_STATE = "closed"
UNKNOWN_STATE = "state unknown"
TICKET_TIMEOUT_SECONDS = 5
ROW_KEY = re.compile(r"[A-Za-z][\w-]*(?:\([^)]*\))?")
TICKET_HEAD = re.compile(r"^票 \S+ \((?P<state>[^)\s/]+)")


# --- 判定 (= file にも外の命令にも触らない) ---

def hit_keys(status: list[str], policy_text: str) -> list[str]:
    """検査の行のうち反応の決まりに当たった頭の行の鍵を、 出た順に重なり無しで。 `others:` の行は除く。"""
    entries = [(prefix, pattern) for prefix, pattern, _ in load_policy(policy_text)]
    keys: list[str] = []
    for line in status:
        if not line or line[0].isspace() or line.startswith(OTHERS_HEAD):
            continue
        if not any(line.startswith(prefix) and pattern.search(line) for prefix, pattern in entries):
            continue
        found = ROW_KEY.match(line)
        if found and found.group(0) not in keys:
            keys.append(found.group(0))
    return keys


def streak(starts: list[dict], key: str) -> list[dict]:
    """最新の起動から遡って、 その鍵が続けて当たった起動 (= 古い順)。"""
    run: list[dict] = []
    for start in reversed(starts):
        if key not in start.get("keys", []):
            break
        run.insert(0, start)
    return run


def ticket_state(show_output: str | None) -> str:
    """`tabs ticket show` の出力 → 票の状態。 読めなければ `state unknown`。"""
    found = TICKET_HEAD.match(show_output or "")
    return found.group("state") if found else UNKNOWN_STATE


def unresolved_lines(starts: list[dict], routes: dict[str, str], states: dict[str, str]) -> list[str]:
    """今回の起動 (= `starts` の最後) で 2 回以上続く鍵の行。 `states` は結んだ票の状態 (= 票の id ごと)。"""
    if not starts:
        return []
    lines: list[str] = []
    for key in starts[-1].get("keys", []):
        run = streak(starts, key)
        if len(run) < 2:
            continue
        ticket = routes.get(key)
        state = states.get(ticket, UNKNOWN_STATE) if ticket else None
        if ticket and state != CLOSED_STATE:
            lines.append(f"{LINE_HEAD} {key} routed {ticket} ({state})")
        else:
            first = run[0].get("at", "")[5:10] or "?"
            lines.append(f"{LINE_HEAD} {key} {len(run)} 回の起動で続く (最初 {first})")
    return lines


def tier_file_stem(tier: str) -> str:
    """階層 → file 名の頭 (= `projects/AP` → `projects--AP`)。"""
    return tier.replace("/", "--")


# --- 読み書き ---

def now() -> datetime:
    """今の時刻 (= 試験は `UNRESOLVED_NOW` で差し替える)。"""
    override = os.environ.get("UNRESOLVED_NOW")
    return datetime.fromisoformat(override) if override else datetime.now()


def machine_name() -> str:
    """機械の名前 (= 試験は `UNRESOLVED_MACHINE` で差し替える)。"""
    return os.environ.get("UNRESOLVED_MACHINE") or socket.gethostname().split(".")[0] or "unknown"


def record_folder(root: Path) -> Path:
    """この agent とこの機械の記録の folder。"""
    platform = os.environ.get("AGENT_PLATFORM_ROOT")
    base = Path(platform) / "state" if platform else Path.home() / ".local" / "state"
    return base / "startup-unresolved" / root.name / machine_name()


def load_starts(path: Path) -> list[dict]:
    """起動の記録 (= 古い順)。 読めない行は捨てる。 file が無ければ空。"""
    if not path.is_file():
        return []
    starts: list[dict] = []
    for line in path.read_text(encoding="utf-8").splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if isinstance(row, dict) and isinstance(row.get("keys"), list):
            starts.append(row)
    return starts


def save_starts(path: Path, starts: list[dict]) -> None:
    """起動の記録を書き直す。"""
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    temporary.write_text("".join(json.dumps(start, ensure_ascii=False) + "\n" for start in starts), encoding="utf-8")
    os.replace(temporary, path)


def load_routes(path: Path) -> dict[str, str]:
    """結んだ票 (= 鍵 → 票の id)。 無い・読めない時は空。"""
    try:
        routes = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return {str(key): str(ticket) for key, ticket in routes.items()} if isinstance(routes, dict) else {}


def save_routes(path: Path, routes: dict[str, str]) -> None:
    """結んだ票を書き直す。"""
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(routes, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    os.replace(temporary, path)


def show_ticket(ticket: str) -> str | None:
    """`tabs ticket show <id>` の出力。 命令が無い・答えない・失敗した時は None。"""
    try:
        done = subprocess.run(["tabs", "ticket", "show", ticket], capture_output=True, text=True,
                              timeout=TICKET_TIMEOUT_SECONDS, check=False)
    except (OSError, subprocess.SubprocessError):
        return None
    return done.stdout if done.returncode == 0 else None


# --- 入口 ---

def record(status_file: Path, root: Path, tier: str) -> list[str]:
    """今回の起動の鍵を貯め、 続く鍵の行を返す。"""
    folder = record_folder(root)
    starts_path = folder / f"{tier_file_stem(tier)}.jsonl"
    routes_path = folder / f"{tier_file_stem(tier)}.routes.json"
    keys = hit_keys(status_file.read_text(encoding="utf-8").splitlines(), POLICY_FILE.read_text(encoding="utf-8"))
    starts = [*load_starts(starts_path), {"at": now().isoformat(timespec="minutes"), "keys": keys}][-KEPT_STARTS:]
    save_starts(starts_path, starts)
    routes = load_routes(routes_path)
    wanted = {routes[key] for key in keys if key in routes and len(streak(starts, key)) >= 2}
    states = {ticket: ticket_state(show_ticket(ticket)) for ticket in wanted}
    return unresolved_lines(starts, routes, states)


def route(key: str, ticket: str, root: Path, tier: str) -> str:
    """鍵を票に結び、 結んだ事の 1 行を返す。"""
    path = record_folder(root) / f"{tier_file_stem(tier)}.routes.json"
    routes = load_routes(path)
    routes[key] = ticket
    save_routes(path, routes)
    return f"{LINE_HEAD} {key} routed {ticket} (tier {tier})"


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    words = [word for index, word in enumerate(argv) if word != "--root" and (index == 0 or argv[index - 1] != "--root")]
    tier = os.environ.get("AGENT_TIER") or NORMAL
    if len(words) == 2 and words[0] == "record":
        try:
            lines = record(Path(words[1]), root, tier)
        except Exception as error:  # noqa: BLE001  起動の検査は止めない
            lines = [f"{LINE_HEAD} UNKNOWN ({type(error).__name__}: {error})"]
        if lines:
            print("\n".join(lines))
        return 0
    if len(words) == 3 and words[0] == "route" and words[1] and words[2]:
        print(route(words[1], words[2], root, tier))
        return 0
    print(__doc__.split("\n\n")[2], file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
