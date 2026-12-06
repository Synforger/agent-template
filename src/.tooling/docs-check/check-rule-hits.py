#!/usr/bin/env python3
"""発火記録の書き漏らし検査。

なぜ要るか: 発火実績は「どのルールを捨てるか」 の唯一の根拠なので、 書かれない session が
あるとその根拠が欠ける。 欠けたまま容量が詰まると、 結局「古いものから捨てる」 に戻る。

検査対象は「その階層が記録を書き始めた日以降」 で、 「古い締めが発話の行き先 (`session-NN-operator-routes.txt`) を
書き始めた日より前」 の session だけ。 前者は機構より前の journal を遡って責めないため、 後者はその日から記録が
締めの義務でなくなるため (= ルールが効いた時に書く)。 どちらも基準日を code に書かないための決め方でもある。
今の締めは行き先を書かないので、 行き先の file がどこにも無いエージェントでは、 記録は義務でなく何も出さない
(= 昔の行き先の file を持つ journal だけが、 その日より前の窓を持つ)。

走らせ方: python3 .tooling/docs-check/check-rule-hits.py
出力: 1 行 1 件の `<journal .md path>`。 終了コードは常に 0 (= 判定は呼び出し側)。
"""
import glob
import os
import re
import sys
from pathlib import Path

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, ".tooling", "lib"))
from tier_paths import tier_files  # noqa: E402

#: 根の物と、 全階層 (= プロジェクトとサブプロ、 何段でも) の folder からの相対
JOURNAL_GLOB = "journal/*/session-*.md"
SESSION_RE = re.compile(r"/(\d{4}-\d{2}-\d{2})/session-(\d+)\.md$")


def main() -> int:
    sessions = []  # (tier, date, nn, rel path)
    journals = sorted(glob.glob(os.path.join(ROOT, JOURNAL_GLOB)))
    journals += map(str, tier_files(Path(ROOT), JOURNAL_GLOB, with_templates=True))
    for p in journals:
        rel = os.path.relpath(p, ROOT)
        m = SESSION_RE.search("/" + rel)
        if not m:
            continue
        tier = rel.split("/journal/")[0]
        tier = "" if tier == rel else tier
        sessions.append((tier, m.group(1), m.group(2), rel))

    # 階層ごとに「記録を書き始めた日」 を出す
    started = {}
    for tier, date, nn, rel in sessions:
        hits = os.path.join(ROOT, os.path.dirname(rel), f"session-{nn}-rule-hits.jsonl")
        if os.path.exists(hits):
            prev = started.get(tier)
            if prev is None or date < prev:
                started[tier] = date

    # 締めが行き先を書き始めた日 (どの階層の物でも)。 この日からは記録が無くても数えない
    ended = min((date for _, date, nn, rel in sessions
                 if os.path.exists(os.path.join(ROOT, os.path.dirname(rel), f"session-{nn}-operator-routes.txt"))),
                default=None)

    missing = []
    if ended is None:
        return 0  # 行き先の file がどこにも無い = 記録が締めの義務だった時期が無い
    for tier, date, nn, rel in sessions:
        start = started.get(tier)
        if not start or date < start or (ended and date >= ended):
            continue  # その階層はまだ記録を始めていない / 機構より前の session / 記録が締めの義務でない
        hits = os.path.join(ROOT, os.path.dirname(rel), f"session-{nn}-rule-hits.jsonl")
        if not os.path.exists(hits):
            missing.append(rel)

    for rel in missing:
        print(rel)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:  # fail-open
        print(f"check-rule-hits: {e}", file=sys.stderr)
        sys.exit(0)
