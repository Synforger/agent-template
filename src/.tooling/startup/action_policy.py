#!/usr/bin/env python3
"""検査の出力に当たる反応の決まりだけを出す (= ok の行しか無い決まりは出さない)。

決まりの本文は `action-policy.txt` が持つ。 項目は出る場所ごとの節 (`## start` = 起動の hook が出す行、 `## close` = 締めの検査の行)
に置く。 項目は `@ <行の頭> | <見せる正規表現>[ | <印>]` の行で始まり、 次の `@` の
行までが本文。 3 つ目の欄の印は、 当たる行にタブが直す物も結ぶ Deck の行も無い事を言う (= 本文は同じに出し、 `unresolved.py` が
続く未解決に数えない)。 `operator` は操作者の手を待つ状態、 `state` は今の機械の状態の写し。 検査の出力のうち、 頭が一致する
行のどれかが正規表現に当たる項目だけを、 書いた順に出す。 本文の `{root}` は
エージェントの folder (= 家の下なら `~/` で始める形)。 呼ぶのは起動の hook の組み立て (`start_view.py`) と締めの検査
(`close-checks.sh`) で、 毎回全部の決まりを出すと同じ文を読ませることになるため、 出す物を絞る。

    action_policy.py <場所> <検査の出力の file> <エージェントの folder>   当たった決まりの本文
    action_policy.py --red <場所> <検査の出力の file>                    直せる赤の行 (= 印の無い決まりに当たった行と、 その字下げの続き)

試験: .tooling/tests/test-action-policy.sh
"""

from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import NamedTuple

POLICY_FILE = Path(__file__).resolve().parent / "action-policy.txt"
HEADER = "action policy:"
PLACES = ("start", "close")
PLACE_HEADING = "## "
OTHERS_HEAD = "others:"
NOTHING = "action policy: nothing to act on (every line above is ok)"
FIELD_SEPARATOR = " | "
#: 続く未解決に数えない項目の印 (= 操作者の手を待つ状態・今の機械の状態の写し)
UNCOUNTED_MARKS = ("operator", "state")


class PolicyEntry(NamedTuple):
    """決まりの項目 1 つ。 `mark` は 3 つ目の欄の印で、 欄の無い項目は空。 `place` は置かれた節の場所。"""

    prefix: str
    pattern: re.Pattern[str]
    body: list[str]
    mark: str
    place: str


def load_policy(text: str) -> list[PolicyEntry]:
    """決まりの項目の並び。 `## <場所>` の行で場所が変わり (= 節の無い頭は start)、 `#` の行と空の行は読まない。"""
    entries: list[PolicyEntry] = []
    place = PLACES[0]
    for line in text.splitlines():
        if line.startswith(PLACE_HEADING):
            place = line[len(PLACE_HEADING):].strip()
        elif line.startswith("@ "):
            prefix, _, rest = line[2:].partition(FIELD_SEPARATOR)
            pattern, _, mark = rest.rpartition(FIELD_SEPARATOR)
            mark = mark.strip()
            if not pattern or mark not in UNCOUNTED_MARKS:
                pattern, mark = rest, ""
            entries.append(PolicyEntry(prefix.strip(), re.compile(pattern.strip()), [], mark, place))
        elif entries and line.strip() and not line.startswith("#"):
            entries[-1].body.append(line)
    return entries


def entries_of(entries: list[PolicyEntry], place: str) -> list[PolicyEntry]:
    """その場所の節の項目だけ。"""
    return [entry for entry in entries if entry.place == place]


def red_lines(entries: list[PolicyEntry], status: list[str]) -> list[str]:
    """直せる赤の行 (= 印の無い項目に当たった行と、 それに続く字下げの行)。 `others:` の行 (= 持ち主が別) は含めない。"""
    counted = [entry for entry in entries if not entry.mark]
    red: list[str] = []
    is_red = False
    for line in status:
        if line and not line[0].isspace():
            is_red = not line.startswith(OTHERS_HEAD) and any(
                line.startswith(entry.prefix) and entry.pattern.search(line) for entry in counted)
        if is_red:
            red.append(line)
    return red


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
    is_red = argv[:1] == ["--red"]
    words = argv[1:] if is_red else argv
    place, status_file = words[0], words[1]
    entries = entries_of(load_policy(POLICY_FILE.read_text(encoding="utf-8")), place)
    status = Path(status_file).read_text(encoding="utf-8").splitlines()
    if is_red:
        red = red_lines(entries, status)
        if red:
            print("\n".join(red))
        return 0
    shown = wanted(entries, status)
    if not shown:
        print(NOTHING)
        return 0
    print(HEADER)
    root = root_shown(words[2])
    for line in shown:
        print(line.replace("{root}", root))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
