"""全タブの 操作者待ちの票の 1 行 (client の `tabs status` が出す `operator_tickets:` の行) を読む。

`tabs` の命令が無い (= client のタブの外)・時間内に答えない・その行を出さない版の client では None。
呼ぶ命令は環境変数 `OPERATOR_TICKETS_TABS` で差し替えられる (既定は PATH の `tabs`。試験が作り物を渡すため)。
呼ぶのは work/plan_run.py の status (= 進みの木の頭に出す)。起動の検査は startup-status.sh が同じ行を直に拾う。
"""

import os
import shutil
import subprocess

LINE_HEAD = "operator_tickets:"
TIMEOUT_SECONDS = 15


def operator_line() -> str | None:
    """`tabs status` の `operator_tickets:` の行。読めない時は None。"""
    tabs = shutil.which(os.environ.get("OPERATOR_TICKETS_TABS", "tabs"))
    if tabs is None:
        return None
    try:
        done = subprocess.run([tabs, "status"], capture_output=True, text=True, timeout=TIMEOUT_SECONDS, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return next((line for line in done.stdout.splitlines() if line.startswith(LINE_HEAD)), None)
