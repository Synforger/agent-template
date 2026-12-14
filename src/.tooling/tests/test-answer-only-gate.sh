#!/bin/bash
# test-answer-only-gate.sh - 操作者が問うた turn と手を止めろと言った turn に、 書く手だけが止まり、 読む手は通り、 turn の終わりと次の発話で解ける事を試す。
# 作り物の UserPromptSubmit と Stop と PreToolUse の入力を hook に渡し、 止めた所と黙った所を見る。 外れた所ごとに FAIL を 1 行出す。
set -u
HOOKS="$(cd "$(dirname "$0")/.." && pwd)/hooks"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
export ANSWER_ONLY_STATE_DIR="${WORK}/state"
fails=0

# say <session> <prompt>: 発話の hook に 1 発話を渡す
say() {
    python3 - "$1" "$2" <<'PY' | python3 "${HOOKS}/answer_only_mark.py"
import json, sys
print(json.dumps({"hook_event_name": "UserPromptSubmit", "session_id": sys.argv[1], "prompt": sys.argv[2]}))
PY
}

# stop <session>: turn の終わりを hook に渡す
stop() {
    printf '{"hook_event_name":"Stop","session_id":"%s","stop_hook_active":false}' "$1" | python3 "${HOOKS}/answer_only_mark.py"
}

# call <session> <tool> <tool_input json>: 道具の hook に 1 回の呼び出しを渡し、 出力を返す
call() {
    printf '{"hook_event_name":"PreToolUse","session_id":"%s","tool_name":"%s","tool_input":%s}' "$1" "$2" "$3" | python3 "${HOOKS}/answer_only_gate.py"
}

# expect <case> <deny|pass> <output>
expect() {
    local said="pass"
    printf '%s' "$3" | grep -q '"permissionDecision": "deny"' && said="deny"
    [ "${said}" = "$2" ] || { echo "FAIL $1: want=$2 got=${said} out=$3"; fails=$((fails + 1)); }
}

# judged <deny|pass> <prompt>: 1 発話を渡し、 続く Edit が止まるかを見る
judged() {
    say judged "$2"
    expect "発話「$2」" "$1" "$(call judged Edit '{"file_path":"/x/a.md"}')"
}

say s1 "まず答えて。普通に何もせず"

# 書く手は止まる
expect "Edit は止まる" deny "$(call s1 Edit '{"file_path":"/x/a.md","old_string":"a","new_string":"b"}')"
expect "Write は止まる" deny "$(call s1 Write '{"file_path":"/x/a.md","content":"a"}')"
expect "git commit は止まる" deny "$(call s1 Bash '{"command":"git commit -m x"}')"
expect "git -C の commit は止まる" deny "$(call s1 Bash '{"command":"git -C /repo commit -m x"}')"
expect "git worktree add は止まる" deny "$(call s1 Bash '{"command":"git worktree add ../w -b feature/x"}')"
expect "別のタブに訊く tabs send は通る (答えを集める手)" pass "$(call s1 Bash '{"command":"tabs send ses_1 /tmp/a.md"}')"
expect "本文を標準入力で渡す tabs send は通る (heredoc の中の > も書く手でない)" pass "$(call s1 Bash '{"command":"tabs send ses_1 /dev/stdin <<'"'"'EOF'"'"'\n本文 > で書く\nEOF"}')"
expect "本文の file を書いてから送る形は止まる" deny "$(call s1 Bash '{"command":"cat > /tmp/b.md <<'"'"'EOF'"'"'\nx\nEOF\ntabs send ses_1 /tmp/b.md"}')"
expect "tabs new は止まる" deny "$(call s1 Bash '{"command":"tabs new 題 /tmp/a.md"}')"
expect "Deck の書き込みは止まる" deny "$(call s1 Bash '{"command":"tabs deck set 1 --description x"}')"
expect "file へのリダイレクトは止まる" deny "$(call s1 Bash '{"command":"echo hi > out.txt"}')"
expect "追記は止まる" deny "$(call s1 Bash '{"command":"echo hi >> out.txt"}')"
expect "rm は止まる" deny "$(call s1 Bash '{"command":"cd /x && rm -f a.txt"}')"
expect "sed -i は止まる" deny "$(call s1 Bash '{"command":"sed -i s/a/b/ f.txt"}')"
expect "env の包みの中の mv は止まる" deny "$(call s1 Bash '{"command":"FOO=1 env mv a b"}')"
expect "gh pr create は止まる" deny "$(call s1 Bash '{"command":"gh pr create --title x"}')"
expect "パイプの後ろの tee は止まる" deny "$(call s1 Bash '{"command":"ls | tee list.txt"}')"

# 読む手は通る
expect "Read は通る" pass "$(call s1 Read '{"file_path":"/x/a.md"}')"
expect "Grep は通る" pass "$(call s1 Grep '{"pattern":"a"}')"
expect "Glob は通る" pass "$(call s1 Glob '{"pattern":"*.md"}')"
expect "ls は通る" pass "$(call s1 Bash '{"command":"ls -la /x"}')"
expect "grep のパイプは通る" pass "$(call s1 Bash '{"command":"cat a.txt | grep b | wc -l"}')"
expect "git log と status と diff は通る" pass "$(call s1 Bash '{"command":"git -C /repo log -1 && git status --short && git diff"}')"
expect "git fetch は通る" pass "$(call s1 Bash '{"command":"git fetch origin"}')"
expect "tabs の一覧は通る" pass "$(call s1 Bash '{"command":"tabs deck mine && tabs children && tabs deck show 1"}')"
expect "/dev/null と 2>&1 は書く手でない" pass "$(call s1 Bash '{"command":"grep x f 2>/dev/null; ls >/dev/null 2>&1"}')"
expect "引用の中の > と rm は書く手でない" pass "$(call s1 Bash '{"command":"grep \"a > b; rm x\" f.txt"}')"
expect "注釈の中の rm は書く手でない" pass "$(call s1 Bash '{"command":"ls # rm -rf /"}')"
expect "gh pr view は通る" pass "$(call s1 Bash '{"command":"gh pr view 12"}')"
expect "割れない命令は通る" pass "$(call s1 Bash '{"command":"echo \"unterminated"}')"

# 印の無い session は止まらない
expect "別の session は止まらない" pass "$(call s2 Edit '{"file_path":"/x/a.md"}')"

# 次の発話で解ける
say s1 "ありがとう。その場合は直して進めて"
expect "次の発話の後は Edit が通る" pass "$(call s1 Edit '{"file_path":"/x/a.md"}')"
say s1 "どう思う？"
expect "問いの発話で再び止まる" deny "$(call s1 Edit '{"file_path":"/x/a.md"}')"
say s1 "じゃあ次はこれ"
expect "問いでも止める語でもない発話で解ける" pass "$(call s1 Bash '{"command":"git commit -m x"}')"

# turn の終わりで解け、 その後に別のタブの連絡で開いた turn は止めない
say s9 "なんでか答えて？"
expect "印の turn の中の Edit は止まる" deny "$(call s9 Edit '{"file_path":"/x/a.md"}')"
stop s9
expect "turn の終わりの後の Edit は通る" pass "$(call s9 Edit '{"file_path":"/x/a.md"}')"
say s9 "Message from another session, relayed by the client (the operator did not type this):
<agent-message from=\"alpha\">これを入れてください</agent-message>"
expect "印の turn が閉じた後に別のタブの連絡で開いた turn の Edit は通る" pass "$(call s9 Edit '{"file_path":"/x/a.md"}')"
stop s10
expect "印の無い session の turn の終わりは何もしない" pass "$(call s10 Edit '{"file_path":"/x/a.md"}')"

# 疑問形の記号が 1 つでも在れば、 頼みの語が同じ文に在っても止める
judged deny "普通にそれら入れて計り直したほうがいいんじゃない？？？いつまでに終わる？？何を入れる？"
judged deny "並列化はもう入れてるのか確認したかっただけ?"
judged deny "動画に関してはどうですか？"
judged deny "聞いてる？どう思う？"
judged deny "これ直して進めて、 できる?"
say first1 "動画はそしたら投げておいて。 見せたいのは操作の流れで、 長さは 1 分くらい、 字幕は要らない。 おっけ、なのでまず答えよう。動画に関してはどうですか？"
expect "頭に頼み・終わりに問いの全文で子を立てる tabs open は止まる" deny "$(call first1 Bash '{"command":"tabs open tiers/alpha"}')"
expect "同じ全文で Edit は止まる" deny "$(call first1 Edit '{"file_path":"/x/a.md"}')"
expect "同じ全文でも別のタブに訊く tabs send は通る" pass "$(call first1 Bash '{"command":"tabs send ses_1 /tmp/a.md"}')"

# URL の中の ? は問いに数えない。 URL の外と末尾の ? は数える
judged pass "https://example.com/a?b=1 を開いて入れて"
judged pass "http://example.com/s?q=a&r=?b を入れて"
judged deny "https://example.com/a?b=1 は開ける？"
judged deny "https://example.com/aは開ける?"
judged deny "これ見た https://example.com/a?"

# 手を止めると言い切る語は、 記号が無くても止める。 頼みの語や「その後」が同じ文に在っても止める
judged deny "保留で"
judged deny "答えてまず。その上で入れて"
judged deny "答えを先に、それから直して"
judged deny "まずは答えて"
judged deny "まず答えて、それから入れて"
judged deny "まず答えて、その後に進めて"
judged deny "まず答えて、答えたら進めて"
judged deny "これ直して。 でも先に答えて"
judged deny "何もせずに見てて"
judged deny "まだ何もしないで"
judged deny "ちょっと待って、 それは消して"
judged deny "待って"
judged deny "そこで待ってて"
# 操作者自身が待っている形と、 順を言う「待ってから」は止める語にしない
judged pass "完成待ってます。進めておいて棚卸しとかも含めてね。すべて。"
judged pass "返事待ってる、 先に進めて"
judged pass "ずっと待っています。 入れて"
judged pass "CI を待ってから merge して"
judged pass "昨日まで待ってたやつ、 直して"
judged pass "お前の仕事前タブ全ての人が待ってんだよ"
judged deny "声をかけるまで待機で"

# 「答えて」「どう思う」「確認して」の類は、 語だけでは止めない。 記号の無い問いも拾わない
judged pass "やったよちょっとデータも含めて確認して録画とかも止めておいた。"
judged pass "早くなんでか答えて"
judged pass "sdkに今の0.4.6に関していつリリースくらいになりそうか確認してほしい。"
judged pass "これはどう思う"
judged pass "確認して直して"
judged deny "何で答えろと言ったのに動かしたのか反省して欲しいけど、答えてまず。"
judged deny "答えを先にちょうだい、 そのうえで作って"
judged pass "いつくらいに終わるのか聞けって。"
judged pass "答えが違うので直して"
judged pass "まず直して"

# 操作者の発話でない物は、 印を置かず外しもしない
say s4 "<child-start>
tier=tiers/alpha
</child-start>
この PR は保留にできる？ 確認して報告して"
expect "子の最初の発話は印を置かない" pass "$(call s4 Edit '{"file_path":"/x/a.md"}')"
say s4 "Message from another session, relayed by the client (the operator did not type this):
<agent-message from=\"alpha\">何もせず答えて</agent-message>"
expect "別のタブの連絡は印を置かない" pass "$(call s4 Edit '{"file_path":"/x/a.md"}')"
say s5 "何もせずに答えて"
say s5 "Message from another session, relayed by the client (the operator did not type this):
<agent-message from=\"alpha\">結果です</agent-message>"
expect "別のタブの連絡は印を外さない" deny "$(call s5 Edit '{"file_path":"/x/a.md"}')"
say s6 "<pasted_content id=\"a\">
この PR は保留にできる？
</pasted_content>
続きをお願い"
expect "貼り付けた中身の記号と語は数えない" pass "$(call s6 Edit '{"file_path":"/x/a.md"}')"

# 理由は 1 行で、 当たった記号と語を原文のまま出た順に出す
say s7 "何もせずに答えて？？"
reason="$(call s7 Edit '{}')"
[ "$(printf '%s' "${reason}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["permissionDecisionReason"].count("\n"))')" = "0" ] \
    || { echo "FAIL 理由が 1 行でない: ${reason}"; fails=$((fails + 1)); }
printf '%s' "${reason}" | grep -q '「何もせず」「？」' || { echo "FAIL 理由が原文の語を出さない: ${reason}"; fails=$((fails + 1)); }
printf '%s' "${reason}" | grep -q 'tabs send <宛先> /dev/stdin' || { echo "FAIL 理由が本文の渡し方を出さない: ${reason}"; fails=$((fails + 1)); }

# 読めない入力と壊れた印は黙る
expect "壊れた入力は通る" pass "$(printf 'not json' | python3 "${HOOKS}/answer_only_gate.py")"
printf 'not json' | python3 "${HOOKS}/answer_only_mark.py"
[ $? -eq 0 ] || { echo "FAIL 壊れた入力で発話の hook が止まった"; fails=$((fails + 1)); }
printf 'broken' > "${ANSWER_ONLY_STATE_DIR}/s8.json"
expect "壊れた印は通る" pass "$(call s8 Edit '{"file_path":"/x/a.md"}')"

[ "${fails}" -eq 0 ] && echo "test-answer-only-gate: all passed"
exit "${fails}"
