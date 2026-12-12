"""merge の記録 (= `ci_runs_store.py` が読み書きする 2 本の jsonl の行) の判定 (= file にも外の命令にも触らない)。

呼ぶのは `work/merge_full_run.py` (= 記録の 1 行を組む・前の緑からの PR を出す・新しい merge が来たかと同じ木の結果が在るかを当てる・
merge を打った階層を決める) と `startup/ci_speed.py` (= 起動の検査の `ci_speed(<名前>)` の 1 行)・`startup/merge_runs.py`
(= 起動の検査の `merge_runs(<repo>)` の行)。 時刻は ISO 8601 の UTC (`2026-12-07T05:43:00Z`) で書き、 読めない時刻の行は数えない。
"""

from __future__ import annotations

import statistics
from datetime import datetime, timedelta, timezone
from pathlib import Path, PurePosixPath
from typing import Any

from tier_paths import tier_prefix

WINDOW_DAYS = 14
GREEN = "green"
RED = "red"
UNKNOWN = "unknown"
#: 全部の流しを要らなくする文書の拡張子 (= 小文字で比べる)。 文書の検査は merge の前の検査が見る
DOCUMENT_SUFFIXES = frozenset({".md", ".markdown", ".rst", ".txt", ".pdf", ".png", ".jpg", ".jpeg", ".gif", ".svg", ".webp"})
TIME_FORMAT = "%Y-%m-%dT%H:%M:%SZ"
NORMAL_TIER = "normal"
SHORT_SHA_LENGTH = 7
#: 全部の流しを関所で流さなかった時の unknown の理由の頭 (= merge_full_run.gate_reason が書く)。 試験の答えが無いのではなく、
#: 別の行がその答えを持つ印なので、 起動の検査の `merge_runs` は数えない
SUPERSEDED_REASON = "superseded by the newer merge"
SAME_TREE_REASON = "same tree as"
GATE_SKIP_REASONS = (SUPERSEDED_REASON, SAME_TREE_REASON)


def merge_tier(agent_tier: str | None, cwd: Path, agent_root: Path) -> str:
    """merge を打った checkout の階層。 起動の段 (`AGENT_TIER`) が在ればそれ、 無ければ `cwd` がエージェントの folder の
    どの階層の下かを path の綴りから引く。 どちらでも決まらなければ normal。"""
    tier = (agent_tier or "").strip("/")
    if tier:
        return tier
    try:
        relative = cwd.resolve().relative_to(agent_root.resolve())
    except ValueError:
        return NORMAL_TIER
    return "/".join(tier_prefix([*relative.parts, ""])) or NORMAL_TIER


def parse_time(text: object) -> datetime | None:
    """ISO 8601 の時刻 (= gh の `2026-12-07T05:43:00Z` も) を UTC の datetime に。 読めない時は None。"""
    if not isinstance(text, str) or not text:
        return None
    try:
        moment = datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        return None
    return moment.astimezone(timezone.utc) if moment.tzinfo else moment.replace(tzinfo=timezone.utc)


def format_time(moment: datetime) -> str:
    """記録に書く時刻の文字列 (= 秒までの UTC)。"""
    return moment.astimezone(timezone.utc).strftime(TIME_FORMAT)


def land_record(repo: str, pr: int, checks_wait_sec: int, merge_commit: str, pull: dict[str, Any],
                now: datetime, tier: str = "") -> dict[str, Any]:
    """pr-land.jsonl の 1 行。 `pull` は `gh pr view --json mergedAt,commits` の JSON (= 読めなければ空の dict)。

    `push_to_merge_sec` は PR の先頭の commit の時刻から merge までの秒で、 どちらかの時刻が無い時は None。
    `ts` は merge の時刻、 無ければ `now`。 `tier` は merge を打った階層で、 渡した時だけ行に `tier` の欄を足す。"""
    merged_at = parse_time(pull.get("mergedAt"))
    commits = pull.get("commits") or []
    head = commits[-1] if commits and isinstance(commits[-1], dict) else {}
    pushed_at = parse_time(head.get("committedDate"))
    push_to_merge = int((merged_at - pushed_at).total_seconds()) if merged_at and pushed_at else None
    record: dict[str, Any] = {
        "ts": format_time(merged_at or now),
        "repo": repo,
        "pr": pr,
        "checks_wait_sec": checks_wait_sec,
        "push_to_merge_sec": push_to_merge,
        "merge_commit": merge_commit,
    }
    if tier:
        record["tier"] = tier
    return record


def is_documents_only(paths: list[str]) -> bool:
    """merge が文書だけを変えたか。 path が 1 本以上あり、 全部の拡張子が文書の物の時だけ真。"""
    return bool(paths) and all(PurePosixPath(path).suffix.lower() in DOCUMENT_SUFFIXES for path in paths)


def of_repo(records: list[dict[str, Any]], repo: str) -> list[dict[str, Any]]:
    """`repo` (= owner/name) の行だけ (= 書いた順のまま)。"""
    return [record for record in records if record.get("repo") == repo]


def within_window(records: list[dict[str, Any]], now: datetime, days: int = WINDOW_DAYS) -> list[dict[str, Any]]:
    """時刻が `now` から `days` 日の内の行。"""
    since = now - timedelta(days=days)
    return [record for record in records if (moment := parse_time(record.get("ts"))) is not None and moment >= since]


def latest(records: list[dict[str, Any]]) -> dict[str, Any] | None:
    """最後に書いた行 (= 無ければ None)。"""
    return records[-1] if records else None


def latest_judged(runs: list[dict[str, Any]]) -> dict[str, Any] | None:
    """結果が green か red の最後の行 (= 無ければ None)。 unknown の行は試験の答えを持たないので、 前の答えを消さない。"""
    return latest([run for run in runs if run.get("result") in (GREEN, RED)])


def prs_since_green(lands: list[dict[str, Any]], runs: list[dict[str, Any]], commit: str) -> list[int]:
    """1 つの repo の、 前の緑の全部の流しの後から `commit` の merge までに merge した PR の番号 (= merge した順)。

    `lands` と `runs` はその repo の pr-land.jsonl と merge-runs.jsonl の行。 緑の流しの区切りはその commit の merge の時刻で、
    その merge の行が無ければ流しが始まった時刻 (= 終わった時刻 - 秒)。 緑が 1 本も無ければ最初の merge から数える。
    `commit` の merge の行が無ければ、 区切りの後の全部。"""
    landed_at = {record.get("merge_commit"): parse_time(record.get("ts")) for record in lands}
    anchors = []
    for run in runs:
        if run.get("result") != GREEN or run.get("commit") == commit:
            continue
        anchor = landed_at.get(run.get("commit"))
        finished = parse_time(run.get("ts"))
        if anchor is None and finished is not None:
            anchor = finished - timedelta(seconds=float(run.get("seconds") or 0))
        if anchor is not None:
            anchors.append(anchor)
    after = max(anchors, default=None)
    until = landed_at.get(commit)
    numbers = []
    for record in lands:
        moment = parse_time(record.get("ts"))
        if moment is None or (after is not None and moment <= after) or (until is not None and moment > until):
            continue
        if isinstance(record.get("pr"), int):
            numbers.append(record["pr"])
    return numbers


def newer_merge(lands: list[dict[str, Any]], commit: str) -> str | None:
    """1 つの repo の、 `commit` の merge の行より後に書いた別の commit の merge のうち、 最後の物の commit。

    `lands` はその repo の pr-land.jsonl の行 (= 書いた順)。 新しい merge の全部の流しは前の merge の変更も確かめるので、
    これが在れば `commit` の流しは要らない。 文書だけの merge (`documents_only`) は全部の流しを起こさないので数えない。
    `commit` の行が無い・後に別の merge が無ければ None。"""
    positions = [index for index, record in enumerate(lands) if record.get("merge_commit") == commit]
    if not positions:
        return None
    newer = [record["merge_commit"] for record in lands[positions[-1] + 1:]
             if isinstance(record.get("merge_commit"), str) and record["merge_commit"] not in ("", commit)
             and not record.get("documents_only")]
    return newer[-1] if newer else None


def same_tree_run(runs: list[dict[str, Any]], tree: str) -> dict[str, Any] | None:
    """1 つの repo の全部の流しのうち、 木が `tree` で結果が green か red の最後の行。 `tree` が空・当たる行が無ければ None。"""
    if not tree:
        return None
    return latest_judged([run for run in runs if run.get("tree") == tree])


def is_gate_skip(run: dict[str, Any]) -> bool:
    """関所で流さなかった unknown の行か (= 新しい merge の流しか、 同じ木の前の結果が答えを持つ)。"""
    reason = run.get("reason")
    return run.get("result") == UNKNOWN and isinstance(reason, str) and reason.startswith(GATE_SKIP_REASONS)


def merge_run_problem(runs: list[dict[str, Any]]) -> tuple[str, dict[str, Any]] | None:
    """1 つの repo の全部の流しの行 (= 書いた順) から、 起動の検査に出す問題 (= RED か UNKNOWN, その行)。 無ければ None。

    RED は結果が green か red の最後の行が赤の時 (= 緑の流しが来るまで続く)。 UNKNOWN は、 最後の行が流せなかった unknown で、
    関所で流さなかった物 (`is_gate_skip`) ではない時 (= 負荷の線の上のまま・Taskfile に ci が無いなど、 最新の merge が確かめられていない)。"""
    judged = latest_judged(runs)
    if judged is not None and judged.get("result") == RED:
        return "RED", judged
    newest = latest(runs)
    if newest is not None and newest.get("result") == UNKNOWN and not is_gate_skip(newest):
        return "UNKNOWN", newest
    return None


def merge_run_line(repo: str, kind: str, run: dict[str, Any]) -> str:
    """`merge_run_problem` の問題の行。 末尾の `[tier <階層>]` が持ち主 (= 欄の無い古い行は normal)。"""
    sha = str(run.get("commit") or "?")[:SHORT_SHA_LENGTH]
    tier = str(run.get("tier") or NORMAL_TIER)
    if kind == "RED":
        numbers = ",".join(f"#{number}" for number in run.get("prs_since_green") or [])
        detail = f"(PRs {numbers or 'none'})"
    else:
        detail = f"({run.get('reason') or 'no reason written'})"
    return f"merge_runs({repo}): {kind} {sha} {detail} [tier {tier}]"


def red_merge_count(runs: list[dict[str, Any]]) -> int:
    """全部の流しが赤だった merge の数 (= 同じ commit を何度流しても、 最後の流しで 1 本に数える)。"""
    last_by_commit = {run.get("commit"): run.get("result") for run in runs}
    return sum(1 for result in last_by_commit.values() if result == RED)


def median_seconds(values: list[Any]) -> int | None:
    """数の値の中央値 (= 秒の整数に丸める)。 数が 1 つも無ければ None。"""
    numbers = [value for value in values if isinstance(value, (int, float)) and not isinstance(value, bool)]
    return round(statistics.median(numbers)) if numbers else None


def speed_line(name: str, lands: list[dict[str, Any]], misses: int | None, misses_reason: str = "") -> str:
    """起動の検査の `ci_speed(<名前>)` の 1 行。 `lands` は窓の内のその repo の pr-land.jsonl の行。

    中央値の無い所は `none`、 `misses` が None の時は `misses unknown (<理由>)`。"""
    checks = median_seconds([record.get("checks_wait_sec") for record in lands])
    push = median_seconds([record.get("push_to_merge_sec") for record in lands])
    shown_misses = str(misses) if misses is not None else f"unknown ({misses_reason or 'not read'})"
    return (f"ci_speed({name}): checks median {_seconds(checks)} ({WINDOW_DAYS}d, n={len(lands)})"
            f" / push-to-merge median {_seconds(push)} / misses {shown_misses}")


def _seconds(value: int | None) -> str:
    return f"{value}s" if value is not None else "none"
