#!/usr/bin/env python3
"""起動で読む journal と言葉を出す: 全文で読む 1 本、ほかのタブが書いた物の一覧、直近の「決めた事」の束 (起動の手順がエージェントの根で打つ)。

使い方: `python3 .tooling/startup/journal_index.py [--tier TIER] [--tab ID] [--pc LABEL] [--grep WORD]`
- エージェントの根は、打った folder
- 階層は `--tier`、無ければ環境変数 `AGENT_TIER` (無ければ `normal`)。journal の folder は、`normal` なら根の
  `journal/`、ほかは `<階層>/journal/`。読むのは日付の folder の `session-NN.md` だけ
- タブは `--tab`、無ければ環境変数 `PWA_SID`
- 機械は `--pc`、無ければ起動の検査の `PC:` 行と同じ label (`.tooling/startup/pc-labels.txt` を機械の名前で引く)。
  label が引けない機械では、機械で絞らずに、その旨を stderr に 1 行出す

選び方 (新しさは日付、同じ日は session の番号):
- 全文の 1 本は、自分のタブ (`tab:` が自分) の最新。自分の物が無ければ、その階層・その機械の最新
- 一覧は、同じ階層・同じ機械のほかのタブが書いた物。自分の journal の数で基準が変わる
  - 2 本以上: 自分の 1 つ前より後の物 (今締めた会話が始まった頃から。会話の間に締めた fork を落とさないため)
  - 1 本: その後の物の全部と、その前の直近 2 本
  - 無し: 全文の 1 本より前の 2 本
  並びは、自分から分かれた fork (`forked_from:` が自分) を先頭に、ほかは新しい順
- `tab:` の無い journal はほかのタブの物として数え、`pc:` の無い journal は機械で外さない
- 決めた事は、全文の 1 本より前の、同じ階層・同じ機械の直近 3 本 (どのタブの物でも) の `## 決まった設計と決めた事` の節 (過去の journal の `## 決めた事` も同じに読む)。
  空でない行を、新しい journal から順に、全部で 40 行まで出す

出すのは次の形 (一覧の description は 1 文目だけ):

    journal_full: <path>  (自分のタブの最新 | 自分の journal が無いので階層の最新)
    journal_others: <N> 本 (<自分の 1 つ前の journal> の後に、同じ階層・同じ機械のほかのタブが書いた物)
    - [fork] <date> session-<NN> <tab> — <description の 1 文> (<path>)
    - <date> session-<NN> <tab または -> — <description の 1 文> (<path>)
    decisions: <N> 行 (全文の 1 本より前の直近 3 本の「決めた事」。新しい順)
    - <date> session-<NN>: <決めた事の 1 行>
    elapsed: <秒>s

40 行に収まらない時は、`decisions:` の行の括弧の中に省いた行の数を足す。

`--grep WORD` は、起動では読ませない「手を打つ前に過去の決めを引く」口 (上の選び方は使わない)。WORD (大文字小文字を
区別しない部分一致) を含む行を、`<path>:<行>: <1 行>` で出す。引く先は 2 つ。見る階層は `--tier` とその親の階層 (`normal` まで)。
- 全部の journal の `## 決めた事` と `## 決まった設計と決めた事` の節の中 (新しい順)
- `plans/` の本文全部 (`_archive/` と `later.md` を含む。path 順)
それぞれ 40 行まで出し、超えた分は行数だけ言う (語を絞って打ち直す)。出す形:

    grep: 「<WORD>」 見た階層: <階層>, <親の階層>...
    journal 決めた事: <N> 行
    - <path>:<行>: <1 行>
    plans: <N> 行
    - <path>:<行>: <1 行>
    elapsed: <秒>s

2 行目の括弧は、自分の journal が 1 本の時は
`(<全文の 1 本> より後の全部と、前の直近 2 本まで。自分の journal が 1 本だけなので)`、無い時は
`(<全文の 1 本> より前の物。自分の journal が無いので直近を出す)`。journal が 1 本も無い時の path は `-`。
階層の folder が無い時は、理由を stderr に出して 2 で終わる。

この file は読み書きと入口。選び方と出す行を作る関数は file に触らない。1 つの命令の分で小さいので 1 file に置く
(規則の「役割ごとに file」から外れる理由)。
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import time
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from tier_paths import lineage  # noqa: E402

NORMAL_TIER = "normal"
JOURNAL_DIR = "journal"
PC_LABELS_PATH = ".tooling/startup/pc-labels.txt"
# 起動の検査 (startup-status.sh) と同じ順で機械の名前を訊く
HOST_COMMANDS = (("scutil", "--get", "LocalHostName"), ("hostname", "-s"))
HOST_TIMEOUT_S = 10
DATE_FOLDER = re.compile(r"\d{4}-\d{2}-\d{2}")
SESSION_FILE = re.compile(r"session-(\d+)\.md")
FIELD_LINE = re.compile(r"([A-Za-z_]+):(.*)")
FRONTMATTER_MARK = "---"
# 雛形の埋め忘れは、値が無い物として扱う
PLACEHOLDER_PREFIX = "{{"
SENTENCE_END = "。"
OPENING_BRACKETS = "「『（("
CLOSING_BRACKETS = "」』）)"
# 基準にする 1 つ前の自分の journal が無い時に、全文の 1 本より前から一覧へ出す数
EARLIER_COUNT = 2
NO_VALUE = "-"
NO_DESCRIPTION = "(description 無し)"
DECISIONS_HEADING = re.compile(r"##\s+(?:決まった設計と)?決めた事(?![^\s(（])")
SECTION_END = re.compile(r"#{1,2}\s")
LIST_MARK = re.compile(r"^[-*]\s*")
# 決めた事を束ねる journal の数と、出す行の上限
DECISION_JOURNALS = 3
DECISION_LINES = 40
# 決めた事の 1 行の長さの上限。起動で毎回読む束を軽くし、全文は journal の file と `--grep` で引く
DECISION_TEXT_LIMIT = 200
PLANS_DIR = "plans"
# `--grep` が 1 つの出所 (決めた事・plans) ごとに出す行の上限と、1 行の長さの上限
GREP_LINES = 40
GREP_TEXT_LIMIT = 120


@dataclass(frozen=True)
class Journal:
    """journal 1 本の、選ぶ時と一覧に出す時に使う欄。無い欄は空文字。"""

    path: str
    date: str
    session: int
    name: str
    tab: str
    forked_from: str
    pc: str
    description: str
    decisions: tuple[str, ...] = ()

    @property
    def order(self) -> tuple[str, int]:
        """新しさの順の鍵。"""
        return (self.date, self.session)


@dataclass(frozen=True)
class Selection:
    """起動で読む物。`full` は全文の 1 本、`baseline` は自分の 1 つ前の journal、`others` は一覧に並べる順。"""

    full: Journal | None
    is_own: bool
    baseline: Journal | None
    others: list[Journal]
    tab: str
    earlier: tuple[Journal, ...] = ()


def journal_folder(tier: str) -> str:
    """階層の journal の folder (エージェントの根からの path)。"""
    return JOURNAL_DIR if tier == NORMAL_TIER else f"{tier}/{JOURNAL_DIR}"


def frontmatter_fields(text: str) -> dict[str, str]:
    """file の頭の `---` に挟まれた `欄: 値` の行。閉じていなければ空。"""
    lines = text.splitlines()
    if not lines or lines[0].strip() != FRONTMATTER_MARK:
        return {}
    fields: dict[str, str] = {}
    for line in lines[1:]:
        if line.strip() == FRONTMATTER_MARK:
            return fields
        found = FIELD_LINE.fullmatch(line.rstrip())
        if not found:
            continue
        value = found.group(2).strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        fields[found.group(1)] = "" if value.startswith(PLACEHOLDER_PREFIX) else value
    return {}


def decision_entries(text: str) -> tuple[tuple[int, str], ...]:
    """本文の `## 決まった設計と決めた事` (旧い `## 決めた事` も) の節の、空でない行の (行番号, 行)。行頭の箇条の印は外す。節が無ければ空。"""
    found: list[tuple[int, str]] = []
    inside = False
    for number, line in enumerate(text.splitlines(), start=1):
        if SECTION_END.match(line):
            inside = bool(DECISIONS_HEADING.match(line))
            continue
        if inside:
            bare = LIST_MARK.sub("", line.strip())
            if bare:
                found.append((number, bare))
    return tuple(found)


def decision_lines(text: str) -> tuple[str, ...]:
    """`decision_entries` の行だけ (行番号を除く)。"""
    return tuple(line for _, line in decision_entries(text))


def parse_journal(path: str, date: str, session: int, text: str) -> Journal:
    """journal の本文から `Journal` を作る。"""
    fields = frontmatter_fields(text)
    return Journal(
        path=path, date=date, session=session, name=Path(path).stem,
        tab=fields.get("tab", ""), forked_from=fields.get("forked_from", ""),
        pc=fields.get("pc", ""), description=fields.get("description", ""),
        decisions=decision_lines(text),
    )


def first_sentence(text: str) -> str:
    """文の 1 文目 (句点は付けない)。かぎ括弧と丸括弧の中の句点では切らない。"""
    depth = 0
    for index, char in enumerate(text):
        if char in OPENING_BRACKETS:
            depth += 1
        elif char in CLOSING_BRACKETS:
            depth = max(depth - 1, 0)
        elif char == SENTENCE_END and depth == 0:
            return text[:index]
    return text


def is_own_fork(journal: Journal, tab: str) -> bool:
    """`tab` のタブから分かれた fork が書いた物か。"""
    return bool(tab) and journal.forked_from == tab


def select(journals: Sequence[Journal], tab: str, pc: str) -> Selection:
    """1 つの階層の journal から、全文の 1 本と一覧を選ぶ。`pc` が空なら機械で絞らない。"""
    newest_first = sorted(journals, key=lambda journal: journal.order, reverse=True)
    own = [journal for journal in newest_first if tab and journal.tab == tab]
    here = [journal for journal in newest_first if not (pc and journal.pc and journal.pc != pc)]
    theirs = [journal for journal in here if not (tab and journal.tab == tab)]
    full = own[0] if own else next(iter(here), None)
    baseline = own[1] if len(own) > 1 else None
    if baseline:
        others = [journal for journal in theirs if journal.order > baseline.order]
    elif own:
        later = [journal for journal in theirs if journal.order > own[0].order]
        earlier = [journal for journal in theirs if journal.order < own[0].order]
        others = later + earlier[:EARLIER_COUNT]
    else:
        others = here[1:1 + EARLIER_COUNT]
    # 並べ替えは安定なので、fork の中と、ほかの中は新しい順のまま
    others.sort(key=lambda journal: not is_own_fork(journal, tab))
    earlier = [journal for journal in here if full and journal.order < full.order][:DECISION_JOURNALS]
    return Selection(full=full, is_own=bool(own), baseline=baseline, others=others, tab=tab, earlier=tuple(earlier))


def report_lines(selection: Selection) -> list[str]:
    """出力の行 (所要時間の行を除く)。"""
    full = selection.full
    if full is None:
        return [f"journal_full: {NO_VALUE}  (この階層・この機械の journal が無い)",
                "journal_others: 0 本 (journal が無い)"]
    reason = "自分のタブの最新" if selection.is_own else "自分の journal が無いので階層の最新"
    if selection.baseline:
        scope = f"{selection.baseline.path} の後に、同じ階層・同じ機械のほかのタブが書いた物"
    elif selection.is_own:
        scope = f"{full.path} より後の全部と、前の直近 {EARLIER_COUNT} 本まで。自分の journal が 1 本だけなので"
    else:
        scope = f"{full.path} より前の物。自分の journal が無いので直近を出す"
    lines = [f"journal_full: {full.path}  ({reason})",
             f"journal_others: {len(selection.others)} 本 ({scope})"]
    for journal in selection.others:
        mark = "[fork] " if is_own_fork(journal, selection.tab) else ""
        summary = first_sentence(journal.description) or NO_DESCRIPTION
        lines.append(f"- {mark}{journal.date} {journal.name} {journal.tab or NO_VALUE} — {summary} ({journal.path})")
    return lines


def decision_report(earlier: Sequence[Journal]) -> list[str]:
    """`earlier` (新しい順) の決めた事を束ねた出力の行。"""
    bundled = [f"- {journal.date} {journal.name}: {clipped(line, DECISION_TEXT_LIMIT)}"
               for journal in earlier for line in journal.decisions]
    left_out = len(bundled) - DECISION_LINES
    note = f"。古い方の {left_out} 行は省いた" if left_out > 0 else ""
    shown = bundled[:DECISION_LINES]
    head = f"decisions: {len(shown)} 行 (全文の 1 本より前の直近 {DECISION_JOURNALS} 本の「決めた事」。新しい順{note})"
    return [head, *shown]


def clipped(line: str, limit: int) -> str:
    """`line` を `limit` 字までにし、切った時は末尾に `…` を付ける。"""
    return f"{line[:limit]}{'…' if len(line) > limit else ''}"


def label_for_host(labels: str, host: str) -> str:
    """`pc-labels.txt` の本文から機械の label を引く。無ければ空文字。"""
    for line in labels.splitlines():
        words = line.split()
        if not line.startswith("#") and len(words) > 1 and words[0] == host:
            return words[1]
    return ""


def host_name() -> str:
    """この機械の名前。どの命令でも訊けなければ空文字。"""
    for command in HOST_COMMANDS:
        try:
            done = subprocess.run(command, capture_output=True, text=True, timeout=HOST_TIMEOUT_S, check=False)
        except (OSError, subprocess.TimeoutExpired):
            continue
        if done.returncode == 0:
            return done.stdout.strip()
    return ""


def load_pc_label(root: Path) -> str:
    """この機械の label。表が無い・表に無い時は空文字。"""
    try:
        labels = (root / PC_LABELS_PATH).read_text(encoding="utf-8")
    except FileNotFoundError:
        return ""
    return label_for_host(labels, host_name())


def journal_files(root: Path, folder: str) -> list[tuple[Path, str, int]]:
    """`folder` の日付の folder にある journal の (path, 日付, 番号)。順は決めない。"""
    found: list[tuple[Path, str, int]] = []
    for path in (root / folder).glob("*/session-*.md"):
        numbered = SESSION_FILE.fullmatch(path.name)
        if numbered and DATE_FOLDER.fullmatch(path.parent.name):
            found.append((path, path.parent.name, int(numbered.group(1))))
    return found


def load_journals(root: Path, folder: str) -> list[Journal]:
    """`folder` の日付の folder にある journal を全部読む。"""
    return [parse_journal(path.relative_to(root).as_posix(), date, session,
                          path.read_text(encoding="utf-8", errors="replace"))
            for path, date, session in journal_files(root, folder)]


def tier_and_parents(tier: str) -> list[str]:
    """階層と、その親の階層 (下の段 → 上の段 → … → `normal`)。自分が先頭。段は `lib/tier_paths.py` の文法。"""
    return [each or NORMAL_TIER for each in lineage("" if tier == NORMAL_TIER else tier)]


def matching_lines(word: str, path: str, entries: Sequence[tuple[int, str]]) -> list[str]:
    """(行番号, 行) の並びのうち `word` を含む行を `<path>:<行>: <1 行>` にする (大文字小文字を区別しない)。"""
    lowered = word.casefold()
    return [f"{path}:{number}: {clipped(line, GREP_TEXT_LIMIT)}"
            for number, line in entries if lowered in line.casefold()]


def plan_hits(root: Path, folder: str, word: str) -> list[str]:
    """`folder` (`plans/`) の本文全部 (`_archive/` を含む) で `word` を含む行。path 順。"""
    hits: list[str] = []
    for path in sorted((root / folder).rglob("*.md")):
        text = path.read_text(encoding="utf-8", errors="replace")
        hits += matching_lines(word, path.relative_to(root).as_posix(), list(enumerate(text.splitlines(), start=1)))
    return hits


def decision_hits(root: Path, folder: str, word: str) -> list[tuple[tuple[str, int], list[str]]]:
    """`folder` の journal の決めた事で `word` を含む行を、journal ごとの (新しさの鍵, 行の並び) にして返す。"""
    found = []
    for path, date, session in journal_files(root, folder):
        text = path.read_text(encoding="utf-8", errors="replace")
        hits = matching_lines(word, path.relative_to(root).as_posix(), decision_entries(text))
        if hits:
            found.append(((date, session), hits))
    return found


def capped(hits: Sequence[str]) -> list[str]:
    """出す行の上限で切り、超えた分は 1 行で言う。"""
    shown = [f"- {hit}" for hit in hits[:GREP_LINES]]
    left_out = len(hits) - GREP_LINES
    return shown + ([f"  … 残り {left_out} 行は省いた (語を絞って打ち直す)"] if left_out > 0 else [])


def grep_report(root: Path, tier: str, word: str) -> list[str]:
    """`--grep` の出力の行 (所要時間の行を除く)。階層と親の階層の journal の決めた事と plans の本文を引く。"""
    tiers = tier_and_parents(tier)
    decisions: list[tuple[tuple[str, int], list[str]]] = []
    plans: list[str] = []
    for each in tiers:
        decisions += decision_hits(root, journal_folder(each), word)
        plans += plan_hits(root, PLANS_DIR if each == NORMAL_TIER else f"{each}/{PLANS_DIR}", word)
    # 並べ替えは安定なので、同じ日の同じ番号は階層の近い順のまま
    decisions.sort(key=lambda found: found[0], reverse=True)
    journal_lines = [line for _, hits in decisions for line in hits]
    return [f"grep: 「{word}」 見た階層: {', '.join(tiers)}",
            f"journal 決めた事: {len(journal_lines)} 行", *capped(journal_lines),
            f"plans: {len(plans)} 行", *capped(plans)]


def main(argv: Sequence[str]) -> int:
    """引数と環境を読んで、起動で読む journal を出す。"""
    started = time.monotonic()
    parser = argparse.ArgumentParser(description="起動で読む journal (全文の 1 本と、ほかのタブの一覧) を出す")
    parser.add_argument("--tier", default=os.environ.get("AGENT_TIER") or NORMAL_TIER, help="階層")
    parser.add_argument("--tab", default=os.environ.get("PWA_SID", ""), help="自分のタブの id")
    parser.add_argument("--pc", help="この機械の label")
    parser.add_argument("--grep", metavar="WORD", help="起動の選び方の代わりに、全部の journal の決めた事と plans の本文から WORD を引く")
    args = parser.parse_args(argv)

    root = Path.cwd()
    tier = args.tier.strip("/")
    # `normal` の階層の folder は根そのものなので、根を取り違えていないかは journal/ の有無で見る
    expected = root / (JOURNAL_DIR if tier == NORMAL_TIER else tier)
    if not expected.is_dir():
        print(f"journal_index: {expected} が無い (エージェントの根で打ち、階層の名前を確かめる)", file=sys.stderr)
        return 2
    if args.grep:
        for line in grep_report(root, tier, args.grep):
            print(line)
        print(f"elapsed: {time.monotonic() - started:.1f}s")
        return 0
    pc = args.pc if args.pc is not None else load_pc_label(root)
    if not pc:
        print(f"journal_index: この機械の label が {PC_LABELS_PATH} から引けないので、機械で絞らない", file=sys.stderr)

    selection = select(load_journals(root, journal_folder(tier)), args.tab, pc)
    for line in [*report_lines(selection), *decision_report(selection.earlier)]:
        print(line)
    print(f"elapsed: {time.monotonic() - started:.1f}s")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
