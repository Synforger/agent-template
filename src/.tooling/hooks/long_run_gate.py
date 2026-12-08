#!/usr/bin/env python3
"""前で打った Bash が線 (= `long-run.toml` の秒) を超えたら命令の鍵と秒を記録し、 次に同じ鍵の命令を前で打とうとした時に、
打つ前で止めて `run_in_background` で打たせる hook の入口。

入口だけ。 payload を受けて `lib/long_run.py` (判定) と `lib/long_run_store.py` (記録と設定) を呼ぶ。
`templates/claude-parent.json` の PreToolUse・PostToolUse・PostToolUseFailure (どれも matcher Bash) から呼ぶ。
- PreToolUse: 前で打つ Bash (= `run_in_background` でない物) の鍵に記録が在れば止める (= deny)。 script の file が記録の後に
  書き換わっていれば 1 回通して測り直しの印を残し、 script でない記録が日数を過ぎていれば消して通す。 試験と build は止めない
- PostToolUse・PostToolUseFailure: 前で打った Bash の所要 (`duration_ms`) が線を超えたか、 Bash の道具の打ち切りで終わった
  (= 裏へ移された時は PostToolUse の結果の `timedOutAfterMs`、 殺された時は PostToolUseFailure の `error` の文) なら記録し、
  文脈に 1 行返す。 測り直しの呼び出しが線の下で終われば記録を消す。 試験と build は記録しない
- 裏の命令と Monitor は見ない。 記録の無い命令・線の下の命令では何も出さない。 読めない・壊れた入力は何も出さずに通す (= fail-open)
外す時は `templates/claude-parent.json` のこの 3 行を消す。 試験 = tests/test-long-run-gate.sh
"""
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "lib"))

from long_run import (  # noqa: E402
    BEFORE_BLOCK,
    BEFORE_EXPIRE,
    BEFORE_REMEASURE,
    CommandHead,
    block_message,
    command_head,
    elapsed_seconds,
    ended_on_timeout,
    is_out_of_scope,
    is_over_line,
    judge_before,
    key_text,
    live_records,
    new_record,
    record_line,
)
from long_run_store import LongRunStore, current_time, file_mtime, load_config, repo_root  # noqa: E402

GATED_TOOL = "Bash"
PRE, POST, POST_FAILURE = "PreToolUse", "PostToolUse", "PostToolUseFailure"


def emit(event: str, *, deny_reason: str = "", context: str = "") -> None:
    """hook の出力を 1 つの JSON にして出す (= 止める理由か文脈に足す行が在る時だけ)。"""
    output: dict = {"hookEventName": event}
    if deny_reason:
        output.update({"permissionDecision": "deny", "permissionDecisionReason": deny_reason})
    if context:
        output["additionalContext"] = context
    if len(output) > 1:
        print(json.dumps({"hookSpecificOutput": output}, ensure_ascii=False))


def key_of(command: str, cwd: str) -> tuple[str, CommandHead] | None:
    """命令の記録の鍵と頭 (= 頭を読めない命令は None)。"""
    head = command_head(command, cwd)
    if head is None:
        return None
    return key_text(repo_root(head.folder) or head.folder, head), head


def before_call(payload: dict, now: float) -> str | None:
    """PreToolUse: 記録の在る命令なら止める理由を返す (= 通す時は None)。"""
    store = LongRunStore()
    records = store.load_all()
    if not records:
        return None
    command = payload["tool_input"].get("command") or ""
    found = key_of(command, payload.get("cwd") or os.getcwd())
    record = records.get(found[0]) if found else None
    if not isinstance(record, dict):
        return None
    config = load_config()
    if config is None:
        return None
    key = found[0]
    script = record.get("script")
    decision = judge_before(record, now, file_mtime(script) if script else None, config)
    if decision == BEFORE_EXPIRE:
        store.remove(key, at=record.get("at"))
    elif decision == BEFORE_REMEASURE:
        store.add_remeasure(payload.get("tool_use_id") or "", key, now)
    elif decision == BEFORE_BLOCK and not is_out_of_scope(command):
        return block_message(float(record.get("seconds") or 0))
    return None


def after_call(payload: dict, now: float) -> str | None:
    """PostToolUse / PostToolUseFailure: 線を超えたか打ち切りで終わった命令を記録して行を返す (= 記録しない時は None)。"""
    seconds = elapsed_seconds(payload.get("duration_ms"))
    config = load_config()
    if seconds is None or config is None:
        return None
    store = LongRunStore()
    remeasured = store.take_remeasure(payload["tool_use_id"]) if payload.get("tool_use_id") else None
    timed_out = ended_on_timeout(payload.get("tool_response"), payload.get("error"))
    if not timed_out and not is_over_line(seconds, config):
        if remeasured:
            store.remove(remeasured)
        return None
    command = payload["tool_input"].get("command") or ""
    found = key_of(command, payload.get("cwd") or os.getcwd())
    if found is None or is_out_of_scope(command):
        return None
    key, head = found
    store.save(key, new_record(head, command, seconds, now, timed_out=timed_out),
               kept=lambda records: live_records(records, now, config))
    return record_line(seconds, config)


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        event = payload.get("hook_event_name")
        tool_input = payload.get("tool_input")
        if payload.get("tool_name") != GATED_TOOL or not isinstance(tool_input, dict) or tool_input.get("run_in_background"):
            return 0
        if event == PRE:
            reason = before_call(payload, current_time())
            if reason:
                emit(event, deny_reason=reason)
        elif event in (POST, POST_FAILURE):
            line = after_call(payload, current_time())
            if line:
                emit(event, context=line)
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
