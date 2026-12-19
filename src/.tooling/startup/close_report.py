#!/usr/bin/env python3
"""締めの検査 (`close-checks.sh`) の出力のうち、 直せずに残った赤を、 その段の「締めの残り」の file に置く入口。

赤は、 締めの場所 (`close`) の反応の決まりのうち印の無い物に当たった行と、 その字下げの続き (= 持ち主が別の `others:` の
行は入れない)。 0 件なら file を消す。 次の起動の hook (`start_view.py`) がこの file を読み、 その段のタブに見せる。
置き場は `startup_state.py`。 一時 file に書いて rename で置く (= 読む側が書きかけを見ない)。

  python3 .tooling/startup/close_report.py --root <agent の folder> <検査の出力の file>

段は環境変数 `AGENT_TIER` (無ければ normal)。 試験は tests/test-startup-entries.sh。
"""

import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from action_policy import POLICY_FILE, entries_of, load_policy, red_lines  # noqa: E402
from startup_state import NORMAL_TIER, close_file  # noqa: E402


def save_residue(path: Path, red: list[str]) -> None:
    """赤の行を file に置く。 0 件なら file を消す。"""
    if not red:
        path.unlink(missing_ok=True)
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_text("\n".join(red) + "\n", encoding="utf-8")
    temporary.replace(path)


def main(argv: list[str]) -> int:
    root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
    status_file = Path(argv[-1])
    entries = entries_of(load_policy(POLICY_FILE.read_text(encoding="utf-8")), "close")
    red = red_lines(entries, status_file.read_text(encoding="utf-8").splitlines())
    path = close_file(root, os.environ.get("AGENT_TIER") or NORMAL_TIER)
    try:
        save_residue(path, red)
    except OSError as error:
        print(f"close_report: UNKNOWN (could not write {path}: {error.strerror})")
        return 0
    print(f"close_report: {len(red)} red line(s) left for the next start" if red else "close_report: nothing left red")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
