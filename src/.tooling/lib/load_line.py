#!/usr/bin/env python3
"""機械の負荷の線の判定 (= file・状態・外の命令に触らない計算)。

呼ぶのは `hooks/test_time_gate.py` (= Bash と Monitor の前に、 線の上で新しい重い流しを止める段)・
`work/merge_full_run.py` (= merge の後の全部の流しを、 線の下まで待たせる)・`startup/client_capacity.py` (= 起動の検査の
`load:` の行)。 読み書きは `load_line_store.py`。 線の state の決め方 (`machine_state`) は、 hook と merge の後の流しが同じ物を呼ぶ。
3 つの file の形 (設定の A・状態の B・止めた記録の C) は、 器の負荷の線の約束が真値で、 ここはそれを読むだけ:
  - A の表 (`[line]`・`[bundles]`・`[hook]`) から `LoadLineConfig` を作る (= 無い値は約束の既定)
  - B の `state` (`under`・`narrow`・`stop`) と時刻を読み、 `stale_minutes` より古ければ今の機械の CPU で `narrow` か `under` に
    決め直す (= `stop` はタブの分の CPU を切り分ける client の見張りだけが決める)
  - 重い流し (= `test_time.is_unwrapped_heavy_run`。 受付の命令で包んだ流しは数えず、 受付が空きを待つ) を、 stop では止め、 narrow ではタブの重い束が 0 本の時だけ通し、 under では何もしない
  - 線の上の重くない命令には、 同じ会話に `note_minutes` に 1 回 `[load]` の 1 行を付ける
  - 操作者の許可の窓 (= 命令の頭の `LOAD_GATE_ASK=1`) で通した会話は、 `PASS_MINUTES` の間は線の上でも通す
  - タブの許可 (= 窓で得たタブの許可か、 親のタブが `work/load-pass.py give` で渡した許可) の在るタブも、 同じ時刻まで通す。
    効くのは、 渡したタブの欄が空 (= 自分で得た) か自分の親のタブの物だけ (= 別のタブが勝手に渡した印は使わない)
試験 = tests/test-load-line.sh (判定と読み書き)、 hook を通す試験 = tests/test-load-gate.sh
"""

from __future__ import annotations

import re
from collections.abc import Callable
from dataclasses import dataclass, fields
from datetime import datetime

STATE_UNDER, STATE_NARROW, STATE_STOP = "under", "narrow", "stop"
STATES = (STATE_UNDER, STATE_NARROW, STATE_STOP)
DECISION_PASS, DECISION_STOP = "pass", "stop"
#: 操作者が許可の窓で「はい」と言った会話を、 線の上でも通す長さ
PASS_MINUTES = 30
#: 通す口を使った回数を数える長さ (= 起動の行の `passes7d`)。 これより古い許可の印は hook が書く時に消す
PASS_RECORD_DAYS = 7
#: 窓を出した呼び出しの印を残す長さ (= 「いいえ」で終わりの hook が来ない印は、 これを過ぎたら hook が書く時に消す)
ASK_RECORD_MINUTES = 30
SECONDS_PER_DAY = 24 * 60 * 60
#: 止めた文と `[load]` の行に載せる束の数
TOP_COUNT = 3
#: C の 1 行に残す命令の頭の長さ
BLOCKED_COMMAND_CHARACTERS = 200
SECONDS_PER_MINUTE = 60
#: 許可の窓を求める印 (= 命令の頭の代入。 試験と build の見分けは代入を飛ばすので、 付けても同じ命令に見える)
ASK_VARIABLE = "LOAD_GATE_ASK"
#: 止めた文が勧める、 重い命令を包む受付の命令 (= 包んだ流しは線で止めずに、 受付が空きを待つ)
INTAKE_COMMAND_HINT = "python3 .tooling/runners/heavy_run.py --label <名> -- <命令>"
ASK_PREFIX = re.compile(rf"^\s*{ASK_VARIABLE}=1\s")
#: A の表のどの節の値か (= 欄の名前 → 節の名前)
CONFIG_SECTIONS = {
    "tab_ratio": "line",
    "tab_exit_ratio": "line",
    "pressure_stop": "line",
    "age_minutes": "bundles",
    "note_minutes": "hook",
    "stale_minutes": "hook",
}


@dataclass(frozen=True)
class LoadLineConfig:
    """設定の file (A) の値のうち、 hook と起動の行が使う物。 既定は約束の値。"""

    tab_ratio: float = 0.75
    tab_exit_ratio: float = 0.6
    pressure_stop: int = 4
    age_minutes: float = 10.0
    note_minutes: float = 10.0
    stale_minutes: float = 3.0

    @classmethod
    def from_tables(cls, tables: dict) -> LoadLineConfig:
        """A の表 (= 上書きを重ねた後の dict) から作る。 無い値・数でない値・0 以下の値は既定のまま。"""
        values: dict[str, float | int] = {}
        for field in fields(cls):
            section = tables.get(CONFIG_SECTIONS[field.name])
            value = section.get(field.name) if isinstance(section, dict) else None
            if isinstance(value, (int, float)) and not isinstance(value, bool) and value > 0:
                values[field.name] = int(value) if field.name == "pressure_stop" else float(value)
        return cls(**values)


@dataclass(frozen=True)
class MachineState:
    """機械が線のどこに在るか。 stale_cpu は B が古く、 呼び手が読んだ機械の CPU (= コア数で数えた値) で決めた時だけ在る
    (= 文にその値を書く)。 cores は B のコア数で、 B が古く B に無ければ呼び手が読んだコア数。"""

    state: str
    stale_cpu: float | None = None
    cores: int | None = None


@dataclass(frozen=True)
class TabPass:
    """タブの許可の印の中身。 granted_at は許可の始まりの時刻 (= 渡された許可は親の始まり)、 given_by は渡したタブの id
    (= 窓で自分で得た許可は空)。"""

    granted_at: float
    given_by: str = ""


@dataclass(frozen=True)
class LoadVerdict:
    """1 つの呼び出しへの答え。 decision は `pass` か `stop`、 lines は通す時に文脈に足す行、 reason は止める文。
    is_noted は `[load]` の行を足した印 (= 呼ぶ側が会話の時刻を残す)。"""

    decision: str
    lines: tuple[str, ...] = ()
    reason: str = ""
    is_noted: bool = False


def merged_tables(base: dict, override: dict) -> dict:
    """製品の A に機械ごとの上書きを重ねた表 (= 節の中の値ごとに上書きが勝つ)。"""
    merged = {name: dict(section) if isinstance(section, dict) else section for name, section in base.items()}
    for name, section in override.items():
        if isinstance(section, dict) and isinstance(merged.get(name), dict):
            merged[name] = {**merged[name], **section}
        else:
            merged[name] = section
    return merged


def snapshot_at(snapshot: dict) -> float | None:
    """B の `at` (ISO8601) の epoch 秒 (= 読めなければ None)。"""
    try:
        return datetime.fromisoformat(str(snapshot["at"]).replace("Z", "+00:00")).timestamp()
    except (KeyError, ValueError, TypeError):
        return None


def is_stale(snapshot: dict, now: float, config: LoadLineConfig) -> bool:
    """B が `stale_minutes` より古いか (= 時刻が読めない B も古い物として扱い、 hook が自分で機械の CPU を読む)。"""
    at = snapshot_at(snapshot)
    return at is None or now - at > config.stale_minutes * SECONDS_PER_MINUTE


def snapshot_state(snapshot: dict) -> str:
    """B の `state` (= 知らない値は under。 線を判定するのは見張りで、 読めない値で止めない)。"""
    state = snapshot.get("state")
    return state if state in STATES else STATE_UNDER


def snapshot_cores(snapshot: dict) -> int | None:
    """B の `cores` (= 正の整数でなければ None)。"""
    cores = snapshot.get("cores")
    return cores if isinstance(cores, int) and not isinstance(cores, bool) and cores > 0 else None


def stale_state(machine_cpu: float, cores: int, config: LoadLineConfig) -> str:
    """B が古い時の state。 機械の CPU がコア数 × tab_ratio 以上なら narrow、 それ以外は under。"""
    return STATE_NARROW if machine_cpu >= cores * config.tab_ratio else STATE_UNDER


def machine_state(snapshot: dict, now: float, config: LoadLineConfig, *, cpu_reader: Callable[[], float | None],
                  cores: int) -> MachineState:
    """B と今の値から、 機械が線のどこに在るか。 B が新しければ B の state、 古ければ cpu_reader が返す今の機械の CPU と
    コア数 (= B に無ければ cores) で決め直す。 cpu_reader は B が古い時だけ呼び、 読めなければ (= None) under。"""
    known_cores = snapshot_cores(snapshot)
    if not is_stale(snapshot, now, config):
        return MachineState(snapshot_state(snapshot), None, known_cores)
    machine_cpu = cpu_reader()
    if machine_cpu is None:
        return MachineState(STATE_UNDER, None, known_cores)
    stale_cores = known_cores or cores
    return MachineState(stale_state(machine_cpu, stale_cores, config), machine_cpu, stale_cores)


def asks_for_window(command: str) -> bool:
    """命令の頭に許可の窓を求める印 (`LOAD_GATE_ASK=1 `) が在るか。"""
    return bool(ASK_PREFIX.match(command))


def is_note_due(noted_at: float | None, now: float, config: LoadLineConfig) -> bool:
    """同じ会話に `[load]` の行を出してよいか (= 前に出してから `note_minutes` が過ぎたか、 まだ出していないか)。"""
    return noted_at is None or now - noted_at >= config.note_minutes * SECONDS_PER_MINUTE


def is_pass_active(granted_at: float | None, now: float) -> bool:
    """操作者の許可で通す時間の中か。"""
    return granted_at is not None and 0 <= now - granted_at < PASS_MINUTES * SECONDS_PER_MINUTE


def is_tab_pass_active(tab_pass: TabPass | None, now: float, parent_tab: str | None) -> bool:
    """タブの許可が、 このタブで効く時間の中か。 効くのは自分で得た許可と、 自分の親のタブ (parent_tab) が渡した許可だけ。"""
    if tab_pass is None or not is_pass_active(tab_pass.granted_at, now):
        return False
    return not tab_pass.given_by or (parent_tab is not None and tab_pass.given_by == parent_tab)


def pass_ends_at(granted_at: float) -> float:
    """許可の切れる時刻。"""
    return granted_at + PASS_MINUTES * SECONDS_PER_MINUTE


def give_refusal(*, has_root: bool, own_tab: str | None, child_tab: str, own_pass: TabPass | None, now: float,
                 parent_tab: str | None) -> str | None:
    """親のタブが子のタブへ許可を渡す命令を断る理由 (= 渡せるなら None)。 渡せるのは、 このタブで効く許可を持つ時だけ。"""
    if not has_root:
        return "断ります: 器の根 (AGENT_PLATFORM_ROOT) が無いので、 許可の印を読めません。"
    if not own_tab:
        return "断ります: このタブの id (PWA_SID) が無いので、 このタブの許可を引けません。"
    if child_tab == own_tab:
        return "断ります: 渡す先がこのタブ自身です。 子のタブの id を渡してください。"
    if not is_tab_pass_active(own_pass, now, parent_tab):
        return (f"断ります: このタブ ({own_tab}) に負荷の線の許可がありません (= 無いか、 {PASS_MINUTES} 分を過ぎた)。"
                f" 操作者がこのタブで流せと言った時に、 命令の頭に `{ASK_VARIABLE}=1 ` を付けて許可の窓で得てから渡します。")
    return None


def give_line(give_command: str, tab: str) -> str:
    """子のタブへ許可を渡す命令 (= give_command は `python3 <load-pass.py の path> give`)。"""
    return f"`{give_command} {tab}`"


def _is_number(value: object) -> bool:
    """数か (= 真偽の値は数に数えない)。"""
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _number(value: object) -> str:
    """数を 1 桁の小数で書く (= 数でなければ `?`)。"""
    return f"{value:.1f}" if _is_number(value) else "?"


def snapshot_machine_cpu(snapshot: dict) -> float | None:
    """B の機械の CPU = `tab_load` + `outside_load` (= どちらかが数でなければ None)。"""
    parts = (snapshot.get("tab_load"), snapshot.get("outside_load"))
    return sum(parts) if all(_is_number(part) for part in parts) else None


def bundle_label(bundle: dict, own_tab: str | None = None) -> str:
    """束 1 つを 1 行の文にする。 命令の頭まで出すのは、 読むタブ自身 (own_tab) の束だけ。
    ほかのタブの束はタブの id と量だけ、 タブの外の物は名前と量だけを出す。 状態の file の名前・階層・作業の場所・命令は、
    読むタブの知らない境界の物でありうるため。 量は process の数・CPU%・経過・親が切れているか。"""
    tab = bundle.get("tab")
    if bundle.get("outside"):
        head = f"{bundle.get('name') or '?'} (タブの外)"
    elif own_tab and tab == own_tab:
        head = f"このタブの束 ({tab}) `{str(bundle.get('command') or '')[:80]}`"
    else:
        parent = f" 親 {bundle['parent']}" if bundle.get("parent") else ""
        head = f"タブ {tab or '?'}{parent}"
    age = bundle.get("age_seconds")
    minutes = f" {int(age // SECONDS_PER_MINUTE)}分" if isinstance(age, (int, float)) else ""
    orphaned = " 親なし" if bundle.get("orphaned") else ""
    return f"{head} {bundle.get('processes', '?')}本 {_number(bundle.get('cpu_percent'))}%{minutes}{orphaned}"


def top_bundles(snapshot: dict, count: int = TOP_COUNT) -> list[dict]:
    """B の `top` の上から count 本 (= 並びでなければ空)。"""
    top = snapshot.get("top")
    return [bundle for bundle in top if isinstance(bundle, dict)][:count] if isinstance(top, list) else []


def state_summary(snapshot: dict, state: str, *, stale_cpu: float | None = None, cores: int | None = None) -> str:
    """機械の状態の 1 行 (= state・1 分の load・コア数・タブの負荷・タブの外の負荷・メモリの圧)。
    stale_cpu が在れば、 B が古く hook が自分で読んだ機械の CPU で書く。"""
    if stale_cpu is not None:
        return f"state={state} (状態の file が古く、 hook が読んだ値) 機械の CPU={stale_cpu:.1f} cores={cores or '?'}"
    return (
        f"state={state} load1={_number(snapshot.get('load1'))} cores={snapshot.get('cores', '?')}"
        f" tab_load={_number(snapshot.get('tab_load'))} outside_load={_number(snapshot.get('outside_load'))}"
        f" pressure={snapshot.get('pressure', '?')}"
    )


def note_line(snapshot: dict, state: str, *, stale_cpu: float | None = None, cores: int | None = None,
              own_tab: str | None = None) -> str:
    """線の上の重くない命令に付ける `[load]` の 1 行 (= 状態と上位 3 束の持ち主)。"""
    bundles = "; ".join(bundle_label(bundle, own_tab) for bundle in top_bundles(snapshot))
    summary = state_summary(snapshot, state, stale_cpu=stale_cpu, cores=cores)
    return f"[load] 機械が負荷の線の上。 {summary}。 重い束の上位: {bundles or '無し'}"


def narrow_line(snapshot: dict) -> str:
    """narrow で重い流しを通す時の 1 行。"""
    return (
        f"[load] 機械は線の上 (state=narrow 機械の CPU={_number(snapshot_machine_cpu(snapshot))}"
        f" cores={snapshot.get('cores', '?')})"
        " だが、 タブの重い束が 0 本なので通す。 機械で 1 本・並列 1 で流す (= 並列の旗は 1 にする)"
    )


def release_condition(snapshot: dict, state: str, config: LoadLineConfig, *, stale_cpu: float | None,
                      cores: int | None) -> str:
    """止めた流しが、 何が下がれば通るか。"""
    if stale_cpu is not None:
        return (
            f"状態の file が古い。 機械の CPU が {(cores or 0) * config.tab_ratio:.1f}"
            f" (コア数 × {config.tab_ratio}) を下回れば通る"
        )
    exit_line = f"{(snapshot_cores(snapshot) or 0) * config.tab_exit_ratio:.1f} (コア数 × {config.tab_exit_ratio})"
    if state == STATE_NARROW:
        return (
            f"タブの重い束 (今 {snapshot.get('tab_heavy_bundles', '?')} 本) が 0 本になるか、"
            f" 機械の CPU (tab_load + outside_load、今 {_number(snapshot_machine_cpu(snapshot))}) が {exit_line} を下回れば通る"
        )
    return (
        f"タブの CPU (tab_load、今 {_number(snapshot.get('tab_load'))}) が {exit_line} を下回り、"
        f" メモリの圧が {config.pressure_stop} 未満になれば通る"
    )


def stop_reason(snapshot: dict, state: str, config: LoadLineConfig, *, stale_cpu: float | None = None,
                cores: int | None = None, own_tab: str | None = None, parent_tab: str | None = None,
                give_command: str = "") -> str:
    """線の上で新しい重い流しを止める文 (= 状態・上位の束・何が下がれば通るか・待つ間にする事・許可の窓の使い方)。
    子のタブ (= parent_tab が在る) には、 親のタブから許可を渡してもらう命令の 1 行を足す。"""
    child_line = (
        f"\n親のタブ ({parent_tab}) が許可を持っていれば、 親に {give_line(give_command, own_tab)} を頼む"
        " (= 親の許可と同時に切れる)。"
        if parent_tab and own_tab and give_command else ""
    )
    bundles = "\n".join(f"  {index}. {bundle_label(bundle, own_tab)}" for index, bundle in enumerate(top_bundles(snapshot), 1))
    return (
        "[load] 機械が負荷の線の上なので、 新しい重い流し (試験・build) を止めた。\n"
        f"{state_summary(snapshot, state, stale_cpu=stale_cpu, cores=cores)}\n"
        f"重い束の上位:\n{bundles or '  無し'}\n"
        f"{release_condition(snapshot, state, config, stale_cpu=stale_cpu, cores=cores)}。\n"
        "止めた命令は記録した。 線の下に戻ると client がこのタブを 1 本ずつ起こすので、 待つ間は読む・直す手を進める。"
        " 自分の束が上位に在れば、 止めるか並列を減らす。\n"
        "ほかに進める手が無く turn を閉じて待つ時は、 `tabs wait-load \"<戻ったら何をするか>\"` を打ってから閉じる"
        " (= 線の下に戻った時の起こしに、 その文が「頼まれていた事」として届く)。\n"
        f"重い命令は `{INTAKE_COMMAND_HINT}` で包むと、 空きを待って流れる (= 止められずに受付の待ちに入る)。\n"
        f"操作者がこのタブで流せと言った時だけ、 同じ命令の頭に `{ASK_VARIABLE}=1 ` を付けて打ち直す。"
        f" 許可の窓が出て、 操作者の「はい」で流れ、 この会話の {PASS_MINUTES} 分は線の上でも通る。"
        f"{child_line}"
    )


def ask_reason(snapshot: dict, state: str, *, stale_cpu: float | None = None, cores: int | None = None,
               give_command: str = "") -> str:
    """許可の窓に出す文 (= give_command が在れば、 子のタブにも流させる命令の 1 行を足す)。"""
    give = f"\n子のタブにも流させる時は {give_line(give_command, '<子のタブの id>')}" if give_command else ""
    return (
        "[load] 機械が負荷の線の上で、 重い流しを始めようとしている。"
        f" 「はい」で流れ、 この会話の {PASS_MINUTES} 分は線の上でも通る。\n"
        f"{state_summary(snapshot, state, stale_cpu=stale_cpu, cores=cores)}{give}"
    )


def judge_call(snapshot: dict, state: str, config: LoadLineConfig, *, is_heavy: bool, has_pass: bool,
               is_note_due_now: bool, stale_cpu: float | None = None, cores: int | None = None,
               own_tab: str | None = None, parent_tab: str | None = None, give_command: str = "") -> LoadVerdict:
    """1 つの呼び出しを、 state と命令の重さで決める。
    under は何もしない。 重い流しは、 許可の時間の中なら通し、 stop では止め、 narrow ではタブの重い束が 0 本の時だけ
    機械で 1 本・並列 1 の 1 行を付けて通す。 重くない命令は通し、 `[load]` の行を出す時なら 1 行付ける。"""
    if state == STATE_UNDER:
        return LoadVerdict(DECISION_PASS)
    if not is_heavy or has_pass:
        if not is_note_due_now:
            return LoadVerdict(DECISION_PASS)
        return LoadVerdict(DECISION_PASS, (note_line(snapshot, state, stale_cpu=stale_cpu, cores=cores, own_tab=own_tab),),
                           is_noted=True)
    if state == STATE_NARROW and stale_cpu is None and snapshot.get("tab_heavy_bundles") == 0:
        return LoadVerdict(DECISION_PASS, (narrow_line(snapshot),))
    return LoadVerdict(DECISION_STOP, reason=stop_reason(snapshot, state, config, stale_cpu=stale_cpu, cores=cores,
                                                            own_tab=own_tab, parent_tab=parent_tab,
                                                            give_command=give_command))


def blocked_row(at_iso: str, session_id: str, tab: str | None, cwd: str, command: str) -> dict:
    """止めたタブの記録 (C) の 1 行。"""
    return {"at": at_iso, "session_id": session_id, "tab": tab, "cwd": cwd,
            "command": command[:BLOCKED_COMMAND_CHARACTERS]}
