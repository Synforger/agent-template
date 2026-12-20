"""起動・起こし・締めの固定費を、全部のタブで毎回 1 行ずつ記録する hook (Stop・UserPromptSubmit・SessionStart)。

- 起動 (phase=startup): session の最初の Stop で、会話の頭から、起動の手順が読む物を読み終えた所までの量を書く
  (切る所は `startup_reads.py`)。2 回目からは印の file を見て抜ける
- 起こし (phase=startup・kind=wake): 眠りや backend の再起動の後に `claude --resume` で開き直した時
  (SessionStart の `source=resume`)、会話の記録の今の長さを印に残す。その後の Stop で、起きて最初の応答 1 本の量を書く
  (= 冷えたキャッシュに会話の全部を読み直す分)
- 締め (phase=close): 入れ替えの締めの封筒 (`phase="close"`) が UserPromptSubmit に来た時に、印を JSON で残す (会話の記録の
  path と今の長さ・締める側の階層・agent・タブ・子)。封筒と読むのは、発話の頭が (貼り付けの包み `<pasted_content>` を外して)
  `Automatic session rollover` で始まり、頭の 300 字に `phase="close"` が在る物だけ (= 伝言や仕事の本文の中の引用は数えない)。
  書くのは、印から後の記録に封筒が会話へ届いた行が在り、その後の応答の量が 0 でない時だけで、書いたら印を消す (= 作業中に
  届いて番を待つ封筒の印は、前の turn の Stop では使わない)。量は封筒が届いた行から後を数える。締めは入れ替えで会話が終わって
  Stop が来ないことがあるので、書く時は 2 つ: その会話の次の Stop と、別の会話の SessionStart (= 記録が 5 分以上書かれて
  いない会話の印を拾う)。行の時刻は記録を最後に書いた時。数字だけの古い印は、記録を `CLAUDE_CONFIG_DIR` と `~/.claude*` から
  会話の id で探し、行に `legacy_mark` を付ける (階層・agent・タブ・子は同じ会話の起動の行から引き、行が無ければ空)。記録が
  見つからない印は残して数えない (7 日を過ぎた印は読まずに消す)。印が無い Stop は file を 1 つ見て抜ける (= 毎回の応答で重い読みをしない)
書くのは、切った所の context の大きさ (= その応答が読んだ token)・使った量 (応答ごとの token の和と、API の単価の比で
重みづけた値)・どの封筒で始まったか・階層・子のタブの親 (= client の一覧の `parent_id` を、子が生きている最初の Stop で
1 回だけ読む。閉じた子は一覧から消えるので、単位の実績で子を親に足す時はこの行だけが頼り)。起動と起こしの行は、切り方の名前 (`cut`) と、最初の Stop までの全部の量
(`turn_answers`・`turn_used_weighted` = 前の切り方の値) も持つので、切り方を直した前後を比べられる。起動の行は、切った所から
その turn の終わりまでに context が増えた分 (`after_cut_context_tokens` = 起動の後に止まらず走り続けた分) を別の欄に持ち、
子のタブの行には起動の検査を打たない会話の印 (`status_check`: false) が付く。agent の folder の名前 (`agent_dir`) は
エージェントの根の名前で、起動役が渡す `AGENT_ROOT` から取り、無い時は起動した folder (`CLAUDE_PROJECT_DIR`) から上へ辿って
`CLAUDE.md` と `.tooling/` を持つ一番近い folder の名前、それも無ければ空 (= 階層・子のタブの作業の folder・worktree から
起動しても、会話の中で作業の folder が動いても変わらない)。記録の先は
`$AGENT_PLATFORM_ROOT/state/token-usage/fixed.jsonl` (git に載せない)。読むのは `startup/fixed_cost_summary.py`。
失敗は全部黙って通す (= 応答を止めない)。
"""

import glob
import json
import os
import re
import sys
import time
from pathlib import Path

TOOLING = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(TOOLING / name) for name in ("hooks", "lib", "startup")]

from startup_reads import startup_answer_count  # noqa: E402

WEIGHTS = {"input_tokens": 1.0, "cache_creation_input_tokens": 1.25, "cache_read_input_tokens": 0.1, "output_tokens": 5.0}
CONTEXT_KEYS = ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")
KINDS = (("session rollover", "rollover"), ("Tab opened by the client", "tab-open"), ("<child-start>", "child"))
CLOSE_MARK = 'session-rollover phase="close"'
CLOSE_OPENING = "Automatic session rollover"
HEAD_CHARS = 300
# Claude Code records a pasted multi-line prompt inside this block
PASTED_HEAD = re.compile(r'\s*(?:<pasted_content id="[^"\s>]+">\s*)?')
UNKNOWN_IDENTITY = {"agent_dir": "", "tier": "", "tab": "", "child": None}
CLOSE_SUFFIX = ".close"
CLOSE_QUIET_SECONDS = 5 * 60
# a close mark left this long is past the 7 days the summary counts: removed without being read again
CLOSE_KEEP_SECONDS = 7 * 86400
STARTUP_CUT = "reads"
WAKE_CUT = "first-answer"
WAKE_ANSWERS = 1


def state_dir() -> str:
    root = os.environ.get("AGENT_PLATFORM_ROOT", os.path.expanduser("~/agent-platform"))
    return os.path.join(root, "state", "token-usage")


def log_path() -> str:
    return os.path.join(state_dir(), "fixed.jsonl")


def human_text(row: dict) -> str:
    content = row.get("message", {}).get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list) and not any(b.get("type") == "tool_result" for b in content):
        return " ".join(b.get("text", "") for b in content if b.get("type") == "text")
    return ""


def delivered_text(row: dict) -> str:
    """The prompt a record row hands to the model, typed or taken from the queue; empty for queue bookkeeping and skill bodies."""
    attachment = row.get("attachment") or {}
    if row.get("type") == "attachment" and attachment.get("type") == "queued_command":
        return str(attachment.get("prompt") or "")
    if row.get("type") == "user" and not row.get("isMeta"):
        return human_text(row)
    return ""


def is_close_envelope(text: str) -> bool:
    """Whether a prompt is the client's closing envelope itself, not a message or a task that quotes one."""
    head = text[PASTED_HEAD.match(text).end():][:HEAD_CHARS]
    return head.startswith(CLOSE_OPENING) and CLOSE_MARK in head


def delivered_close(transcript: str, offset: int) -> int | None:
    """The byte of the row at or after `offset` where the close envelope reached the conversation; None while it has not."""
    position = offset
    with open(transcript, "rb") as fh:
        fh.seek(offset)
        for line in fh:
            try:
                row = json.loads(line)
            except ValueError:
                row = {}
            if is_close_envelope(delivered_text(row)):
                return position
            position += len(line)
    return None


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
            if opening is None:
                opening = delivered_text(row) or None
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


def agent_root(payload: dict) -> str:
    """The root folder of the agent this conversation belongs to, empty when none is found.

    The launcher names it in `AGENT_ROOT`. Without it, the nearest folder above the launch folder that holds both
    `CLAUDE.md` and `.tooling/` is the root (a tier folder or a child's work folder holds neither).
    """
    named = os.environ.get("AGENT_ROOT")
    if named:
        return named
    start = project_dir(payload)
    if not start:
        return ""
    path = Path(start)
    return str(next((p for p in (path, *path.parents) if (p / "CLAUDE.md").is_file() and (p / ".tooling").is_dir()), ""))


def numbers(opening: str, answers: list[dict], count: int) -> dict:
    """頭の `count` 本の応答の量。"""
    kept = answers[:count]
    head = opening[:HEAD_CHARS]
    kind = next((name for mark, name in KINDS if mark in head), "other")
    context = context_of(kept[-1]) if kept else 0
    raw = sum(a["usage"].get(k) or 0 for a in kept for k in WEIGHTS)
    return {"kind": kind, "answers": len(kept), "context_tokens": context, "used_tokens": raw, "used_weighted": round(weighted(kept))}


def tier_reads(payload: dict) -> list[str]:
    """根と、採用した階層の鎖の各段の `load.txt` が並べる file の名前 (= path の最後の部分) と、 `shared` の行の path。"""
    # この hook は毎回の応答で走るので、 会話の最初の Stop でだけ要る部品はここで読み込む (= import が約 25ms)
    from tier_load import NORMAL_TIER, tier_lists
    from tier_paths import is_tier, lineage

    tier = os.environ.get("AGENT_TIER", "")
    tier = "" if tier == NORMAL_TIER else tier
    if not is_tier(tier):
        return []
    if tier:
        start = Path(project_dir(payload) or ".")
        root = next((p for p in (start, *start.parents) if (p / tier).is_dir()), None)
    else:
        found = agent_root(payload)
        root = Path(found) if found else None
    if root is None:
        return []
    # an unreadable list is `tier-load`'s to report; here it only adds no names
    lists = tier_lists(root, lineage(tier), [])
    names = [Path(name).name for listed in lists for name in listed.files]
    # a shared file is named by its whole path: its last part alone is a common word
    names += [name for listed in lists for name in listed.shared]
    return [name for name in names if name]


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


def identity(payload: dict) -> dict:
    """Which agent, tier and tab this conversation is, as a row records it."""
    return {"agent_dir": os.path.basename(agent_root(payload).rstrip("/")), "tier": os.environ.get("AGENT_TIER", ""),
            "tab": os.environ.get("PWA_SID", ""), "child": os.environ.get("AGENT_CHILD") == "1"}


def write_row(phase: str, session: str, who: dict, row_numbers: dict, at: float | None = None) -> None:
    """Append one row; `at` is the time the row is about, now when it is None."""
    row = {"ts": time.strftime("%Y-%m-%dT%H:%M:%S%z", time.localtime(at)), "phase": phase, "session": session,
           **who, **row_numbers}
    with open(log_path(), "a", encoding="utf-8") as fh:
        fh.write(json.dumps(row, ensure_ascii=False) + "\n")


def mark_length(path: str, transcript: str) -> None:
    with open(path, "w") as fh:
        fh.write(str(os.path.getsize(transcript)))


def take_mark(path: str) -> int:
    with open(path) as fh:
        offset = int(fh.read().strip() or 0)
    os.remove(path)
    return offset


def save_close_mark(path: str, payload: dict, transcript: str) -> None:
    mark = {"transcript": transcript, "offset": os.path.getsize(transcript), **identity(payload)}
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(mark, fh, ensure_ascii=False)


def find_transcript(session: str) -> str | None:
    """The record of a conversation in any config folder of this machine; the latest written one when there are copies."""
    folders = [os.environ.get("CLAUDE_CONFIG_DIR", ""), *glob.glob(os.path.expanduser("~/.claude*"))]
    name = glob.escape(session) + ".jsonl"
    found = [p for f in folders if f for p in glob.glob(os.path.join(glob.escape(f), "projects", "*", name))]
    return max(found, key=os.path.getmtime, default=None)


def startup_identity(session: str) -> dict:
    """Agent, tier, tab and child flag as the first startup row of a conversation has them; unknown values without a row."""
    try:
        with open(log_path(), encoding="utf-8") as fh:
            for line in fh:
                if session not in line:
                    continue
                try:
                    row = json.loads(line)
                except ValueError:
                    continue
                if row.get("session") == session and row.get("phase") == "startup":
                    return {key: row.get(key, unknown) for key, unknown in UNKNOWN_IDENTITY.items()}
    except OSError:
        pass
    return dict(UNKNOWN_IDENTITY)


def load_close_mark(path: str, session: str, current: dict | None = None) -> dict | None:
    """The close mark with `transcript` and `offset`.

    A number-only mark takes `current` (the record and identity of the running conversation) when given. Without it the
    record is searched for and the identity comes from the startup row; None when the record is not found.
    """
    with open(path, encoding="utf-8") as fh:
        mark = json.loads(fh.read())
    if isinstance(mark, dict):
        return mark
    if current is None:
        transcript = find_transcript(session)
        if transcript is None:
            return None
        current = {"transcript": transcript, **startup_identity(session)}
    return {**current, "offset": int(mark), "legacy_mark": True}


def settle_close(path: str, session: str, *, quiet_seconds: int = 0, current: dict | None = None) -> None:
    """Write the close row of a mark and remove the mark, once the envelope has reached the conversation and was answered."""
    mark = load_close_mark(path, session, current)
    if mark is None:
        return
    written_at = os.path.getmtime(mark["transcript"])
    if time.time() - written_at < quiet_seconds:
        return
    start = delivered_close(mark["transcript"], mark["offset"])
    if start is None:
        return
    opening, answers = read_answers(mark["transcript"], start)
    if not weighted(answers):
        return
    who = {key: mark[key] for key in UNKNOWN_IDENTITY}
    old = {"legacy_mark": True} if mark.get("legacy_mark") else {}
    try:
        os.remove(path)
    except FileNotFoundError:
        # another hook settled this mark between the read and here
        return
    write_row("close", session, who, numbers(opening, answers, len(answers)) | old, written_at)


def settle_left_closes(marks: str, current: str) -> None:
    """Settle the close marks of other conversations that ended without a Stop."""
    for name in os.listdir(marks):
        session, suffix = os.path.splitext(name)
        if suffix != CLOSE_SUFFIX or session == current:
            continue
        path = os.path.join(marks, name)
        try:
            if time.time() - os.path.getmtime(path) > CLOSE_KEEP_SECONDS:
                os.remove(path)
                continue
            settle_close(path, session, quiet_seconds=CLOSE_QUIET_SECONDS)
        except (OSError, ValueError, KeyError, TypeError):
            # one unreadable mark must not hide the others
            continue


def on_prompt(payload: dict, transcript: str, marks: str) -> None:
    if is_close_envelope(payload.get("prompt") or ""):
        save_close_mark(os.path.join(marks, payload["session_id"] + CLOSE_SUFFIX), payload, transcript)


def on_session_start(payload: dict, transcript: str, marks: str) -> None:
    # a new conversation has no record yet when it starts
    if payload.get("source") == "resume" and os.path.isfile(transcript):
        mark_length(os.path.join(marks, payload["session_id"] + ".wake"), transcript)
    settle_left_closes(marks, payload["session_id"])


def on_stop(payload: dict, transcript: str, marks: str) -> None:
    session = payload["session_id"]
    close_mark = os.path.join(marks, session + CLOSE_SUFFIX)
    if os.path.exists(close_mark):
        settle_close(close_mark, session, current={"transcript": transcript, **identity(payload)})
    wake_mark = os.path.join(marks, session + ".wake")
    if os.path.exists(wake_mark):
        opening, answers = read_answers(transcript, take_mark(wake_mark))
        if answers:
            row = numbers(opening, answers, WAKE_ANSWERS) | {"kind": "wake", "cut": WAKE_CUT}
            row |= {"turn_answers": len(answers), "turn_used_weighted": round(weighted(answers))}
            write_row("startup", session, identity(payload), row)
    start_mark = os.path.join(marks, session)
    if not os.path.exists(start_mark):
        open(start_mark, "w").close()
        opening, answers = read_answers(transcript, 0)
        count = startup_answer_count([a["calls"] for a in answers], tier_reads(payload))
        row = numbers(opening, answers, count) | {"cut": STARTUP_CUT, "parent": parent_tab()}
        row["after_cut_context_tokens"] = context_of(answers[-1]) - row["context_tokens"] if answers else 0
        if os.environ.get("AGENT_CHILD") == "1":
            row["status_check"] = False
        row |= {"turn_answers": len(answers), "turn_used_weighted": round(weighted(answers))}
        write_row("startup", session, identity(payload), row)


def main() -> int:
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return 0
    transcript = payload.get("transcript_path") or ""
    event = payload.get("hook_event_name")
    if not payload.get("session_id") or (event != "SessionStart" and not os.path.isfile(transcript)):
        return 0
    marks = os.path.join(state_dir(), "seen")
    try:
        os.makedirs(marks, exist_ok=True)
        if event == "UserPromptSubmit":
            on_prompt(payload, transcript, marks)
        elif event == "SessionStart":
            on_session_start(payload, transcript, marks)
        else:
            on_stop(payload, transcript, marks)
    except (OSError, ValueError, KeyError, TypeError):
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
