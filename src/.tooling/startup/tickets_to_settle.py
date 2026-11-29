"""起動の検査の `tickets_to_settle:` の行を出す (= このタブが持つ票のうち、 期限切れと、 操作者を待って動いていない物)。

`tabs ticket mine --json` を読み、 判定は lib/ticket_settle.py に任せる。 呼ぶのは startup-status.sh の step_tickets。
`tabs` の命令が無い (= client のタブの外) 時は何も出さず、 答えない・読めない時は UNKNOWN を出す。
呼ぶ命令は環境変数 `TICKETS_TABS` で差し替えられる (既定は PATH の `tabs`。 試験が作り物を渡すため)。
"""

import json
import os
import shutil
import subprocess
import sys
from datetime import date

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))

import ticket_settle  # noqa: E402

TIMEOUT_SECONDS = 15


def main() -> int:
    tabs = shutil.which(os.environ.get("TICKETS_TABS", "tabs"))
    if tabs is None:
        return 0
    try:
        done = subprocess.run([tabs, "ticket", "mine", "--json"], capture_output=True, text=True,
                              timeout=TIMEOUT_SECONDS, check=False)
        tickets = json.loads(done.stdout).get("tickets") or []
    except (OSError, subprocess.TimeoutExpired, ValueError, AttributeError):
        print(f"{ticket_settle.LINE_HEAD} UNKNOWN")
        return 0
    print(ticket_settle.settle_line(tickets, date.today()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
