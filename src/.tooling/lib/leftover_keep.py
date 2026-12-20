"""残り物の検査で「意図して残す」と宣言した branch と worktree を判定する。呼ぶのは work/plan_run.py。

宣言は設定の `[[leftovers.keep]]`。file に触らず、渡された値だけで決める (`~` の展開にだけ環境を読む)。
"""

import os
from dataclasses import dataclass

from repo_leftovers import Leftover

KEPT_KINDS = ("branch", "worktree")
REQUIRED_FIELDS = ("repo", "kind", "name", "reason", "until")
ONLY_DECLARED = "宣言だけ"
BROKEN = "宣言の誤り"


@dataclass(frozen=True)
class Keep:
    """欄の揃った宣言 1 件。`pc` が空ならどの機械でも効く。"""

    repo: str
    kind: str
    name: str
    until: str
    pc: str


def parse_keeps(declared: object) -> tuple[list[Keep], list[Leftover]]:
    """設定の `keep` の値を (使える宣言, 誤りの宣言) に分ける。誤りは 1 件ずつ、何が欠けたかを持つ開いたままの物にする。"""
    if not isinstance(declared, list):
        return [], [Leftover("?", BROKEN, "keep", "[[leftovers.keep]] の形 (表の並び) で書く")]
    keeps: list[Keep] = []
    broken: list[Leftover] = []
    for number, entry in enumerate(declared, start=1):
        fields = entry if isinstance(entry, dict) else {}
        faults = _faults(fields)
        if faults:
            repo = os.path.basename(os.path.normpath(str(fields.get("repo") or "?")))
            broken.append(Leftover(repo, BROKEN, str(fields.get("name") or "?"), f"keep の {number} 件目: {'・'.join(faults)}"))
            continue
        path = os.path.normpath(os.path.expanduser(fields["repo"]))
        keeps.append(Keep(path, fields["kind"], fields["name"], fields["until"], fields.get("pc", "")))
    return keeps, broken


def keeps_for_machine(keeps: list[Keep], pc: str) -> list[Keep]:
    """この機械 (label が `pc`) で効く宣言。`pc` が空 (label を引けない) なら、機械を指定した宣言は効かない。"""
    return [keep for keep in keeps if not keep.pc or keep.pc == pc]


def apply_keeps(repo: str, items: list[Leftover], keeps: list[Keep]) -> tuple[list[Leftover], int]:
    """repo 1 つの開いたままの物から宣言した物を除き、(残る物, 除いた件数) を返す。

    宣言した物がその repo に無い時は、古い宣言を溜めないように「宣言だけ」の 1 件を残る物に足す。
    """
    mine = [keep for keep in keeps if keep.repo == os.path.normpath(repo)]
    declared = {(keep.kind, keep.name) for keep in mine}
    present = {(item.kind, item.name) for item in items}
    left = [item for item in items if (item.kind, item.name) not in declared]
    kept_count = len(items) - len(left)
    for keep in mine:
        if (keep.kind, keep.name) not in present:
            detail = f"{keep.kind} が無いので宣言を消す (済む条件: {keep.until})"
            left.append(Leftover(os.path.basename(repo), ONLY_DECLARED, keep.name, detail))
    return left, kept_count


def _faults(fields: dict) -> list[str]:
    missing = [key for key in REQUIRED_FIELDS if not _is_text(fields.get(key))]
    faults = [f"欠けた欄 {', '.join(missing)}"] if missing else []
    if _is_text(fields.get("kind")) and fields["kind"] not in KEPT_KINDS:
        faults.append(f"kind は {' か '.join(KEPT_KINDS)} (今は {fields['kind']})")
    if "pc" in fields and not _is_text(fields["pc"]):
        faults.append("pc は空でない label")
    return faults


def _is_text(value: object) -> bool:
    return isinstance(value, str) and bool(value.strip())
