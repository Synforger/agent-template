#!/usr/bin/env python3
"""機械の負荷の線の上で新しい重い流しを止め、 エージェントが流した試験が「その repo のいつもの時間」を越えた時だけ鳴り、
縮めるか受け入れるまで閉じる手を止める hook。

入口だけ。 payload を受けて `lib/load_line.py`・`lib/test_time.py` (判定) と `lib/load_line_store.py`・`lib/test_time_store.py`
(状態) を呼ぶ。 settings の PreToolUse (matcher Bash|Monitor)・PostToolUse (matcher Bash)・PostToolUseFailure (matcher Bash) から呼ぶ。
試験 = tests/test-test-time-gate.sh と tests/test-load-gate.sh。 受け入れの命令 = `work/test-time.py`

- PreToolUse の一番前 (= 手元の e2e の関所。 Bash と Monitor): 命令に e2e (`playwright test`・名前に e2e を含む package の script と
  task と make の target) を打つ段が在れば、 子のタブでない・`heavy-run` の包みの中・`--project` が 1 つ・`--workers` が明示の 1・
  機械で走っている e2e (= `state/platform/heavy-claims/` の生きている claim の命令) が 0 本、 を全部満たす時だけ通し (= 命令に
  `FULL_RUN_REASON=release` が前置きされた版を切る時の 1 回は `--project` の数を問わない)、 欠けた条件を名指して deny する。 止めた時と通した時は `state/platform/e2e-gate.jsonl` に 1 行足し、 子が打って止めた時は親のタブへ知らせる。
  `CI` の環境変数が在る時は判定しない。 判定は `lib/e2e_gate.py`、 読み書きは `lib/e2e_gate_store.py`。 試験 = tests/test-e2e-gate.sh

- PreToolUse の前段 (= 負荷の線。 Bash と Monitor): 器の状態の file (B) と設定の file (A) が在る時だけ動く。
  B の state が under なら何もしない。 stop では新しい重い流し (= 試験と build。 裏か前かは見ない) を止めて止めた記録 (C) に
  1 行足し、 narrow ではタブの重い束が 0 本の時だけ「機械で 1 本・並列 1」の 1 行を付けて通す。 B が古ければ自分で機械の
  CPU を読み、 線の上なら narrow として扱う (= 束の数も古いので、 重い流しは止める)。 重くない命令には、 同じ会話に
  決めた分ごとに 1 回 `[load]` の 1 行を付ける。 止めた呼び出しは試験の始まりを記録しない (= 後段へ進まない)。 命令の頭が `LOAD_GATE_ASK=1` の Bash は、 止める代わりに番人の印を残して許可の窓
  (`permissionDecision: "ask"`) を出し、 走った (= 終わりの hook が来た) 時にその会話の決めた分を通す。 その時タブ (`PWA_SID`) が
  在れば、 タブの許可も同じ時刻から始める。 タブの許可 (= 自分で得た物か、 親のタブ `PWA_PARENT_SID` が
  `work/load-pass.py give` で渡した物) の在るタブも、 会話によらず同じ時刻まで通す。 Monitor は前段だけ

- PreToolUse の段 3 の門 (= 全体の流し): repo が宣言した入口の 1 行が `kind=all` の試験の命令 (= 毎回は流さない全体・全ブラウザ・install.bats の類)
  は、 命令の頭に理由 (`FULL_RUN_REASON=night|release|operator`) が無ければ deny する。 `night` は夜 (23 時から 7 時) の時計の中だけ通り、
  `release` (版を切る前) と `operator` (操作者の頼み) は申告のまま通して記録に残す。 断る文は、 触った所の試験を選ぶ口で流す次の手を書く。
  ただし命令の試験の段が全部、 試験を名指している時 (= bats の `-f`・pytest の `-k` などの名前の絞り、 または試験の file か
  `path::名前` を 1 つ以上渡した呼び) は全体の流しとして断らず、 部分の流しとして数える。 名指しの無い段 (`bats tests/`・`task ci`・
  `pytest` だけ) は今まで通り断る。 判定は `names_one_test` の 1 か所 (= この file。 入口の file に判定を置くのは、 断る条件をこの門の中で完結させるため)。
  受付の命令 (`heavy-run … -- <命令>`) で包んだ命令は、 包みの中を読む (`lib/test_time.py`)。 全体の流しを断る判定の本体も同じ file。
  負荷の線 (前段) が止めるのは包んでいない重い流しだけで、 包んだ流しは受付の命令の待ち (空きのメモリと 30 秒ごとの 1 行) に任せる。 この門は包んだ流しにも効く
  入口の宣言が無い repo は流しの範囲が分からないので、 今まで通り何も言わない。 負荷の線 (前段) とは別の物で、 空いていても断る

- PreToolUse: まず終わった background の記録を終わりにする (下)。 閉じる手で鳴りが残っていれば deny。
  試験の命令で、 同じ repo の別の session の終わっていない記録 (30 分以内) が在れば deny。 それ以外の試験の命令は、 始まりを記録する
  (= この hook を起こした claude の process の pid と始まりの時刻も)。
  ただし両方の種別 (= repo が宣言した命令が出す入口の 1 行の `kind`) の片方でも `none`・`part` と分かっていれば止めない。
  種別の分からない流し (= 宣言が無い repo) は今のまま止め合う
  秒は命令の全体でしか測れないので、 試験が複数在る命令は束で 1 つの試験として数える。
  試験の外に軽い段 (= folder の移動と出力の絞り) 以外が在る命令は、 ぶつかりには数えるが測らない (= 鳴らさず、 基準も書かない)
  ほかの hook が断った呼び出しには終わりの hook が来ないので、 ぶつかる前にその会話の記録の結果の行を見て、 終わった物は捨てる
  閉じたタブは結果の行も書かないので、 記録の claude の process が居ない (か始まりの時刻が違う) 物も捨てる。
  pid の欄の無い記録は、 結果の行と 30 分の窓で判定する
- PostToolUse: まず終わった background の記録を終わりにする。 始まりと比べて秒数を出し、 基準と比べる。
  基準の鍵は (repo の根, 命令, 出力の入口の 1 行が選んだ area の組)。 1 行が `none` の流しは記録しない。 1 行が無い流しは今の鍵
  線を越えたら鳴りを残して文脈に文を足す。 収まれば基準を更新し、 同じ鍵の鳴りを消す。 `run_in_background` の命令は、 ここでは終わりにしない
- PostToolUseFailure: 始まりの記録を捨てるだけ (= 失敗した試験の時間は基準にしない)
- background の終わり: 知らせは UserPromptSubmit を通らず、 会話の記録に `queue-operation` の `enqueue` の行で残る。
  Bash の hook が呼ばれるたび (どの session でも)、 終わっていない background の記録の会話の記録の末尾から同じ tool-use-id の行を探し、
  見つけたら、 その行の時刻を終わりとして判定する (status が completed の時だけ。 出力は output-file の末尾)。
  記録の持ち主の session の hook なら文を文脈に足し、 別の session の hook なら鳴りを持ち主の session に残すだけ
- 読めない・書けない・壊れた入力は、 何も出さずに通す (= fail-open)。 鳴らない時は何も出さない
"""
import hashlib
import json
import os
import shlex
import sys
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))

from bypass_prompt_gate import ask_mark_name  # noqa: E402
from e2e_gate import (  # noqa: E402
    CHILD_VALUE,
    CHILD_VARIABLE,
    is_running_e2e,
    log_row,
    missing_conditions,
    parent_notice,
    refusal_message,
    should_judge,
)
from e2e_gate_store import E2eGateStore  # noqa: E402
from load_line import (  # noqa: E402
    DECISION_PASS,
    STATE_UNDER,
    LoadLineConfig,
    ask_reason,
    asks_for_window,
    blocked_row,
    is_note_due,
    is_pass_active,
    is_tab_pass_active,
    judge_call,
    machine_state,
)
from load_line_store import LoadLineStore, current_machine_cpu, machine_cores  # noqa: E402
from test_time import (  # noqa: E402
    COLLISION_WINDOW_SECONDS,
    e2e_runs,
    baseline_key,
    closing_deny_message,
    collides,
    collision_message,
    is_closing_hand,
    is_timed_alone,
    KIND_ALL,
    KIND_NONE,
    KIND_PART,
    full_run_reason,
    full_run_refusal,
    merged_selection,
    next_base,
    parse_selections,
    find_task_notification,
    has_ended,
    is_unwrapped_heavy_run,
    is_owner_gone,
    ring_limit,
    ring_message,
    rings,
    runs_label,
    selection_label,
    slowest_lines,
    test_runs,
)
from test_time_store import (  # noqa: E402
    OUTPUT_TAIL_BYTES,
    TRANSCRIPT_TAIL_BYTES,
    TestTimeStore,
    claude_process,
    current_time,
    probe_output,
    process_is_alive,
    process_started,
    read_tail,
    repo_root,
)

#: 受け入れの命令。 hook は 1 本の写しが機械の全部のタブで走るので、 打つ folder によらない path で名指す
ACCEPT_COMMAND = f"python3 {shlex.quote(str(Path(__file__).resolve().parents[1] / 'work' / 'test-time.py'))}"
#: 子のタブへ負荷の線の許可を渡す命令 (= 子のタブの id を後ろに付ける)。 受け入れの命令と同じく、 打つ folder によらない path
GIVE_COMMAND = f"python3 {shlex.quote(str(Path(__file__).resolve().parents[1] / 'work' / 'load-pass.py'))} give"
#: hook が見る道具。 Monitor は負荷の前段だけ (= 裏で命令を走らせられるので、 同じ見分けに通す)
GATED_TOOLS = ("Bash", "Monitor")
DENY, ASK = "deny", "ask"
#: 負荷の線の上の `[load]` の行に足す、 待つ範囲の 1 文 (= 重くない呼びに付く行を「全部止まれ」と読まれないため)
LOAD_NOTE_SCOPE = "重い実行 (試験・build・e2e) だけが待つ。 読む・書く・渡すは止めない。"
#: 名指しを読む runner → (試験の名前を絞る旗, 値を 1 つ取るほかの旗)。 旗の値を試験の file と読み違えないために値の旗も持つ
NAMING_RUNNERS = {
    "bats": (("-f", "--filter"), ("-F", "-j", "--formatter", "--jobs", "--filter-tags", "--filter-status",
                                   "--report-formatter", "--output", "--setup-suite-file")),
    "pytest": (("-k",), ("-m", "-n", "-p", "-c", "-o", "--ignore", "--ignore-glob", "--deselect", "--rootdir", "--tb",
                         "--maxfail", "--junitxml", "--basetemp", "--durations")),
    "vitest": (("-t", "--testNamePattern"), ("-c", "-r", "--config", "--root", "--reporter", "--project",
                                             "--outputFile", "--environment", "--pool")),
}
GLOB_CHARACTERS = "*?["
TEST_NAME_SEPARATOR = "::"


def names_one_test(runs: list[tuple[Path, str]]) -> bool:
    """命令の試験の段が全部、 試験を名指して流しているか (= 名指す = 名前の絞りの旗か、 試験の file か `path::名前` を 1 つ以上渡す)。
    名指しの無い段 (`bats tests/`・`task ci`・`pytest` だけ) と、 読めない段が 1 つでも在れば偽 (= 今まで通り全体の流しとして扱う)。"""
    return bool(runs) and all(_names_a_test(command) for _, command in runs)


def _names_a_test(command: str) -> bool:
    """試験の 1 段が、 試験を名指して流しているか。"""
    try:
        words = shlex.split(command)
    except ValueError:
        return False
    starts = [index for index, word in enumerate(words) if os.path.basename(word) in NAMING_RUNNERS]
    if not starts:
        return False
    name_flags, value_flags = NAMING_RUNNERS[os.path.basename(words[starts[0]])]
    rest = iter(words[starts[0] + 1:])
    for word in rest:
        if word == "--":
            return any(_is_test_word(after) for after in rest)
        if word in name_flags or any(word.startswith(flag + "=") for flag in name_flags if flag.startswith("--")):
            return True
        if word in value_flags:
            next(rest, None)
        elif not word.startswith("-") and _is_test_word(word):
            return True
    return False


def _is_test_word(word: str) -> bool:
    """引数が試験の file (= 拡張子の在る path。 folder や glob は含まない) か、 `path::名前` か。"""
    if any(character in word for character in GLOB_CHARACTERS) or word.endswith("/"):
        return False
    return TEST_NAME_SEPARATOR in word or bool(Path(word).suffix)


def emit(event: str, decision: str | None, reason: str, contexts: list[str]) -> None:
    """hook の出力を 1 つの JSON にして出す (= 止めるか許可を訊く決めか、 流した本人の文脈に足す文があれば。 無ければ何も出さない)。"""
    output: dict = {"hookEventName": event}
    if decision:
        output.update({"permissionDecision": decision, "permissionDecisionReason": reason})
    if contexts:
        output["additionalContext"] = "\n\n".join(contexts)
    if len(output) > 1:
        print(json.dumps({"hookSpecificOutput": output}, ensure_ascii=False))


def response_text(response) -> str:
    """PostToolUse の tool_response から出力の文字列を取る (= 文字列でも、 stdout / stderr を持つ dict でも)。"""
    if isinstance(response, str):
        return response
    if isinstance(response, dict):
        return "\n".join(str(response.get(name) or "") for name in ("stdout", "stderr"))
    return ""


def call_id(payload: dict) -> str:
    """呼び出しの id (= payload の tool_use_id。 無ければ session と命令から作る。 始まりと終わりで同じ値になる)。"""
    if payload.get("tool_use_id"):
        return payload["tool_use_id"]
    command = (payload.get("tool_input") or {}).get("command") or ""
    return f"{payload.get('session_id') or ''}-{hashlib.sha1(command.encode()).hexdigest()[:12]}"


def still_running(records: list[dict], store: TestTimeStore) -> list[dict]:
    """claude の process が居ない物と、 会話の記録に結果の行が在る物を捨てた、 まだ流れている記録
    (= pid の欄が無く会話の記録も読めない物は流れている物として残す)。"""
    running: list[dict] = []
    for record in records:
        path, tool_use_id = record.get("transcript_path"), record.get("tool_use_id")
        if tool_use_id and is_owner_gone(record, process_is_alive, process_started):
            store.finish(tool_use_id)
            continue
        if path and tool_use_id:
            transcript = read_tail(path, TRANSCRIPT_TAIL_BYTES)
            if has_ended(transcript, tool_use_id, background=bool(record.get("background"))):
                store.finish(tool_use_id)
                continue
        running.append(record)
    return running


def owner_fields() -> dict:
    """記録に足す、 この hook を起こした claude の process の欄 (= 見つからなければ空)。"""
    pid = claude_process(os.getppid())
    if pid is None:
        return {}
    started = process_started(pid)
    return {"claude_pid": pid, **({"claude_started": started} if started else {})}


def open_window(payload: dict, store: LoadLineStore, now: float) -> bool:
    """許可の窓の前に、 番人の印 (= `bypass_prompt_gate.py` が窓を操作者に上げる印) と、 窓を出した呼び出しを残す。
    会話・prompt・呼び出しの id のどれかが無ければ残さず偽 (= 窓は出さずに止める)。"""
    session, prompt_id, tool_use_id = payload.get("session_id"), payload.get("prompt_id"), payload.get("tool_use_id")
    if not session or not prompt_id or not tool_use_id:
        return False
    if not store.save_guard_ask_mark(ask_mark_name(session, prompt_id, payload.get("tool_input"))):
        return False
    store.save_ask(tool_use_id, session, now)
    return True


def e2e_refusal(payload: dict, now: float) -> str | None:
    """PreToolUse の一番前: 手元の e2e を打つ命令を関所に通す。 止める理由を返し (= 通す時と、 e2e の無い命令は None)、
    e2e の在る命令は止めた時も通した時も記録に 1 行足し、 子のタブが打って止めた時は親へ知らせる。"""
    command = (payload.get("tool_input") or {}).get("command") or ""
    runs = e2e_runs(command)
    if not runs or not should_judge(os.environ):
        return None
    store = E2eGateStore.from_environment()
    running = [line for line in store.claim_command_lines() if is_running_e2e(line)]
    is_child = os.environ.get(CHILD_VARIABLE) == CHILD_VALUE
    missing = missing_conditions(runs, command=command, is_child=is_child, running_commands=running)
    at = datetime.fromtimestamp(now).astimezone().isoformat(timespec="seconds")
    row = log_row(at, missing, environ=os.environ, cwd=payload.get("cwd") or "", command=command)
    store.add_row(row)
    if not missing:
        return None
    if row["parent"]:
        store.notify_parent(row["parent"], parent_notice(row), now=now)
    return refusal_message(missing)


def load_stage(payload: dict, now: float) -> tuple[str | None, str, list[str]]:
    """PreToolUse の前段: 機械の負荷の線で、 新しい重い流しを止めるか通すか。 (決め `deny`・`ask`・None, 理由, 文脈に足す行) を返す。
    B か A が無い (= 線を持たない機械) か、 state が under なら何もしない。"""
    store = LoadLineStore.from_environment()
    snapshot = store.load_snapshot() if store else None
    tables = store.load_tables() if store and snapshot is not None else None
    if store is None or snapshot is None or tables is None:
        return None, "", []
    config = LoadLineConfig.from_tables(tables)
    machine = machine_state(snapshot, now, config, cpu_reader=current_machine_cpu, cores=machine_cores())
    state, stale_cpu, cores = machine.state, machine.stale_cpu, machine.cores
    if state == STATE_UNDER:
        return None, "", []
    tool_input = payload.get("tool_input") or {}
    command = tool_input.get("command") or ""
    session = payload.get("session_id") or ""
    own_tab, parent_tab = os.environ.get("PWA_SID") or None, os.environ.get("PWA_PARENT_SID") or None
    is_heavy = is_unwrapped_heavy_run(command)
    has_pass = is_heavy and (
        is_pass_active(store.load_pass_granted_at(session), now)
        or (own_tab is not None and is_tab_pass_active(store.load_tab_pass(own_tab), now, parent_tab))
    )
    verdict = judge_call(
        snapshot, state, config, is_heavy=is_heavy, has_pass=has_pass,
        is_note_due_now=is_note_due(store.load_noted_at(session), now, config), stale_cpu=stale_cpu, cores=cores,
        own_tab=own_tab, parent_tab=parent_tab, give_command=GIVE_COMMAND,
    )
    if verdict.is_noted:
        store.save_noted_at(session, now)
    if verdict.decision == DECISION_PASS:
        notes = [line if is_heavy else f"{line} {LOAD_NOTE_SCOPE}" for line in verdict.lines]
        return None, "", notes
    if payload.get("tool_name") == "Bash" and asks_for_window(command) and open_window(payload, store, now):
        return ASK, ask_reason(snapshot, state, stale_cpu=stale_cpu, cores=cores, give_command=GIVE_COMMAND), []
    at = datetime.fromtimestamp(now).astimezone().isoformat(timespec="seconds")
    store.add_blocked(blocked_row(at, session, own_tab, payload.get("cwd") or "", command))
    return DENY, verdict.reason, []


def start_pass(payload: dict, now: float) -> None:
    """PostToolUse / PostToolUseFailure: 許可の窓を出した呼び出しが走ったなら (= 操作者の「はい」)、 その会話とタブを通し始める。"""
    store = LoadLineStore.from_environment()
    if store and payload.get("tool_use_id"):
        store.take_ask(payload["tool_use_id"], now, tab=os.environ.get("PWA_SID") or None)


def before_call(payload: dict, store: TestTimeStore, now: float) -> str | None:
    """PreToolUse: 閉じる手と試験のぶつかりを止める理由を返し (= 通す時は None)、 通す試験の始まりを記録する。"""
    tool_input = payload.get("tool_input") or {}
    command = tool_input.get("command") or ""
    session = payload.get("session_id") or ""
    if is_closing_hand(command) and store.ringing(session):
        return closing_deny_message(store.ringing(session), ACCEPT_COMMAND)
    runs = test_runs(command, Path(payload.get("cwd") or "."))
    root = repo_root(runs[0][0]) if runs else None
    if not root:
        return None
    selection = merged_selection(parse_selections(probe_output(root)))
    kind = selection.kind if selection else None
    if kind == KIND_ALL and names_one_test(runs):
        kind = KIND_PART
    reason = full_run_reason(command)
    if kind == KIND_ALL and (refusal := full_run_refusal(reason, Path(root).name, now)):
        return refusal
    elsewhere = [
        record for record in still_running(store.running_elsewhere(root, session, now, COLLISION_WINDOW_SECONDS), store)
        if collides(kind, record.get("kind"))
    ]
    if elsewhere:
        return collision_message(Path(root).name, now - min(record["started_at"] for record in elsewhere))
    tool_use_id = call_id(payload)
    store.start(tool_use_id, {
        "session": session, "repo": root, "command": runs_label(root, runs), "started_at": now,
        "background": bool(tool_input.get("run_in_background")), "tool_use_id": tool_use_id,
        "timed": is_timed_alone(command), "kind": kind, "full_run_reason": reason,
        "transcript_path": payload.get("transcript_path") or "", **owner_fields(),
    })
    return None


def judge(record: dict, output: str, now: float, store: TestTimeStore) -> str | None:
    """終わった試験を基準と比べる。 線を越えたら鳴りを残して文を返し、 収まれば基準を更新して同じ鍵の鳴りを消す。
    測らない命令の記録と、 入口の 1 行が `none` (= 流さなかった) の流しには何もしない。"""
    if not record.get("timed", True):
        return None
    selection = merged_selection(parse_selections(output))
    if selection is not None and selection.kind == KIND_NONE:
        return None
    elapsed = now - record["started_at"]
    key = baseline_key(record["repo"], record["command"], selection)
    base = store.load_base(key)
    if rings(base, elapsed):
        slowest = slowest_lines(output)
        scope = selection_label(selection)
        store.add_ring(record["session"], {
            "key": key, "repo": record["repo"], "command": record["command"], "base": base, "elapsed": elapsed,
            "limit": ring_limit(base), "slowest": slowest, "at": now, "scope": scope,
        })
        return ring_message(Path(record["repo"]).name, record["command"], base, elapsed, slowest, ACCEPT_COMMAND, scope)
    store.save_base(key, next_base(base, elapsed))
    store.clear_ring(record["session"], key)
    return None


def after_call(payload: dict, store: TestTimeStore, now: float, *, succeeded: bool) -> str | None:
    """PostToolUse / PostToolUseFailure: 始まりの記録を終わりにして判定し、 鳴る時はその文を返す。"""
    if succeeded and (payload.get("tool_input") or {}).get("run_in_background"):
        return None
    record = store.finish(call_id(payload))
    if record is None or not succeeded:
        return None
    return judge(record, response_text(payload.get("tool_response")), now, store)


def settle_background(session: str, store: TestTimeStore) -> list[str]:
    """会話の記録に終わりの知らせが残った background の記録を終わりにして判定する。 session の持ち物で鳴った文だけ返す (別の session の物は鳴りを残すだけ)。"""
    messages: list[str] = []
    transcripts: dict[str, str] = {}
    for record in store.running_background():
        path = record["transcript_path"]
        if path not in transcripts:
            transcripts[path] = read_tail(path, TRANSCRIPT_TAIL_BYTES)
        notice = find_task_notification(transcripts[path], record["tool_use_id"])
        if notice is None:
            continue
        store.finish(record["tool_use_id"])
        if notice.status != "completed":
            continue
        output = read_tail(notice.output_file, OUTPUT_TAIL_BYTES) if notice.output_file else ""
        message = judge(record, output, notice.ended_at, store)
        if message and record["session"] == session:
            messages.append(message)
    return messages


def main() -> int:
    try:
        payload = json.load(sys.stdin)
        event, tool = payload.get("hook_event_name"), payload.get("tool_name")
        if tool not in GATED_TOOLS or event not in ("PreToolUse", "PostToolUse", "PostToolUseFailure"):
            return 0
        now = current_time()
        if tool != "Bash":
            if event == "PreToolUse":
                refusal = e2e_refusal(payload, now)
                emit(event, *((DENY, refusal, []) if refusal else load_stage(payload, now)))
            return 0
        store = TestTimeStore()
        contexts = settle_background(payload.get("session_id") or "", store)
        decision, reason = None, ""
        if event == "PreToolUse":
            refusal = e2e_refusal(payload, now)
            decision, reason, load_lines = (DENY, refusal, []) if refusal else load_stage(payload, now)
            contexts += load_lines
            if decision is None:
                reason = before_call(payload, store, now) or ""
                decision = DENY if reason else None
        else:
            start_pass(payload, now)
            message = after_call(payload, store, now, succeeded=event == "PostToolUse")
            contexts += [message] if message else []
        emit(event, decision, reason, contexts)
    except Exception:  # noqa: BLE001  hook は何があっても作業を止めない
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
