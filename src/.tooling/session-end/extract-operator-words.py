#!/usr/bin/env python3
"""この session で操作者が打った言葉を、 作った物の path つきで journal の隣に書き出す (= LLM 不使用)。

用途: 終了手順 Step 1。 拾った行を 1 から番号を付けて stdout に `<n> <ts> <本文の頭 60 字>` で出し、 エージェントは
番号ごとに段の `log.md` の 1 件の `### 言われた事` へ 1 行書く (= `.claude/skills/session-end/SKILL.md`。 抜けは `check_log_words.py` が見る)。
`close-checks.sh` も照合の直前に流し直して、 後から打たれた発話を足す。 この script は拾うだけで、 行き先は判定しない。

使い方:
    python3 .tooling/session-end/extract-operator-words.py <journal-dir> [--nn <NN>]
    python3 .tooling/session-end/extract-operator-words.py <journal-dir> --all-sessions --out <file>
    python3 .tooling/session-end/extract-operator-words.py <journal-dir> --print-nn

- `<journal-dir>` = 当 session が touch した階層の journal (= `journal` / `tiers/<A>/journal` / `tiers/<A>/tiers/<B>/journal` / …)。 階層の名前は
  この path から決まる (`journal` は `normal`)。 親とサブの両方を触った時は階層ごとに 1 回ずつ流す
- `--nn` = この session の journal の番号。 無ければ次の番号。 書き出し先は
  `<journal-dir>/<日付>/session-<NN>-operator-words.jsonl`
- `--print-nn` = 次の番号を 2 桁の 1 行で出して終わる (= 終了手順 Step 0 の採番。 発話は拾わない)。 次の番号はその日の
  journal (.md) と、 段の `log.md` (= `<journal-dir>` の 1 つ上) の今日の見出しの 1 件が持つ `- 回: <番号>` の最大 + 1 で、 手元と、
  `git fetch` した upstream の同じ物 (= もう 1 台が push した分) の両方を数える。 repo の外・upstream の無い repo・fetch の失敗は手元だけで数える
- `--all-sessions` = 過去の分を一度に拾う口。 読むのは、 この機械の全口座の記録 (= `~/.claude*`。 link で同じ実体なら 1 本) のうち、
  その階層の持ち物の session だけ (= 通った階層がその階層と上の段だけ。 判定は `lib/session_scope.py`)。 書き出し先は `--out`
- `--out` = 書き出し先を指定する
- `--root` = エージェントの folder (= 無ければこの script の置き場から決める)。 記録の作業 folder の突き合わせに使う

読むのは自分のタブの記録だけ。 今の session は session id で引いた 1 本 (`lib/session_transcript.py`) で、 エージェントの
folder の外と境界の外の session は読まない。

番号は書き出し先の行の順なので、 流し直しても変わらず、 新しい発話は後ろに足される。 `--all-sessions` では番号の一覧を出さない。

1 行 1 発話 `{"ts", "session", "tier", "text", "artifacts": [...]}`。 同じ session と ts の行は 2 度書かない。
`artifacts` は指す file の絶対の path で、 チャットに出た書き方の起点 (= 作業 folder・階層・`pages/`・タブの folder) から解き、
どの起点からも在る file に当たらない path は落とす (`artifact_resolver`)。
今の session では、この session の発話に添えたスライドの file の folder の `.pptx-agent-maker/reviews.jsonl`
(資料の道具が PowerPoint の直しを取り込んだ記録) のうち、この session が始まった後の行も、`"source": "review"` を付けて並べる。
操作者の発話の判定は `lib/operator_words.py`。 Deck の画面で操作者が打った答えは、 知らせ (`<deck-notice kind="answered">`) が指す行の答えを
`lib/deck_answers.py` が `tabs deck show --json` から読んで拾う (= 知らせの時刻の発話として)。
git に載せない階層の名前 (= `lib/local_tier_names.py`。 大小を問わない) と、 もう 1 台の機械だけが知る名前
(= `rules/local-terms/` の塩つき hash の一覧。 `lib/peer_terms.py`) は、 行の文字列の中で `<会社の階層>` に伏せて書く。
派生が `<root>/.tooling/session-end/mask-terms-local.sh` を持つ時は、 それを `bash` で打ち、 出た正規表現 (= 1 行に 1 本。 大小を問わない) に当たる所も同じく伏せる
(= 伏せる語の境界を、 派生の検出と同じ 1 か所に置くための口。 script が無い派生は何も足さない)。
書き出し先が git に無視される場所 (= その階層の journal) の時は伏せない。 git が答えられなければ、 一覧が読めなければ、 script が失敗するか組めない行を出せば、 何も書かずに止まる
(= エラーの文は行の番号だけを出し、 正規表現の中身は出さない)。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from collections.abc import Callable, Iterator, Sequence
from datetime import datetime
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(DEFAULT_ROOT / ".tooling" / "lib"))

from client_openings import all_openings  # noqa: E402
from local_tier_names import ignored_paths, local_tier_names  # noqa: E402
from deck_answers import deck_answer  # noqa: E402
from operator_words import deck_folders, first_time, numbered_lines, operator_words, parse_rows, review_entries, working_folders  # noqa: E402
from peer_terms import PeerList, load_peers, mask, own_machine  # noqa: E402
from session_scope import belongs_to  # noqa: E402
from session_transcript import find_transcript, machine_transcripts  # noqa: E402

USAGE_ERROR = 2
NN_PATTERN = re.compile(r"(0?[1-9]|[1-9][0-9])")
SESSION_FILE = re.compile(r"session-0*(\d+)\.md$")
LOG_SESSION_LINE = re.compile(r"-\s*回:\s*0*(\d+)")
LOG_NAME = "log.md"
JOURNAL_DIR_NAME = "journal"
NORMAL_TIER = "normal"
MASKED_NAME = "<会社の階層>"
# 派生が伏せる語の正規表現を出す script (= 根からの path)。 無い派生は何も足さない
MASK_TERMS_SCRIPT = Path(".tooling") / "session-end" / "mask-terms-local.sh"
MASK_TERMS_TIMEOUT_SECONDS = 30
# fetch の実測 2.4 秒 × 約 12。 返らない回線で締めを止めない
GIT_TIMEOUT_SECONDS = 30


def fail(message: str, code: int = USAGE_ERROR) -> None:
    print(f"ERROR: {message}", file=sys.stderr)
    sys.exit(code)


def tier_of(journal_dir: Path, root: Path) -> str:
    """journal の folder が属する階層の名前 (= `AGENT_TIER` の値)。"""
    if journal_dir.name != JOURNAL_DIR_NAME:
        fail(f"{journal_dir} is not a journal folder (the argument is the tier's journal, e.g. journal / tiers/<A>/journal / tiers/<A>/tiers/<B>/journal)")
    try:
        relative = journal_dir.parent.relative_to(root)
    except ValueError:
        fail(f"{journal_dir} is outside {root}")
    return relative.as_posix() if relative.parts else NORMAL_TIER


def _up_to(folder: Path, root: Path) -> list[Path]:
    """folder と、 その上の段をエージェントの根まで (= 根の外の folder は自分だけ)。"""
    if not folder.is_relative_to(root):
        return [folder]
    return [folder, *[parent for parent in folder.parents if parent.is_relative_to(root)]]


def artifact_resolver(root: Path, tier: str) -> Callable[[str, str | None], str | None]:
    """作った物の path を、 指す file の絶対の path に解く関数。 どの起点からも在る file に当たらなければ None。

    チャットに出た path の起点は書き方ごとに違う (= エージェントの根・上の階層・その階層・階層の `pages/`・タブの
    folder・その 1 つ上)。 拾う時なら作業 folder と階層の folder が分かるので、 ここで解く。 起点は、 その行の作業
    folder と上の段、 階層の folder と `pages/` とタブの folder (= `pages/<PWA_SID>`)、 階層の上の段 (= どれも根まで)。"""
    tier_folder = root if tier == NORMAL_TIER else root / tier
    tab_id = os.environ.get("PWA_SID")
    fixed = [tier_folder, tier_folder / "pages", *([tier_folder / "pages" / tab_id] if tab_id else []), *_up_to(tier_folder, root)]

    def resolve(path: str, cwd: str | None) -> str | None:
        written = Path(path).expanduser()
        if written.is_absolute():
            return str(written) if written.is_file() else None
        bases = [*(_up_to(Path(cwd), root) if cwd else []), *fixed]
        for base in dict.fromkeys(bases):
            candidate = Path(os.path.normpath(base / written))
            if candidate.is_file():
                return str(candidate)
        return None

    return resolve


def _git(folder: Path, *arguments: str) -> str | None:
    """`folder` で git を 1 回打った出力。 打てない・失敗・時間切れは None。"""
    try:
        done = subprocess.run(
            ["git", "-C", str(folder), *arguments], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            text=True, timeout=GIT_TIMEOUT_SECONDS, env={**os.environ, "GIT_TERMINAL_PROMPT": "0"},
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    return done.stdout if done.returncode == 0 else None


def upstream_names(day_folder: Path) -> list[str]:
    """upstream の木の、 `day_folder` と同じ folder の file の名前。 fetch だけをして、 作業の木は変えない。

    repo の外と upstream の無い repo は空。 fetch に失敗した時は、 stderr に 1 行出して空。"""
    # この日の folder は、 もう 1 台だけが作っていて手元に無いことがある
    base = next(folder for folder in day_folder.parents if folder.is_dir())
    if _git(base, "rev-parse", "--verify", "--quiet", "@{upstream}") is None:
        return []
    if _git(base, "fetch", "--quiet") is None:
        print("extract-operator-words: git fetch failed: only the journals on this machine are counted", file=sys.stderr)
        return []
    listed = _git(base, "ls-tree", "--name-only", "@{upstream}", "--", f"{day_folder.relative_to(base).as_posix()}/")
    return [Path(line).name for line in (listed or "").splitlines()]


def logged_numbers(log_path: Path, day: str) -> list[int]:
    """段の `log.md` の、 `day` の日付の見出しの 1 件が持つ `- 回: <番号>` (= 手元と、 upstream の同じ file)。"""
    texts = [log_path.read_text(encoding="utf-8", errors="replace")] if log_path.is_file() else []
    base = next((folder for folder in log_path.parents if folder.is_dir()), None)
    if base is not None:
        shown = _git(base, "show", f"@{{upstream}}:./{log_path.relative_to(base).as_posix()}")
        texts += [shown] if shown else []
    numbers: list[int] = []
    for text in texts:
        is_today = False
        for line in text.splitlines():
            if line.startswith("## "):
                is_today = line[3:].startswith(day)
            elif is_today and (found := LOG_SESSION_LINE.fullmatch(line.strip())):
                numbers.append(int(found.group(1)))
    return numbers


def next_number(day_folder: Path, log_path: Path | None = None) -> int:
    """その日の番号の最大 + 1。 数えるのは journal (.md) と、 段の `log.md` の `- 回:` の行で、 手元と upstream (= もう 1 台が push した分) の両方。"""
    names = [path.name for path in day_folder.glob("session-*.md")] + upstream_names(day_folder)
    taken = [int(match.group(1)) for name in names if (match := SESSION_FILE.match(name))]
    if log_path is not None:
        taken += logged_numbers(log_path, day_folder.name)
    return max(taken, default=0) + 1


def today_folder(journal_dir: Path) -> Path:
    return journal_dir / datetime.now().strftime("%Y-%m-%d")


def output_path(journal_dir: Path, number_text: str | None) -> Path:
    day_folder = today_folder(journal_dir)
    number = int(number_text) if number_text else next_number(day_folder, journal_dir.parent / LOG_NAME)
    return day_folder / f"session-{number:02d}-operator-words.jsonl"


def term_patterns(root: Path) -> list[re.Pattern[str]]:
    """派生の `mask-terms-local.sh` が stdout に出す正規表現 (= 1 行に 1 本、 大小を問わない)。 script が無ければ空。

    script が 0 以外で終わる・返らない時と、 Python の `re` で組めない行や空の文字列に当たる行は、 何も書かずに止まる。
    エラーの文は行の番号だけを出す (= 正規表現は会社の語なので、 画面と記録に出さない)。"""
    script = root / MASK_TERMS_SCRIPT
    if not script.is_file():
        return []
    try:
        done = subprocess.run(
            ["bash", str(script)], cwd=root, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            text=True, timeout=MASK_TERMS_TIMEOUT_SECONDS,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        fail(f"{MASK_TERMS_SCRIPT} did not finish ({type(error).__name__}), so nothing is written", code=1)
    if done.returncode != 0:
        fail(f"{MASK_TERMS_SCRIPT} exited with {done.returncode}, so nothing is written", code=1)
    patterns: list[re.Pattern[str]] = []
    for number, line in enumerate(done.stdout.splitlines(), start=1):
        if not line.strip():
            continue
        try:
            compiled = re.compile(line, re.IGNORECASE)
        except re.error:
            fail(f"line {number} of the output of {MASK_TERMS_SCRIPT} is not a regular expression Python reads, so nothing is written", code=1)
        if compiled.search(""):
            fail(f"line {number} of the output of {MASK_TERMS_SCRIPT} matches an empty text, so nothing is written", code=1)
        patterns.append(compiled)
    return patterns


def names_to_mask(root: Path, out: Path) -> tuple[list[str], list[PeerList], list[re.Pattern[str]]]:
    """`out` に書く行で伏せる名前 (= この機械の folder が知る名前と、 もう 1 台の機械の一覧) と、 派生の script が出す正規表現。 git が `out` を無視する時は、 名前がそこに居てよいので空。"""
    try:
        target = out.resolve()
        if target.is_relative_to(root) and ignored_paths(root, [target.relative_to(root).as_posix()]):
            return [], [], []
        names = local_tier_names(root)
    except subprocess.CalledProcessError as error:
        fail(f"git cannot say which tiers are kept out of it, so nothing is written: {error.stderr.strip()}", code=1)
    try:
        peers = load_peers(root, own_machine(root))
    except ValueError as error:
        fail(f"the hashed names of the other machine are unreadable, so nothing is written: {error}", code=1)
    return names, peers, term_patterns(root)


def with_names_masked(entry: dict, names: Sequence[str], peers: Sequence[PeerList] = (), patterns: Sequence[re.Pattern[str]] = ()) -> dict:
    """行の文字列の値 (= 並びの中も) の `names` を大小を問わず、 `peers` の一覧に在る名前と `patterns` に当たる所を、 `MASKED_NAME` に置き換えた写し。"""
    if not names and not peers and not patterns:
        return entry
    # 長い名前を先に当てる (= 短い名前を中に含む名前の残りが出ないように)
    pattern = re.compile("|".join(map(re.escape, sorted(names, key=len, reverse=True))), re.IGNORECASE) if names else None

    def masked(value: object) -> object:
        if isinstance(value, list):
            return [masked(item) for item in value]
        if not isinstance(value, str):
            return value
        text = pattern.sub(MASKED_NAME, value) if pattern else value
        text = mask(text, peers, MASKED_NAME)
        for derived in patterns:
            text = derived.sub(MASKED_NAME, text)
        return text

    return {key: masked(value) for key, value in entry.items()}


def known_keys(path: Path) -> set[tuple[str, str]]:
    """書き出し先に既にある行の (session, ts)。"""
    if not path.is_file():
        return set()
    with path.open(encoding="utf-8") as handle:
        return {(row.get("session", ""), row.get("ts", "")) for row in parse_rows(handle)}


def transcript_entries(arguments: argparse.Namespace, root: Path, tier: str) -> Iterator[dict]:
    """会話の記録から拾った発話。 今の session の 1 本か、 `--all-sessions` なら機械の全口座の記録のうちその階層の持ち物の session。"""
    if arguments.all_sessions:
        transcripts = [path for path in machine_transcripts(Path.home()) if _belongs(path, root, tier)]
    else:
        path, _ = find_transcript(root, Path.home(), os.environ.get("CLAUDE_CODE_SESSION_ID"))
        if path is None:
            fail("no transcript found (run inside the session)", code=1)
        transcripts = [path]
    for transcript in transcripts:
        with transcript.open(encoding="utf-8", errors="replace") as handle:
            yield from operator_words(parse_rows(handle), transcript.stem, tier, client_openings(), artifact_resolver(root, tier), deck_answer)


_OPENINGS: tuple[str, ...] | None = None


def client_openings() -> tuple[str, ...]:
    """client が打つ発話の 1 行目 (番人に 1 回だけ訊く)。 取れなければ stderr に 1 行出し、 空のまま進む。"""
    global _OPENINGS
    if _OPENINGS is None:
        _OPENINGS = all_openings()
        if not _OPENINGS:
            print("extract-operator-words: the guard gave no opening lines of the client: "
                  "messages the client typed may be counted as the operator's words", file=sys.stderr)
    return _OPENINGS


def _belongs(transcript: Path, root: Path, tier: str) -> bool:
    with transcript.open(encoding="utf-8", errors="replace") as handle:
        return belongs_to(working_folders(parse_rows(handle)), root, tier)


REVIEW_LOG = Path(".pptx-agent-maker") / "reviews.jsonl"


def review_log_entries(arguments: argparse.Namespace, root: Path, tier: str) -> Iterator[dict]:
    """この session で触った資料の、PowerPoint の直しの取り込みの記録 (今の session だけ。過去の分は拾わない)。"""
    if arguments.all_sessions:
        return
    path, _ = find_transcript(root, Path.home(), os.environ.get("CLAUDE_CODE_SESSION_ID"))
    if path is None:
        return
    with path.open(encoding="utf-8", errors="replace") as handle:
        rows = list(parse_rows(handle))
    since = first_time(rows)
    if since is None:
        return
    for folder in deck_folders(operator_words(rows, path.stem, tier, client_openings(), artifact_resolver(root, tier)), root, Path.home()):
        log = folder / REVIEW_LOG
        if log.is_file():
            with log.open(encoding="utf-8", errors="replace") as handle:
                yield from review_entries(parse_rows(handle), path.stem, tier, since)


# 発話を拾う源。 同じ引数で `{ts, session, tier, text, artifacts}` を出す関数を足せば、 別の源も同じ file に並ぶ
ENTRY_SOURCES: tuple[Callable[[argparse.Namespace, Path, str], Iterator[dict]], ...] = (transcript_entries, review_log_entries)


def parse_arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("journal_dir")
    parser.add_argument("--nn")
    parser.add_argument("--print-nn", action="store_true")
    parser.add_argument("--all-sessions", action="store_true")
    parser.add_argument("--out")
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT)
    arguments = parser.parse_args()
    if arguments.nn is not None and not NN_PATTERN.fullmatch(arguments.nn):
        fail(f"--nn takes the session number of this journal (1 to 99), got: {arguments.nn or 'nothing'}")
    if arguments.all_sessions and not arguments.out:
        fail("--all-sessions needs --out <file> (the rows of every past session have no journal number)")
    return arguments


def main() -> None:
    arguments = parse_arguments()
    root = arguments.root.resolve()
    journal_dir = Path(arguments.journal_dir)
    journal_dir = journal_dir if journal_dir.is_absolute() else root / journal_dir
    tier = tier_of(journal_dir, root)
    if arguments.print_nn:
        print(f"{next_number(today_folder(journal_dir), journal_dir.parent / LOG_NAME):02d}")
        return
    out = Path(arguments.out) if arguments.out else output_path(journal_dir, arguments.nn)

    names, peers, patterns = names_to_mask(root, out)
    seen = known_keys(out)
    fresh: list[dict] = []
    for source in ENTRY_SOURCES:
        for found in source(arguments, root, tier):
            entry = with_names_masked(found, names, peers, patterns)
            key = (entry["session"], entry["ts"])
            if key not in seen:
                seen.add(key)
                fresh.append(entry)
    if fresh:
        out.parent.mkdir(parents=True, exist_ok=True)
        with out.open("a", encoding="utf-8") as handle:
            handle.writelines(json.dumps(entry, ensure_ascii=False) + "\n" for entry in fresh)
    print(f"operator-words: {len(fresh)} new rows -> {out}")
    if not arguments.all_sessions and out.is_file():
        with out.open(encoding="utf-8") as handle:
            for line in numbered_lines(list(parse_rows(handle))):
                print(line)


if __name__ == "__main__":
    main()
