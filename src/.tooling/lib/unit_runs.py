"""計画の単位の始まりと終わりの記録 (`$AGENT_PLATFORM_ROOT/state/plan-run/units.jsonl`) を読み書きする。

1 行 1 件で、始まり (`event=start`) は単位の番号・時刻・タブを、終わり (`event=end`) はそれに実績 (その間の会話の $ と
公式の % に直した値) を足して持つ。追記だけで書き換えない (打ち直しは新しい行で、読む側が最後の行を使う)。
呼ぶのは work/plan_run.py。中の判定 (どの行が今の始まりか・実績の中央値) は lib/plan_units.py。
"""

import json
import os

from usage_records import platform_root

RUNS_FILE = os.path.join("state", "plan-run", "units.jsonl")


def runs_path() -> str:
    return os.path.join(platform_root(), RUNS_FILE)


def load_runs() -> list[dict]:
    """記録の全部の行を古い順に返す。file が無ければ空。"""
    rows: list[dict] = []
    try:
        with open(runs_path(), encoding="utf-8") as handle:
            for line in handle:
                try:
                    rows.append(json.loads(line))
                except ValueError:
                    continue
    except OSError:
        pass
    return rows


def add_run(row: dict) -> None:
    """1 行を足す。置き場の folder が無ければ作る。"""
    path = runs_path()
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "a", encoding="utf-8") as handle:
        handle.write(json.dumps(row, ensure_ascii=False) + "\n")
