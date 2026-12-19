"""起動の検査の Deck の 3 行を出す (= `deck:` このタブの段が持つ行・`operator_deck:` 操作者が担当の行・`deck_to_settle:` 今日片付ける行)。

`tabs deck mine --json` を読み、 判定は lib/deck_settle.py に、 操作者の行は lib/operator_deck.py に任せる。 呼ぶのは
steps.sh の step_deck (= `deck:` と `deck_to_settle:`、 締めの入口が流す) と step_operator_deck (= `operator_deck:`、 起動の入口が流す)。
`--only <行の名前>...` は名指した行だけを出し、 要らない側の `tabs` の問い合わせはしない (= 名前の無い呼びは 3 行とも出す)。
`tabs` の命令が無い (= client のタブの外) 時は何も出さず、 答えない・読めない時は UNKNOWN を出す。
呼ぶ命令は環境変数 `DECK_TABS` で差し替えられる (既定は lib/client_tabs.py が選ぶ client の `tabs`。 試験が作り物を渡すため。 操作者の行は `OPERATOR_DECK_TABS`)。
"""

import json
import os
import subprocess
import sys
from datetime import date

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))

import deck_settle  # noqa: E402
import operator_deck  # noqa: E402
from client_tabs import client_tabs  # noqa: E402

TIMEOUT_SECONDS = 15
OWN_HELD = "deck"
OWN_SETTLE = "deck_to_settle"
OPERATOR_NAME = "operator_deck"


def own_lines(tabs: str) -> list[str]:
    """持つ行の 2 行 (`deck:`・`deck_to_settle:`)。 答えない・読めない時は UNKNOWN。"""
    try:
        done = subprocess.run([tabs, "deck", "mine", "--json"], capture_output=True, text=True,
                              timeout=TIMEOUT_SECONDS, check=False)
        rows = json.loads(done.stdout)["items"]
    except (OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError):
        return [f"{deck_settle.HELD_HEAD} UNKNOWN", f"{deck_settle.LINE_HEAD} UNKNOWN"]
    return [deck_settle.held_line(rows), deck_settle.settle_line(rows, date.today())]


def main(argv: list[str]) -> int:
    names = argv[1:] if argv[:1] == ["--only"] else []
    tabs = client_tabs("DECK_TABS")
    if tabs is None:
        return 0
    lines: list[str] = []
    if not names or {OWN_HELD, OWN_SETTLE} & set(names):
        lines += [line for line in own_lines(tabs) if not names or line.split(":", 1)[0] in names]
    if not names or OPERATOR_NAME in names:
        lines += [operator_deck.operator_line()]
    for line in lines:
        if line:
            print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
