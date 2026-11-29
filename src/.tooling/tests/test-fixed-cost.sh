#!/bin/bash
# .tooling/hooks/fixed_cost.py (+ 切る所の判定 hooks/startup_reads.py) と .tooling/startup/fixed_cost_summary.py の通しの test。
# 作り物の会話の記録を渡し、 起動は session の最初の Stop で 1 回だけ、 起動の手順が読む物を読み終えた所 (= 最後に読んだ結果を受けた
# 応答) までで切られ、 書く手の後に読み直した物と、 名前の一部だけ同じ file (revision.md) は数えず、 階層の `_README.md` の
# 追加読みは数え、 その節が名前だけを挙げた skill は数えない事、 起こし (SessionStart の resume) は起きて最初の応答 1 本だけ、 締めは締めの封筒が来た時の長さから後だけを
# 数える事、 起動の検査の 1 行が 4 つの種類を全体と今の階層で出し子を起動に数える事、 1 日 1 行と階層ごとの表が出る事、
# 記録が無い時に no record yet を出す事を確かめる。
#
#   bash .tooling/tests/test-fixed-cost.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="${HERE}/hooks/fixed_cost.py"
SUMMARY="${HERE}/startup/fixed_cost_summary.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
export AGENT_PLATFORM_ROOT="${T}/platform"
unset CLAUDE_PROJECT_DIR AGENT_CHILD
LOG="${AGENT_PLATFORM_ROOT}/state/token-usage/fixed.jsonl"
pass=0
fail=0
ok() { if [ "$1" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL $3: got [$1] want [$2]"; fi; }
hook() { # <event> <session> <transcript> [prompt]
    printf '{"hook_event_name":"%s","session_id":"%s","transcript_path":"%s","cwd":"%s","prompt":"%s","source":"%s"}' \
        "$1" "$2" "$3" "${CWD:-/x/alpha}" "${4:-}" "${SOURCE:-}" | AGENT_TIER="${TIER:-normal}" python3 "${HOOK}"
}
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
hook UserPromptSubmit s-a "${T}/a.jsonl" 'Automatic session rollover <session-rollover phase=\"close\" reason=\"idle\">'
cat >> "${T}/a.jsonl" <<'EOF'
{"type":"user","message":{"content":"<session-rollover phase=\"close\">"}}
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

# 階層のタブ: その階層の `_README.md` の追加読みは起動の物に数え、 名前の一部だけ同じ file (revision.md) は数えない
mkdir -p "${T}/alpha/projects/P"
printf '# P\n\n## 起動時の追加読み\n\n- `plans/design.md` (= 今の形)\n\n## 関連\n\n- `docs/other.md`\n' > "${T}/alpha/projects/P/_README.md"
cat > "${T}/c.jsonl" <<'EOF'
{"type":"user","message":{"content":"Tab opened by the client for its tier"}}
{"type":"assistant","message":{"id":"d1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/projects/P/plans/design.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":2400,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"d2","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/docs/revision.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":10000,"output_tokens":0}}}
{"type":"assistant","message":{"id":"d3","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/docs/other.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":10000,"output_tokens":0}}}
EOF
# (= 作業の folder が階層の中へ動いていても、 agent の folder の名前は起動した folder の物)
CLAUDE_PROJECT_DIR="${T}/alpha" CWD="${T}/alpha/projects/P" TIER=projects/P hook Stop s-c "${T}/c.jsonl"
ok "$(field 4 kind answers used_weighted tier)" "tab-open 2 4000 projects/P" "階層の追加読みまでで切る"
ok "$(field 4 agent_dir context_tokens after_cut_context_tokens)" "alpha 10000 0" "agent の folder と、 切った後の増え"

# 起動の検査の 1 行・1 日 1 行・階層ごとの表
ok "$(AGENT_TIER=normal python3 "${SUMMARY}" --root /x/alpha)" \
   "fixed_cost: 直近 7 日 (重みつき) 起動 2 回・中央値 8k・計 15k / 入れ替え 1 回・中央値 2k・計 2k / 起こし 1 回・中央値 50k・計 50k / 締め 1 回・中央値 0k・計 0k | この階層: 起動 1 回・中央値 11k・計 11k / 入れ替え 1 回・中央値 2k・計 2k / 起こし 1 回・中央値 50k・計 50k / 締め 1 回・中央値 0k・計 0k" "1 行"
ok "$(python3 "${SUMMARY}" --daily | sed -n 2p)" \
   "$(date +%Y-%m-%d) 起動 2 回・中央値 8k・計 15k / 入れ替え 1 回・中央値 2k・計 2k / 起こし 1 回・中央値 50k・計 50k / 締め 1 回・中央値 0k・計 0k" "1 日 1 行"
ok "$(python3 "${SUMMARY}" --by-tier | grep '| projects/P |')" "alpha | projects/P | 1 回・中央値 4k・計 4k | 0 回 | 0 回 | 0 回" "階層ごとの表"

# 追加読みの節が「無し」と書いて skill の名前を挙げる階層: skill の名前は file の名前に数えない
# (= 名前を含む path の仕事の読み `claude-pwa-client.worktrees/...` は起動の物ではない)
mkdir -p "${T}/alpha/projects/P/subprojects/S"
printf '# S\n\n## 起動時の追加読み\n\n- 無し (= 手順は skill `claude-pwa-client` と `-iphone` が持つ)\n' > "${T}/alpha/projects/P/subprojects/S/_README.md"
cat > "${T}/e.jsonl" <<'EOF2'
{"type":"user","message":{"content":"<child-start>\ntier=projects/P/subprojects/S\n</child-start>\nやる事"}}
{"type":"assistant","message":{"id":"f1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/rules/always.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":800,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"f2","content":[{"type":"tool_use","name":"Bash","input":{"command":"cat /x/claude-pwa-client.worktrees/a/b.js"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":800,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"f3","content":[{"type":"tool_use","name":"Bash","input":{"command":"cat /x/claude-pwa-client.worktrees/a/c-iphone.js"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":800,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"f4","usage":{"input_tokens":0,"cache_creation_input_tokens":800,"cache_read_input_tokens":0,"output_tokens":0}}}
EOF2
CWD="${T}/alpha" TIER=projects/P/subprojects/S hook Stop s-e "${T}/e.jsonl"
ok "$(field 5 answers turn_answers)" "2 4" "skill の名前は追加読みに数えない"

# 起動の後に止まらず走り続けた分は別の欄 (= 切った所の context から turn の終わりまでの増え)。 子のタブの行には印
cat > "${T}/f.jsonl" <<'EOF3'
{"type":"user","message":{"content":"<child-start>\ntier=normal\n</child-start>\nやる事"}}
{"type":"assistant","message":{"id":"g1","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/alpha/rules/always.md"}}],"usage":{"input_tokens":0,"cache_creation_input_tokens":1000,"cache_read_input_tokens":0,"output_tokens":0}}}
{"type":"assistant","message":{"id":"g2","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":3000,"output_tokens":0}}}
{"type":"assistant","message":{"id":"g3","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":7500,"output_tokens":0}}}
EOF3
AGENT_CHILD=1 CWD="${T}/alpha" hook Stop s-f "${T}/f.jsonl"
ok "$(field 6 answers context_tokens after_cut_context_tokens status_check child)" "2 3000 4500 False True" "走り続けた分と子の印"

echo "fixed-cost: pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
