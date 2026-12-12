#!/usr/bin/env python3
"""器の道具の repo の `task audit` の結果 (= `dep_audit_run.py` が書いた `state/dep-audit/`) を、 起動の検査の `dep_audit` の行にする入口。

`startup-status.sh` が起動のたびに呼ぶ (= 起動の検査の `step_dep_audit`)。 結果を読むだけで、 監査は流さない。
行の組み立ては lib の `dep_audit.py` (= 出す行の形はその頭書き)、 持ち主は `route_by_owner.py` が deployed-clones.txt の 4 列目で振り分ける。

走らせ方:
  python3 .tooling/startup/dep_audit_status.py
"""

from __future__ import annotations

import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from dep_audit import status_lines  # noqa: E402
from dep_audit_store import load_results, results_directory, running_since  # noqa: E402


def main() -> int:
    for line in status_lines(load_results(), datetime.now(timezone.utc), str(results_directory()), running_since()):
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
