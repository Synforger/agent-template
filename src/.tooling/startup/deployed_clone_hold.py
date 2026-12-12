#!/usr/bin/env python3
"""配備している clone が origin より遅れて見える時に、 器の自動の更新が CI 待ちなどで止めているのかを 1 語で答える
(check-deployed-clones.sh が、 遅れを数えた clone についてだけ呼ぶ)。

使い方: `python3 deployed_clone_hold.py <update.json の path> <宣言の名前> <clone の HEAD の sha (40 字)>`。
update.json は manifest の `platform update` が書く状態で、 `repos.<名前>` の記録に、 配備した commit の `applied` と、
最新を配備できずに止めた時の `held_back` (= `why`・`commit`) と、 最後に見た時刻 `checked_at` (ISO 8601、 offset つき) が
入る。 宣言の名前 (= deployed-clones.txt の 1 欄目) はその `repos` の鍵と同じ名前。

標準出力は 1 行か、 空:
  held <HEAD 7 字> <止めている commit 7 字>   `held_back.why` が `ci-pending` で、 `applied` が HEAD と同じで、 `checked_at` が
                                              30 分以内の時 (= 自動の更新は最新の緑まで配備済みで、 遅れではない)
  reason <why>                                `held_back` が在り、 上に当たらない時 (= why がほかの値か、 applied が HEAD と違う)
  reason ci-pending (stale)                   `ci-pending` で applied も HEAD と同じだが、 `checked_at` が 30 分より古い・無い・読めない時
                                              (= 自動の更新が止まったまま古い止めが残っていて、 本当の遅れを隠しかねない)
  (空)                                        file が無い・読めない・JSON でない・名前の鍵が無い・`held_back` が無い

今の時刻は環境変数 `DEPLOYED_CLONES_NOW` (epoch 秒) で差し替えられる (= test が使う)。

小さな検査なので、 読み込みと判定を 1 file に入れている (規則の「役割ごとに file」から外れる理由)。
"""

from __future__ import annotations

import json
import os
import sys
import time
from datetime import datetime
from pathlib import Path
from typing import Any

HELD_CI_PENDING = "ci-pending"
SHORT_SHA_LENGTH = 7
# 自動の更新が回る間隔 (600 秒、 manifest の services.toml) の 3 倍。 これより古い記録は、 更新が止まっているとみなす
STALE_AFTER_S = 1800
NOW_ENV = "DEPLOYED_CLONES_NOW"


def is_stale(record: dict[str, Any], now_epoch_s: float) -> bool:
    """記録の `checked_at` が `STALE_AFTER_S` より古い・無い・読めない (offset が無い物も含む) なら真。"""
    checked_at = record.get("checked_at")
    if not isinstance(checked_at, str):
        return True
    try:
        checked = datetime.fromisoformat(checked_at.replace("Z", "+00:00"))
    except ValueError:
        return True
    if checked.tzinfo is None:
        return True
    return now_epoch_s - checked.timestamp() > STALE_AFTER_S


def judge(record: object, head: str, now_epoch_s: float) -> str:
    """1 つの repo の記録と clone の HEAD と今の時刻から、 出す 1 行を返す。 言う事が無ければ空の文字列。"""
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
        if is_stale(record, now_epoch_s):
            return f"reason {why} (stale)"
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


def current_epoch_s() -> float:
    """今の時刻 (epoch 秒)。 環境変数 `DEPLOYED_CLONES_NOW` が数なら、 それを使う。"""
    try:
        return float(os.environ[NOW_ENV])
    except (KeyError, ValueError):
        return time.time()


def main(argv: list[str]) -> int:
    if len(argv) != 4:
        print("usage: deployed_clone_hold.py <update.json> <name> <HEAD sha>", file=sys.stderr)
        return 2
    verdict = judge(load_record(Path(argv[1]), argv[2]), argv[3], current_epoch_s())
    if verdict:
        print(verdict)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
