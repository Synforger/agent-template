#!/bin/bash
# test-load-line.sh - lib/load_line.py (= 負荷の線の判定) と lib/load_line_store.py (= A・B・C の読み書き) を直に呼んで確かめる。
# 設定の値と既定・上書きの重ね方・B の古さと state・止めるか通すかの表・`[load]` の間・許可の時間・タブの許可と渡す命令の断り・
# C の 1 行の形。
# hook を通す動き (= 止める・通す・窓を出す) は tests/test-load-gate.sh が持ち、 この file は hook の無い派生にも降りる。
#
#   bash .tooling/tests/test-load-line.sh
set -u
LIB="$(cd "$(dirname "$0")/../lib" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
export LIB ROOT="${T}/root"
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
# judge <Python の式>: lib の口を呼んだ式が真なら 0。 式の中では S (stop の B)・C (既定の設定)・ST (器の根の store) を使える
judge() {
    python3 -c 'import os, sys
from pathlib import Path
sys.path.insert(0, os.environ["LIB"])
from load_line import *
from load_line_store import *
S = {"at": "2026-12-07T19:00:00+09:00", "cores": 8, "load1": 13.2, "pressure": 1, "outside_load": 1.1, "tab_load": 12.1,
     "state": "stop", "tab_heavy_bundles": 0,
     "top": [{"name": "build tab", "tab": "ses_a", "tier": "normal", "command": "make", "processes": 3, "cpu_percent": 300.0,
              "age_seconds": 900, "orphaned": True}, {"name": "VM", "outside": True, "command": "qemu"}]}
from datetime import datetime, timezone
AT = datetime(2026, 12, 7, 10, tzinfo=timezone.utc).timestamp()
C = LoadLineConfig()
ST = LoadLineStore(Path(os.environ["ROOT"]))
sys.exit(0 if eval(sys.argv[1]) else 1)' "$1"
}

# --- 設定の値 (A) -------------------------------------------------------------------------------------------------
check "無い表は約束の既定" judge 'LoadLineConfig.from_tables({}) == LoadLineConfig(0.75, 0.6, 4, 10.0, 10.0, 3.0)'
check "節の値を読む" judge 'LoadLineConfig.from_tables({"line": {"tab_ratio": 2, "tab_exit_ratio": 1, "pressure_stop": 2}, "hook": {"note_minutes": 5}}) == LoadLineConfig(tab_ratio=2.0, tab_exit_ratio=1.0, pressure_stop=2, note_minutes=5.0)'
check "数でない・0 以下・真偽の値は既定のまま" judge 'LoadLineConfig.from_tables({"line": {"tab_ratio": "x", "tab_exit_ratio": 0, "pressure_stop": True}}) == C'
check "表に残った ratio・exit_ratio は読まず、 誤りにもしない" judge 'LoadLineConfig.from_tables({"line": {"ratio": 1.5, "exit_ratio": 1.2}}) == C'
check "上書きは節の中の値ごとに勝つ" judge 'merged_tables({"line": {"tab_ratio": 0.75, "tab_exit_ratio": 0.6}}, {"line": {"tab_ratio": 3}}) == {"line": {"tab_ratio": 3, "tab_exit_ratio": 0.6}}'

# --- B の古さと state ----------------------------------------------------------------------------------------------
check "B の時刻を読む" judge 'snapshot_at(S) == AT'
check "3 分以内の B は新しい" judge 'not is_stale(S, AT + 180, C)'
check "3 分を超えた B は古い" judge 'is_stale(S, AT + 181, C)'
check "時刻の読めない B は古い" judge 'is_stale({"at": "x"}, AT, C) and is_stale({}, AT, C)'
check "知らない state は under" judge 'snapshot_state({"state": "boom"}) == STATE_UNDER and snapshot_state(S) == STATE_STOP'
check "B が古い時、 機械の CPU がコア数 × tab_ratio 以上なら narrow (= stop にはしない)" judge 'stale_state(6.0, 8, C) == STATE_NARROW and stale_state(5.9, 8, C) == STATE_UNDER and stale_state(100.0, 8, C) == STATE_NARROW'
check "B が新しい間は機械の CPU を読まない" judge 'machine_state(S, AT, C, cpu_reader=lambda: 1 / 0, cores=4) == MachineState(STATE_STOP, None, 8)'
check "B が古ければ読んだ機械の CPU と B のコア数で決め直す" judge 'machine_state(S, AT + 181, C, cpu_reader=lambda: 7.0, cores=4) == MachineState(STATE_NARROW, 7.0, 8)'
check "B が古く機械の CPU が読めなければ under" judge 'machine_state(S, AT + 181, C, cpu_reader=lambda: None, cores=4).state == STATE_UNDER'
check "コア数は正の整数だけ" judge 'snapshot_cores(S) == 8 and snapshot_cores({"cores": 0}) is None and snapshot_cores({"cores": "8"}) is None'
check "B の機械の CPU は tab_load + outside_load で、 片方でも数でなければ None" judge 'snapshot_machine_cpu({"tab_load": 5.0, "outside_load": 1.5}) == 6.5 and snapshot_machine_cpu({"tab_load": 5.0}) is None and snapshot_machine_cpu({"tab_load": 5.0, "outside_load": True}) is None'

# --- 止めるか通すか ----------------------------------------------------------------------------------------------------
check "under は重い流しも黙って通す" judge 'judge_call(S, STATE_UNDER, C, is_heavy=True, has_pass=False, is_note_due_now=True) == LoadVerdict(DECISION_PASS)'
check "stop は重い流しを止め、 文に上位の束と通る条件と窓の印" judge '(lambda v: v.decision == DECISION_STOP and "タブ ses_a" in v.reason and "タブの CPU (tab_load、今 12.1) が 4.8 (コア数 × 0.6)" in v.reason and "メモリの圧が 4 未満" in v.reason and "LOAD_GATE_ASK=1" in v.reason)(judge_call(S, STATE_STOP, C, is_heavy=True, has_pass=False, is_note_due_now=True))'
check "ほかのタブの束は名前・階層・命令を出さず、 タブの外の物は命令を出さない" judge '(lambda r: all(word not in r for word in ("build tab", "normal", "`make`", "qemu")) and "VM (タブの外)" in r)(judge_call(S, STATE_STOP, C, is_heavy=True, has_pass=False, is_note_due_now=True).reason)'
check "読むタブ自身の束だけは命令の頭を出す" judge '"このタブの束 (ses_a) `make`" in judge_call(S, STATE_STOP, C, is_heavy=True, has_pass=False, is_note_due_now=True, own_tab="ses_a").reason'
check "narrow で束が 0 本なら並列 1 の 1 行で通す" judge '(lambda v: v.decision == DECISION_PASS and "並列 1" in v.lines[0] and not v.is_noted)(judge_call(S, STATE_NARROW, C, is_heavy=True, has_pass=False, is_note_due_now=False))'
check "narrow で束が 1 本以上なら止める" judge 'judge_call({**S, "tab_heavy_bundles": 1}, STATE_NARROW, C, is_heavy=True, has_pass=False, is_note_due_now=False).decision == DECISION_STOP'
check "narrow の止めた文は束の数と機械の CPU の今の値と出る線" judge '"タブの重い束 (今 1 本) が 0 本になるか、 機械の CPU (tab_load + outside_load、今 13.2) が 4.8 (コア数 × 0.6) を下回れば通る" in judge_call({**S, "tab_heavy_bundles": 1}, STATE_NARROW, C, is_heavy=True, has_pass=False, is_note_due_now=False).reason'
check "narrow でも B が古い時は止める (= 束の数が古い)" judge 'judge_call(S, STATE_NARROW, C, is_heavy=True, has_pass=False, is_note_due_now=False, stale_cpu=7.0, cores=8).decision == DECISION_STOP'
check "許可の時間の中の重い流しは通す" judge 'judge_call(S, STATE_STOP, C, is_heavy=True, has_pass=True, is_note_due_now=False) == LoadVerdict(DECISION_PASS)'
check "重くない命令は [load] の 1 行で通し、 印を返す" judge '(lambda v: v.decision == DECISION_PASS and v.lines[0].startswith("[load]") and "タブ ses_a" in v.lines[0] and "build tab" not in v.lines[0] and v.is_noted)(judge_call(S, STATE_STOP, C, is_heavy=False, has_pass=False, is_note_due_now=True))'
check "[load] を出す時でなければ黙って通す" judge 'judge_call(S, STATE_STOP, C, is_heavy=False, has_pass=False, is_note_due_now=False) == LoadVerdict(DECISION_PASS)'
check "B が古い時の文は hook が読んだ値と、 機械の CPU が下回る線を言う" judge '(lambda r: "hook が読んだ値) 機械の CPU=7.0" in r and "状態の file が古い。 機械の CPU が 6.0 (コア数 × 0.75) を下回れば通る" in r)(judge_call(S, STATE_NARROW, C, is_heavy=True, has_pass=False, is_note_due_now=False, stale_cpu=7.0, cores=8).reason)'
check "[load] は 10 分ごと" judge 'is_note_due(None, AT, C) and not is_note_due(AT, AT + 599, C) and is_note_due(AT, AT + 600, C)'
check "許可は 30 分" judge 'is_pass_active(AT, AT) and is_pass_active(AT, AT + 1799) and not is_pass_active(AT, AT + 1800) and not is_pass_active(None, AT)'
check "自分で得たタブの許可は 30 分効く" judge 'is_tab_pass_active(TabPass(AT), AT + 1799, None) and not is_tab_pass_active(TabPass(AT), AT + 1800, None) and not is_tab_pass_active(None, AT, "p")'
check "渡されたタブの許可は、 渡したタブが自分の親の時だけ効く" judge 'is_tab_pass_active(TabPass(AT, "p"), AT, "p") and not is_tab_pass_active(TabPass(AT, "q"), AT, "p") and not is_tab_pass_active(TabPass(AT, "p"), AT, None)'
check "許可は始まりから 30 分で切れる" judge 'pass_ends_at(AT) == AT + 1800'
G='dict(has_root=True, own_tab="p", child_tab="c", own_pass=TabPass(AT), now=AT, parent_tab=None)'
check "許可を持つタブは渡せる" judge "give_refusal(**${G}) is None"
check "渡されて持つ許可も、 自分の親から渡された物なら渡せる" judge "give_refusal(**{**${G}, \"own_pass\": TabPass(AT, \"g\"), \"parent_tab\": \"g\"}) is None"
check "器の根・タブの id・許可が無い時と、 渡す先が自分の時は断る" judge "all(give_refusal(**{**${G}, **change}) for change in ({\"has_root\": False}, {\"own_tab\": None}, {\"own_pass\": None}, {\"child_tab\": \"p\"}, {\"now\": AT + 1800}, {\"own_pass\": TabPass(AT, \"x\")}))"
check "許可の無い断りは窓で得る手を言う" judge '"LOAD_GATE_ASK=1" in give_refusal(has_root=True, own_tab="p", child_tab="c", own_pass=None, now=AT, parent_tab=None)'
check "子のタブの止めた文には親に渡してもらう命令の 1 行" judge '"親のタブ (ses_p) が許可を持っていれば、 親に `python3 /w/pass-tool give ses_c` を頼む" in judge_call(S, STATE_STOP, C, is_heavy=True, has_pass=False, is_note_due_now=False, own_tab="ses_c", parent_tab="ses_p", give_command="python3 /w/pass-tool give").reason'
check "子でないタブの止めた文には渡す命令が出ない" judge '"give" not in judge_call(S, STATE_STOP, C, is_heavy=True, has_pass=False, is_note_due_now=False, own_tab="ses_c", give_command="python3 /w/pass-tool give").reason'
check "許可の窓の文に子のタブへ渡す命令" judge '"子のタブにも流させる時は `python3 /w/pass-tool give <子のタブの id>`" in ask_reason(S, STATE_STOP, give_command="python3 /w/pass-tool give")'
check "窓の印は命令の頭の LOAD_GATE_ASK=1 だけ" judge 'asks_for_window("LOAD_GATE_ASK=1 pytest") and not asks_for_window("pytest LOAD_GATE_ASK=1") and not asks_for_window("LOAD_GATE_ASK=0 pytest")'
check "C の 1 行は約束の形で、 命令は 200 字まで" judge 'blocked_row("t", "s", None, "/w", "x" * 300) == {"at": "t", "session_id": "s", "tab": None, "cwd": "/w", "command": "x" * 200}'

# --- 読み書き (A・B・C と hook だけの印) -----------------------------------------------------------------------------
check "A も上書きも無ければ None" judge 'ST.load_tables() is None and ST.load_snapshot() is None'
mkdir -p "${ROOT}/manifest" "${ROOT}/config/platform" "${ROOT}/state/platform"
printf '[line]\ntab_ratio = 0.75\ntab_exit_ratio = 0.6\n' > "${ROOT}/manifest/load-line.toml"
printf '[line]\ntab_ratio = 0.9\n' > "${ROOT}/config/platform/load-line.toml"
check "機械ごとの上書きを製品の A に重ねる" judge 'ST.load_tables() == {"line": {"tab_ratio": 0.9, "tab_exit_ratio": 0.6}}'
echo 'tab_ratio = = 1' > "${ROOT}/config/platform/load-line.toml"
check "壊れた上書きは無い物として重ねる" judge 'ST.load_tables() == {"line": {"tab_ratio": 0.75, "tab_exit_ratio": 0.6}}'
echo '[1, 2]' > "${ROOT}/state/platform/load-line.json"
check "object でない B は None" judge 'ST.load_snapshot() is None'
echo '{"state": "stop"}' > "${ROOT}/state/platform/load-line.json"
check "B を読む" judge 'ST.load_snapshot() == {"state": "stop"}'
echo '{"keep": 1}' > "${ROOT}/state/platform/load-blocked.jsonl"
check "C は前の行を残して 1 行足す" judge '(ST.add_blocked({"at": "t"}), open(os.environ["ROOT"] + "/state/platform/load-blocked.jsonl").read().splitlines() == ["{\"keep\": 1}", "{\"at\": \"t\"}"])[1]'
check "窓を出していない呼び出しは通し始めない" judge 'not ST.take_ask("none", AT) and ST.load_pass_granted_at("s") is None'
check "窓を出した呼び出しが走れば、 その会話を通し始め、 印は 1 回で消える" judge '(ST.save_ask("id/1", "s", AT), ST.take_ask("id/1", AT), ST.load_pass_granted_at("s") == AT and not ST.take_ask("id/1", AT))[1:] == (True, True)'
check "タブの無い窓はタブの許可を書かない" judge 'ST.load_tab_pass("s") is None'
check "タブの在る窓が走れば、 タブの許可を自分で得た物 (= 2 行目が空) として始める" judge '(ST.save_ask("id/2", "s", AT), ST.take_ask("id/2", AT, tab="ses_t"), ST.load_tab_pass("ses_t") == TabPass(AT) and (Path(os.environ["ROOT"]) / "state/platform/load-gate/passes-tab/ses_t").read_text() == f"{AT}\n")[1:] == (True, True)'
check "渡したタブの id を 2 行目に書いて読む" judge 'ST.save_tab_pass("ses_c", TabPass(AT, "ses_t")) and ST.load_tab_pass("ses_c") == TabPass(AT, "ses_t")'
check "許可の数は since より後に始まった物" judge 'ST.count_passes_since(AT - 1) == 1 and ST.count_passes_since(AT) == 0'
check "印の folder が無ければ 0" judge 'LoadLineStore(Path(os.environ["ROOT"]) / "none").count_passes_since(0) == 0'
gate="${ROOT}/state/platform/load-gate"
python3 -c 'import sys
from datetime import datetime, timezone
at = datetime(2026, 12, 7, 10, tzinfo=timezone.utc).timestamp()
open(sys.argv[1] + "/passes/old", "w").write(str(at - 8 * 86400))
open(sys.argv[1] + "/passes/week", "w").write(str(at - 6 * 86400))
open(sys.argv[1] + "/passes/broken", "w").write("x")
open(sys.argv[1] + "/passes-tab/old", "w").write(f"{at - 8 * 86400}\nses_t")
open(sys.argv[1] + "/passes-tab/week", "w").write(f"{at - 6 * 86400}\n")
open(sys.argv[1] + "/passes-tab/broken", "w").write("x\nses_t")' "${gate}"
mkdir -p "${gate}/asks"
printf '%s\nsOld\n' "$(python3 -c 'from datetime import datetime, timezone; print(datetime(2026, 12, 7, 10, tzinfo=timezone.utc).timestamp() - 31 * 60)')" > "${gate}/asks/old-call"
check "窓の印を書く時に、 7 日より前の許可・壊れた許可・30 分より古い窓の印を消し、 ほかは残す" judge '(ST.save_ask("new-call", "s2", AT), sorted(p.name for p in (Path(os.environ["ROOT"]) / "state/platform/load-gate/passes").iterdir()) == ["s", "week"] and sorted(p.name for p in (Path(os.environ["ROOT"]) / "state/platform/load-gate/asks").iterdir()) == ["new-call"])[1]'
check "同じ時にタブの許可も 7 日より前と壊れた物を消し、 ほかは残す" judge 'sorted(p.name for p in (Path(os.environ["ROOT"]) / "state/platform/load-gate/passes-tab").iterdir()) == ["ses_c", "ses_t", "week"]'
check "許可の数は直近の会話の物だけ (= タブの許可は数えない)" judge 'ST.count_passes_since(AT - 7 * 86400) == 2'
check "[load] の時刻を残して読む" judge '(ST.save_noted_at("s", AT), ST.load_noted_at("s") == AT)[1]'
check "番人の印を空の file で残す" judge 'ST.save_guard_ask_mark("abc") and (Path(os.environ["ROOT"]) / "state/guard/asks/abc").stat().st_size == 0'
mkdir -p "${T}/bin" "${T}/broken-bin"
printf '#!/bin/sh\nprintf "  300.0\\n  399.5\\n    0.5\\n"\n' > "${T}/bin/ps"
printf '#!/bin/sh\nexit 1\n' > "${T}/broken-bin/ps"
chmod +x "${T}/bin/ps" "${T}/broken-bin/ps"
check "機械の CPU は全部の process の CPU% の和 ÷ 100" env -u LOAD_LINE_CPU PATH="${T}/bin:${PATH}" python3 -c 'import os, sys
sys.path.insert(0, os.environ["LIB"])
from load_line_store import current_machine_cpu
sys.exit(0 if current_machine_cpu() == 7.0 else 1)'
check "ps が失敗した時の機械の CPU は None" env -u LOAD_LINE_CPU PATH="${T}/broken-bin:${PATH}" python3 -c 'import os, sys
sys.path.insert(0, os.environ["LIB"])
from load_line_store import current_machine_cpu
sys.exit(0 if current_machine_cpu() is None else 1)'
check "機械の CPU は LOAD_LINE_CPU で差し替える" env LOAD_LINE_CPU=42.5 python3 -c 'import os, sys
sys.path.insert(0, os.environ["LIB"])
from load_line_store import current_machine_cpu
sys.exit(0 if current_machine_cpu() == 42.5 else 1)'

# --- 機械の state (= B の state と A の在る時だけ。 器の外と、 A か B の無い機械は under) -----------------------------
machine="${T}/machine"
mkdir -p "${machine}/state/platform" "${machine}/manifest"
printf '{"at": "%s", "cores": 8, "state": "narrow"}\n' "$(python3 -c 'from datetime import datetime, timezone; print(datetime.now(timezone.utc).isoformat())')" > "${machine}/state/platform/load-line.json"
machine_state_with() { # <AGENT_PLATFORM_ROOT の値 (空なら外す)> → 機械の state を出す
    env -u AGENT_PLATFORM_ROOT ${1:+AGENT_PLATFORM_ROOT="$1"} python3 -c 'import os, sys
sys.path.insert(0, os.environ["LIB"])
from load_line_store import current_machine_state
print(current_machine_state())'
}
check "器の外の機械の state は under" [ "$(machine_state_with "")" = "under" ]
check "設定 (A) の無い機械の state は under" [ "$(machine_state_with "${machine}")" = "under" ]
: > "${machine}/manifest/load-line.toml"
check "新しい B と A が在れば B の state" [ "$(machine_state_with "${machine}")" = "narrow" ]

echo "test-load-line: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
