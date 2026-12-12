#!/usr/bin/env python3
"""配備している clone が origin より遅れて見える時に、 器の自動の更新が CI 待ちなどで止めているのかを 1 語で答える
(check-deployed-clones.sh が、 遅れを数えた clone についてだけ呼ぶ)。

使い方: `python3 deployed_clone_hold.py <update.json の path> <宣言の名前> <clone の HEAD の sha (40 字)>`。
update.json は manifest の `platform update` が書く状態で、 `repos.<名前>` の記録に、 配備した commit の `applied` と、
最新を配備できずに止めた時の `held_back` (= `why`・`commit`) が入る。 宣言の名前 (= deployed-clones.txt の 1 欄目) は
その `repos` の鍵と同じ名前。

標準出力は 1 行か、 空:
  held <HEAD 7 字> <止めている commit 7 字>   `held_back.why` が `ci-pending` で、 `applied` が HEAD と同じ時
                                              (= 自動の更新は最新の緑まで配備済みで、 遅れではない)
  reason <why>                                `held_back` が在り、 上に当たらない時 (= why がほかの値か、 applied が HEAD と違う)
  (空)                                        file が無い・読めない・JSON でない・名前の鍵が無い・`held_back` が無い

小さな検査なので、 読み込みと判定を 1 file に入れている (規則の「役割ごとに file」から外れる理由)。
"""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

HELD_CI_PENDING = "ci-pending"
SHORT_SHA_LENGTH = 7


def judge(record: object, head: str) -> str:
    """1 つの repo の記録と clone の HEAD から、 出す 1 行を返す。 言う事が無ければ空の文字列。"""
    if not isinstance(record, dict):
        return ""
    held_back = record.get("held_back")
    if not isinstance(held_back, dict):
        return ""
    why = held_back.get("why")
    if not isinstance(why, str) or not why:
        return ""
    commit = held_back.get("commit")
    if why == HELD_CI_PENDING and isinstance(commit, str) and commit and record.get("applied") == head:
        return f"held {head[:SHORT_SHA_LENGTH]} {commit[:SHORT_SHA_LENGTH]}"
    return f"reason {why}"


def load_record(update_path: Path, name: str) -> Any:
    """update.json の `repos.<名前>` の記録を返す。 読めない・形が違う・鍵が無い時は `None`。"""
    try:
        state = json.loads(update_path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    repos = state.get("repos") if isinstance(state, dict) else None
    return repos.get(name) if isinstance(repos, dict) else None


def main(argv: list[str]) -> int:
    if len(argv) != 4:
        print("usage: deployed_clone_hold.py <update.json> <name> <HEAD sha>", file=sys.stderr)
        return 2
    verdict = judge(load_record(Path(argv[1]), argv[2]), argv[3])
    if verdict:
        print(verdict)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
