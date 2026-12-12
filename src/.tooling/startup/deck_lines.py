"""起動の検査の Deck の 3 行を出す (= `deck:` このタブの段が持つ行・`operator_deck:` 操作者が担当の行・`deck_to_settle:` 今日片付ける行)。

`tabs deck mine --json` を読み、 判定は lib/deck_settle.py に、 操作者の行は lib/operator_deck.py に任せる。 呼ぶのは
startup-status.sh の step_deck。 `tabs` の命令が無い (= client のタブの外) 時は何も出さず、 答えない・読めない時は UNKNOWN を出す。
呼ぶ命令は環境変数 `DECK_TABS` で差し替えられる (既定は PATH の `tabs`。 試験が作り物を渡すため。 操作者の行は `OPERATOR_DECK_TABS`)。
"""

import json
import os
import shutil
import subprocess
import sys
from datetime import date

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))

import deck_settle  # noqa: E402
import operator_deck  # noqa: E402

TIMEOUT_SECONDS = 15


def main() -> int:
    tabs = shutil.which(os.environ.get("DECK_TABS", "tabs"))
    if tabs is None:
        return 0
    try:
        done = subprocess.run([tabs, "deck", "mine", "--json"], capture_output=True, text=True,
                              timeout=TIMEOUT_SECONDS, check=False)
        rows = json.loads(done.stdout)["items"]
    except (OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError):
        print(f"{deck_settle.HELD_HEAD} UNKNOWN")
        print(f"{deck_settle.LINE_HEAD} UNKNOWN")
    else:
        print(deck_settle.held_line(rows))
        print(deck_settle.settle_line(rows, date.today()))
    line = operator_deck.operator_line()
    if line:
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
