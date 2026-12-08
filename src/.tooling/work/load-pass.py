#!/usr/bin/env python3
"""親のタブが持つ負荷の線の許可を、 運ぶと決めた子のタブへ渡す命令 (= `give`)。

打つのは、 操作者の許可の窓で負荷の線の許可を得たタブ (= hook `hooks/test_time_gate.py` が止めた文と窓の文がこの命令を出す)。
子のタブの許可の印 `passes-tab/<子のタブの id>` に、 このタブの許可の始まりの時刻と、 このタブの id を書く。
子は自分の `PWA_PARENT_SID` と同じ id が渡した印だけを使い、 始まりの時刻が同じなので、 親の許可と同時に切れる。
子が親の許可を自動で受け継がないのは、 許可の下で子が何体も同時に重い流しを始めると、 線が防ぐ形そのものになるためだ。
使い方: python3 .tooling/work/load-pass.py give <子のタブの id>
このタブは環境変数 `PWA_SID`、 親のタブは `PWA_PARENT_SID`、 器の根は `AGENT_PLATFORM_ROOT`。
渡せたら終わる時刻を 1 行出して 0、 渡せない時は理由を 1 行出して 1 で終わる。
判定 = `lib/load_line.py`、 読み書き = `lib/load_line_store.py`。 試験 = tests/test-load-gate.sh
file 名が snake_case でないのは、 人とエージェントが打つ命令の名前そのもので (= 隣の `test-time.py` と同じ形)、 どこからも import しないため。
"""
import argparse
import os
import sys
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from load_line import TabPass, give_refusal, pass_ends_at  # noqa: E402
from load_line_store import LoadLineStore  # noqa: E402
from test_time_store import current_time  # noqa: E402


def give(child_tab: str) -> int:
    """このタブの許可を、 始まりの時刻ごと子のタブへ渡す。 渡せなければ理由を出して 1。"""
    store = LoadLineStore.from_environment()
    own_tab = os.environ.get("PWA_SID") or None
    now = current_time()
    own_pass = store.load_tab_pass(own_tab) if store and own_tab else None
    refusal = give_refusal(has_root=store is not None, own_tab=own_tab, child_tab=child_tab, own_pass=own_pass, now=now,
                           parent_tab=os.environ.get("PWA_PARENT_SID") or None)
    if refusal:
        print(refusal, file=sys.stderr)
        return 1
    if not store.save_tab_pass(child_tab, TabPass(own_pass.granted_at, own_tab)):
        print(f"断ります: 子のタブ ({child_tab}) の許可の印を書けませんでした。", file=sys.stderr)
        return 1
    ends = datetime.fromtimestamp(pass_ends_at(own_pass.granted_at)).astimezone().strftime("%Y-%m-%d %H:%M:%S")
    print(f"渡しました: タブ {child_tab} は {ends} まで負荷の線の上でも試験と build を流せます (= このタブの許可と同時に切れる)。")
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    parser_give = commands.add_parser("give", help="このタブの負荷の線の許可を、 残りの時間ごと子のタブへ渡す")
    parser_give.add_argument("child_tab", help="渡す先の子のタブの id")
    args = parser.parse_args(argv)
    child_tab = args.child_tab.strip()
    if not child_tab:
        parser.error("子のタブの id が空です")
    return give(child_tab)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
