"""改善の作業の線を超えた時に、 子のタブを立てる命令 (`tabs new`) と単位の始まりを止める判定 (= file・状態・外の命令に触らない)。

呼ぶのは `hooks/budget_gate.py` (Bash の `tabs new` を打つ前に止める) と `work/plan_run.py` (`unit start` を始める前に止める)。
線の値は `plan_budget` の行と同じ物で、 台帳の計画ごとの上限 (`cap_pct`) と、 `lib/usage_window.py` の公式の % (`window_use`・`pct_progress`) を使う。
止めるのは、 どれかの計画が公式の % ≥ 上限で、 `tabs new` の本文の file にも命令の文字列にも `頼み主: 操作者` の行が無い時だけ。
線が止めるのは、 エージェントが自分から進める改善の作業だけで、 操作者が頼んだ仕事と操作者の仕事は止めない (`rules/always.md § 着手前の見積もり`)。
命令は `lib/shell_segments.py` で段に割り、 `sh -c '…'`・`eval` の中も読む。 試験 = tests/test-budget-gate.sh
"""
import os
import re
from dataclasses import dataclass

import usage_window
from plan_ledger import Ledger
from process_name import inner_script, resolve
from shell_segments import pipelines, without_text

#: 子のタブを立てる命令の名前と、 その下の語
TABS = "tabs"
NEW = "new"
#: `tabs new` の旗のうち、 次の語を値に取る物
VALUE_FLAGS = frozenset({"--model", "--effort", "--account"})
#: `tabs new <題> <本文の file>` の本文の位置 (= 旗を除いた語の 2 つ目)
TASK_FILE_POSITION = 1
#: 本文に書く、 操作者の頼みの印の行 (= 行頭の `-` や `*` と、 全角のコロンも許す)
OPERATOR_REQUEST = re.compile(r"^[ \t]*(?:[-*][ \t]+)?頼み主[ \t]*[:：][ \t]*操作者[ \t]*$", re.MULTILINE)
MAX_DEPTH = 8
STOP_REASON = (
    "改善の作業の線を超えています ({overs})。\n"
    "線が止めるのは、 エージェントが自分から進める改善の作業だけです。 改善の作業なら、 立てずにここで止まります。\n"
    "操作者の頼みか操作者の仕事なら、 本文の file に `頼み主: 操作者` の 1 行を書いて、 立て直してください。"
)


@dataclass(frozen=True)
class PlanOver:
    """線を超えた計画 1 つ: 口座・計画の名前・今の公式の %・上限の %。"""

    account: str
    name: str
    official_pct: float
    cap_pct: float


def plans_over_cap(ledgers: list[Ledger], rows: list[dict]) -> list[PlanOver]:
    """台帳の計画のうち、 公式の % が上限に届いた物 (= 窓が起点の後に始まっていない計画と、 台帳を読めなかった口座は数えない)。"""
    found: list[PlanOver] = []
    for ledger in ledgers:
        for plan in ledger.plans:
            if not usage_window.window_use(rows, ledger.account, int(plan.start)).started:
                continue
            official = usage_window.pct_progress(rows, ledger.account, int(plan.start)) or 0.0
            if official >= plan.cap_pct:
                found.append(PlanOver(ledger.account, plan.name, official, plan.cap_pct))
    return found


def stop_reason(overs: list[PlanOver]) -> str:
    """止める理由の文 (= 線の値は `plan_budget` の行と同じ書き方)。"""
    listed = "・".join(f"{over.name}({over.account}) 公式 {over.official_pct:.0f}% / 上限 {over.cap_pct:g}%" for over in overs)
    return STOP_REASON.format(overs=listed)


def ledger_folder(config_path: str, config: dict) -> str:
    """台帳の folder (= 設定の隣の `ledgers/`。 設定の `ledgers` で名前を変えられる)。"""
    return os.path.join(os.path.dirname(os.path.abspath(config_path)), config.get("ledgers", "ledgers"))


def task_files(command: str, depth: int = 0) -> list[str]:
    """命令が走らせる `tabs new` ごとの、 本文の file の path (= 本文の語が無い `tabs new` は空の文字列)。"""
    if depth > MAX_DEPTH:
        return []
    found: list[str] = []
    for pipeline in pipelines(without_text(command)):
        for stage in pipeline:
            name, args, _ = resolve(stage)
            if name == TABS and args[:1] == [NEW]:
                found.append(_task_file(args[1:]))
            script = inner_script(name, args)
            if script:
                found.extend(task_files(script, depth + 1))
    return found


def _task_file(words: list[str]) -> str:
    """`tabs new` の `new` より後の語から、 旗とその値を除いた 2 つ目の語 (= 無ければ空)。"""
    positional: list[str] = []
    skip_value = False
    for word in words:
        if skip_value:
            skip_value = False
        elif word in VALUE_FLAGS:
            skip_value = True
        elif not word.startswith("--"):
            positional.append(word)
    return positional[TASK_FILE_POSITION] if len(positional) > TASK_FILE_POSITION else ""


def is_operator_request(text: str) -> bool:
    """本文か命令の文字列に、 操作者の頼みの印の行が在るか。"""
    return OPERATOR_REQUEST.search(text) is not None
