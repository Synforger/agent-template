"""起動・起こし・締めの固定費を、全部のタブで毎回 1 行ずつ記録する hook (Stop・UserPromptSubmit・SessionStart)。

- 起動 (phase=startup): session の最初の Stop で、会話の頭から、起動の手順が読む物を読み終えた所までの量を書く
  (切る所は `startup_reads.py`)。2 回目からは印の file を見て抜ける
- 起こし (phase=startup・kind=wake): 眠りや backend の再起動の後に `claude --resume` で開き直した時
  (SessionStart の `source=resume`)、会話の記録の今の長さを印に残す。その後の Stop で、起きて最初の応答 1 本の量を書く
  (= 冷えたキャッシュに会話の全部を読み直す分)
- 締め (phase=close): 入れ替えの締めの封筒 (`phase="close"`) が UserPromptSubmit に来た時に、会話の記録の今の長さを印に残す。
  その後の Stop で、印から後の量を書いて印を消す。印が無い Stop は file を 1 つ見て抜ける (= 毎回の応答で重い読みをしない)
書くのは、切った所の context の大きさ (= その応答が読んだ token)・使った量 (応答ごとの token の和と、API の単価の比で
重みづけた値)・どの封筒で始まったか・階層・子のタブの親 (= client の一覧の `parent_id` を、子が生きている最初の Stop で
1 回だけ読む。閉じた子は一覧から消えるので、単位の実績で子を親に足す時はこの行だけが頼り)。起動と起こしの行は、切り方の名前 (`cut`) と、最初の Stop までの全部の量
(`turn_answers`・`turn_used_weighted` = 前の切り方の値) も持つので、切り方を直した前後を比べられる。起動の行は、切った所から
その turn の終わりまでに context が増えた分 (`after_cut_context_tokens` = 起動の後に止まらず走り続けた分) を別の欄に持ち、
子のタブの行には起動の検査を打たない会話の印 (`status_check`: false) が付く。agent の folder の名前 (`agent_dir`) は
Claude Code が渡す `CLAUDE_PROJECT_DIR` から取る (= 会話の中で作業の folder が動いても変わらない)。記録の先は
`$AGENT_PLATFORM_ROOT/state/token-usage/fixed.jsonl` (git に載せない)。読むのは `startup/fixed_cost_summary.py`。
失敗は全部黙って通す (= 応答を止めない)。
"""

import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from startup_reads import listed_reads, startup_answer_count  # noqa: E402

WEIGHTS = {"input_tokens": 1.0, "cache_creation_input_tokens": 1.25, "cache_read_input_tokens": 0.1, "output_tokens": 5.0}
CONTEXT_KEYS = ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")
KINDS = (("session rollover", "rollover"), ("Tab opened by the client", "tab-open"), ("<child-start>", "child"))
CLOSE_MARK = 'session-rollover phase="close"'
STARTUP_CUT = "reads"
WAKE_CUT = "first-answer"
WAKE_ANSWERS = 1
TIER_STEP = 2


def state_dir() -> str:
    root = os.environ.get("AGENT_PLATFORM_ROOT", os.path.expanduser("~/agent-platform"))
    return os.path.join(root, "state", "token-usage")


def human_text(row: dict) -> str:
    content = row.get("message", {}).get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list) and not any(b.get("type") == "tool_result" for b in content):
        return " ".join(b.get("text", "") for b in content if b.get("type") == "text")
    return ""


def call_text(block: dict) -> tuple[str, str]:
    """道具の呼び出しを (道具の名前, 入力の文字の全部) にする。"""
    tool_input = block.get("input") or {}
    return block.get("name", ""), " ".join(v for v in tool_input.values() if isinstance(v, str))


def read_answers(transcript: str, offset: int) -> tuple[str, list[dict]]:
    """会話の記録の offset バイト目から今までの、最初の人の発話と、応答ごとの usage と道具の呼び出し。"""
    answers, index, opening = [], {}, None
    with open(transcript, "rb") as fh:
        fh.seek(offset)
        for line in fh:
            try:
                row = json.loads(line)
            except ValueError:
                continue
            if opening is None and row.get("type") == "user" and not row.get("isMeta"):
                opening = human_text(row) or None
            message = row.get("message") or {}
            if row.get("type") != "assistant":
                continue
            if message.get("id") not in index:
                index[message.get("id")] = len(answers)
                answers.append({"usage": message.get("usage") or {}, "calls": []})
            content = message.get("content")
            if isinstance(content, list):
                answers[index[message.get("id")]]["calls"] += [call_text(b) for b in content if b.get("type") == "tool_use"]
    return opening or "", answers


def weighted(answers: list[dict]) -> float:
    return sum((a["usage"].get(k) or 0) * w for a in answers for k, w in WEIGHTS.items())


def context_of(answer: dict) -> int:
    """その応答が読んだ context の token。"""
    return sum(answer["usage"].get(k) or 0 for k in CONTEXT_KEYS)


def project_dir(payload: dict) -> str:
    """会話を起動した agent の folder (= Claude Code が hook に渡す物。渡らない時は hook の cwd)。"""
    return os.environ.get("CLAUDE_PROJECT_DIR") or payload.get("cwd") or ""


def numbers(opening: str, answers: list[dict], count: int) -> dict:
    """頭の `count` 本の応答の量。"""
    kept = answers[:count]
    head = opening[:300]
    kind = next((name for mark, name in KINDS if mark in head), "other")
    context = context_of(kept[-1]) if kept else 0
    raw = sum(a["usage"].get(k) or 0 for a in kept for k in WEIGHTS)
    return {"kind": kind, "answers": len(kept), "context_tokens": context, "used_tokens": raw, "used_weighted": round(weighted(kept))}


def tier_reads(payload: dict) -> list[str]:
    """採用した階層の鎖の各段の `_README.md` が `## 起動時の追加読み` に並べる物。"""
    tier = os.environ.get("AGENT_TIER", "")
    if not tier.startswith("projects/"):
        return []
    start = Path(project_dir(payload) or ".")
    root = next((p for p in (start, *start.parents) if (p / tier).is_dir()), None)
    if root is None:
        return []
    parts = tier.split("/")
    found: list[str] = []
    for end in range(TIER_STEP, len(parts) + 1, TIER_STEP):
        try:
            found += listed_reads((root.joinpath(*parts[:end]) / "_README.md").read_text(encoding="utf-8"))
        except OSError:
            continue
    return found


def parent_tab() -> str:
    """子のタブの時、client の一覧からこのタブの親のタブの id を返す。子でない時と読めない時は空。"""
    tab = os.environ.get("PWA_SID", "")
    if os.environ.get("AGENT_CHILD") != "1" or not tab:
        return ""
    root = os.environ.get("AGENT_PLATFORM_ROOT", os.path.expanduser("~/agent-platform"))
    try:
        with open(os.path.join(root, "state", "claude-pwa-client", "data", "session_meta.json"), encoding="utf-8") as fh:
            tabs = json.load(fh)
    except (OSError, ValueError):
        return ""
    return next((t.get("parent_id") or "" for t in tabs if isinstance(t, dict) and t.get("id") == tab), "")


def write_row(phase: str, payload: dict, row_numbers: dict) -> None:
    row = {"ts": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "phase": phase, "session": payload.get("session_id"),
           "agent_dir": os.path.basename(project_dir(payload).rstrip("/")), "tier": os.environ.get("AGENT_TIER", ""),
           "tab": os.environ.get("PWA_SID", ""), "child": os.environ.get("AGENT_CHILD") == "1", **row_numbers}
    with open(os.path.join(state_dir(), "fixed.jsonl"), "a", encoding="utf-8") as fh:
        fh.write(json.dumps(row, ensure_ascii=False) + "\n")


def mark_length(path: str, transcript: str) -> None:
    with open(path, "w") as fh:
        fh.write(str(os.path.getsize(transcript)))


def take_mark(path: str) -> int:
    with open(path) as fh:
        offset = int(fh.read().strip() or 0)
    os.remove(path)
    return offset


def on_prompt(payload: dict, transcript: str, marks: str) -> None:
    if CLOSE_MARK in (payload.get("prompt") or ""):
        mark_length(os.path.join(marks, payload["session_id"] + ".close"), transcript)


def on_session_start(payload: dict, transcript: str, marks: str) -> None:
    if payload.get("source") == "resume":
        mark_length(os.path.join(marks, payload["session_id"] + ".wake"), transcript)


def on_stop(payload: dict, transcript: str, marks: str) -> None:
    session = payload["session_id"]
    close_mark = os.path.join(marks, session + ".close")
    if os.path.exists(close_mark):
        opening, answers = read_answers(transcript, take_mark(close_mark))
        write_row("close", payload, numbers(opening, answers, len(answers)))
    wake_mark = os.path.join(marks, session + ".wake")
    if os.path.exists(wake_mark):
        opening, answers = read_answers(transcript, take_mark(wake_mark))
        if answers:
            row = numbers(opening, answers, WAKE_ANSWERS) | {"kind": "wake", "cut": WAKE_CUT}
            write_row("startup", payload, row | {"turn_answers": len(answers), "turn_used_weighted": round(weighted(answers))})
    start_mark = os.path.join(marks, session)
    if not os.path.exists(start_mark):
        open(start_mark, "w").close()
        opening, answers = read_answers(transcript, 0)
        count = startup_answer_count([a["calls"] for a in answers], tier_reads(payload))
        row = numbers(opening, answers, count) | {"cut": STARTUP_CUT, "parent": parent_tab()}
        row["after_cut_context_tokens"] = context_of(answers[-1]) - row["context_tokens"] if answers else 0
        if os.environ.get("AGENT_CHILD") == "1":
            row["status_check"] = False
        write_row("startup", payload, row | {"turn_answers": len(answers), "turn_used_weighted": round(weighted(answers))})


def main() -> int:
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return 0
    transcript = payload.get("transcript_path") or ""
    if not payload.get("session_id") or not os.path.isfile(transcript):
        return 0
    marks = os.path.join(state_dir(), "seen")
    try:
        os.makedirs(marks, exist_ok=True)
        event = payload.get("hook_event_name")
        if event == "UserPromptSubmit":
            on_prompt(payload, transcript, marks)
        elif event == "SessionStart":
            on_session_start(payload, transcript, marks)
        else:
            on_stop(payload, transcript, marks)
    except (OSError, ValueError):
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
