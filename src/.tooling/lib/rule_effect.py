"""決まりの ID か skill の名前と日付を受け、その日の前と後の同じ長さの期間を並べる (「入れた決まりが効いたか」の見方)。

呼ぶのは work/plan_run.py (`effect`)。値は素のまま並べ、平滑化も基準取りもしない。取れない値は 0 で埋めず None で返す。
- 1 会話あたりの operator の「？」: journal の発話の記録 (`journal/<日付>/session-*-operator-words.jsonl`) の 1 本を 1 会話とし、
  数え方と読み方は `startup/question_marks.py` と `lib/question_counts.py` を呼ぶ (写さない)
- 決まりの ID (`R-0001` 型): `journal/<日付>/*-rule-hits.jsonl` の `fired` (効いた) と `violated` (違反) の配列。ID で書かれた記録だけを数え、
  自由記述で書かれた昔の記録は ID に寄せられないので数えない
- skill の名前: この階層の持ち物の会話の記録 (`lib/session_transcript.py` で全部引き、`lib/session_scope.py` で階層を絞る) の Skill tool の呼びの数
期間は `at` の前の `days` 日と、`at` から後の `days` 日。読むだけで何も書かない。
"""

import json
import re
import sys
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "startup"))
sys.path.insert(0, str(HERE))

import question_marks  # noqa: E402
import session_views  # noqa: E402
from question_counts import count_utterances  # noqa: E402
from session_scope import belongs_to  # noqa: E402
from session_transcript import machine_transcripts  # noqa: E402
from tier_paths import lineage  # noqa: E402

DEFAULT_DAYS = 7
#: 今日 (試験は `QUESTION_MARKS_TODAY` で差し替える。`startup/question_marks.py` の物をそのまま使う)
today = question_marks.today
ID_PATTERN = re.compile(r"[A-Z]\d*-\d{4}")
HITS_GLOB = "*-rule-hits.jsonl"
REGISTRY_FILE = Path("rules") / "registry.jsonl"
SKILL_TOOL = "Skill"
#: 行ごとに JSON を読む前の足切り (書き方が 2 通りあっても拾う)
SKILL_MARKS = (f'"name":"{SKILL_TOOL}"'.encode(), f'"name": "{SKILL_TOOL}"'.encode())


@dataclass(frozen=True)
class Period:
    first: date
    last: date

    def days(self) -> list[date]:
        return [self.first + timedelta(days=offset) for offset in range((self.last - self.first).days + 1)]


@dataclass(frozen=True)
class Side:
    """期間 1 つぶんの値。数えられなかった値は None (0 ではない)。"""

    period: Period
    conversations: int
    with_mark: int | None
    utterances: int
    hit_records: int | None = None
    fired: int | None = None
    violated: int | None = None
    skill_calls: int | None = None


@dataclass(frozen=True)
class Effect:
    target: str
    kind: str
    note: str
    before: Side
    after: Side
    searched: list[str]
    after_is_short: bool


def kind_of(target: str) -> str:
    """`rule` (ID の形) か `skill` (それ以外)。"""
    return "rule" if ID_PATTERN.fullmatch(target) else "skill"


def periods(at: date, days: int) -> tuple[Period, Period]:
    """`at` の前の `days` 日と、`at` から後の `days` 日。"""
    return Period(at - timedelta(days=days), at - timedelta(days=1)), Period(at, at + timedelta(days=days - 1))


def effect_of(target: str, at: date, days: int, agent_root: Path, tier: str, today: date) -> Effect:
    """`target` (決まりの ID か skill の名前) の `at` の前後の値を並べる。`tier` は `normal` か階層の path (読むのはその階層と下だけ)。"""
    before_period, after_period = periods(at, days)
    folders = question_marks.tier_folders_of(agent_root, tier)
    kind = kind_of(target)
    skill_days = _skill_days(target, agent_root, tier, before_period.first) if kind == "skill" else None
    sides = [_side(kind, target, period, folders, skill_days) for period in (before_period, after_period)]
    note = _registry_note(target, agent_root, tier, folders) if kind == "rule" else ""
    return Effect(target, kind, note, sides[0], sides[1], [_relative(folder, agent_root) for folder in folders], after_period.last > today)


def _side(kind: str, target: str, period: Period, folders: list[Path], skill_days: list[date] | None) -> Side:
    files = [path for folder in folders for day in period.days() for path in sorted((folder / "journal" / day.isoformat()).glob(question_marks.WORDS_GLOB))]
    counts = count_utterances(question_marks.week_texts(folders, period.first, period.last))
    with_mark = counts["with_mark"] if files else None
    if kind == "rule":
        hit_records, fired, violated = _rule_hits(target, period, folders)
        return Side(period, len(files), with_mark, counts["utterances"], hit_records=hit_records, fired=fired, violated=violated)
    skill_calls = None if skill_days is None else sum(1 for day in skill_days if period.first <= day <= period.last)
    return Side(period, len(files), with_mark, counts["utterances"], skill_calls=skill_calls)


def _rule_hits(rule_id: str, period: Period, folders: list[Path]) -> tuple[int | None, int | None, int | None]:
    """期間の発火記録の数と、その中で `rule_id` が効いた数・違反した数。記録が 1 本も読めなければ全部 None。"""
    records = fired = violated = 0
    for folder in folders:
        for day in period.days():
            for path in sorted((folder / "journal" / day.isoformat()).glob(HITS_GLOB)):
                for row in _json_rows(path):
                    records += 1
                    fired += rule_id in (row.get("fired") or [])
                    violated += sum(1 for item in row.get("violated") or [] if (item.get("id") if isinstance(item, dict) else item) == rule_id)
    return (records, fired, violated) if records else (None, None, None)


def _skill_days(name: str, agent_root: Path, tier: str, since: date) -> list[date] | None:
    """`since` 以後に Skill tool で `name` (`plugin:name` の形も) が呼ばれた日の並び。この階層の持ち物の会話の記録が 1 本も読めなければ None。

    階層の持ち物かは記録の作業 folder (cwd) の列で決める (`lib/session_scope.py`)。Skill の呼びを持たない記録は中身を読まずに飛ばす。"""
    days: list[date] = []
    scanned = 0
    for path in machine_transcripts(Path.home()):
        if datetime.fromtimestamp(path.stat().st_mtime).date() < since:
            continue
        data = path.read_bytes()
        if not belongs_to(session_views.record_cwds(data), agent_root, tier):
            continue
        scanned += 1
        for line in _lines_with(data, SKILL_MARKS):
            days += _skill_days_in(line, name)
    return days if scanned else None


def _lines_with(data: bytes, marks: tuple[bytes, ...]) -> list[str]:
    """`data` の行のうち `marks` のどれかを含む行。全行を分けずに、印を探してその行だけ取り出す (記録は合わせて 1 GB を超える)。"""
    found: dict[int, str] = {}
    for mark in marks:
        at = data.find(mark)
        while at != -1:
            start = data.rfind(b"\n", 0, at) + 1
            end = data.find(b"\n", at)
            end = len(data) if end == -1 else end
            found[start] = data[start:end].decode("utf-8", errors="replace")
            at = data.find(mark, end)
    return [found[start] for start in sorted(found)]


def _skill_days_in(line: str, name: str) -> list[date]:
    """記録の 1 行の中の、`name` の Skill の呼び 1 回につき 1 つ、その日 (この機械の時刻)。"""
    try:
        row = json.loads(line)
        day = datetime.fromisoformat(row["timestamp"].replace("Z", "+00:00")).astimezone().date()
    except (ValueError, KeyError, AttributeError):
        return []
    blocks = (row.get("message") or {}).get("content")
    if not isinstance(blocks, list):
        return []
    return [day for block in blocks if block.get("type") == "tool_use" and block.get("name") == SKILL_TOOL
            and str((block.get("input") or {}).get("skill", "")).split(":")[-1] == name]


def _json_rows(path: Path) -> list[dict]:
    rows: list[dict] = []
    try:
        for line in path.read_text(encoding="utf-8").splitlines():
            try:
                row = json.loads(line)
            except ValueError:
                continue
            if isinstance(row, dict):
                rows.append(row)
    except OSError:
        pass
    return rows


def _registry_note(rule_id: str, agent_root: Path, tier: str, folders: list[Path]) -> str:
    """台帳 (`rules/registry.jsonl`) のその ID の行を `file「見出し」(退役)` の形に。どの台帳にも無ければ「台帳に無い ID」。"""
    for folder in [*(agent_root / above for above in lineage("" if tier == question_marks.NORMAL else tier)), *folders]:
        for row in _json_rows(folder / REGISTRY_FILE):
            if row.get("id") == rule_id:
                return f"{row.get('file', '')}「{row.get('heading', '')}」" + ("(退役)" if row.get("retired") else "")
    return "台帳に無い ID"


def _relative(folder: Path, agent_root: Path) -> str:
    try:
        return str(folder.relative_to(agent_root)) or "."
    except ValueError:
        return str(folder)
