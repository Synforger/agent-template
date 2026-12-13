#!/usr/bin/env python3
"""配備している clone が origin より遅れて見える時に、 器の自動の更新が CI 待ちなどで止めているのか、 今まさに進めて
いる最中なのか、 まだ見ていない commit なのかを 1 語で答える (check-deployed-clones.sh が、 遅れを数えた clone について
だけ呼ぶ)。

使い方: `python3 deployed_clone_hold.py <update.json の path> <宣言の名前> <clone の HEAD の sha (40 字)>
<遅れた commit のうち一番古い物の committer の時刻 (epoch 秒)> <applied が HEAD の祖先なら 1> <自動の更新の lock の path>`。
時刻の引数が数でない (空・取れなかった) 時は、 時刻が分からないものとして扱う。 祖先かは呼ぶ側が git で調べる
(= この file は git を呼ばない)。
`python3 deployed_clone_hold.py --applied <update.json の path> <宣言の名前>` は、 記録の `applied` を 1 行で出す
(= 呼ぶ側が祖先かを調べるため。 無ければ空)。

update.json は manifest の `platform update` が書く状態で、 `repos.<名前>` の記録に、 配備した commit の `applied` と、
最新を配備できずに止めた時の `held_back` (= `why`・`commit`) と、 最後に見た時刻 `checked_at` (ISO 8601、 offset つき) が
入る。 宣言の名前 (= deployed-clones.txt の 1 欄目) はその `repos` の鍵と同じ名前。

自動の更新は clone を進めてから build し、 記録はその回の終わりに書くので、 build の間の `applied` は前の回の物。 回の間は
`update.lock` を `flock` で持ち、 回の始めに開き直すので、 持たれている lock の file の mtime が回の始まりになる。

判定の答えの標準出力は 1 行か、 空 (上から順に当てる):
  updating <HEAD 7 字> <回の始まりの HH:MM>    lock が持たれていて、 その mtime が 30 分以内で、 `applied` が HEAD より前の祖先の時
                                              (= 自動の更新がこの clone を進めている最中。 HH:MM はこの機械の時刻)。
                                              前の回の `held_back` が記録に残っていても、 こちらを答える
  held <HEAD 7 字> <止めている commit 7 字>`held_back.why` が `ci-pending` で、 `applied` が HEAD と同じで、 `checked_at` が
                                              30 分以内の時 (= 自動の更新は最新の緑まで配備済みで、 遅れではない)
  reason <why>                                `held_back` が在り、 上に当たらない時 (= why がほかの値か、 applied が HEAD と違う)
  reason ci-pending (stale)                   `ci-pending` で applied も HEAD と同じだが、 `checked_at` が 30 分より古い・無い・読めない時
                                              (= 自動の更新が止まったまま古い止めが残っていて、 本当の遅れを隠しかねない)
  unseen <HEAD 7 字> <checked_at の HH:MM>    `held_back` が無く、 `applied` が HEAD と同じで、 `checked_at` が 30 分以内で、
                                              遅れた commit の一番古い物の時刻が `checked_at` より後の時 (= 自動の更新の
                                              最後の回の後に merge された物で、 まだ見ていないだけ。 HH:MM は `checked_at`
                                              が持つ offset のまま)
  (空)                                        file が無い・読めない・JSON でない・名前の鍵が無い・`held_back` が無く unseen
                                              にも当たらない (= 一番古い commit が `checked_at` より前・記録が古い・
                                              applied が HEAD と違う・commit の時刻が取れない時は、 遅れのまま)

今の時刻は環境変数 `DEPLOYED_CLONES_NOW` (epoch 秒) で差し替えられる (= test が使う)。

小さな検査なので、 読み込みと判定を 1 file に入れている (規則の「役割ごとに file」から外れる理由)。
"""

from __future__ import annotations

import fcntl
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


def parse_checked_at(record: dict[str, Any]) -> datetime | None:
    """記録の `checked_at` を offset つきの日時で返す。 無い・読めない・offset が無い時は `None`。"""
    checked_at = record.get("checked_at")
    if not isinstance(checked_at, str):
        return None
    try:
        checked = datetime.fromisoformat(checked_at.replace("Z", "+00:00"))
    except ValueError:
        return None
    return checked if checked.tzinfo is not None else None


def is_stale(record: dict[str, Any], now_epoch_s: float) -> bool:
    """記録の `checked_at` が `STALE_AFTER_S` より古い・無い・読めない (offset が無い物も含む) なら真。"""
    checked = parse_checked_at(record)
    return checked is None or now_epoch_s - checked.timestamp() > STALE_AFTER_S


def judge_unseen(record: dict[str, Any], head: str, now_epoch_s: float, oldest_unseen_epoch_s: float | None) -> str:
    """遅れた commit が、 自動の更新の最後の回より後に merge された物だけなら `unseen ...`、 そうでなければ空の文字列。"""
    checked = parse_checked_at(record)
    if checked is None or oldest_unseen_epoch_s is None:
        return ""
    if record.get("applied") != head or is_stale(record, now_epoch_s):
        return ""
    if oldest_unseen_epoch_s <= checked.timestamp():
        return ""
    return f"unseen {head[:SHORT_SHA_LENGTH]} {checked:%H:%M}"


def judge_updating(record: dict[str, Any], head: str, now_epoch_s: float, run_started_epoch_s: float | None) -> str:
    """走っている回がこの clone を進めた所なら `updating ...`、 そうでなければ空の文字列。
    `run_started_epoch_s` は、 回が走っていて `applied` が HEAD の祖先の時だけ渡される (それ以外は `None`)。"""
    if run_started_epoch_s is None or record.get("applied") == head:
        return ""
    if now_epoch_s - run_started_epoch_s > STALE_AFTER_S:
        return ""
    return f"updating {head[:SHORT_SHA_LENGTH]} {datetime.fromtimestamp(run_started_epoch_s):%H:%M}"


def judge(record: object, head: str, now_epoch_s: float, oldest_unseen_epoch_s: float | None,
          run_started_epoch_s: float | None) -> str:
    """1 つの repo の記録と clone の HEAD と今の時刻と、 遅れた commit の一番古い時刻と、 走っている回の始まりから、
    出す 1 行を返す。 言う事が無ければ空の文字列。"""
    if not isinstance(record, dict):
        return ""
    updating = judge_updating(record, head, now_epoch_s, run_started_epoch_s)
    if updating:
        return updating
    held_back = record.get("held_back")
    if not isinstance(held_back, dict) or not isinstance(held_back.get("why"), str) or not held_back["why"]:
        return judge_unseen(record, head, now_epoch_s, oldest_unseen_epoch_s)
    why = held_back["why"]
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


def read_running_update_start(lock_path: Path) -> float | None:
    """自動の更新が今走っていれば、 その回の始まり (lock の file の mtime、 epoch 秒) を返す。 誰も持っていない・file が
    無い・開けない時は `None`。

    共有の lock を待たずに試して、 取れなければ持ち主が居る。 読みで開くので file の中身と mtime は変わらず、 同時に走る
    この検査どうしは当たらない。 取れた lock はすぐ閉じて離す。
    """
    try:
        with lock_path.open("rb") as handle:
            try:
                fcntl.flock(handle, fcntl.LOCK_SH | fcntl.LOCK_NB)
            except BlockingIOError:
                return os.fstat(handle.fileno()).st_mtime
    except OSError:
        return None
    return None


def current_epoch_s() -> float:
    """今の時刻 (epoch 秒)。 環境変数 `DEPLOYED_CLONES_NOW` が数なら、 それを使う。"""
    try:
        return float(os.environ[NOW_ENV])
    except (KeyError, ValueError):
        return time.time()


def parse_epoch_s(text: str) -> float | None:
    """committer の時刻の引数 (epoch 秒) を数にする。 空・数でない時は `None` (= 時刻が分からない)。"""
    try:
        return float(text)
    except ValueError:
        return None


def main(argv: list[str]) -> int:
    if len(argv) == 4 and argv[1] == "--applied":
        record = load_record(Path(argv[2]), argv[3])
        applied = record.get("applied") if isinstance(record, dict) else None
        if isinstance(applied, str):
            print(applied)
        return 0
    if len(argv) != 7:
        print("usage: deployed_clone_hold.py <update.json> <name> <HEAD sha> <oldest unseen commit epoch s> "
              "<1 if applied is an ancestor of HEAD> <update lock>\n"
              "       deployed_clone_hold.py --applied <update.json> <name>", file=sys.stderr)
        return 2
    # lock を試すのは、 答えが変わりうる時 (= applied が祖先の時) だけにする
    run_started_epoch_s = read_running_update_start(Path(argv[6])) if argv[5] == "1" else None
    verdict = judge(load_record(Path(argv[1]), argv[2]), argv[3], current_epoch_s(), parse_epoch_s(argv[4]),
                    run_started_epoch_s)
    if verdict:
        print(verdict)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
