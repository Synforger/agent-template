"""道具の repo の `task audit` の結果の判定: 報告の読み方と、 起動の検査の `dep_audit` の行の組み立て。 file にも外の命令にも触らない。

呼ぶのは `startup/dep_audit_run.py` (= 監査 1 本の報告を結果 1 件にする) と `startup/dep_audit_status.py` (= 結果から行を組む)。
`audit.sh` は `AUDIT_REPORT_DIR` の folder に、 区画ごとの出力 (`section-<n>.out`) と、 1 行 1 区画の `report.tsv`
(`<出力の file> <status> <kind> <label>`、 タブ区切り) を残す。 status は clean / findings / error (= 走査の道具が設定の誤りで流れなかった) /
skipped (= 道具が無くて流せなかった) / not-checked (= 読む道具が無い依存の一覧)。

結果 1 件は dict で、 `name`・`ts` (= 流し終えた時刻)・`error` (= 流せなかった理由、 無ければ空)・
`findings` (= 見つかった物の kind → 件数、 件数が読めなければ None)・`not_checked` (= 見ていない物の説明の並び) を持つ。
赤かどうかは終了コード (= `audit.sh` が findings を報告した区画) が決め、 件数は添える物 (= 読めなくても赤)。

出す行 (道具 1 本につき、 見つかった物か古さか流せなかった事がある時だけ 1 行):
  dep_audit(<名前>): RED pnpm audit 21, pip-audit 1 (3d ago)[; not checked: …]
  dep_audit(<名前>): STALE (last run 12d ago)
  dep_audit(<名前>): UNKNOWN (<理由>)
そのほかに全体の 1 行。 `dep_audit: <n> of <m> repo(s) clean (oldest result <d>d ago)[; not checked: <名前>: …]` か、
結果が無ければ `dep_audit: NO RUN (no result in <folder>)`。
"""

from __future__ import annotations

import re
from datetime import datetime, timezone
from typing import Any

from ci_runs import parse_time

#: 週に 1 回の流しに、 launchd の見回りの遅れと流しの長さを足した余裕
STALE_DAYS = 9
SECONDS_PER_DAY = 86400
STATUS_FINDINGS = "findings"
STATUS_ERROR = "error"
STATUS_SKIPPED = "skipped"
STATUS_NOT_CHECKED = "not-checked"
ANSI = re.compile(r"\x1b\[[0-9;]*m")
#: kind → 出力から件数を読む正規表現 (= 先に当たった物を使い、 全部の一致の数を足す)
COUNT_PATTERNS: dict[str, tuple[re.Pattern[str], ...]] = {
    "pip-audit": (re.compile(r"Found (\d+) known vulnerabilit"),),
    "pnpm-audit": (re.compile(r"(\d+) vulnerabilities found"),),
    "npm-audit": (re.compile(r"(\d+) (?:low|moderate|high|critical) severity vulnerabilit"),
                  re.compile(r"(\d+) vulnerabilit")),
    "gitleaks": (re.compile(r"leaks found: (\d+)"),),
}
#: 行に出す kind の呼び名 (= 表に無い kind はそのまま)
KIND_NAMES = {"pip-audit": "pip-audit", "pnpm-audit": "pnpm audit", "npm-audit": "npm audit", "gitleaks": "gitleaks",
              "anon-scan": "anon-scan"}


def count_findings(kind: str, output: str) -> int | None:
    """区画の出力から見つかった物の件数。 読めない時は None (= 件数が無いだけで、 赤は変わらない)。"""
    text = ANSI.sub("", output)
    for pattern in COUNT_PATTERNS.get(kind, ()):
        found = pattern.findall(text)
        if found:
            return sum(int(number) for number in found)
    return None


def read_report(report: str, outputs: dict[str, str]) -> tuple[dict[str, int | None], list[str]]:
    """`report.tsv` の本文と、 区画の出力 (file の名前 → 本文) から (kind ごとの見つかった件数, 見ていない物の説明の並び)。

    同じ kind の区画が複数在れば件数を足し、 1 つでも読めなければその kind の件数は None。
    流せなかった区画 (error・skipped) は、 見ていない物に数える。"""
    findings: dict[str, int | None] = {}
    not_checked: list[str] = []
    for line in report.splitlines():
        fields = line.split("\t")
        if len(fields) != 4:
            continue
        name, status, kind, label = fields
        if status in (STATUS_ERROR, STATUS_SKIPPED, STATUS_NOT_CHECKED):
            not_checked.append(label)
        elif status == STATUS_FINDINGS:
            count = count_findings(kind, outputs.get(name, ""))
            before = findings.get(kind, 0)
            findings[kind] = None if count is None or before is None else before + count
    return findings, not_checked


def result_of(name: str, now: datetime, report: str, outputs: dict[str, str], exit_code: int) -> dict[str, Any]:
    """`task audit` 1 本の終了コードと報告から結果 1 件。

    終了コードが 0 でないのに報告に findings が無い時 (= `task` が audit を見つけられない・報告を残さない `audit` に置き換えた repo)
    は、 件数の読めない `task audit` の赤にする。"""
    findings, not_checked = read_report(report, outputs)
    if exit_code != 0 and not findings:
        findings = {"task-audit": None}
    return {"name": name, "ts": now.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "error": "",
            "findings": findings, "not_checked": not_checked}


def error_result(name: str, now: datetime, error: str) -> dict[str, Any]:
    """流せなかった道具の結果 1 件 (= clone が無い・時間切れなど)。"""
    return {"name": name, "ts": now.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "error": error,
            "findings": {}, "not_checked": []}


def age_days(result: dict[str, Any], now: datetime) -> int | None:
    """結果が何日前か。 時刻が読めない結果は None。"""
    moment = parse_time(result.get("ts"))
    return int((now - moment).total_seconds() // SECONDS_PER_DAY) if moment else None


def findings_text(findings: dict[str, int | None]) -> str:
    """`pnpm audit 21, pip-audit 1` の形。 件数が読めない kind は名前だけ。"""
    return ", ".join(f"{KIND_NAMES.get(kind, kind)} {count}" if count is not None else KIND_NAMES.get(kind, kind)
                     for kind, count in findings.items())


def repo_line(result: dict[str, Any], now: datetime) -> str | None:
    """道具 1 本の問題の行。 見つかった物も古さも流せなかった事も無ければ None。"""
    name = str(result.get("name") or "?")
    if result.get("error"):
        return f"dep_audit({name}): UNKNOWN ({result['error']})"
    age = age_days(result, now)
    if age is None:
        return f"dep_audit({name}): UNKNOWN (the result has no readable time)"
    if age > STALE_DAYS:
        return f"dep_audit({name}): STALE (last run {age}d ago)"
    findings = result.get("findings") or {}
    if not findings:
        return None
    missing = result.get("not_checked") or []
    tail = f"; not checked: {'; '.join(missing)}" if missing else ""
    return f"dep_audit({name}): RED {findings_text(findings)} ({age}d ago){tail}"


def status_lines(results: list[dict[str, Any]], now: datetime, folder: str) -> list[str]:
    """起動の検査に出す行の全部 (= 問題のある道具の行と、 全体の 1 行)。 結果が無ければ NO RUN の 1 行。"""
    if not results:
        return [f"dep_audit: NO RUN (no result in {folder})"]
    ordered = sorted(results, key=lambda result: str(result.get("name")))
    problems = [line for result in ordered if (line := repo_line(result, now)) is not None]
    ages = [age for result in ordered if (age := age_days(result, now)) is not None]
    clean = sum(1 for result in ordered if repo_line(result, now) is None)
    unread = [f"{result.get('name')}: {'; '.join(result['not_checked'])}" for result in ordered
              if result.get("not_checked") and not result.get("error")]
    oldest = f"oldest result {max(ages)}d ago" if ages else "no readable time"
    summary = f"dep_audit: {clean} of {len(ordered)} repo(s) clean ({oldest})"
    if unread:
        summary += f"; not checked: {', '.join(unread)}"
    return [*problems, summary]
