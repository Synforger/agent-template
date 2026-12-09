#!/usr/bin/env python3
"""操作者が「答えて」の類を言った turn に、 書く手を止める判定の部品。 file にも状態にも触らない。

呼ぶのは `hooks/answer_only_mark.py` (発話の判定) と `hooks/answer_only_gate.py` (道具の判定)。
発話が答えだけを求めるのは、 次のどちらかの時。
- 操作者が打った文に、 答えを先にと順を指す語 (`ANSWER_FIRST`: まず答えよう・答えてまず・先に答えて の類) が在り、
  答えの後に進む順を言い切る語 (`THEN_WORDS`: その後・答えたら・答えてから の類) が無い。 仕事を続ける語が同じ文に在っても答えだけにする
- 操作者が打った文に、 `ANSWER_WORDS` の語 (何もせず・答えて・答えよう・どう思う・確認して・保留 の類) が在り、
  仕事を続ける語 (`WORK_WORDS`: 進めて・やって・その後 の類) が無い
「どうですか」「わかってますか」の類の問いの形は、 普通の質問と見分けが付かないので拾わない。
別のタブの連絡・client の封筒 (1 行目の次か先頭が `<` で始まる物)・貼り付けた中身は、 操作者の言葉に数えない。
書く手は、 file を書く道具・読み書きの Bash (削除・移動・コピー・リダイレクト・sed -i・git の書き込み・tabs と gh の書き込み)。
読む Bash (ls・cat・grep・git の log と status と diff・tabs の一覧)・別のタブに訊く `tabs send`・読む道具は止めない。 script の中の書き込みは見えないので通す。
`hooks/startup_reads.py` の「書く手」は起動の区切りを決める狭い定義で、 ここでは止める側の広い定義を別に持つ。
試験は tests/test-answer-only-gate.sh。
"""

from __future__ import annotations

import re
from pathlib import Path

from shell_segments import segments, without_text

# 「答え」の語幹は 1 つの形で拾う (= 語を 1 つずつ足さない)。 「答えが」「答えた」の類の名詞と過去は拾わない
ANSWER_STEM = "答え(?:て|ろ|よう|から|だけ|るだけ)"
ANSWER_WORDS = re.compile(f"{ANSWER_STEM}|何もせず|何もしないで|どう思う|確認して|保留|声をかけるまで待|待って")
# 答えを先にと順を指す語。 仕事を続ける語より勝つ (= 頼みと同じ発話でも答えだけにし、 着手は次の発話を待つ)
ANSWER_FIRST = re.compile(f"(?:まず|先に)は?{ANSWER_STEM}|答え(?:て|ろ)?まず|答えを先に")
# 答えの後に進む順を、 操作者が同じ文で言い切る語。 在れば順を指す語が在っても答えだけにしない
THEN_WORDS = re.compile("その後|そのあと|それから|答えたら|答えてから")
# 「聞いて」の類は入れない: 別のタブに訊く `tabs send` は答えだけの turn でも通るので要らず、 入れると
# 「聞いてる？どう思う？」の類の発話で答えだけの turn が書ける turn に変わる
WORK_WORDS = re.compile("進めて|やって|その後|直して|実装して|書いて|作って|コミット|送って|立てて|入れて|足して|消して|変えて")
PASTED_BLOCK = re.compile(r"<pasted_content[^>\n]*>.*?</pasted_content>", re.DOTALL)
PASTED_TAG = re.compile(r"</?pasted_content[^>\n]*>\n?")

WRITING_TOOLS = frozenset({
    "Edit", "Write", "NotebookEdit", "CronCreate", "CronDelete", "RemoteTrigger",
    "SendToProject", "SendToProjectContext", "EnterWorktree", "ExitWorktree",
})
WRAPPERS = frozenset({"env", "command", "exec", "nohup", "time", "sudo", "xargs", "timeout", "nice", "builtin"})
SHELL_WRITERS = frozenset({"rm", "mv", "cp", "mkdir", "rmdir", "touch", "tee", "ln", "chmod", "chown", "install",
                           "truncate", "unlink", "rsync"})
IN_PLACE_EDITORS = frozenset({"sed", "perl"})
GIT_WRITES = frozenset({"add", "commit", "push", "pull", "merge", "rebase", "checkout", "switch", "restore", "reset",
                        "stash", "cherry-pick", "revert", "clean", "rm", "mv", "apply", "am"})
GIT_WORKTREE_WRITES = frozenset({"add", "remove", "move", "prune", "lock", "unlock", "repair"})
GIT_OPTIONS_WITH_VALUE = frozenset({"-C", "-c", "--git-dir", "--work-tree", "--namespace"})
# `tabs send` は入れない: 別のタブに訊くのは答えを集める手で、 file も状態も変えないため。 頼みを残す票の書き込みは止める
TABS_WRITES = frozenset({"new", "close", "rename", "sleep", "rollover", "report", "open"})
TABS_TICKET_WRITES = frozenset({"new", "add", "ask", "withdraw", "close", "pass"})
GH_WRITES = {
    "pr": frozenset({"create", "merge", "close", "edit", "comment", "review", "ready", "reopen"}),
    "issue": frozenset({"create", "comment", "edit", "close", "reopen"}),
    "release": frozenset({"create", "edit", "delete"}),
}
ASSIGNMENT = re.compile(r"[A-Za-z_]\w*=")
REDIRECTION = re.compile(r"(?:\d*|&)>>?(.*)\Z", re.DOTALL)


def operator_text(prompt: str) -> str:
    """操作者が打った文。 別のタブの連絡と client の封筒と貼り付けた中身を除き、 無ければ空。"""
    text = PASTED_TAG.sub("", prompt).lstrip()
    lines = text.split("\n", 2)
    if text.startswith("<") or (len(lines) > 1 and lines[1].startswith("<")):
        return ""
    return PASTED_BLOCK.sub("", prompt).strip()


def answer_only_words(prompt: str) -> list[str]:
    """答えだけを求める発話なら、 発話に在った語を、 原文のまま出た順に重ねず返す。 そうでなければ空。"""
    text = operator_text(prompt)
    if not text:
        return []
    first = ANSWER_FIRST.findall(text)
    if first and not THEN_WORDS.search(text):
        return list(dict.fromkeys(first + ANSWER_WORDS.findall(text)))
    if WORK_WORDS.search(text):
        return []
    return list(dict.fromkeys(ANSWER_WORDS.findall(text)))


def _unwrapped(words: list[str]) -> list[str]:
    """先頭の変数の代入と包みの命令 (env・timeout・xargs など) と、 その旗を外した語の並び。"""
    rest = list(words)
    while rest:
        if ASSIGNMENT.match(rest[0]):
            rest.pop(0)
        elif Path(rest[0]).name in WRAPPERS:
            rest.pop(0)
            while rest and (rest[0].startswith("-") or ASSIGNMENT.match(rest[0]) or rest[0].isdigit()):
                rest.pop(0)
        else:
            break
    return rest


def _git_arguments(words: list[str]) -> list[str]:
    """`git` の後ろから、 全体の旗 (-C <path>・-c <key=value>・--no-pager) を外した語の並び。"""
    rest = words[1:]
    while rest and rest[0].startswith("-"):
        rest = rest[2:] if rest[0] in GIT_OPTIONS_WITH_VALUE else rest[1:]
    return rest


def _redirects_to_file(words: list[str]) -> bool:
    """段のどこかが file への向け先 (`>f`・`>> f`・`&>f`) か。 `2>&1` と `/dev/null` は除く。"""
    for index, word in enumerate(words):
        found = REDIRECTION.match(word)
        if found is None or found.group(1).startswith("&"):
            continue
        target = found.group(1) or (words[index + 1] if index + 1 < len(words) else "")
        if target and target != "/dev/null":
            return True
    return False


def _writes(words: list[str]) -> bool:
    """区切りで割った 1 命令が書く手か。"""
    command = _unwrapped(words)
    if not command:
        return False
    program, arguments = Path(command[0]).name, command[1:]
    if program in SHELL_WRITERS:
        return True
    if program in IN_PLACE_EDITORS:
        return any(word == "--in-place" or (word.startswith("-") and not word.startswith("--") and "i" in word)
                   for word in arguments)
    if program == "git":
        sub = _git_arguments(command)
        return bool(sub) and (sub[0] in GIT_WRITES or (sub[0] == "worktree" and sub[1:2] != [] and sub[1] in GIT_WORKTREE_WRITES))
    if program == "tabs":
        sub = [word for word in arguments if not word.startswith("-")]
        return bool(sub) and (sub[0] in TABS_WRITES or (sub[0] == "ticket" and sub[1:2] != [] and sub[1] in TABS_TICKET_WRITES))
    if program == "gh":
        return len(arguments) > 1 and arguments[1] in GH_WRITES.get(arguments[0], frozenset())
    return False


def is_writing_call(tool_name: str, tool_input: dict) -> bool:
    """道具の呼び出しが書く手か。 書く手は file を書く道具と書く Bash。 割れない命令は読む手として通す。"""
    if tool_name in WRITING_TOOLS:
        return True
    if tool_name != "Bash":
        return False
    command = str(tool_input.get("command") or "")
    return any(_writes(words) or _redirects_to_file(words) for words in segments(without_text(command)))


def refusal(words: list[str]) -> str:
    """止める理由の 1 行。 操作者の原文の語を出し、 読む手は通る事と解き方を言う。"""
    quoted = "」「".join(words)
    return (f"操作者の発話「{quoted}」の turn なので、 書く手 (Edit・Write・書く Bash・票) を止めています。"
            " 読む手と、 別のタブに訊く tabs send は通ります。 次の操作者の発話で解けます。")
