"""名前で process を当てる Bash の命令を見分ける判定 (= file・状態・外の命令に触らない)。

呼ぶのは `hooks/process_name_gate.py`。 命令は `lib/shell_segments.py` で段に割り、 `$(…)`・バッククォート・`<(…)`・`sh -c '…'`・`eval` の中も同じに読む。
止める形は 2 つ。 `pkill`・`killall` は引数によらず全部。 名前で pid を拾う元 (= `pgrep`、 と `ps` の出力を `grep`・`awk` で絞る形) は、
同じ命令の中で出力が `kill` に流れる形 (`kill $(pgrep …)`・`ps … | grep … | xargs kill`・`for p in $(pgrep …); do kill $p; done` の類) だけ。
引用符の中の語、 pid の数・pid の file・port から引いた pid の `kill`、 読むだけの `pgrep` や `ps` (`ps -o pgid= -p <pid>` の様に名前で絞らない物も) は通す。
読めない命令 (= 引用符が閉じない形など) は、 読めた範囲だけで判定する。 試験 = tests/test-process-name-gate.sh
"""
import os
import re

from shell_segments import pipelines, without_text

#: 引数によらず止める、 名前で当てる命令
BY_NAME = frozenset({"pkill", "killall"})
FLOW_FORM = "pgrep や ps の出力を kill へ流す形"
KILL = "kill"
PGREP = "pgrep"
PS = "ps"
#: `ps` の出力から名前で pid を拾う絞り
NAME_FILTERS = frozenset({"grep", "egrep", "fgrep", "awk"})
MAX_DEPTH = 8
SUBSTITUTION_MARK = "\x01"
MARKER = re.compile(f"{SUBSTITUTION_MARK}(\\d+){SUBSTITUTION_MARK}")
ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
#: 命令の頭に付いて、 次の語を走らせる包み
WRAPPERS = frozenset({"sudo", "doas", "command", "builtin", "env", "nohup", "time", "exec", "setsid", "nice", "timeout"})
#: 包みの旗のうち、 次の語を値に取る物
WRAPPER_VALUE_FLAGS = {
    "sudo": {"-u", "-g", "-h", "-p", "-C", "-D", "-R", "-T", "-U"},
    "doas": {"-u", "-C"},
    "env": {"-u", "-S", "-C"},
    "exec": {"-a"},
    "nice": {"-n"},
    "timeout": {"-s", "-k"},
}
#: 段の頭で読み飛ばす shell の語 (= 次の語が走る命令)
SKIPPED_HEADS = frozenset({"if", "elif", "then", "else", "do", "!", "while", "until"})
LOOP_HEADS = frozenset({"while", "until"})
SHELLS = frozenset({"sh", "bash", "zsh", "dash", "ksh"})
XARGS_VALUE_FLAGS = frozenset({"-I", "-L", "-n", "-P", "-s", "-d", "-E", "-a", "-J", "-R", "-S"})


def judge(text: str, depth: int = 0) -> str | None:
    """命令の文字列が止める形なら、 その名前 (`pkill` など) か `FLOW_FORM` を返す (= 通す時は None)。"""
    if depth > MAX_DEPTH:
        return None
    outer, bodies = extract_substitutions(without_text(text))
    return _judge_script(outer, bodies, depth)


def extract_substitutions(text: str) -> tuple[str, list[str]]:
    """`$(…)`・バッククォート・`<(…)`・`>(…)` の中身を取り出し、 外の命令には印 (番号を印の字で挟む) を残す。

    引用符 (') の中は見ない。 入れ子の中身は、 外より前の番号で取り出す。
    """
    bodies: list[str] = []

    def scan(start: int, close: str) -> tuple[str, int]:
        out: list[str] = []
        quote = ""
        i = start
        while i < len(text):
            char = text[i]
            if char == "\\" and quote != "'":
                out.append(text[i:i + 2])
                i += 2
                continue
            if quote == "'":
                quote = "" if char == "'" else quote
                out.append(char)
                i += 1
                continue
            if (close == "`" and char == "`") or (close == ")" and char == ")" and not quote):
                return "".join(out), i + 1
            opener = _opener_length(text, i, quote)
            if opener:
                body, i = scan(i + opener, "`" if char == "`" else ")")
                bodies.append(body)
                out.append(f"{SUBSTITUTION_MARK}{len(bodies) - 1}{SUBSTITUTION_MARK}")
                continue
            if char == '"':
                quote = "" if quote == '"' else '"'
            elif char == "'" and not quote:
                quote = "'"
            out.append(char)
            i += 1
        return "".join(out), i

    outer, _ = scan(0, "")
    return outer, bodies


def _opener_length(text: str, i: int, quote: str) -> int:
    """`i` が置き換えの始まりなら、 その字数 (= 違えば 0)。"""
    if text[i] == "`":
        return 1
    if text.startswith("$(", i) and not text.startswith("$((", i):
        return 2
    if not quote and text[i] in "<>" and text.startswith("(", i + 1):
        return 2
    return 0


def resolve(words: list[str]) -> tuple[str, list[str], bool]:
    """段の字句から、 走る命令の名前と引数と、 `while`・`until` の続きか (= 走らせない時は名前が空)。

    代入・shell の語・包み (`sudo`・`env`・`command` ほか) を読み飛ばし、 絶対 path は名前だけにする。
    """
    looped = False
    i = 0
    while i < len(words):
        word = words[i].lstrip("({")
        if not word or ASSIGNMENT.match(word) or word in SKIPPED_HEADS:
            looped = looped or word in LOOP_HEADS
            i += 1
            continue
        name = os.path.basename(word)
        if name not in WRAPPERS:
            return name, words[i + 1:], looped
        i = _after_wrapper(name, words, i + 1)
        if i < 0:
            return "", [], looped
    return "", [], looped


def _after_wrapper(name: str, words: list[str], start: int) -> int:
    """包みの旗と値を読み飛ばした次の語の位置 (= `command -v` の様に走らせない時は -1)。"""
    i = start
    while i < len(words) and words[i].startswith("-") and words[i] != "-":
        flag = words[i]
        if name == "command" and flag in ("-v", "-V"):
            return -1
        if flag == "--":
            i += 1
            break
        i += 2 if flag in WRAPPER_VALUE_FLAGS.get(name, ()) else 1
    return i + 1 if name == "timeout" else i


def inner_script(name: str, args: list[str]) -> str:
    """`sh -c '…'`・`eval …` が走らせる文字列 (= 無ければ空)。"""
    if name == "eval":
        return " ".join(args)
    if name in SHELLS:
        for position, arg in enumerate(args[:-1]):
            if re.fullmatch(r"-[A-Za-z]*c[A-Za-z]*", arg):
                return args[position + 1]
    return ""


def xargs_command(args: list[str]) -> list[str]:
    """`xargs` の旗と値を読み飛ばした、 走らせる命令の字句。"""
    i = 0
    while i < len(args) and args[i].startswith("-") and args[i] != "-":
        i += 2 if args[i] in XARGS_VALUE_FLAGS else 1
    return args[i:]


def runs_kill(words: list[str], depth: int) -> bool:
    """この字句の命令が `kill` (`xargs kill`・`xargs sh -c 'kill …'` を含む) か。"""
    name, args, _ = resolve(words)
    if name == KILL:
        return True
    if name == "xargs":
        return runs_kill(xargs_command(args), depth)
    script = inner_script(name, args)
    if not script or depth >= MAX_DEPTH:
        return False
    outer, _ = extract_substitutions(without_text(script))
    return any(runs_kill(stage, depth + 1) for pipeline in pipelines(outer) for stage in pipeline)


def finds_by_name(names: set[str]) -> bool:
    """この命令の名前の集まりが、 名前で pid を拾う元 (= `pgrep`、 か `ps` と名前の絞り) か。"""
    return PGREP in names or (PS in names and bool(names & NAME_FILTERS))


def names_in(body: str, bodies: list[str], depth: int) -> set[str]:
    """置き換えの中身が走らせる命令の名前 (= 入れ子の置き換えと `sh -c` の中も含む)。"""
    found: set[str] = set()
    if depth > MAX_DEPTH:
        return found
    for pipeline in pipelines(body):
        for stage in pipeline:
            name, args, _ = resolve(stage)
            found.add(name)
            for nested in _marker_bodies(stage, bodies):
                found |= names_in(nested, bodies, depth + 1)
            script = inner_script(name, args)
            if script:
                outer, script_bodies = extract_substitutions(without_text(script))
                found |= names_in(outer, script_bodies, depth + 1)
    return found


def _marker_bodies(words: list[str], bodies: list[str]) -> list[str]:
    """字句の中の置き換えの印が指す中身。"""
    return [bodies[int(number)] for word in words for number in MARKER.findall(word) if int(number) < len(bodies)]


def _judge_script(outer: str, bodies: list[str], depth: int) -> str | None:
    """1 つの命令の並び (= 置き換えの中は印のまま) を読む。"""
    loop_over_pgrep = False
    kills = False
    for pipeline in pipelines(outer):
        resolved = [resolve(stage) for stage in pipeline]
        for position, (stage, (name, args, looped)) in enumerate(zip(pipeline, resolved)):
            if name in BY_NAME:
                return name
            found = _judge_inside(stage, name, args, bodies, depth)
            if found:
                return found
            piped_pgrep = finds_by_name({earlier[0] for earlier in resolved[:position]})
            substituted = any(finds_by_name(names_in(body, bodies, depth + 1)) for body in _marker_bodies(args, bodies))
            if name == KILL:
                kills = True
                if substituted:
                    return FLOW_FORM
            elif name == "xargs" and piped_pgrep and runs_kill([name, *args], depth):
                return FLOW_FORM
            loop_over_pgrep = loop_over_pgrep or (name == "for" and substituted) or (looped and piped_pgrep)
    return FLOW_FORM if kills and loop_over_pgrep else None


def _judge_inside(stage: list[str], name: str, args: list[str], bodies: list[str], depth: int) -> str | None:
    """段の中の置き換えと、 `sh -c`・`eval` が走らせる文字列を読む。"""
    for nested in _marker_bodies(stage, bodies):
        found = _judge_script(nested, bodies, depth + 1)
        if found:
            return found
    script = inner_script(name, args)
    return judge(script, depth + 1) if script else None
