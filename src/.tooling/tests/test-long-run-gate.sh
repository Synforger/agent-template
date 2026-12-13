#!/bin/bash
# test-long-run-gate.sh - hooks/long_run_gate.py が、 前で打った Bash が線を超えた時と打ち切りで終わった時だけ記録して 1 行返し、
# 同じ鍵の命令を次に前で打つ時に止めるか。 作り物の状態の置き場・repo・script と、 差し替えた時計 (LONG_RUN_NOW) で確かめる。
# 線と日数は本物の hooks/long-run.toml (60 秒・7 日) を読む。 hook の登録は本物の templates/claude-parent.json を読む。
#
#   bash .tooling/tests/test-long-run-gate.sh
set -u
TOOLING="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${TOOLING}/hooks/long_run_gate.py"
PROFILE="${TOOLING}/../templates/claude-parent.json"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
T="$(cd -P "${T}" && pwd)"
export AGENT_PLATFORM_ROOT="${T}/root"
STATE="${T}/root/state/long-runs"
RECORDS="${STATE}/records.json"
REPO="${T}/repo"
mkdir -p "${REPO}/.git" "${REPO}/sub" "${REPO}/tools" "${T}/plain"
SCRIPT="${REPO}/tools/deploy.py"
: > "${SCRIPT}"
NOW=1800000000
DAY=86400
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# hook を 1 回呼ぶ: <event> <命令> <時刻> [duration_ms] [tool_response の json] [error] [cwd] [tool-use-id] [background 1|0] [道具]
hook() {
    jq -cn --arg e "$1" --arg c "$2" --arg d "${4:-}" --argjson r "${5:-null}" --arg err "${6:-}" --arg cwd "${7:-${REPO}}" \
        --arg i "${8:-id-1}" --arg bg "${9:-0}" --arg tool "${10:-Bash}" \
        '{hook_event_name: $e, session_id: "s-1", tool_use_id: $i, tool_name: $tool, cwd: $cwd,
          tool_input: {command: $c, run_in_background: ($bg == "1")}}
         + (if $d == "" then {} else {duration_ms: ($d | tonumber)} end)
         + (if $r == null then {} else {tool_response: $r} end)
         + (if $err == "" then {} else {error: $err} end)' \
        | LONG_RUN_NOW="$3" python3 "${HOOK}"
}
before() { hook PreToolUse "$1" "$2" "" null "" "${3:-${REPO}}" "${4:-id-1}" "${5:-0}" "${6:-Bash}"; }
after() { hook PostToolUse "$1" "$2" "$3" '{"stdout":"","stderr":"","interrupted":false}' "" "${4:-${REPO}}" "${5:-id-1}" "${6:-0}"; }
denied_with() { grep -qF "\"permissionDecision\": \"deny\", \"permissionDecisionReason\": \"$1\""; }
said() { python3 -c 'import json,sys; text=sys.stdin.read(); sys.exit(0 if text.strip() and json.loads(text)["hookSpecificOutput"]["additionalContext"]==sys.argv[1] else 1)' "$1"; }
silent() { [ -z "$(cat)" ]; }
record_count() { python3 -c 'import json,sys
try: print(len(json.load(open(sys.argv[1]))))
except OSError: print(0)' "${RECORDS}"; }
has_record() { python3 -c 'import json,sys
try: records=json.load(open(sys.argv[1]))
except OSError: sys.exit(1)
sys.exit(0 if sys.argv[2] in records else 1)' "${RECORDS}" "$1"; }
set_mtime() { python3 -c 'import os,sys; os.utime(sys.argv[1], (float(sys.argv[2]), float(sys.argv[2])))' "$1" "$2"; }
reset() { rm -rf "${STATE}"; set_mtime "${SCRIPT}" $((NOW - DAY)); }
line_of() { printf '[long-run] Bash %ss を前で打った (線 60s)。次から同じ命令は run_in_background で打ち、完了の知らせで受ける' "$1"; }
stop_of() { printf '前回 %ss かかった命令です。run_in_background で打ち、完了の知らせで受けてください。途中の進みが要る時は Monitor で見ます' "$1"; }

# --- 記録の無い命令・線の下の命令は何も出さない ---------------------------------------------------------------
reset
check "記録の置き場が無い時、 前の命令は出力 0 行" silent < <(before "sleep 61" "${NOW}")
check "線の下 (59 秒) の命令は何も出さない" silent < <(after "sleep 59" "${NOW}" 59000)
check "線ちょうど (60 秒) の命令は何も出さない" silent < <(after "sleep 60" "${NOW}" 60000)
check "線の下の命令は記録しない" [ "$(record_count)" = 0 ]

# --- 線を超えた前の命令を記録し、 同じ鍵の前の命令を次に止める -------------------------------------------------
check "線を超えた (61 秒) 前の命令は 1 行返す" said "$(line_of 61)" < <(after "sleep 61" "${NOW}" 61000 "${REPO}/sub")
check "記録の鍵は作業の folder の git の根と命令の頭" has_record "${REPO} :: sleep 61"
check "同じ命令を前で打つと止める" denied_with "$(stop_of 61)" < <(before "sleep 61" $((NOW + 10)))
check "cd・代入・export の段の後ろの同じ頭も止める" denied_with "$(stop_of 61)" \
    < <(before "cd ${REPO}/sub && export A=1; B=2 sleep 61 | tail -3" $((NOW + 10)) "${T}/plain")
check "set・shopt・trap の段の後ろの同じ頭も止める" denied_with "$(stop_of 61)" \
    < <(before "set -euo pipefail; shopt -s nullglob; trap 'true' EXIT; sleep 61" $((NOW + 10)))
after "set -euo pipefail; sleep 70" "${NOW}" 70000 >/dev/null
check "set の段で始まる長い命令の記録の後も、 set の段だけが同じで頭の違う命令は止めない" silent \
    < <(before "set -euo pipefail; sleep 5" $((NOW + 10)))
check "記録の在る置き場でも、 記録の無い命令は出力 0 行" silent < <(before "sleep 5" $((NOW + 10)))
check "git の外の folder は別の鍵" silent < <(before "sleep 61" $((NOW + 10)) "${T}/plain")
check "裏の命令 (run_in_background) は止めない" silent < <(before "sleep 61" $((NOW + 10)) "${REPO}" id-2 1)
check "Monitor は止めない" silent < <(before "sleep 61" $((NOW + 10)) "${REPO}" id-2 0 Monitor)
check "裏の命令は線を超えても記録しない" silent < <(after "sleep 99" "${NOW}" 99000 "${REPO}" id-3 1)
check "裏の命令の鍵は残らない" bash -c "! grep -qF 'sleep 99' '${RECORDS}'"

# --- script でない命令は、 頭の段の字句が全部同じ時だけ同じ鍵 ------------------------------------------------------------
reset
after "git -C r fetch" "${NOW}" 61000 > /dev/null
check "git -C r fetch を記録した後、 git -C r status は通す" silent < <(before "git -C r status" $((NOW + 10)))
check "git -C r fetch は止める" denied_with "$(stop_of 61)" < <(before "git -C r fetch" $((NOW + 10)))
after "tabs send a f1" "${NOW}" 120000 > /dev/null
check "tabs send a f1 を記録した後、 tabs send b f2 は通す" silent < <(before "tabs send b f2" $((NOW + 10)))
check "tabs send a f1 は止める" denied_with "$(stop_of 120)" < <(before "tabs send a f1" $((NOW + 10)))
after "direnv exec /x gh pr create --title t --body b" "${NOW}" 70000 > /dev/null
check "direnv exec /x gh pr create を記録した後、 direnv exec /x gh pr view 1 は通す" silent < <(before "direnv exec /x gh pr view 1" $((NOW + 10)))
long_words="echo $(printf 'a%.0s' $(seq 1 300))"
after "${long_words}" "${NOW}" 61000 > /dev/null
check "長い字句の鍵は命令の名前と sha1 の頭 12 字" bash -c "python3 -c 'import json,sys; sys.exit(0 if any(k.startswith(sys.argv[2] + \" :: echo sha1:\") and len(k.split(\"sha1:\")[1]) == 12 for k in json.load(open(sys.argv[1]))) else 1)' '${RECORDS}' '${REPO}'"
check "長い字句の命令も同じ字句なら止める" denied_with "$(stop_of 61)" < <(before "${long_words}" $((NOW + 10)))
stdin_slow=$'python3 - <<\'PY\'\nimport time\ntime.sleep(119)\nPY'
after "${stdin_slow}" "${NOW}" 119000 > /dev/null
check "heredoc の python3 - は中身が違えば通す" silent < <(before $'python3 - <<\'PY\'\nprint(1)\nPY' $((NOW + 10)))
check "heredoc の python3 - は中身が同じなら止める" denied_with "$(stop_of 119)" < <(before "${stdin_slow}" $((NOW + 10)))
after $'bash -s <<EOF\nsleep 70\nEOF' "${NOW}" 70000 > /dev/null
check "heredoc の bash -s も中身が違えば通す" silent < <(before $'bash -s <<EOF\necho hi\nEOF' $((NOW + 10)))
check "here-string の python3 - も中身が違えば通す" silent < <(before "python3 - <<< 'print(2)'" $((NOW + 10)))

# --- 鍵は最初の段だけでなく全部の段で読む (script が在れば script) --------------------------------------------------
reset
after "date; cd sub && cat idx.json | python3 ../tools/deploy.py" "${NOW}" 79000 > /dev/null
check "前の段に date が在っても script の命令は script の鍵" has_record "${REPO} :: script ${SCRIPT}"
check "date で始まる別の命令は通す (script の記録を date で引かない)" silent < <(before "date && env | grep X && wc -c a.md" $((NOW + 10)))
check "date だけの命令は通す" silent < <(before "date" $((NOW + 10)))
check "同じ script を別の前の段で打っても止める" denied_with "$(stop_of 79)" < <(before "python3 tools/deploy.py" $((NOW + 10)))
after "date; sleep 61 | tail -1" "${NOW}" 61000 > /dev/null
check "script の無い命令は、 命令ごとの pipe の最初の段の字句が鍵" has_record "${REPO} :: date ; sleep 61"
check "script の無い命令は、 最初の段が同じだけの別の命令を通す" silent < <(before "date; ls" $((NOW + 10)))
check "script の無い命令は、 全部の段が同じなら止める" denied_with "$(stop_of 61)" < <(before "date; sleep 61 | tail -1" $((NOW + 10)))
check "pipe の後ろの絞りだけが違う命令も止める" denied_with "$(stop_of 61)" < <(before "date && sleep 61 | head -3" $((NOW + 10)))

# --- 時間切れで終わった命令も記録する ---------------------------------------------------------------------------
reset
check "打ち切りで裏へ移された命令 (PostToolUse の timedOutAfterMs) は線の下でも記録する" said "$(line_of 30)" \
    < <(hook PostToolUse "watch-thing a" "${NOW}" 30000 '{"stdout":"","stderr":"","interrupted":false,"backgroundTaskId":"b1","timedOutAfterMs":30000}')
check "裏へ移された命令を次に前で打つと止める" denied_with "$(stop_of 30)" < <(before "watch-thing a" $((NOW + 10)))
check "結果の文だけで裏へ移されたと読める時も記録する" said "$(line_of 45)" \
    < <(hook PostToolUse "watch-thing b" "${NOW}" 45000 '"Command did not complete within its 45s timeout and was moved to the background (ID: b2)."')
check "打ち切りで殺された命令 (PostToolUseFailure の error) も記録する" said "$(line_of 120)" \
    < <(hook PostToolUseFailure "wait-thing a" "${NOW}" 120000 null "Command timed out after 2m 0s")
check "殺された命令を次に前で打つと止める" denied_with "$(stop_of 120)" < <(before "wait-thing a" $((NOW + 10)))
check "出力の中身に打ち切りの文が在るだけの線の下の命令は記録しない" silent \
    < <(hook PostToolUse "sed -n 1,9p long_run.py" "${NOW}" 100 '{"stdout":"MOVED_ON_TIMEOUT_TEXT = \"Command did not complete within its\"\nKILLED_ON_TIMEOUT_TEXT = \"Command timed out after\"","stderr":"","interrupted":false}')
check "出力の中身の打ち切りの文では記録が残らない" bash -c "! grep -qF 'long_run.py' '${RECORDS}'"
check "失敗の error の途中に打ち切りの文が在るだけの線の下の命令は記録しない" silent \
    < <(hook PostToolUseFailure "grep-thing a" "${NOW}" 2000 null "Exit code 1
Command timed out after 2m 0s")
check "0 以外で終わった命令も、 線を超えれば記録する" said "$(line_of 70)" \
    < <(hook PostToolUseFailure "fail-thing a" "${NOW}" 70000 null "Exit code 1")
check "0 以外で終わった線の下の命令は何も出さない" silent < <(hook PostToolUseFailure "fail-thing b" "${NOW}" 3000 null "Exit code 1")

# --- script の file を書き換えた後は 1 回通して測り直す -----------------------------------------------------------
reset
check "script の命令は script の path で記録する" said "$(line_of 190)" < <(after "python3 tools/deploy.py --all" "${NOW}" 190000)
check "script の鍵は絶対 path" has_record "${REPO} :: script ${SCRIPT}"
check "別の folder から同じ script を打っても止める" denied_with "$(stop_of 190)" \
    < <(before "uv run ${SCRIPT}" $((NOW + 10)) "${REPO}/sub")
set_mtime "${SCRIPT}" $((NOW + 100))
check "script を書き換えた後の 1 回目は通す" silent < <(before "python3 tools/deploy.py" $((NOW + 200)) "${REPO}" re-1)
check "測り直した秒が線の下なら何も出さない" silent < <(after "python3 tools/deploy.py" $((NOW + 210)) 9000 "${REPO}" re-1)
check "測り直した秒が線の下なら記録を消す" bash -c "! grep -qF 'deploy.py' '${RECORDS}'"
check "記録を消した後は次も通す" silent < <(before "python3 tools/deploy.py" $((NOW + 300)))
check "線を超えた script をまた記録する" said "$(line_of 90)" < <(after "python3 tools/deploy.py" $((NOW + 400)) 90000 "${REPO}" re-2)
set_mtime "${SCRIPT}" $((NOW + 500))
check "書き換えた後の測り直しは通す" silent < <(before "python3 tools/deploy.py" $((NOW + 600)) "${REPO}" re-3)
check "測り直しも線を超えれば記録し直す" said "$(line_of 95)" < <(after "python3 tools/deploy.py" $((NOW + 700)) 95000 "${REPO}" re-3)
check "記録し直した後は止める" denied_with "$(stop_of 95)" < <(before "python3 tools/deploy.py" $((NOW + 800)))
check "script の記録は 7 日を過ぎても、 file が書き換わらなければ止める" denied_with "$(stop_of 95)" \
    < <(before "python3 tools/deploy.py" $((NOW + 30 * DAY)))

# --- script でない命令の記録は 7 日を過ぎると消える ------------------------------------------------------------------
reset
after "sleep 61" "${NOW}" 61000 > /dev/null
check "6 日後はまだ止める" denied_with "$(stop_of 61)" < <(before "sleep 61" $((NOW + 6 * DAY)))
check "8 日後は使わずに通す" silent < <(before "sleep 61" $((NOW + 8 * DAY)))
check "8 日後に使わなかった記録は消える" [ "$(record_count)" = 0 ]
after "sleep 61" "${NOW}" 61000 > /dev/null
after "sleep 62" $((NOW + 8 * DAY)) 62000 > /dev/null
check "別の記録を書く時に、 7 日を過ぎた記録を一緒に捨てる" bash -c "[ \"\$(python3 -c 'import json,sys; print(sorted(json.load(open(sys.argv[1]))))' '${RECORDS}')\" = \"['${REPO} :: sleep 62']\" ]"

# --- 試験と build は記録も止めもしない ------------------------------------------------------------------------------
reset
for command in "python3 -m pytest -q" "cd sub && uv run pytest tests" "task ci" "make all" "cargo build --release" "npm test"; do
    check "試験・build (${command}) は線を超えても記録しない" silent < <(after "${command}" "${NOW}" 300000)
done
check "試験・build の記録は 0 件" [ "$(record_count)" = 0 ]
mkdir -p "${STATE}"
printf '{"%s :: task ci": {"seconds": 300, "at": %s, "script": null, "command": "task ci", "timed_out": false}}' "${REPO}" "${NOW}" > "${RECORDS}"
check "試験・build の鍵に記録が在っても止めない" silent < <(before "task ci" $((NOW + 10)))

# --- 読めない・壊れた入力は何も出さずに通す -------------------------------------------------------------------------
reset
after "sleep 61" "${NOW}" 61000 > /dev/null
check "読めない入力は何も出さない" silent < <(printf 'not json' | python3 "${HOOK}")
check "tool_input の無い入力は何も出さない" silent < <(printf '{"hook_event_name":"PreToolUse","tool_name":"Bash"}' | python3 "${HOOK}")
check "所要の無い終わりの入力は何も出さない" silent < <(hook PostToolUse "sleep 61" "${NOW}")
check "割れない命令は何も出さない" silent < <(before "echo 'open" $((NOW + 10)))
printf '{' > "${RECORDS}"
check "壊れた記録の file では通す" silent < <(before "sleep 61" $((NOW + 10)))

# --- 設定の写しは toml が書き換わると読み直す -------------------------------------------------------------------------
check "toml を書き換えると、 写しでなく新しい線と日数を読む" python3 - "${TOOLING}/lib" "${T}/config" <<'PY'
import os, sys
sys.path.insert(0, sys.argv[1])
from long_run_store import load_config
folder = sys.argv[2]
os.makedirs(folder)
path = os.path.join(folder, "long-run.toml")
open(path, "w").write("line_seconds = 60\nstale_days = 7\n")
os.utime(path, (1000, 1000))
first, again = load_config(path, folder), load_config(path, folder)
open(path, "w").write("line_seconds = 30\nstale_days = 2\n")
os.utime(path, (2000, 2000))
changed = load_config(path, folder)
open(path, "w").write("line_seconds = 0\n")
os.utime(path, (3000, 3000))
broken = load_config(path, folder)
sys.exit(0 if (first.line_seconds, again.line_seconds, changed.line_seconds, changed.stale_days, broken) == (60, 60, 30, 2, None) else 1)
PY

# --- 全部のタブの設定が hook を呼ぶ ------------------------------------------------------------------------------------
check "PreToolUse・PostToolUse・PostToolUseFailure の Bash から hook を呼ぶ" python3 - "${PROFILE}" <<'PY'
import json, re, sys
hooks = json.load(open(sys.argv[1]))["settings"]["hooks"]
for event in ("PreToolUse", "PostToolUse", "PostToolUseFailure"):
    found = [entry for entry in hooks.get(event, []) for hook in entry["hooks"] if "long_run_gate.py" in hook["command"]]
    if len(found) != 1 or not re.fullmatch(found[0].get("matcher", ""), "Bash") or re.fullmatch(found[0]["matcher"], "Monitor"):
        sys.exit(1)
PY

echo "long-run-gate: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
