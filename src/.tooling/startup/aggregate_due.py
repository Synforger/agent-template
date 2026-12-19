#!/usr/bin/env python3
"""締めの検査 (`close-checks.sh`) が、 集計の手 (fixed_cost・startup_size・compacted_first) を今回流すかを決める入口。

集計は毎回の起動にも締めにも出さず、 前の集計から 24 時間を超えた時の締めでだけ流す。 流す時は手の名前を空白で区切って
1 行で出し (= 流さない時は何も出さない)、 その場で集計の時刻を今に更新する。 時刻は段ごとで、 場所は `startup_state.py`。

  python3 .tooling/startup/aggregate_due.py --root <agent の folder>

段は環境変数 `AGENT_TIER` (無ければ normal)。 試験は tests/test-startup-entries.sh。
"""

import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from startup_state import NORMAL_TIER, aggregate_stamp  # noqa: E402

AGGREGATE_STEPS = ("fixed_cost", "startup_size", "compacted_first")
SECONDS_PER_DAY = 24 * 60 * 60


def is_due(stamped_at: float | None, now: float) -> bool:
    """集計の時刻が無いか、 24 時間を超えて古ければ流す時。"""
    return stamped_at is None or now - stamped_at > SECONDS_PER_DAY


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    stamp = aggregate_stamp(root, os.environ.get("AGENT_TIER") or NORMAL_TIER)
    now = time.time()
    if not is_due(stamp.stat().st_mtime if stamp.is_file() else None, now):
        return 0
    try:
        stamp.parent.mkdir(parents=True, exist_ok=True)
        stamp.touch()
    except OSError:
        pass  # 時刻を置けない機械では、 毎回の締めで流す (= 集計は止めず、 流し過ぎるだけ)
    print(" ".join(AGGREGATE_STEPS))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
