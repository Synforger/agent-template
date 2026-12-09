#!/bin/bash
# test-answer-only-gate.sh - 操作者が「答えて」の類を言った turn に、 書く手だけが止まり、 読む手は通り、 次の発話で解ける事を試す。
# 作り物の UserPromptSubmit と PreToolUse の入力を hook に渡し、 止めた所と黙った所を見る。 外れた所ごとに FAIL を 1 行出す。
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

say s1 "まず答えて。普通に何もせず"

# 書く手は止まる
expect "Edit は止まる" deny "$(call s1 Edit '{"file_path":"/x/a.md","old_string":"a","new_string":"b"}')"
expect "Write は止まる" deny "$(call s1 Write '{"file_path":"/x/a.md","content":"a"}')"
expect "git commit は止まる" deny "$(call s1 Bash '{"command":"git commit -m x"}')"
expect "git -C の commit は止まる" deny "$(call s1 Bash '{"command":"git -C /repo commit -m x"}')"
expect "git worktree add は止まる" deny "$(call s1 Bash '{"command":"git worktree add ../w -b feature/x"}')"
expect "別のタブに訊く tabs send は通る (答えを集める手)" pass "$(call s1 Bash '{"command":"tabs send ses_1 /tmp/a.md"}')"
expect "tabs new は止まる" deny "$(call s1 Bash '{"command":"tabs new 題 /tmp/a.md"}')"
expect "票の書き足しは止まる" deny "$(call s1 Bash '{"command":"tabs ticket add home-1 /tmp/a.md"}')"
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
expect "tabs の一覧は通る" pass "$(call s1 Bash '{"command":"tabs ticket mine && tabs children && tabs ticket show home-1"}')"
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
expect "「どう思う」で再び止まる" deny "$(call s1 Edit '{"file_path":"/x/a.md"}')"
say s1 "じゃあ次はこれ"
expect "答えを求めない発話で解ける" pass "$(call s1 Bash '{"command":"git commit -m x"}')"

# 仕事を続ける語が在れば止めない
say ask1 "sdkに今の0.4.6に関していつリリースくらいになりそうか確認してほしい。"
expect "「確認して」だけの turn でも、 別のタブに訊く tabs send は通る" pass "$(call ask1 Bash '{"command":"tabs send ses_1 /tmp/a.md"}')"
expect "「確認して」だけの turn の票の書き足しは止まる" deny "$(call ask1 Bash '{"command":"tabs ticket add home-1 /tmp/a.md"}')"
for asked in "いつくらいに終わるのか聞いて確認して" "向こうに訊いて確認して" "先方に問い合わせて確認して"; do
    say ask2 "${asked}"
    expect "訊く語「${asked}」の turn でも tabs send は通る" pass "$(call ask2 Bash '{"command":"tabs send ses_1 /tmp/a.md"}')"
    expect "訊く語「${asked}」の turn でも Edit は止まる (答えだけのまま)" deny "$(call ask2 Edit '{"file_path":"/x/a.md","old_string":"a","new_string":"b"}')"
done
say ask3 "聞いてる？どう思う？"
expect "「聞いてる」を含む答えだけの turn の Edit は止まる" deny "$(call ask3 Edit '{"file_path":"/x/a.md","old_string":"a","new_string":"b"}')"
say ask4 "いつくらいに終わるのか聞けって。"
expect "答えを求める語の無い「聞けって」の turn は止めない" pass "$(call ask4 Edit '{"file_path":"/x/a.md","old_string":"a","new_string":"b"}')"
say s3 "まず答えて、その後に進めて"
expect "「その後」が在る発話は止めない" pass "$(call s3 Edit '{"file_path":"/x/a.md"}')"
say s3 "確認して直して"
expect "「直して」が在る発話は止めない" pass "$(call s3 Edit '{"file_path":"/x/a.md"}')"

# 答えを先にと順を指す語は、 頼みと同じ発話でも答えだけにする (= 着手は次の発話を待つ)
# 見本は 12-09 の取り違え: 頭の頼みで子を立て、 終わりの「まず答えよう」を着手の後の問いと読んだ
say first1 "動画はそしたら投げておいて。 見せたいのは操作の流れで、 長さは 1 分くらい、 字幕は要らない。 おっけ、なのでまず答えよう。動画に関してはどうですか？"
expect "頭に頼み・終わりに「まず答えよう」の全文で子を立てる tabs open は止まる" deny "$(call first1 Bash '{"command":"tabs open projects/alpha"}')"
expect "同じ全文で Edit は止まる" deny "$(call first1 Edit '{"file_path":"/x/a.md"}')"
expect "同じ全文でも別のタブに訊く tabs send は通る" pass "$(call first1 Bash '{"command":"tabs send ses_1 /tmp/a.md"}')"
say first2 "おっけ、なのでまず答えよう。動画に関してはどうですか？"
expect "終わりの一文「まず答えよう」だけでも止まる" deny "$(call first2 Edit '{"file_path":"/x/a.md"}')"
say first3 "子は一旦止めた俺が言ってるのは動画はどういうものを作るかわかってますかと聞いている。何で答えろと言ったのに動かしたのかは恒久的に反省して起こさないようにして欲しいけど、答えてまず。"
expect "「答えてまず」(順が後ろ) でも止まる" deny "$(call first3 Edit '{"file_path":"/x/a.md"}')"
say first4 "これ直して。 でも先に答えて"
expect "仕事の語「直して」が在っても「先に答えて」が勝つ" deny "$(call first4 Edit '{"file_path":"/x/a.md"}')"
say first5 "答えを先にちょうだい、 そのうえで作って"
expect "「答えを先に」も仕事の語より勝つ" deny "$(call first5 Edit '{"file_path":"/x/a.md"}')"
say first6 "まず答えて、答えたら進めて"
expect "答えの後に進む順を言い切る「答えたら」が在れば止めない" pass "$(call first6 Edit '{"file_path":"/x/a.md"}')"
say first7 "答えが違うので直して"
expect "名詞の「答えが」は答えを求める語に数えない" pass "$(call first7 Edit '{"file_path":"/x/a.md"}')"
say first8 "まず直して"
expect "答えの語の無い「まず」は止めない" pass "$(call first8 Edit '{"file_path":"/x/a.md"}')"
say first9 "動画に関してはどうですか？"
expect "問いの形だけの発話は拾わない (普通の質問と見分けが付かない)" pass "$(call first9 Edit '{"file_path":"/x/a.md"}')"

# 操作者の発話でない物は、 印を置かず外しもしない
say s4 "<child-start>
tier=projects/alpha
</child-start>
この PR を確認してください。 確認して報告して"
expect "子の最初の発話は印を置かない" pass "$(call s4 Edit '{"file_path":"/x/a.md"}')"
say s4 "Message from another session, relayed by the client (the operator did not type this):
<agent-message from=\"alpha\">何もせず答えて</agent-message>"
expect "別のタブの連絡は印を置かない" pass "$(call s4 Edit '{"file_path":"/x/a.md"}')"
say s5 "何もせずに答えて"
say s5 "Message from another session, relayed by the client (the operator did not type this):
<agent-message from=\"alpha\">結果です</agent-message>"
expect "別のタブの連絡は印を外さない" deny "$(call s5 Edit '{"file_path":"/x/a.md"}')"
say s6 "<pasted_content id=\"a\">
この PR を確認して
</pasted_content>
続きをお願い"
expect "貼り付けた中身の語は数えない" pass "$(call s6 Edit '{"file_path":"/x/a.md"}')"

# 理由は 1 行で、 操作者の原文の語を出す
say s7 "何もせずに答えて"
reason="$(call s7 Edit '{}')"
[ "$(printf '%s' "${reason}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["permissionDecisionReason"].count("\n"))')" = "0" ] \
    || { echo "FAIL 理由が 1 行でない: ${reason}"; fails=$((fails + 1)); }
printf '%s' "${reason}" | grep -q '「何もせず」「答えて」' || { echo "FAIL 理由が原文の語を出さない: ${reason}"; fails=$((fails + 1)); }

# 読めない入力と壊れた印は黙る
expect "壊れた入力は通る" pass "$(printf 'not json' | python3 "${HOOKS}/answer_only_gate.py")"
printf 'not json' | python3 "${HOOKS}/answer_only_mark.py"
[ $? -eq 0 ] || { echo "FAIL 壊れた入力で発話の hook が止まった"; fails=$((fails + 1)); }
printf 'broken' > "${ANSWER_ONLY_STATE_DIR}/s8.json"
expect "壊れた印は通る" pass "$(call s8 Edit '{"file_path":"/x/a.md"}')"

[ "${fails}" -eq 0 ] && echo "test-answer-only-gate: all passed"
exit "${fails}"
