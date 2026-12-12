#!/usr/bin/env python3
"""起動の検査の出力に当たる反応の決まりだけを出す (= ok の行しか無い決まりは出さない)。

決まりの本文は `action-policy.txt` が持つ。 項目は `@ <行の頭> | <見せる正規表現>[ | <印>]` の行で始まり、 次の `@` の
行までが本文。 3 つ目の欄の印は、 当たる行にタブが直す物も結ぶ Deck の行も無い事を言う (= 本文は同じに出し、 `unresolved.py` が
続く未解決に数えない)。 `operator` は操作者の手を待つ状態、 `state` は今の機械の状態の写し。 検査の出力のうち、 頭が一致する
行のどれかが正規表現に当たる項目だけを、 書いた順に出す。 本文の `{root}` は
エージェントの folder (= 家の下なら `~/` で始める形)。 呼ぶのは `startup-status.sh` で、 毎回全部の決まりを出すと、
起動のたびに同じ文を読ませることになるため、 出す物を絞る。

    action_policy.py <検査の出力の file> <エージェントの folder>

試験: .tooling/tests/test-action-policy.sh
"""

from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import NamedTuple

POLICY_FILE = Path(__file__).resolve().parent / "action-policy.txt"
HEADER = "action policy:"
NOTHING = "action policy: nothing to act on (every line above is ok)"
FIELD_SEPARATOR = " | "
#: 続く未解決に数えない項目の印 (= 操作者の手を待つ状態・今の機械の状態の写し)
UNCOUNTED_MARKS = ("operator", "state")


class PolicyEntry(NamedTuple):
    """決まりの項目 1 つ。 `mark` は 3 つ目の欄の印で、 欄の無い項目は空。"""

    prefix: str
    pattern: re.Pattern[str]
    body: list[str]
    mark: str


def load_policy(text: str) -> list[PolicyEntry]:
    """決まりの項目の並び。 `#` の行と空の行は読まない。"""
    entries: list[PolicyEntry] = []
    for line in text.splitlines():
        if line.startswith("@ "):
            prefix, _, rest = line[2:].partition(FIELD_SEPARATOR)
            pattern, _, mark = rest.rpartition(FIELD_SEPARATOR)
            mark = mark.strip()
            if not pattern or mark not in UNCOUNTED_MARKS:
                pattern, mark = rest, ""
            entries.append(PolicyEntry(prefix.strip(), re.compile(pattern.strip()), [], mark))
        elif entries and line.strip() and not line.startswith("#"):
            entries[-1].body.append(line)
    return entries


def wanted(entries: list[PolicyEntry], status: list[str]) -> list[str]:
    """検査の行に当たる項目の本文の行。"""
    shown: list[str] = []
    for entry in entries:
        if any(line.startswith(entry.prefix) and entry.pattern.search(line) for line in status):
            shown.extend(entry.body)
    return shown


def root_shown(root: str) -> str:
    """エージェントの folder を、 家の下なら `~/` で始まる形で。"""
    home = str(Path.home())
    return "~" + root[len(home):] if root.startswith(home + "/") else root


def main(argv: list[str]) -> int:
    status = Path(argv[0]).read_text(encoding="utf-8").splitlines()
    shown = wanted(load_policy(POLICY_FILE.read_text(encoding="utf-8")), status)
    if not shown:
        print(NOTHING)
        return 0
    print(HEADER)
    root = root_shown(argv[1])
    for line in shown:
        print(line.replace("{root}", root))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
