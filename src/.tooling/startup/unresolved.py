#!/usr/bin/env python3
"""起動の検査で反応の決まりに当たった行が、 続く起動でも当たり続けていたら名指す入口 (= startup-status.sh が呼ぶ)。

起動の検査の出力を「前から在る」と journal に書き写して次へ送ると、 誰も直さないまま毎回出続ける。 ここは起動ごとに、
反応の決まり (= `action-policy.txt`、 読み方は `action_policy.py`) に当たった行の鍵を 1 行で貯め、 今回と前回の両方で
当たった鍵を 1 行ずつ出す。 数え方の判定は `lib/unresolved_streaks.py`、 記録の読み書きと `tabs` は `lib/unresolved_store.py`。
決まりの 3 つ目の欄に印 (= `operator` は操作者の手を待つ状態、 `state` は今の機械の状態の写し) がある決まりにだけ当たる行は数えない。

  python3 .tooling/startup/unresolved.py record <検査の出力の file> [--root <agent の folder>] [--place <起動 start | 締め close>]
  python3 .tooling/startup/unresolved.py route <鍵> <Deck の行の id> [--root <agent の folder>]

出す行 (`record`):
  unresolved: <鍵> <N> 回の起動で続く (最初 <MM-DD>)     N は今回を含めて続けて当たった起動の数 (= 2 以上だけ。 `--place close` では `回の締めで続く`)
  unresolved: <鍵> routed <行の id> (<行の状態>)          `route` で結んだ Deck の行が閉じていない間、 上の行の代わりに出す
  unresolved: UNKNOWN (<理由>)                            記録を読めない・書けない時 (= 起動は止めない)

`route` は鍵を Deck の行に結ぶ (= 行の id は `<番号>` か `<帳面>#<番号>`)。 行の状態は `tabs deck show <番号> --json` から読み、
命令が無い・答えない時は `state unknown`。 行が済か取りやめになった (= `closed`) 後も当たり続ければ、 結ぶ前の行に戻る。 記録は機械と階層 (= `AGENT_TIER`、 無ければ `normal`)
ごとに分け、 直近 20 回だけ残す。 `--place` を付けると、 その場所の節の決まりだけに当たる行を数え、 記録も場所ごとに分ける
(= 締めの検査の行が起動の記録の続きを切らない)。 付けなければ全部の決まりを数える。 試験は tests/test-unresolved.sh。
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from action_policy import POLICY_FILE, entries_of, load_policy  # noqa: E402
from unresolved_store import (  # noqa: E402
    load_routes,
    load_starts,
    now,
    record_folder,
    save_routes,
    save_starts,
    show_row,
)
from unresolved_streaks import (  # noqa: E402
    KEPT_STARTS,
    LINE_HEAD,
    hit_keys,
    routed_rows,
    row_state,
    tier_file_stem,
    unresolved_lines,
)
from unresolved_streaks import CLOSE_UNIT, START_UNIT  # noqa: E402

NORMAL = "normal"
CLOSE_PLACE = "close"


def record(status_file: Path, root: Path, tier: str, place: str = "") -> list[str]:
    """今回の起動の鍵を貯め、 続く鍵の行を返す。 `place` が空でなければ、 その場所の節の決まりだけを見て、 記録をその場所の物にする。"""
    folder = record_folder(root)
    starts_path = folder / f"{tier_file_stem(tier)}{'.' + place if place else ''}.jsonl"
    policy = load_policy(POLICY_FILE.read_text(encoding="utf-8"))
    entries = [(entry.prefix, entry.pattern, bool(entry.mark)) for entry in (entries_of(policy, place) if place else policy)]
    keys = hit_keys(status_file.read_text(encoding="utf-8").splitlines(), entries)
    starts = [*load_starts(starts_path), {"at": now().isoformat(timespec="minutes"), "keys": keys}][-KEPT_STARTS:]
    save_starts(starts_path, starts)
    routes = load_routes(folder / f"{tier_file_stem(tier)}.routes.json")
    states = {row: row_state(show_row(row)) for row in routed_rows(starts, routes)}
    return unresolved_lines(starts, routes, states, CLOSE_UNIT if place == CLOSE_PLACE else START_UNIT)


def route(key: str, row: str, root: Path, tier: str) -> str:
    """鍵を Deck の行に結び、 結んだ事の 1 行を返す。"""
    path = record_folder(root) / f"{tier_file_stem(tier)}.routes.json"
    routes = load_routes(path)
    routes[key] = row
    save_routes(path, routes)
    return f"{LINE_HEAD} {key} routed {row} (tier {tier})"


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    place = argv[argv.index("--place") + 1] if "--place" in argv else ""
    options = ("--root", "--place")
    words = [word for index, word in enumerate(argv) if word not in options and (index == 0 or argv[index - 1] not in options)]
    tier = os.environ.get("AGENT_TIER") or NORMAL
    if len(words) == 2 and words[0] == "record":
        try:
            lines = record(Path(words[1]), root, tier, place)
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
