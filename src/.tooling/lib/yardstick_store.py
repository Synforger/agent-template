"""物差し (7 日枠の 1% あたりの、単価で直した $) を、窓ごとにこの機械の状態の置き場へ覚える。

物差しは 7 日ぶんの会話の記録を読み直して出すので数秒かかる。窓と % が同じ間は値が変わらないので、
1 回出した値を鍵つきで置き、次からはそれを返す。読み書きだけの file で、呼ぶのは work/plan_run.py。
書けない・読めない時は覚えずに済ませる (呼ぶ側が出し直す)。

もう 1 本、口座ごとの今の物差し (`{"<口座>": <$>}`) を NOW_PARTS に書く。plan_run.py が物差しを出すたびに上書きし、
client の `usage_yardstick` が読んで Deck の見通しと票の % を出す。窓ごとの覚えは数え方の鍵を持つので、client には読ませない。
"""

import json
import os

STORE_PARTS = ("state", "token-usage", "yardstick.json")
NOW_PARTS = ("state", "token-usage", "yardstick-now.json")


def store_path(platform_root: str) -> str:
    return os.path.join(platform_root, *STORE_PARTS)


def window_key(account: str, resets_at: int, begins: int, pct: float) -> str:
    """口座・窓の戻る時刻・測る間の始まり・その間の % (整数に丸めた値) から鍵を作る。どれかが変われば出し直しになる。
    末尾は数え方の印 (単価で直した $ を、応答 1 つにつき 1 回) で、数え方の違う覚えを読まないための物。"""
    return f"{account}:{resets_at}:{begins}:{pct:.0f}:usd-once"


def load(platform_root: str, key: str) -> float | None:
    """覚えた物差しを返す。無い・読めない時は None。"""
    try:
        with open(store_path(platform_root), encoding="utf-8") as handle:
            value = json.load(handle).get(key)
    except (OSError, ValueError, AttributeError):
        return None
    return float(value) if isinstance(value, (int, float)) and value > 0 else None


def save(platform_root: str, key: str, yardstick: float) -> None:
    """同じ口座の古い鍵を落として、新しい値を 1 つ覚える。書けない時は何もしない。"""
    path = store_path(platform_root)
    account = key.split(":", 1)[0]
    kept = {name: value for name, value in _read(path).items() if name.split(":", 1)[0] != account}
    kept[key] = yardstick
    _write(path, kept)


def save_now(platform_root: str, account: str, yardstick: float) -> None:
    """口座の今の物差しを上書きする (ほかの口座の値は残す)。書けない時は何もしない。"""
    path = os.path.join(platform_root, *NOW_PARTS)
    stored = _read(path)
    if stored.get(account) == yardstick:
        return
    stored[account] = yardstick
    _write(path, stored)


def _read(path: str) -> dict:
    try:
        with open(path, encoding="utf-8") as handle:
            stored = json.load(handle)
    except (OSError, ValueError):
        return {}
    return stored if isinstance(stored, dict) else {}


def _write(path: str, values: dict) -> None:
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path + ".tmp", "w", encoding="utf-8") as handle:
            json.dump(values, handle)
        os.replace(path + ".tmp", path)
    except OSError:
        return
