#!/bin/bash
# test-process-name-gate.sh - hooks/process_name_gate.py が、 名前で process を当てる命令 (pkill・killall と、 出力が kill に流れる pgrep) だけ
# 打つ前に止め、 読むだけの pgrep・pid の数や file や port からの kill・引用符の中の語は通すか。 hook の登録は本物の templates/claude-parent.json を読む。
#
#   bash .tooling/tests/test-process-name-gate.sh
set -u
TOOLING="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${TOOLING}/hooks/process_name_gate.py"
PROFILE="${TOOLING}/../templates/claude-parent.json"
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# hook を 1 回呼ぶ: <命令> [道具] [event]
hook() {
    jq -cn --arg c "$1" --arg tool "${2:-Bash}" --arg e "${3:-PreToolUse}" \
        '{hook_event_name: $e, session_id: "s-1", tool_name: $tool, cwd: "/tmp", tool_input: {command: $c}}' \
        | python3 "${HOOK}"
}
stopped() { grep -qF '"permissionDecision": "deny"'; }
silent() { [ -z "$(cat)" ]; }
stops() { stopped < <(hook "$1"); }
passes() { silent < <(hook "$1"); }

# --- 止まる例 -----------------------------------------------------------------------------------------------------
while IFS= read -r command; do
    check "止める: ${command}" stops "${command}"
done <<'EOF'
pkill foo
pkill -f "scripts/check/mutate.py tests/mutants"
pkill -9 -f 'claude'
killall node
sudo pkill -f foo
command pkill foo
/usr/bin/pkill foo
FOO=1 nohup pkill foo
cd /tmp && pkill foo
echo done; pkill foo || true
true | pkill foo
echo $(pkill foo)
echo `killall node`
bash -c 'pkill -f foo'
sh -c "echo a; killall node"
eval "pkill foo"
timeout 5 pkill foo
(pkill foo)
if pkill -0 foo; then echo up; fi
kill $(pgrep -f foo)
kill -9 $(pgrep -f foo)
kill "$(pgrep -f foo)"
kill `pgrep -f foo`
sudo kill -TERM $(/usr/bin/pgrep -f foo | head -1)
kill $(echo $(pgrep -f foo))
pgrep -f foo | xargs kill
pgrep -f foo | xargs kill -9
pgrep -f foo | xargs -I{} kill {}
pgrep -f foo | xargs -n1 sudo kill -9
pgrep -f foo | xargs sh -c 'kill "$@"' _
pgrep -f foo | while read p; do kill $p; done
for p in $(pgrep -f foo); do kill $p; done
ps aux | grep mutate | awk '{print $2}' | xargs kill
kill $(ps -ax | grep foo | cut -c1-5)
for p in $(ps -ax | grep foo | awk '{print $2}'); do kill $p; done
ps -ef | grep foo | xargs -I{} kill -9 {}
EOF

# --- 通る例 -------------------------------------------------------------------------------------------------------
while IFS= read -r command; do
    check "通す: ${command}" passes "${command}"
done <<'EOF'
pgrep -fl '^[^ ]*foo'
pgrep -f bar
pgrep -f bar | wc -l
pgrep -f bar | head -3; kill 1234
kill 1234
kill -9 1234 5678
kill "$(cat /tmp/run.pid)"
kill $(cat run.pid)
kill $(lsof -iTCP:8080 -sTCP:LISTEN -t)
kill -TERM -- -$(ps -o pgid= -p 1234 | tr -d ' ')
echo "pkill"
echo 'killall node'
grep -n pkill file
git commit -m "fix: stop using pkill and killall"
tabs send child /tmp/message.md
command -v pkill
which pkill
man pkill
echo "$(printf 'pkill is not run')"
ps aux | grep foo
ps -p 123 -o pid=
ls | xargs echo
EOF

# --- 形の確かめ ---------------------------------------------------------------------------------------------------
check "止める理由は 4 行で、 何を・なぜ・代わりの止め方 (a)〜(d) を言う" python3 -c '
import json, subprocess, sys
payload = {"hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": "pkill -f foo"}}
out = subprocess.run(["python3", sys.argv[1]], input=json.dumps(payload), capture_output=True, text=True, check=True).stdout
reason = json.loads(out)["hookSpecificOutput"]["permissionDecisionReason"]
lines = reason.split("\n")
ok = len(lines) == 4 and "`pkill`" in lines[0] and "ほかのタブ" in lines[1] and all(f"({k})" in reason for k in "abcd")
sys.exit(0 if ok else 1)
' "${HOOK}"
check "pgrep の流れの理由は止めた形の名前を言う" grep -qF 'pgrep や ps の出力を kill へ流す形' < <(hook 'kill $(pgrep foo)')
check "止める時の出力は 1 つの JSON で hookEventName が PreToolUse" python3 -c '
import json, sys
out = json.loads(sys.stdin.read())["hookSpecificOutput"]
sys.exit(0 if out["hookEventName"] == "PreToolUse" else 1)
' < <(hook "pkill foo")
check "Bash でない道具は通す" silent < <(hook "pkill foo" Monitor)
check "PreToolUse でない event は通す" silent < <(hook "pkill foo" Bash PostToolUse)
check "読めない入力 (壊れた JSON) は黙って通す" silent < <(echo '{broken' | python3 "${HOOK}")
check "命令が無い入力は黙って通す" silent < <(echo '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{}}' | python3 "${HOOK}")
check "heredoc の本文に書いた pkill は通す" passes "$(printf "cat <<'TEXT'\npkill foo\nTEXT")"
check "引用符が閉じない命令は落とさずに通す" passes "echo 'pkill"

# --- 全部のタブの設定が hook を呼ぶ ------------------------------------------------------------------------------------
check "PreToolUse の Bash から hook を 1 本だけ呼ぶ" python3 - "${PROFILE}" <<'PY'
import json, re, sys
hooks = json.load(open(sys.argv[1]))["settings"]["hooks"]
found = [entry for entry in hooks.get("PreToolUse", []) for hook in entry["hooks"] if "process_name_gate.py" in hook["command"]]
if len(found) != 1 or not re.fullmatch(found[0].get("matcher", ""), "Bash") or re.fullmatch(found[0]["matcher"], "Monitor"):
    sys.exit(1)
for event, entries in hooks.items():
    if event != "PreToolUse" and any("process_name_gate.py" in hook["command"] for entry in entries for hook in entry["hooks"]):
        sys.exit(1)
PY

echo "process-name-gate: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
