"""client の起動の移しが、境界を決められずに動かさなかった票の数を 1 行にする (= 常駐の検査の 1 本)。

票の移しは「人が決める票」(= 番人が置き場を決められない票) を覚えて、判定し直さない。残った票は log の WARNING にも
2 回目の起動から出ないので、この行が数を見せ続ける。client の `tabs ticket stays --json` の `stays` (= code → 票の id の並び) を読む。

  python3 .tooling/startup/ticket_stays.py
出力は 1 行で、数の多い code から並べる:
  ticket_stays: none                                       (0 枚)
  ticket_stays: 46 (outside_boundary 45, opener_removed 1)
  ticket_stays: UNKNOWN (<理由>)                           (読めない時。0 や none で埋めない)
code ごとの意味は client の docs/reference/tickets.md の「検査の前に書かれた票を移す」の表。
"""

import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))

from client_tabs import client_tabs  # noqa: E402

STAYS_TIMEOUT_SECONDS = 15


def unknown(reason: str) -> str:
    return f"ticket_stays: UNKNOWN ({reason})"


def read_stays(tabs: str) -> dict[str, list]:
    """`tabs ticket stays --json` の `stays`。読めなければ ValueError (理由が文)。"""
    try:
        done = subprocess.run(
            [tabs, "ticket", "stays", "--json"], capture_output=True, text=True, timeout=STAYS_TIMEOUT_SECONDS
        )
    except subprocess.TimeoutExpired as exc:
        raise ValueError(f"the backend did not answer in {STAYS_TIMEOUT_SECONDS} s") from exc
    except OSError as exc:
        raise ValueError(f"tabs could not run: {type(exc).__name__}") from exc
    if done.returncode != 0:
        raise ValueError(f"tabs ticket stays exited {done.returncode}")
    try:
        answer = json.loads(done.stdout)
    except ValueError as exc:
        raise ValueError("the answer is not JSON") from exc
    stays = answer.get("stays") if isinstance(answer, dict) and answer.get("ok") is True else None
    if not isinstance(stays, dict) or not all(isinstance(ids, list) for ids in stays.values()):
        raise ValueError("the answer has no stays map")
    return stays


def stays_line(stays: dict[str, list]) -> str:
    counts = sorted(((code, len(ids)) for code, ids in stays.items() if ids), key=lambda item: (-item[1], item[0]))
    if not counts:
        return "ticket_stays: none"
    detail = ", ".join(f"{code} {count}" for code, count in counts)
    return f"ticket_stays: {sum(count for _, count in counts)} ({detail})"


def main() -> int:
    tabs = client_tabs()
    if tabs is None:
        print(unknown("the client's tabs command is not on this machine"))
        return 0
    try:
        print(stays_line(read_stays(tabs)))
    except ValueError as exc:
        print(unknown(str(exc)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
