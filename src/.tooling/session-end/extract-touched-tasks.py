#!/usr/bin/env python3
"""この session で触った Deck の行の一覧を、 会話の記録から出し、 経緯 (`log.md`) を足していない行があれば赤にする (= LLM 不使用)。

用途: 終了手順 Step 1。 一覧の「書いた」行ごとに `tabs deck log <番号> --what …` で 1 件足してから、 `close-checks.sh` の `touched-tasks` で確かめる。
操作者の発話を拾う `extract-operator-words.py` と同じ形で、 今の session の記録 (= `CLAUDE_CODE_SESSION_ID` で引いた 1 本) だけを読む。
触った行の判定は `touched_tasks.py`。

使い方:
    python3 .tooling/session-end/extract-touched-tasks.py [--except <番号>...] [--transcript FILE] [--root DIR]

- `--except` = 経緯を足さなくてよい行の番号 (= 目標と、 親がタスクでない依頼の行は `tabs deck log` が断る。 外した理由は段の `log.md` の 1 件に書く)
- `--transcript` = 読む記録を指す (= 無ければ今の session の記録)

出力は 1 行 1 つの行で `<帳面>#<番号>  <書いた|読んだ>  命令: <打った命令>  言及 <n>  最後 <HH:MM>  経緯: <済|未>`。
最後の行は `touched-tasks: OK` か `touched-tasks: RED (<経緯が未の「書いた」行の番号>)`。 赤は終了コード 1、 記録が無いのも 1。
"""

from __future__ import annotations

import argparse
import os
import sys
from collections.abc import Sequence
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(DEFAULT_ROOT / ".tooling" / "lib"))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from client_openings import all_openings  # noqa: E402
from operator_words import parse_rows, utterance_text  # noqa: E402
from session_transcript import find_transcript  # noqa: E402
from touched_tasks import KIND_WROTE, TouchedRow, touched_rows, unlogged  # noqa: E402

NO_RECORD_CODE = 1


def row_line(row: TouchedRow) -> str:
    """一覧の 1 行。"""
    verbs = ",".join(dict.fromkeys(row.verbs)) or "-"
    at = f"{row.at:%H:%M}" if row.at else "--:--"
    logged = "済" if row.is_logged else ("未" if row.kind == KIND_WROTE else "-")
    return f"{row.label}  {row.kind}  命令: {verbs}  言及 {row.mentions}  最後 {at}  経緯: {logged}"


def main(argv: Sequence[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--except", dest="excepted", nargs="*", type=int, default=[])
    parser.add_argument("--transcript", type=Path)
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT)
    arguments = parser.parse_args(argv)

    path = arguments.transcript
    if path is None:
        path, _ = find_transcript(arguments.root.resolve(), Path.home(), os.environ.get("CLAUDE_CODE_SESSION_ID"))
    if path is None or not path.is_file():
        print("touched-tasks: 会話の記録が見つからない (session の中で流す)", file=sys.stderr)
        return NO_RECORD_CODE
    openings = tuple(all_openings())
    with path.open(encoding="utf-8", errors="replace") as handle:
        rows = touched_rows(parse_rows(handle), lambda record: utterance_text(record, openings))

    for row in rows:
        print(row_line(row))
    missing = unlogged(rows, arguments.excepted)
    if missing:
        print(f"touched-tasks: RED (経緯が未の書いた行 {len(missing)} 本: {' '.join(str(row.number) for row in missing)})")
        return 1
    print(f"touched-tasks: OK ({len(rows)} rows)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
