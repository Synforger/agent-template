"""この機械の label を `.tooling/startup/pc-labels.txt` から引く。呼ぶのは startup/journal_index.py・work/plan_run.py・lib/peer_terms.py。"""

import subprocess
from pathlib import Path

PC_LABELS_PATH = ".tooling/startup/pc-labels.txt"
# 起動の検査 (startup-status.sh) と同じ順で機械の名前を訊く
HOST_COMMANDS = (("scutil", "--get", "LocalHostName"), ("hostname", "-s"))
HOST_TIMEOUT_S = 10


def label_for_host(labels: str, host: str) -> str:
    """`pc-labels.txt` の本文から機械の label を引く。無ければ空文字。"""
    for line in labels.splitlines():
        words = line.split()
        if len(words) > 1 and not words[0].startswith("#") and words[0] == host:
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
