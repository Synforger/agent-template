#!/usr/bin/env python3
"""操作者が問うた turn と手を止めろと言った turn に、 書く手を止める判定の部品。 file にも状態にも触らない。

呼ぶのは `hooks/answer_only_mark.py` (発話の判定) と `hooks/answer_only_gate.py` (道具の判定)。
発話が答えだけを求めるのは、 操作者が打った文に次のどちらかが 1 つでも在る時 (`STOP_SIGNS`)。 同じ文に頼み (進めて・入れて の類) が在っても答えだけにする。
- 疑問形の記号 (`？` か `?`)。 URL の中の `?` は数えないが、 URL の末尾に付いた `?` は数える
- 手を止めると言い切る語 (何もせず・何もしないで・保留・待って・声をかけるまで待)。 操作者自身が待っている形と順を言う形 (待ってます・待ってる・待っています・待ってた・待ってん・待ってから) は止める語にしない、 答えを先にと順を指す語 (まず答え・まずは答え・先に答え・答えてまず・答えを先に の類)
どちらも無ければ、 「答えて」「どう思う」「確認して」の類が在っても、 記号の無い問いの形でも、 答えだけにしない。
別のタブの連絡・client の封筒 (1 行目の次か先頭が `<` で始まる物)・貼り付けた中身は、 操作者の言葉に数えない。
書く手は、 file を書く道具・読み書きの Bash (削除・移動・コピー・リダイレクト・sed -i・git の書き込み・tabs と gh の書き込み)。
読む Bash (ls・cat・grep・git の log と status と diff・tabs の一覧)・別のタブに訊く `tabs send`・読む道具は止めない。 script の中の書き込みは見えないので通す。
`tabs send` の本文は file を書かずに標準入力から渡す (`tabs send <宛先> /dev/stdin <<'EOF'`)。 本文の file を書く手は止めるので、 止める理由の文がこの形を名指す。
`hooks/startup_reads.py` の「書く手」は起動の区切りを決める狭い定義で、 ここでは止める側の広い定義を別に持つ。
試験は tests/test-answer-only-gate.sh。
"""

from __future__ import annotations

import re
from pathlib import Path

from shell_segments import segments, without_text

STOP_SIGNS = re.compile("[?？]|何もせず|何もしないで|保留|待って(?![まるいたかん])|声をかけるまで待|(?:まず|先に)は?答え|答え(?:て|ろ)?まず|答えを(?:まず|先に)")
# URL の中の ? はクエリで問いではないので、 判定の前に URL を落とす。 末尾の ? はクエリでないので残し、 空白なしで続く日本語は URL に含めない
URL = re.compile(r"https?://[!-~]*(?<!\?)")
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
# `tabs send` は入れない: 別のタブに訊くのは答えを集める手で、 file も状態も変えないため。 頼みを残す Deck の書き込みは止める
TABS_WRITES = frozenset({"new", "close", "rename", "sleep", "rollover", "report", "open"})
TABS_DECK_WRITES = frozenset({"add", "set", "start", "done", "wait", "todo", "someday", "cancel", "ask", "answer", "actual",
                              "link", "unlink", "label", "unlabel", "reorder"})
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
    """答えだけを求める発話なら、 当たった記号と語を、 原文のまま出た順に重ねず返す。 そうでなければ空。"""
    return list(dict.fromkeys(STOP_SIGNS.findall(URL.sub(" ", operator_text(prompt)))))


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
        return bool(sub) and (sub[0] in TABS_WRITES or (sub[0] == "deck" and sub[1:2] != [] and sub[1] in TABS_DECK_WRITES))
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
    """止める理由の 1 行。 当たった記号と語を原文のまま出し、 読む手は通る事と解き方を言う。"""
    quoted = "」「".join(words)
    return (f"操作者の発話に「{quoted}」が在る turn なので、 書く手 (Edit・Write・書く Bash・Deck の書き込み) を止めています。"
            " 読む手と、 別のタブに訊く tabs send は通ります。 送る本文は file に書かず、"
            " `tabs send <宛先> /dev/stdin <<'EOF'` の後ろに書いて渡します。 この turn の終わりで解けます。")
