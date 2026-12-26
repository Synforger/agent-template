#!/bin/bash
# test-close-announce-gate.sh - 締めると予告して締めに入らずに turn を閉じる形だけが止まり、 条件・疑問・過去・ほかのタブ・引用・跡・子・壊れた記録は通る事を試す。
# 操作者の居ない turn が Deck の行の無い問いで閉じる形だけが止まり、 操作者の turn・子・行が在る時・読めない時は通る事も試す。
# 作り物の会話の記録と Stop の入力を hook に渡す所は helpers/close_announce_cases.py。 外れた所ごとに FAIL を 1 行、 最後に件数と hook 1 回の所要 ms を出す。
set -u
exec python3 "$(cd "$(dirname "$0")" && pwd)/helpers/close_announce_cases.py"
