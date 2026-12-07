#!/usr/bin/env python3
"""試験の時間が鳴っている時に、 縮める手を試したと書いて受け入れる命令 (= `accept`)。

打つのは、 hook `hooks/test_time_gate.py` が「いつもの時間を越えた」と鳴らした session の本人。 既定は縮める事で、
縮める手を試しても縮まらなかった時だけ、 試した手と、 何秒が何秒になったかを書いて受け入れる。
受け入れると、 鳴っている物のうち一番新しい 1 件の鳴りを消し、 `accepted.jsonl` に 1 行足す。 基準は上げない。
基準を上げるのは試験が増えた時の `--grown "<増えた試験>"` だけで、 上がっても測った秒と --after の短い方まで。
使い方: python3 .tooling/work/test-time.py accept --tried "<試した手>" --before <秒> --after <秒> [--grown "<増えた試験>"]
session は環境変数 `CLAUDE_CODE_SESSION_ID`。 無ければ、 鳴っている物を持つ一番新しい session に倒す。
試験 = tests/test-test-time-gate.sh
"""
import argparse
import os
import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from test_time import accepted_base, baseline_key, is_seconds  # noqa: E402
from test_time_store import TestTimeStore, current_time  # noqa: E402


def accept(tried: str, before: float | None, after: float | None, *, grown: str | None = None) -> int:
    """鳴っている 1 件を受け入れる。 試した手と before・after が揃わなければ断る。"""
    if not tried.strip() or before is None or after is None:
        print("断ります: --tried (試した手)・--before・--after の 3 つが要ります。 縮める手を試してから、 その手と秒数を書いてください。", file=sys.stderr)
        return 1
    if not is_seconds(after):
        print(f"断ります: --after は縮める手を試した後の秒数 (0 より大きい数) です: {after}", file=sys.stderr)
        return 1
    if grown is not None and not grown.strip():
        print("断ります: --grown には増えた試験を書いてください。 増えていなければ --grown を付けません。", file=sys.stderr)
        return 1
    store = TestTimeStore()
    session = os.environ.get("CLAUDE_CODE_SESSION_ID") or store.newest_ringing_session() or ""
    ring = store.pop_latest_ring(session) if session else None
    if ring is None:
        print("断ります: この session で鳴っている試験の時間がありません。", file=sys.stderr)
        return 1
    key = ring.get("key") or baseline_key(ring["repo"], ring["command"])
    current_base = store.load_base(key)
    base = accepted_base(ring["base"] if current_base is None else current_base, ring["elapsed"], after,
                         has_grown=grown is not None)
    store.save_base(key, base)
    written = store.append_accepted({
        "at": datetime.fromtimestamp(current_time(), timezone.utc).isoformat(), "session": session,
        "repo": ring["repo"], "command": ring["command"], "before": before, "after": after, "tried": tried.strip(),
        "grown": grown.strip() if grown else "",
    })
    left = len(store.ringing(session))
    print(f"受け入れました: {Path(ring['repo']).name} `{ring['command'][:80]}` 基準は {base:.1f}秒"
          + f" (測った {ring['elapsed']:.1f}秒、 --after {after:.1f}秒。"
          + (" 試験が増えた分を上げた)。" if grown else " 上がるのは --grown の時だけ)。")
          + ("" if written else " (記録の file には書けませんでした)")
          + (f" まだ鳴っている物が {left} 件あります。" if left else ""))
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    parser_accept = commands.add_parser("accept", help="鳴っている試験の時間を、 試した手を書いて受け入れる")
    parser_accept.add_argument("--tried", default="", help="縮めるために試した手")
    parser_accept.add_argument("--before", type=float, help="いつもの秒数")
    parser_accept.add_argument("--after", type=float, help="縮める手を試した後の秒数")
    parser_accept.add_argument("--grown", help="試験そのものが増えた時だけ: 増えた試験。 付けた時だけ基準が上がる")
    args = parser.parse_args(argv)
    return accept(args.tried, args.before, args.after, grown=args.grown)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
