"""改善の作業の線を超えた時に、 子のタブを立てる命令 (`tabs new`) と単位の始まりを止める判定 (= file・状態・外の命令に触らない)。

呼ぶのは `hooks/budget_gate.py` (Bash の `tabs new` を打つ前に止める) と `work/plan_run.py` (`unit start` を始める前に止める)。
線の値は `plan_budget` の行と同じ物で、 台帳の計画ごとの上限 (`cap_pct`) と、 `lib/usage_window.py` の公式の % (`window_use`・`pct_progress`) を使う。
止めるのは、 始める側の口座の台帳のどれかの計画が公式の % ≥ 上限の時だけ。 `tabs new` は、 本文の file か命令の文字列に `頼み主: 操作者` の行が在れば通す。
始める側の口座は、 `tabs new` では立てる子が走る口座 (= client の `tabs child-account` の答え。 聞くのは `hooks/budget_gate.py`)、
`unit start` では打ったタブの口座 (= `CLAUDE_CONFIG_DIR` と同じ根を設定の `[account_roots]` に持つ口座)。 口座が引けない時は、 全部の口座の台帳を見る。
線が止めるのは、 エージェントが自分から進める改善の作業だけで、 操作者が頼んだ仕事と操作者の仕事は止めない (`rules/always.md § 着手前の見積もり`)。
命令は `lib/shell_segments.py` で段に割り、 `sh -c '…'`・`eval` の中も読む。 試験 = tests/test-budget-gate.sh
"""
import os
import re
from collections.abc import Collection
from dataclasses import dataclass

import usage_window
from plan_ledger import Ledger
from process_name import inner_script, resolve
from shell_segments import pipelines, without_text

#: 子のタブを立てる命令の名前と、 その下の語 (= `child-account` は、 立てる子が走る口座の名前を 1 行で出す)
TABS = "tabs"
NEW = "new"
CHILD_ACCOUNT = "child-account"
#: `tabs new` の旗のうち、 次の語を値に取る物
ACCOUNT_FLAG = "--account"
VALUE_FLAGS = frozenset({"--model", "--effort", ACCOUNT_FLAG})
#: `CLAUDE_CONFIG_DIR` が無いタブの、 会話の記録の根
DEFAULT_CONFIG_DIR = "~/.claude"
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


@dataclass(frozen=True)
class NewCall:
    """命令の中の `tabs new` 1 つ: 本文の file の path (= 本文の語が無ければ空) と、 `--account` の値 (= 無ければ None)。"""

    task_file: str
    account: str | None


def tab_account(config_dir: str | None, account_roots: dict[str, str]) -> str | None:
    """タブの口座 (= `CLAUDE_CONFIG_DIR` の値と同じ根を持つ口座。 値が無ければ `~/.claude`)。 どの根にも当たらなければ None。"""
    wanted = _folder(config_dir or DEFAULT_CONFIG_DIR)
    return next((account for account, root in account_roots.items() if _folder(root) == wanted), None)


def account_answer(output: str) -> str | None:
    """`tabs child-account` の出力の口座の名前 (= 出力が名前 1 行の時だけ。 空や 2 行以上は None)。"""
    lines = output.strip().splitlines()
    return lines[0] if len(lines) == 1 else None


def _folder(path: str) -> str:
    return os.path.normpath(os.path.expanduser(path))


def plans_over_cap(ledgers: list[Ledger], rows: list[dict], accounts: Collection[str | None]) -> list[PlanOver]:
    """`accounts` の台帳の計画のうち (= 引けない口座の None が在れば全部の台帳)、 公式の % が上限に届いた物 (= 窓が起点の後に始まっていない計画と、 台帳を読めなかった口座は数えない)。"""
    found: list[PlanOver] = []
    for ledger in ledgers:
        if None not in accounts and ledger.account not in accounts:
            continue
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


def new_calls(command: str, depth: int = 0) -> list[NewCall]:
    """命令が走らせる `tabs new` の全部。"""
    if depth > MAX_DEPTH:
        return []
    found: list[NewCall] = []
    for pipeline in pipelines(without_text(command)):
        for stage in pipeline:
            name, args, _ = resolve(stage)
            if name == TABS and args[:1] == [NEW]:
                found.append(_new_call(args[1:]))
            script = inner_script(name, args)
            if script:
                found.extend(new_calls(script, depth + 1))
    return found


def _new_call(words: list[str]) -> NewCall:
    """`tabs new` の `new` より後の語を読む (= 本文は、 旗とその値を除いた 2 つ目の語)。"""
    positional: list[str] = []
    account: str | None = None
    flag = ""
    for word in words:
        if flag:
            account = word if flag == ACCOUNT_FLAG else account
            flag = ""
        elif word in VALUE_FLAGS:
            flag = word
        elif not word.startswith("--"):
            positional.append(word)
    task_file = positional[TASK_FILE_POSITION] if len(positional) > TASK_FILE_POSITION else ""
    return NewCall(task_file, account)


def is_operator_request(text: str) -> bool:
    """本文か命令の文字列に、 操作者の頼みの印の行が在るか。"""
    return OPERATOR_REQUEST.search(text) is not None
