"""操作者が担当の Deck の行 (= `tabs deck ask` の問い) の 1 行 `operator_deck:` を作る。

`tabs deck list --assignee operator --level subtask --state open --json` を読む。 `tabs` の命令が無い (= client のタブの外)
時は None、 答えない・読めない時は `operator_deck: UNKNOWN (理由)`。 呼ぶ命令は環境変数 `OPERATOR_DECK_TABS` で差し替えられる
(既定は lib/client_tabs.py が選ぶ client の `tabs`。 試験が作り物を渡すため)。 呼ぶのは startup/deck_lines.py と work/plan_run.py の status
(= 進みの木の頭に出す)。 試験は tests/test-deck-lines.sh と tests/test-plan-run.sh。
"""

import json
import subprocess
from datetime import datetime, timezone

from client_tabs import client_tabs

LINE_HEAD = "operator_deck:"
TIMEOUT_SECONDS = 15
LIST_WORDS = ["deck", "list", "--assignee", "operator", "--level", "subtask", "--state", "open", "--json"]


def operator_line() -> str | None:
    """`operator_deck:` の行。 `tabs` が無い時は None。"""
    tabs = client_tabs("OPERATOR_DECK_TABS")
    if tabs is None:
        return None
    try:
        done = subprocess.run([tabs, *LIST_WORDS], capture_output=True, text=True, timeout=TIMEOUT_SECONDS, check=False)
        rows = json.loads(done.stdout)["items"]
    except (OSError, subprocess.TimeoutExpired):
        return f"{LINE_HEAD} UNKNOWN (no answer from tabs)"
    except (ValueError, KeyError, TypeError):
        return f"{LINE_HEAD} UNKNOWN (not read: {(done.stderr or done.stdout).strip()[:80]})"
    return operator_deck_line(rows, datetime.now(timezone.utc))


def operator_deck_line(rows: list[dict], now: datetime) -> str:
    """操作者が担当の行の数と、 一番古い 1 行 (= 行の id・訊いたタブ・待った時間)。"""
    if not rows:
        return f"{LINE_HEAD} 0"
    oldest = min(rows, key=lambda row: row.get("created_at") or "")
    return (f"{LINE_HEAD} {len(rows)} (一番古い {oldest.get('book')}#{oldest.get('id')}・"
            f"{oldest.get('counterpart_tab') or '-'}・{_waited(oldest.get('created_at'), now)})")


def _waited(stamp: str | None, now: datetime) -> str:
    try:
        minutes = int((now - datetime.fromisoformat(stamp or "")).total_seconds() // 60)
    except ValueError:
        return "待った時間は不明"
    return f"{minutes // 60} 時間 {minutes % 60} 分"
