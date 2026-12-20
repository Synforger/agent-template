#!/usr/bin/env python3
"""stage した `.tooling` の物が、 前の取り込みで写した型の版そのものか (= 取り込みの commit か) を判定する。 呼ぶのは `commit/run_gate_tests.py`。

取り込みが写した file は、 型の CI が試験を通した版そのものなので、 commit の門で流し直す理由が無い。 判定は
`is_template_copy` の 1 か所: stage した `.tooling` の path が全部、 型の `src/<path>` の版と mode も中身 (= blob) も同じで、
消す変更が 1 本も無い時だけ真。 1 本でも違えば偽 (= 今まで通り約束の表から選んで流す)。
版は派生の `.synced-paths.txt` の `# synced from base: <sha>` の行。 型の clone (`<器の根>/tools/agent-template`) が無い・その版を持たない・
git が読めない時も偽 (= 流す側に倒す)。 型の clone には blob を取りに行かない (= 木の名前と blob の id だけを読む)。
判定と読み書きを 1 本に置くのは、 呼び手が 1 つの短い入口だから (= 判定は `is_template_copy` だけで試せる)。
試験 = tests/test-derived-pre-commit.sh
"""

from __future__ import annotations

import os
import re
import subprocess
from pathlib import Path

from select_tests import TOOLING, Change

SYNCED_PATHS_FILE = ".synced-paths.txt"
RECORD = re.compile(r"^# synced from base: ([0-9a-f]{40})$", re.MULTILINE)
#: 型の repo の中で、 派生へ降ろす物が入っている folder
TEMPLATE_PAYLOAD = "src/"
TEMPLATE_CLONE = Path("tools") / "agent-template"
GIT_TIMEOUT_SECONDS = 20


def recorded_version(synced_paths_text: str) -> str | None:
    """`.synced-paths.txt` の中身から、 前の取り込みで写した型の版 (40 桁)。 記録の行が無ければ None。"""
    found = RECORD.findall(synced_paths_text)
    return found[-1] if found else None


def is_template_copy(changes: list[Change], template: dict[str, tuple[str, str]]) -> bool:
    """stage した `.tooling` の変更が全部、 型の版と同じか。 `template` は型の path (= `src/` から) → (mode, blob)。"""
    staged = [change for change in changes if change.path.startswith(TOOLING)]
    if not staged:
        return False
    return all(
        not change.is_deletion and template.get(TEMPLATE_PAYLOAD + change.path) == (change.mode, change.blob)
        for change in staged
    )


def template_clone(root: Path) -> Path | None:
    """器の中の型の clone。 `AGENT_PLATFORM_ROOT` が在ればその下、 無ければ `<器の根>/agents/<名前>` の 2 つ上。 無ければ None。"""
    platform = os.environ.get("AGENT_PLATFORM_ROOT")
    candidates = [Path(platform) / TEMPLATE_CLONE] if platform else []
    candidates.append(root.resolve().parent.parent / TEMPLATE_CLONE)
    return next((candidate for candidate in candidates if (candidate / ".git").exists()), None)


def template_entries(clone: Path, version: str, paths: list[str]) -> dict[str, tuple[str, str]] | None:
    """型の版 `version` の木で、 `paths` (= 型の repo の根から) が持つ (mode, blob)。 版を読めなければ None。"""
    try:
        output = subprocess.run(
            ["git", "-C", str(clone), "ls-tree", "-z", version, "--", *paths],
            capture_output=True, check=True, timeout=GIT_TIMEOUT_SECONDS,
        ).stdout.decode("utf-8", "surrogateescape")
    except (subprocess.SubprocessError, OSError):
        return None
    entries: dict[str, tuple[str, str]] = {}
    for record in filter(None, output.split("\0")):
        header, _, path = record.partition("\t")
        mode, _, blob = header.split(" ")
        entries[path] = (mode, blob)
    return entries


def synced_version(root: Path, changes: list[Change]) -> str | None:
    """stage した `.tooling` が全部、 前の取り込みの型の版そのものなら、 その版 (40 桁)。 そうでなければ None。"""
    staged = [change for change in changes if change.path.startswith(TOOLING)]
    records = root / SYNCED_PATHS_FILE
    clone = template_clone(root)
    if not staged or clone is None or not records.is_file():
        return None
    version = recorded_version(records.read_text(encoding="utf-8", errors="replace"))
    if version is None:
        return None
    entries = template_entries(clone, version, [TEMPLATE_PAYLOAD + change.path for change in staged])
    if entries is None or not is_template_copy(changes, entries):
        return None
    return version
