#!/usr/bin/env python3
"""操作者の発話の「？」を、 週が明けた後の最初の起動で 1 回だけ起動の検査の 1 行にする入口 (= startup-status.sh が呼ぶ)。

  python3 .tooling/startup/question_marks.py --root <agent の folder>

数える元は、 その階層とその下の階層の `journal/<日付>/session-*-operator-words.jsonl` (= 操作者が直に打った発話。 機械が貼った束は入らない)。
`normal` はエージェントの全階層、 それ以外は `AGENT_TIER` の階層とその下だけ。 直前の月曜から日曜までの 1 週と、 その前の 1 週を並べ、
素の割合だけ出して線は引かない (= 決まりや skill を入れた後に「？」が減ったかを見る物差し)。
同じ週と階層は、 この機械の `$AGENT_PLATFORM_ROOT/state/question-marks.jsonl` に印を残して 2 度目からは黙る。
発話が 1 本も読めない週は何も出さず、 印も残さない。 読めない・書けない時も黙る (= 起動を止めない)。
試験は `QUESTION_MARKS_TODAY` (今日) と `AGENT_PLATFORM_ROOT` (印の置き場) で差し替える。 試験は tests/test-question-marks.sh。
"""
import json
import os
import sys
from datetime import date, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from question_counts import count_utterances, last_full_week, summary, week_label  # noqa: E402
from tier_paths import child_tiers  # noqa: E402

NORMAL = "normal"
WORDS_GLOB = "session-*-operator-words.jsonl"


def today() -> date:
    """今日 (= 試験は `QUESTION_MARKS_TODAY` で差し替える)。"""
    override = os.environ.get("QUESTION_MARKS_TODAY")
    return date.fromisoformat(override) if override else date.today()


def mark_file() -> Path:
    """週ごとの印の file。"""
    root = os.environ.get("AGENT_PLATFORM_ROOT")
    base = Path(root) / "state" if root else Path.home() / ".local" / "state"
    return base / "question-marks.jsonl"


def tier_and_below(folder: Path) -> list[Path]:
    """階層の folder と、 その下の階層 (= `subprojects/` を何段でも)。 `normal` は呼ぶ側が `projects/` を渡す。"""
    found = [folder]
    for child in child_tiers(folder / "subprojects"):
        found += tier_and_below(child)
    return found


def tier_folders_of(root: Path, tier: str) -> list[Path]:
    """この階層が読んでよい journal の持ち主の folder。 `normal` は agent の全階層。"""
    if tier != NORMAL:
        return tier_and_below(root / tier)
    found = [root]
    for project in child_tiers(root / "projects"):
        found += tier_and_below(project)
    return found


def week_texts(folders: list[Path], first: date, last: date) -> list[str]:
    """`first` から `last` まで (= 両端を含む) の日付の journal の、 操作者の発話の文 (= 読めない行と review の行は飛ばす)。"""
    texts: list[str] = []
    for folder in folders:
        for offset in range((last - first).days + 1):
            day = first + timedelta(days=offset)
            for path in sorted((folder / "journal" / day.isoformat()).glob(WORDS_GLOB)):
                try:
                    lines = path.read_text(encoding="utf-8").splitlines()
                except OSError:
                    continue
                for line in lines:
                    try:
                        row = json.loads(line)
                    except ValueError:
                        continue
                    if isinstance(row, dict) and isinstance(row.get("text"), str) and "source" not in row:
                        texts.append(row["text"])
    return texts


def already_said(key: str) -> bool:
    """この週と階層の行を、 この機械で出したか。"""
    try:
        return any(json.loads(line).get("key") == key for line in mark_file().read_text(encoding="utf-8").splitlines() if line.strip())
    except (OSError, ValueError):
        return False


def remember(key: str) -> None:
    """この週と階層の行を出した印を残す。"""
    path = mark_file()
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8") as file:
        file.write(json.dumps({"key": key}, ensure_ascii=False) + "\n")


def main(argv: list[str]) -> int:
    try:
        root = Path(argv[argv.index("--root") + 1]) if "--root" in argv else Path(__file__).resolve().parents[2]
        tier = os.environ.get("AGENT_TIER") or NORMAL
        first, last = last_full_week(today())
        key = f"{root.name}:{tier}:{week_label(first)}"
        if already_said(key):
            return 0
        folders = tier_folders_of(root, tier)
        this_week = count_utterances(week_texts(folders, first, last))
        if not this_week["utterances"]:
            return 0
        before = count_utterances(week_texts(folders, first - timedelta(days=7), last - timedelta(days=7)))
        line = f"question_marks: {summary(week_label(first), this_week)}"
        if before["utterances"]:
            line += f"; before: {summary(week_label(first - timedelta(days=7)), before)}"
        print(line)
        remember(key)
    except Exception:  # noqa: BLE001  起動の検査は止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
