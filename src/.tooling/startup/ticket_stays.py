"""client の起動の移しが、境界を決められずに動かさなかった票のうち、人が決める事が残る票の数を 1 行にする (= 常駐の検査の 1 本)。

票の移しは「人が決める票」(= 番人が置き場を決められない票) を覚えて、判定し直さない。残った票は log の WARNING にも
2 回目の起動から出ないので、この行が数を見せ続ける。client の `tabs ticket stays --json` の `stays` (= code → 票の並び) を読む。
票の要素は、今の形の票の id の文字と、新しい形の `{"id": <票の id>, "status": "open" | "closed" | null}` のどちらも読む (混ざってもよい)。
人が決める事が残るのは閉じていない票 (status が open か null、文字の要素) だけで、closed は記録として残る数に添える。

  python3 .tooling/startup/ticket_stays.py
出力は 1 行で、閉じていない票の数の多い code から並べる (同じ数は名前順):
  ticket_stays: none                                                      (0 枚)
  ticket_stays: none open (46 closed kept as records)                     (閉じた票だけ)
  ticket_stays: 4 open (outside_boundary 3, opener_removed 1); 2 closed kept as records   (閉じた票が 0 枚なら `; ...` は付けない)
  ticket_stays: UNKNOWN (<理由>)                                          (読めない時。0 や none で埋めない)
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


def is_open(item) -> bool:
    """票の要素が閉じていないか。文字 (= 今の形) と status が null の object は閉じていない。読めない要素は ValueError。"""
    if isinstance(item, str):
        return True
    if isinstance(item, dict) and isinstance(item.get("id"), str) and item.get("status") in ("open", "closed", None):
        return item.get("status") != "closed"
    raise ValueError("a stay is neither an id string nor an {id, status} object")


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
    open_counts = {code: sum(is_open(item) for item in items) for code, items in stays.items()}
    closed = sum(len(items) for items in stays.values()) - sum(open_counts.values())
    counts = sorted(((code, n) for code, n in open_counts.items() if n), key=lambda item: (-item[1], item[0]))
    if not counts:
        return f"ticket_stays: none open ({closed} closed kept as records)" if closed else "ticket_stays: none"
    detail = ", ".join(f"{code} {count}" for code, count in counts)
    kept = f"; {closed} closed kept as records" if closed else ""
    return f"ticket_stays: {sum(count for _, count in counts)} open ({detail}){kept}"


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
