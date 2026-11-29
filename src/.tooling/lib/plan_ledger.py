"""7 日の窓の割り振りの台帳 (口座ごとに 1 file、`work/ledgers/<口座>.toml`) を読む。

台帳は窓を、計画 (計画ごとに 1 行)・固定費・操作者の日常の頼み・予備の 4 つに割る。値は操作者が決めて file に書き、
道具は読むだけ。割合を書かない欄は「まだ置かない」で、読む側は実測だけを出す。書式の見本は `work/ledger.toml.example`。
呼ぶのは work/plan_run.py。
"""

import glob
import os
import tomllib
from dataclasses import dataclass
from datetime import datetime

ALLOCATIONS = (("fixed", "固定費"), ("daily", "日常"), ("reserve", "予備"))


@dataclass(frozen=True)
class LedgerPlan:
    """台帳の計画の 1 行。"""

    name: str
    start: float
    cap_pct: float
    agents: tuple[str, ...]


@dataclass(frozen=True)
class Ledger:
    """口座 1 つの台帳。`allocations` は書かれた欄だけ (欄の名前 → %)。`problem` は読めなかった理由 (読めた時は空)。"""

    account: str
    path: str
    plans: tuple[LedgerPlan, ...]
    allocations: dict[str, float]
    problem: str = ""


def load_ledgers(folder: str) -> list[Ledger]:
    """folder の下の `<口座>.toml` を全部、口座の名前の順に返す。folder が無ければ空。"""
    return [_load(path) for path in sorted(glob.glob(os.path.join(folder, "*.toml")))]


def _load(path: str) -> Ledger:
    account = os.path.basename(path)[: -len(".toml")]
    try:
        with open(path, "rb") as handle:
            data = tomllib.load(handle)
        plans = tuple(_plan(row) for row in data.get("plans", []))
    except (OSError, tomllib.TOMLDecodeError, KeyError, TypeError, ValueError) as error:
        return Ledger(account, path, (), {}, problem=f"{type(error).__name__}: {error}")
    allocations = {key: float(data[key]["pct"]) for key, _ in ALLOCATIONS if isinstance(data.get(key), dict) and "pct" in data[key]}
    return Ledger(account, path, plans, allocations)


def _plan(row: dict) -> LedgerPlan:
    start = row["start"]
    if not isinstance(start, datetime):
        raise ValueError(f"start of {row.get('name')!r} is not a date and time")
    return LedgerPlan(name=str(row["name"]), start=start.timestamp(), cap_pct=float(row["cap_pct"]), agents=tuple(row.get("agents", [])))
