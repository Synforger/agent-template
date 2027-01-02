#!/bin/bash
# .tooling/hooks/fixed_cost.py (+ 切る所の判定 hooks/startup_reads.py) と .tooling/startup/fixed_cost_summary.py の通しの test。
# 作り物の会話の記録を渡し、 起動は session の最初の Stop で 1 回だけ、 起動の手順が読む物を読み終えた所 (= 最後に読んだ結果を受けた
# 応答) までで切られ、 書く手の後に読み直した物と、 名前の一部だけ同じ file (revision.md) は数えず、 根と階層の `load.txt` が
# 並べる file は数え、 その `#` の行と `repo` の行は数えない事、 tier-load の出力が hook から文脈に入った起動も同じに切る事、 起こし (SessionStart の resume) は起きて最初の応答 1 本だけ、 締めは締めの封筒が会話へ届いた行から後だけを
# 数える事、 起動の検査の 1 行が 4 つの種類を全体と今の階層で出し子を起動に数える事、 1 日 1 行と階層ごとの表が出る事、
# 記録が無い時に no record yet を出す事を確かめる。 締めは、 Stop が来ずに終わった会話の分を別の会話の SessionStart が
# 締める側の値で書く事、 番を待つ封筒の印を前の turn の Stop が使わない事、 数字だけの古い印も確かめる。
#
#   bash .tooling/tests/test-fixed-cost.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="${HERE}/hooks/fixed_cost.py"
SUMMARY="${HERE}/startup/fixed_cost_summary.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
export AGENT_PLATFORM_ROOT="${T}/platform"
# (the hook searches ~/.claude* for the record of an old mark)
export HOME="${T}/home"
unset CLAUDE_PROJECT_DIR CLAUDE_CONFIG_DIR AGENT_CHILD PWA_SID AGENT_ROOT
LOG="${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"
pass=0
fail=0
ok() { if [ "$1" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL $3: got [$1] want [$2]"; fi; }
hook() { # <event> <session> <transcript> [prompt]
    printf '{"hook_event_name":"%s","session_id":"%s","transcript_path":"%s","cwd":"%s","prompt":"%s","source":"%s"}' \
        "$1" "$2" "$3" "${CWD:-${T}/alpha}" "${4:-}" "${SOURCE:-}" | AGENT_TIER="${TIER:-normal}" python3 "${HOOK}"
}
# (the agent folder the rows name: the nearest folder above the launch folder that holds CLAUDE.md and .tooling/)
mkdir -p "${T}/alpha/.tooling"
: > "${T}/alpha/CLAUDE.md"
field() { python3 -c 'import json,sys;r=[json.loads(l) for l in open(sys.argv[1])][int(sys.argv[2])];print(" ".join(str(r.get(k)) for k in sys.argv[3:]))' "${LOG}" "$@"; }

ok "$(python3 "${SUMMARY}")" "fixed_cost: no record yet" "記録が無い"

# 入れ替えの封筒で始まる会話。 m1 が起動の物を読み (= 同じ id の応答が 2 行に分かれる)、 m2 が結果を受けて commit を打ち、
# m3 は書く手の後に起動の file を読み直す (= 数えない)
cat > "${T}/a.jsonl" <<'EOF'
{"type":"user","message":{"content":"Automatic session rollover, sent by the client\n<session-rollover phase=\"start\">"}}
{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/rules/always.md"}}],"usage":{"input_tokens":10,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":20}}}
{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","name":"Bash","input":{"command":"cat vision.md"}}],"usage":{"input_tokens":10,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":20}}}
{"type":"user","message":{"content":[{"type":"tool_result","content":"x"}]}}
{"type":"assistant","message":{"id":"m2","content":[{"type":"tool_use","name":"Bash","input":{"command":"git commit -m x -- a"}}],"usage":{"input_tokens":5,"cache_creation_input_tokens":0,"cache_read_input_tokens":2000,"output_tokens":100}}}
{"type":"user","message":{"content":[{"type":"tool_result","content":"x"}]}}
{"type":"assistant","message":{"id":"m3","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/vision.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":3000,"output_tokens":10}}}
EOF
hook Stop s-a "${T}/a.jsonl"
hook Stop s-a "${T}/a.jsonl"
ok "$(wc -l < "${LOG}" | tr -d ' ')" "1" "2 回目の Stop は起動を書かない"
ok "$(field 0 phase kind answers context_tokens used_weighted tier cut turn_answers turn_used_weighted)" \
   "startup rollover 2 2005 2065 normal reads 3 2415" "起動は読み終えた所で切る"

# 締めの封筒が来た後の量だけが締めに入る
hook UserPromptSubmit s-a "${T}/a.jsonl" 'Automatic session rollover, sent by the client\n<session-rollover phase=\"close\" reason=\"idle\">'
cat >> "${T}/a.jsonl" <<'EOF'
{"type":"user","message":{"content":"\n\n<pasted_content id=\"8e5f\">\nAutomatic session rollover, sent by the client\n<session-rollover phase=\"close\">"}}
{"type":"assistant","message":{"id":"m4","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":3000,"output_tokens":40}}}
EOF
hook Stop s-a "${T}/a.jsonl"
hook Stop s-a "${T}/a.jsonl"
ok "$(wc -l < "${LOG}" | tr -d ' ')" "2" "締めは 1 回だけ"
ok "$(field 1 phase answers context_tokens used_weighted)" "close 1 3000 500" "締めの行"

# 眠りの後の開き直し (SessionStart の resume) は、 起きて最初の応答 1 本だけを起こしに数える
SOURCE=resume hook SessionStart s-a "${T}/a.jsonl"
cat >> "${T}/a.jsonl" <<'EOF'
{"type":"user","message":{"content":"Message from another session, relayed by the client"}}
{"type":"assistant","message":{"id":"m5","usage":{"input_tokens":0,"cache_creation_input_tokens":40000,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"m6","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":40000,"output_tokens":0}}}
EOF
hook Stop s-a "${T}/a.jsonl"
hook Stop s-a "${T}/a.jsonl"
ok "$(wc -l < "${LOG}" | tr -d ' ')" "3" "起こしは 1 回だけ"
ok "$(field 2 phase kind answers used_weighted cut turn_answers)" "startup wake 1 50000 first-answer 2" "起こしの行"
SOURCE=startup hook SessionStart s-a "${T}/a.jsonl"
hook Stop s-a "${T}/a.jsonl"
ok "$(wc -l < "${LOG}" | tr -d ' ')" "3" "新しい会話の SessionStart は起こしにしない"

# 子のタブ: 何も読まずに仕事を始めた会話は最初の応答 1 本で切る
cat > "${T}/b.jsonl" <<'EOF'
{"type":"user","message":{"content":"<child-start>\ntier=normal\n</child-start>\nやる事"}}
{"type":"assistant","message":{"id":"c1","usage":{"input_tokens":1,"cache_creation_input_tokens":9000,"cache_read_input_tokens":0,"output_tokens":1}}}
{"type":"assistant","message":{"id":"c2","usage":{"input_tokens":1,"cache_creation_input_tokens":9000,"cache_read_input_tokens":0,"output_tokens":1}}}
EOF
hook Stop s-b "${T}/b.jsonl"
ok "$(field 3 kind answers used_weighted turn_answers)" "child 1 11256 2" "読まない会話は最初の応答で切る"
ok "$(field 3 after_cut_context_tokens status_check)" "0 None" "子でない行に検査の印は無い"

# 階層のタブ: その階層の `load.txt` が足す file は起動の物に数え、 名前の一部だけ同じ file (revision.md) と `#` の行の file は数えない
mkdir -p "${T}/alpha/tiers/P"
printf '# docs/other.md\nplans/design.md\n' > "${T}/alpha/tiers/P/load.txt"
cat > "${T}/c.jsonl" <<'EOF'
{"type":"user","message":{"content":"Tab opened by the client for its tier"}}
{"type":"assistant","message":{"id":"d1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/tiers/P/plans/design.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":2400,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"d2","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/docs/revision.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":10000,"output_tokens":0}}}
{"type":"assistant","message":{"id":"d3","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/docs/other.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":10000,"output_tokens":0}}}
EOF
# (= 作業の folder が階層の中へ動いていても、 agent の folder の名前は起動した folder の物)
CLAUDE_PROJECT_DIR="${T}/alpha" CWD="${T}/alpha/tiers/P" TIER=tiers/P hook Stop s-c "${T}/c.jsonl"
ok "$(field 4 kind answers used_weighted tier)" "tab-open 2 4000 tiers/P" "階層の load.txt の file までで切る"
ok "$(field 4 agent_dir context_tokens after_cut_context_tokens)" "alpha 10000 0" "agent の folder と、 切った後の増え"

# 起動の検査の 1 行・1 日 1 行・階層ごとの表
ok "$(AGENT_TIER=normal python3 "${SUMMARY}" --root /x/alpha)" \
   "fixed_cost: 直近 7 日 (重みつき) 起動 2 回・中央値 8k・計 15k / 入れ替え 1 回・中央値 2k・計 2k / 起こし 1 回・中央値 50k・計 50k / 締め 1 回・中央値 0k・計 0k | この階層: 起動 1 回・中央値 11k・計 11k / 入れ替え 1 回・中央値 2k・計 2k / 起こし 1 回・中央値 50k・計 50k / 締め 1 回・中央値 0k・計 0k" "1 行"
ok "$(python3 "${SUMMARY}" --daily | sed -n 2p)" \
   "$(date +%Y-%m-%d) 起動 2 回・中央値 8k・計 15k / 入れ替え 1 回・中央値 2k・計 2k / 起こし 1 回・中央値 50k・計 50k / 締め 1 回・中央値 0k・計 0k" "1 日 1 行"
ok "$(python3 "${SUMMARY}" --by-tier | grep '| tiers/P |')" "alpha | tiers/P | 1 回・中央値 4k・計 4k | 0 回 | 0 回 | 0 回" "階層ごとの表"

# `load.txt` の `#` の行が挙げる skill の名前と `repo` の行の path は、 file の名前に数えない
# (= 名前を含む path の仕事の読み `claude-pwa-client.worktrees/...` は起動の物ではない)
mkdir -p "${T}/alpha/tiers/P/tiers/S"
printf '# 手順は skill claude-pwa-client と -iphone が持つ\nrepo /x/claude-pwa-client.worktrees\n' > "${T}/alpha/tiers/P/tiers/S/load.txt"
cat > "${T}/e.jsonl" <<'EOF2'
{"type":"user","message":{"content":"<child-start>\ntier=tiers/P/tiers/S\n</child-start>\nやる事"}}
{"type":"assistant","message":{"id":"f1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/rules/always.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":800,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"f2","content":[{"type":"tool_use","name":"Bash","input":{"command":"cat /x/claude-pwa-client.worktrees/a/b.js"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":800,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"f3","content":[{"type":"tool_use","name":"Bash","input":{"command":"cat /x/claude-pwa-client.worktrees/a/c-iphone.js"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":800,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"f4","usage":{"input_tokens":0,"cache_creation_input_tokens":800,"cache_read_input_tokens":0,"output_tokens":0}}}
EOF2
CWD="${T}/alpha" TIER=tiers/P/tiers/S hook Stop s-e "${T}/e.jsonl"
ok "$(field 5 answers turn_answers)" "2 4" "# の行と repo の行は起動の物に数えない"

# 起動の後に止まらず走り続けた分は別の欄 (= 切った所の context から turn の終わりまでの増え)。 子のタブの行には印
cat > "${T}/f.jsonl" <<'EOF3'
{"type":"user","message":{"content":"<child-start>\ntier=normal\n</child-start>\nやる事"}}
{"type":"assistant","message":{"id":"g1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/rules/always.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"g2","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":3000,"output_tokens":0}}}
{"type":"assistant","message":{"id":"g3","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":7500,"output_tokens":0}}}
EOF3
AGENT_CHILD=1 CWD="${T}/alpha" hook Stop s-f "${T}/f.jsonl"
ok "$(field 6 answers context_tokens after_cut_context_tokens status_check child)" "2 3000 4500 False True" "走り続けた分と子の印"

MARKS="${AGENT_PLATFORM_ROOT}/state/token-usage/seen"
rows() { wc -l < "${LOG}" | tr -d ' '; }
of() { python3 -c 'import json,sys;r=[json.loads(l) for l in open(sys.argv[1])];print(";".join(" ".join(str(x.get(k)) for k in sys.argv[3:]) for x in r if x["session"]==sys.argv[2] and x["phase"]=="close"))' "${LOG}" "$@"; }
left() { if [ -f "${MARKS}/$1.close" ]; then echo kept; else echo gone; fi; }
age() { python3 -c 'import os,sys,time;t=time.time()-int(sys.argv[2]);os.utime(sys.argv[1],(t,t))' "$1" "$2"; }
begin() { SOURCE=startup hook SessionStart "$1" "${T}/not-yet.jsonl"; } # (a new conversation has no record yet)
CLOSE='Automatic session rollover <session-rollover phase=\"close\">'
envelope='{"type":"user","message":{"content":"Automatic session rollover <session-rollover phase=\"close\">"}}'
# (a message from another tab that quotes the envelope)
QUOTE='<pasted_content id=\"1a2b\">\nMessage from another session\nAutomatic session rollover <session-rollover phase=\"close\">'
quoted="{\"type\":\"user\",\"message\":{\"content\":\"${QUOTE}\"}}"
reply() { printf '{"type":"assistant","message":{"id":"%s","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":%s,"output_tokens":%s}}}\n' "$1" "$2" "$3"; }
before=$(rows)

# a prompt that only quotes the envelope leaves no mark; the pasted envelope itself does
reply p0 100 0 > "${T}/p.jsonl"
hook UserPromptSubmit s-p "${T}/p.jsonl" "${QUOTE}"
ok "$(left s-p)" "gone" "引用した伝言では印を置かない"
hook UserPromptSubmit s-p "${T}/p.jsonl" '<pasted_content id=\"8e5f\">\n'"${CLOSE}"
ok "$(left s-p)" "kept" "貼り付けの包みに入った封筒では印を置く"
rm "${MARKS}/s-p.close"

# a close with no Stop after it: the next SessionStart writes it with the closing side's tier, agent, tab and child
reply h0 900 0 > "${T}/g.jsonl"
CLAUDE_PROJECT_DIR="${T}/alpha" TIER=tiers/P AGENT_CHILD=1 PWA_SID=ses_closer hook UserPromptSubmit s-g "${T}/g.jsonl" "${CLOSE}"
{ echo "${envelope}"; reply h1 1000 20; reply h2 2000 40; } >> "${T}/g.jsonl"
CLAUDE_PROJECT_DIR="${T}/beta" PWA_SID=ses_other begin s-new
ok "$(rows) $(left s-g)" "${before} kept" "5 分以内に書かれた記録の印は拾わない"
age "${T}/g.jsonl" 290
begin s-new
ok "$(left s-g)" "kept" "5 分の手前も拾わない"
age "${T}/g.jsonl" 600
SOURCE=resume hook SessionStart s-g "${T}/g.jsonl"
ok "$(rows) $(left s-g)" "${before} kept" "今の会話の印は拾わない"
rm "${MARKS}/s-g.wake"
CLAUDE_PROJECT_DIR="${T}/beta" PWA_SID=ses_other begin s-new
ok "$(of s-g kind answers context_tokens used_weighted)" "rollover 2 2000 600" "Stop の無い締めを次の SessionStart が書く"
ok "$(of s-g tier agent_dir tab child legacy_mark)" "tiers/P alpha ses_closer True None" "行は締める側の値"
ok "$(of s-g ts)" "$(python3 -c 'import os,sys,time;print(time.strftime("%Y-%m-%dT%H:%M:%S%z",time.localtime(os.path.getmtime(sys.argv[1]))))' "${T}/g.jsonl")" "行の時刻は記録を最後に書いた時"
begin s-new2
hook Stop s-g "${T}/g.jsonl"
ok "$(of s-g answers) $(left s-g)" "2 gone" "書いた締めは二度書かない"

# an envelope queued behind a running turn: that turn's Stop leaves the mark, and the count starts at the delivery row
reply q0 100 0 > "${T}/q.jsonl"
hook UserPromptSubmit s-q "${T}/q.jsonl" "${CLOSE}"
{ echo '{"type":"queue-operation","operation":"enqueue","content":"<session-rollover phase=\"close\">"}'; reply q1 5000 100; } >> "${T}/q.jsonl"
hook Stop s-q "${T}/q.jsonl"
ok "$(of s-q answers) $(left s-q)" " kept" "届く前の Stop は書かず印を残す"
{ echo "${envelope/\"user\",/\"user\",\"isMeta\":true,}"; reply q2 5000 100; } >> "${T}/q.jsonl"
hook Stop s-q "${T}/q.jsonl"
ok "$(left s-q)" "kept" "skill の本文の行は届いた事にしない"
{ echo "${quoted}"; reply q4 5000 100; } >> "${T}/q.jsonl"
hook Stop s-q "${T}/q.jsonl"
ok "$(left s-q)" "kept" "引用した伝言の行は届いた事にしない"
echo "${envelope}" >> "${T}/q.jsonl"
hook Stop s-q "${T}/q.jsonl"
ok "$(of s-q answers) $(left s-q)" " kept" "応答がまだ記録に無い Stop は印を残す"
reply q3 3000 40 >> "${T}/q.jsonl"
hook Stop s-q "${T}/q.jsonl"
ok "$(of s-q answers used_weighted) $(left s-q)" "1 500 gone" "届いた行から後だけを数える"

# an envelope handed over in the middle of a turn (a queued_command row) counts as delivered
reply m0 100 0 > "${T}/m.jsonl"
hook UserPromptSubmit s-m "${T}/m.jsonl" "${CLOSE}"
{ reply m1 5000 100; echo '{"type":"attachment","attachment":{"type":"queued_command","prompt":"Automatic session rollover <session-rollover phase=\"close\">"}}'; reply m2 1000 20; } >> "${T}/m.jsonl"
age "${T}/m.jsonl" 600
begin s-new
ok "$(of s-m kind answers used_weighted)" "rollover 1 200" "途中で渡った封筒"

# old number-only marks: the record is found under CLAUDE_CONFIG_DIR and ~/.claude*; a mark with no record stays
mkdir -p "${HOME}/.claude-two/projects/p" "${T}/config/projects/p"
for s in s-old s-conf s-started; do
    d="${HOME}/.claude-two/projects/p"
    [ "$s" = s-conf ] && d="${T}/config/projects/p"
    reply o0 100 0 > "${d}/$s.jsonl"
    wc -c < "${d}/$s.jsonl" | tr -d ' ' > "${MARKS}/$s.close"
    { echo "${envelope}"; reply o1 2000 60; } >> "${d}/$s.jsonl"
    age "${d}/$s.jsonl" 600
done
echo 10 > "${MARKS}/s-lost.close"
# (only s-started has a startup row to take the identity from; a wake of another conversation is not one)
echo '{"ts":"2026-01-01T00:00:00+0900","phase":"startup","session":"s-started","agent_dir":"alpha","tier":"tiers/P","tab":"ses_first","child":true}' >> "${LOG}"
echo 'broken' > "${MARKS}/s-0broken.close"
CLAUDE_CONFIG_DIR="${T}/config" TIER=tiers/P PWA_SID=ses_other begin s-new
ok "$(of s-old answers used_weighted legacy_mark) $(left s-old)" "1 500 True gone" "古い印 (~/.claude*)"
ok "$(of s-conf answers used_weighted legacy_mark) $(left s-conf)" "1 500 True gone" "古い印 (CLAUDE_CONFIG_DIR)"
ok "$(of s-old tier agent_dir tab child)" "   None" "起動の行が無い古い印の行は階層とタブが空"
ok "$(of s-started tier agent_dir tab child legacy_mark)" "tiers/P alpha ses_first True True" "古い印は起動の行の値を使う"
ok "$(of s-lost answers) $(left s-lost) $(left s-0broken)" " kept kept" "記録の無い印と読めない印は残して数えない"

# a mark left past the 7 days the summary counts is removed without being read
echo 10 > "${MARKS}/s-stale.close"
age "${MARKS}/s-stale.close" $((8 * 86400))
begin s-new
ok "$(of s-stale answers) $(left s-stale) $(left s-lost)" " gone kept" "7 日を過ぎた印は消し、 それより新しい印は残す"

# an old mark settled by its own conversation's Stop takes the running conversation's identity
reply n0 100 0 > "${T}/n.jsonl"
wc -c < "${T}/n.jsonl" | tr -d ' ' > "${MARKS}/s-n.close"
{ echo "${envelope}"; reply n1 2000 60; } >> "${T}/n.jsonl"
TIER=tiers/P PWA_SID=ses_self hook Stop s-n "${T}/n.jsonl"
ok "$(of s-n answers tier tab legacy_mark) $(left s-n)" "1 tiers/P ses_self True gone" "古い印を自分の Stop が書く"

# vision.md の読みは起動の物に数える (= 数えなければ、 何も読まない会話として最初の応答で切れる)
cat > "${T}/w.jsonl" <<'EOF4'
{"type":"user","message":{"content":"Tab opened by the client for its tier"}}
{"type":"assistant","message":{"id":"w1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/vision.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"w2","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":2000,"output_tokens":0}}}
EOF4
CWD="${T}/alpha" TIER=normal hook Stop s-w "${T}/w.jsonl"
ok "$(field -1 kind answers cut)" "tab-open 2 reads" "vision.md の読みで切る"

# tiers/ の下の段のタブ: 鎖の各段の `load.txt` の file も起動の物に数える
mkdir -p "${T}/alpha/tiers/O/tiers/Q"
echo 'plans/org.md' > "${T}/alpha/tiers/O/load.txt"
echo 'plans/q.md' > "${T}/alpha/tiers/O/tiers/Q/load.txt"
cat > "${T}/o.jsonl" <<'EOF5'
{"type":"user","message":{"content":"Tab opened by the client for its tier"}}
{"type":"assistant","message":{"id":"o1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/tiers/O/plans/org.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"o2","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/tiers/O/tiers/Q/plans/q.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":2000,"output_tokens":0}}}
{"type":"assistant","message":{"id":"o3","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":3000,"output_tokens":0}}}
{"type":"assistant","message":{"id":"o4","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":4000,"output_tokens":0}}}
EOF5
CWD="${T}/alpha" TIER=tiers/O/tiers/Q hook Stop s-o "${T}/o.jsonl"
ok "$(field -1 kind answers cut tier)" "tab-open 3 reads tiers/O/tiers/Q" "鎖の各段の load.txt の file までで切る"
# agent_dir は起動した folder の名前ではなく、 エージェントの根の名前 (= 階層や子のタブの folder から起動しても同じ)
cat > "${T}/r.jsonl" <<'EOF5'
{"type":"user","message":{"content":"<child-start>\ntier=tiers/P\n</child-start>\nやる事"}}
{"type":"assistant","message":{"id":"r1","usage":{"input_tokens":0,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":0}}}
EOF5
CLAUDE_PROJECT_DIR="${T}/alpha/tiers/P" TIER=tiers/P hook Stop s-tier "${T}/r.jsonl"
ok "$(field -1 session agent_dir)" "s-tier alpha" "階層の folder から起動しても根の名前"
mkdir -p "${T}/alpha/_scratch/ses_child"
CLAUDE_PROJECT_DIR="${T}/alpha/_scratch/ses_child" AGENT_CHILD=1 TIER=tiers/P hook Stop s-scratch "${T}/r.jsonl"
ok "$(field -1 session agent_dir)" "s-scratch alpha" "子のタブの作業の folder から起動しても根の名前"
# (a worktree outside the agent folder, and one of the agent itself that holds its own CLAUDE.md and .tooling/: the launcher's AGENT_ROOT names the agent)
mkdir -p "${T}/tool.worktrees/fix-a" "${T}/alpha.worktrees/fix-b/.tooling"
: > "${T}/alpha.worktrees/fix-b/CLAUDE.md"
AGENT_ROOT="${T}/alpha" CLAUDE_PROJECT_DIR="${T}/tool.worktrees/fix-a" AGENT_CHILD=1 TIER=tiers/P hook Stop s-tool "${T}/r.jsonl"
ok "$(field -1 session agent_dir)" "s-tool alpha" "道具の worktree から起動した子は AGENT_ROOT の名前"
AGENT_ROOT="${T}/alpha" CLAUDE_PROJECT_DIR="${T}/alpha.worktrees/fix-b" AGENT_CHILD=1 TIER=tiers/P hook Stop s-own "${T}/r.jsonl"
ok "$(field -1 session agent_dir)" "s-own alpha" "エージェントの worktree から起動した子も AGENT_ROOT の名前"
CLAUDE_PROJECT_DIR="${T}/tool.worktrees/fix-a" AGENT_CHILD=1 TIER=tiers/P hook Stop s-none "${T}/r.jsonl"
ok "$(field -1 session agent_dir)" "s-none " "根が見つからない時は空"

# 根の `load.txt` が足した file は、 階層の無いタブでも起動の物に数える
printf 'vision.md\nnotes/house.md\n' > "${T}/alpha/load.txt"
cat > "${T}/h.jsonl" <<'EOF6'
{"type":"user","message":{"content":"Tab opened by the client for its tier"}}
{"type":"assistant","message":{"id":"h1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/notes/house.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"h2","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":2000,"output_tokens":0}}}
EOF6
CWD="${T}/alpha" TIER=normal hook Stop s-root "${T}/h.jsonl"
ok "$(field -1 session answers)" "s-root 2" "根の load.txt の file までで切る"
printf 'shared notes/house.md\n' > "${T}/alpha/load.txt"
CWD="${T}/alpha" TIER=normal hook Stop s-shared "${T}/h.jsonl"
ok "$(field -1 session answers)" "s-shared 2" "根の load.txt の shared の行の file までで切る"
rm "${T}/alpha/load.txt"
sed 's#/x/alpha/notes/house.md#/x/alpha/rules/base.md#' "${T}/h.jsonl" > "${T}/base.jsonl"
CWD="${T}/alpha" TIER=normal hook Stop s-base "${T}/base.jsonl"
ok "$(field -1 session answers)" "s-base 2" "rules/base.md の読みは、 load.txt が名指さなくても起動の物に数える"

# tier-load の出力は SessionStart の hook の添付の行として最初の発話の前に入る。 出力の中の封筒の語は発話と読まず、
# 起動の検査を打った応答の次までを起動に数え、 context には出力の分が載る
loaded='{"type":"attachment","attachment":{"type":"hook_additional_context","hookEvent":"SessionStart","content":["[tier-load 1/2] profile/profile.md:1-\n<child-start>\nrules/always.md"]}}
{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","content":"[tier-load 2/2] vision.md:1-"}}'
{
    echo "${loaded}"
    cat <<'EOF7'
{"type":"user","message":{"content":"Automatic session rollover, sent by the client\n<session-rollover phase=\"start\">"}}
{"type":"assistant","message":{"id":"i1","content":[{"type":"tool_use","name":"Bash","input":{"command":"python3 .tooling/startup/tier_load.py"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":30000,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"i2","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":31000,"output_tokens":0}}}
{"type":"assistant","message":{"id":"i3","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":40000,"output_tokens":0}}}
EOF7
} > "${T}/i.jsonl"
CWD="${T}/alpha" TIER=normal hook Stop s-loaded "${T}/i.jsonl"
ok "$(field -1 session kind answers context_tokens after_cut_context_tokens)" "s-loaded rollover 2 31000 9000" "tier-load が入った起動"

# 出力で足りて何も読まない起動は、 出力を読んだ最初の応答で切る
{
    echo "${loaded}"
    cat <<'EOF8'
{"type":"user","message":{"content":"Tab opened by the client for its tier"}}
{"type":"assistant","message":{"id":"j1","usage":{"input_tokens":0,"cache_creation_input_tokens":30000,"cache_read_input_tokens":0,"output_tokens":0}}}
EOF8
} > "${T}/j.jsonl"
CWD="${T}/alpha" TIER=normal hook Stop s-quiet "${T}/j.jsonl"
ok "$(field -1 session kind answers context_tokens)" "s-quiet tab-open 1 30000" "何も読まない起動は最初の応答"

# 起動の読みは続けて並ぶ。 起動と関係の無い命令を挟んだ後は、 仕事の中で過去の journal を開いても、 起動の file の名前を
# 検索しても起動に数えない。 呼びの無い応答 (読みの間の 1 行の文) は起動を切らない
answer_of() { # <id> <context> [<command>]
    local call=""
    [ -z "${3:-}" ] || call="{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"$3\"}}"
    printf '{"type":"assistant","message":{"id":"%s","content":[%s],"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":%s,"output_tokens":0}}}\n' "$1" "${call}" "$2"
}
{
    echo '{"type":"user","message":{"content":"Tab opened by the client for its tier"}}'
    answer_of w1 1000 "cat vision.md"
    answer_of w2 2000
    answer_of w3 3000 "cat profile.md"
    answer_of w4 4000 "ls src"
    answer_of w5 5000 "cat journal/2026-01-01.md"
    answer_of w6 6000 "grep -rn word _README.md"
    answer_of w7 7000
} > "${T}/w.jsonl"
CWD="${T}/alpha" TIER=normal hook Stop s-worked "${T}/w.jsonl"
ok "$(field -1 session answers context_tokens)" "s-worked 4 4000" "仕事に入った後の起動の file の読みと検索は数えない"
{
    echo "${loaded}"
    echo '{"type":"user","message":{"content":"Tab opened by the client for its tier"}}'
    answer_of x1 30000 "ls src"
    answer_of x2 31000 "cat journal/2026-01-01.md"
    answer_of x3 32000
} > "${T}/x.jsonl"
CWD="${T}/alpha" TIER=normal hook Stop s-hooked "${T}/x.jsonl"
ok "$(field -1 session answers context_tokens)" "s-hooked 1 30000" "hook の本で足りて仕事から始めた会話は最初の応答"

# hook の本が無くて tier_load.py を手で打つ起動も、 その結果を受けた応答までを起動に数える
cat > "${T}/k.jsonl" <<'EOF9'
{"type":"user","message":{"content":"Tab opened by the client for its tier"}}
{"type":"assistant","message":{"id":"k1","content":[{"type":"tool_use","name":"Bash","input":{"command":"python3 .tooling/startup/tier_load.py"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"k2","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":30000,"output_tokens":0}}}
EOF9
CWD="${T}/alpha" TIER=normal hook Stop s-hand "${T}/k.jsonl"
ok "$(field -1 session answers context_tokens)" "s-hand 2 30000" "手で打った tier_load.py"

# 起動から入れ替わりまでを 1 つの turn で走り切った会話は Stop が 1 度も来ない。 次の会話の SessionStart が、
# 会話の始まりに置いた印から、 起動の行と締めの行を会話した側の階層・タブ・子で 1 本ずつ書く
of_start() { python3 -c 'import json,sys;r=[json.loads(l) for l in open(sys.argv[1])];print(";".join(" ".join(str(x.get(k)) for k in sys.argv[3:]) for x in r if x["session"]==sys.argv[2] and x["phase"]=="startup"))' "${LOG}" "$@"; }
count() { echo "$(of_start "$1" phase | grep -o startup | wc -l | tr -d ' ') $(of "$1" phase | grep -o close | wc -l | tr -d ' ')"; }
open_conversation() { SOURCE=startup CLAUDE_PROJECT_DIR="${T}/alpha" hook SessionStart "$1" "${T}/$1.jsonl"; }
one_turn() { # <session>   (= 起動の読みの後、 知らせを受けて同じ turn で skill session-end を呼び、 入れ替わる。 締めの封筒は来ない)
    cat > "${T}/$1.jsonl" <<'EOF10'
{"type":"user","message":{"content":"Automatic session rollover, sent by the client\n<session-rollover phase=\"start\">"}}
{"type":"assistant","message":{"id":"u1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/rules/always.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"user","message":{"content":[{"type":"tool_result","content":"x"}]}}
{"type":"assistant","message":{"id":"u2","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":2000,"output_tokens":100}}}
{"type":"attachment","attachment":{"type":"queued_command","prompt":"<pasted_content id=\"5c98\">\nSent by the client\n<session-rollover phase=\"notice\">"}}
{"type":"assistant","message":{"id":"u3","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":3000,"output_tokens":0}}}
{"type":"assistant","message":{"id":"u4","content":[{"type":"tool_use","name":"Skill","input":{"skill":"session-end"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":4000,"output_tokens":10}}}
{"type":"user","message":{"content":[{"type":"tool_result","content":"x"}]}}
{"type":"assistant","message":{"id":"u5","content":[{"type":"tool_use","name":"Bash","input":{"command":"tabs rollover continue"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":5000,"output_tokens":0}}}
EOF10
}
TIER=tiers/P PWA_SID=ses_one open_conversation s-one
one_turn s-one
age "${T}/s-one.jsonl" 600
PWA_SID=ses_next open_conversation s-after
ok "$(count s-one)" "0 0" "前景の命令が走りうる間 (10 分) しか静かでない会話は拾わない"
age "${T}/s-one.jsonl" 1200
TIER=tiers/Q PWA_SID=ses_next open_conversation s-after
ok "$(of_start s-one kind answers context_tokens after_cut_context_tokens turn_answers tier tab child)" \
   "rollover 2 2000 3000 5 tiers/P ses_one False" "Stop の無い会話の起動の行"
ok "$(of s-one kind answers used_weighted tier tab)" "rollover 2 950 tiers/P ses_one" "締めの行は skill session-end を呼んだ応答から後"
open_conversation s-after2
hook Stop s-one "${T}/s-one.jsonl"
ok "$(count s-one)" "1 1" "拾った会話は二度書かない"

# 締めの封筒が届いた会話も、 締めの行は 1 本だけ
open_conversation s-env
one_turn s-env
hook UserPromptSubmit s-env "${T}/s-env.jsonl" "${CLOSE}"
{ echo "${envelope}"; reply v1 1000 20; } >> "${T}/s-env.jsonl"
age "${T}/s-env.jsonl" 600
open_conversation s-after3
ok "$(count s-env)" "0 1" "封筒の締めは 5 分で書く"
age "${T}/s-env.jsonl" 1200
open_conversation s-after4
ok "$(count s-env) $(of s-env answers used_weighted) $(left s-env)" "1 1 1 200 gone" "起動の行を足しても締めの行は増えない"

# 知らせの無い session-end (= 手で打った「終わり」) は締めに数えない
open_conversation s-hand-close
one_turn s-hand-close
grep -v 'phase=\\"notice' "${T}/s-hand-close.jsonl" > "${T}/no-notice" && mv "${T}/no-notice" "${T}/s-hand-close.jsonl"
age "${T}/s-hand-close.jsonl" 1200
open_conversation s-after8
ok "$(count s-hand-close)" "1 0" "知らせの無い締めは起動の行だけ"

# 締めの目印が無い会話 (子が知らせで入れ替わる形) は起動の行だけ。 応答の無い会話は何も書かない
AGENT_CHILD=1 open_conversation s-kid
reply k1 900 0 > "${T}/s-kid.jsonl"
open_conversation s-mute
echo '{"type":"user","message":{"content":"Tab opened by the client"}}' > "${T}/s-mute.jsonl"
age "${T}/s-kid.jsonl" 1200
age "${T}/s-mute.jsonl" 1200
open_conversation s-after5
ok "$(count s-kid) $(of_start s-kid child status_check)" "1 0 True False" "目印の無い会話は起動の行だけ"
ok "$(count s-mute)" "0 0" "応答の無い会話は書かない"

# Stop が来た会話は起動の印を残さず、 後から拾い直さない
open_conversation s-live
reply l1 900 0 > "${T}/s-live.jsonl"
hook Stop s-live "${T}/s-live.jsonl"
age "${T}/s-live.jsonl" 1200
open_conversation s-after6
ok "$(count s-live) $([ -f "${MARKS}/s-live.start" ] && echo kept || echo gone)" "1 0 gone" "Stop が書いた会話の印は消える"

# 記録ができないまま 7 日を過ぎた起動の印は消す
open_conversation s-never
age "${MARKS}/s-never.start" $((8 * 86400))
open_conversation s-after7
ok "$([ -f "${MARKS}/s-never.start" ] && echo kept || echo gone)" "gone" "古い起動の印は消す"

echo "fixed-cost: pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
