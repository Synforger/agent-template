"""配備の clone の中で git の書く命令を打つ形を見分ける判定 (= 命令の文字列と path の正規化だけで、 file・状態・外の命令に触らない)。

呼ぶのは `hooks/deployed_clone_gate.py`。 命令は `lib/shell_segments.py` で段に割り、 `$(…)`・バッククォート・`sh -c '…'`・`eval` の中も読む (= 読み方は `lib/process_name.py` と同じ)。
git の呼びごとに作業の folder を 3 つの道で決める: hook の payload の `cwd`、 先行する `cd`・`pushd` (= `&&`・`;` でつながる物)、 `git -C <path>`。
`--git-dir`・`--work-tree` (と環境変数 `GIT_DIR`・`GIT_WORK_TREE`) が clone を指す物も、 その clone の中として読む。
clone の根そのものか下だけが「中」で、 `<clone>.worktrees/` などの兄弟は外。 中の git の呼びのうち、 副命令が許す一覧に無い物だけを止める。
許す一覧は、 読むだけの物と、 本線の checkout を変えない物 (`fetch`・`worktree add`・`stash list` など)。 一覧に無い副命令 (別名を含む) は止める側。
path の正規化は `canonical` で差し替えられる (= 既定は symlink を解く `os.path.realpath`)。 `$` が残って解けない path は、 読めないので通す (= fail-open)。
止めるのは Claude の hook を通る命令だけで、 器の自動の更新 (`platform update`) は launchd から動き hook を通らないので、 見分けは要らない。 試験 = tests/test-deployed-clone-gate.sh
"""
import os
from collections.abc import Callable
from dataclasses import dataclass

from process_name import MARKER, extract_substitutions, inner_script, resolve
from shell_segments import pipelines, without_text

GIT = "git"
CD_COMMANDS = frozenset({"cd", "pushd"})
MAX_DEPTH = 8
SUBSTITUTION_MARK = "\x01"
#: git の旗のうち、 次の語を値に取る物 (= `--git-dir` と `--work-tree` は別に読む)
GIT_VALUE_OPTIONS = frozenset({"-c", "--namespace", "--super-prefix", "--config-env", "--attr-source"})
GIT_DIR_OPTION = "--git-dir"
WORK_TREE_OPTION = "--work-tree"
GIT_DIR_VARIABLE = "GIT_DIR="
WORK_TREE_VARIABLE = "GIT_WORK_TREE="
#: 引数によらず許す副命令 (= 読むだけの物と、 本線の checkout を変えない `fetch`)
READ_SUBCOMMANDS = frozenset({
    "fetch", "show", "log", "diff", "status", "rev-parse", "ls-files", "ls-tree", "cat-file", "grep", "blame",
    "describe", "merge-base", "rev-list", "for-each-ref", "shortlog", "ls-remote", "show-ref", "help", "version",
})
#: `git reflog` の副命令のうち、 記録を書き換える物
REFLOG_WRITES = frozenset({"expire", "delete"})
REMOTE_READS = frozenset({"show", "get-url"})
REMOTE_READ_OPTIONS = frozenset({"-v", "--verbose"})
WORKTREE_ALLOWED = frozenset({"add", "list", "prune", "remove"})
STASH_READS = frozenset({"list"})
CONFIG_READ_OPTIONS = frozenset({"--get", "--get-all", "--get-regexp", "--get-urlmatch", "--get-color", "--get-colorbool", "-l", "--list"})
CONFIG_READ_WORDS = frozenset({"get", "list"})
CONFIG_WRITE_OPTIONS = frozenset({"--add", "--unset", "--unset-all", "--replace-all", "--edit", "-e", "--rename-section", "--remove-section"})
CONFIG_WRITE_WORDS = frozenset({"set", "unset", "edit", "rename-section", "remove-section"})
#: `git branch` の読む旗 (= 一覧と今の枝の名前だけを出す)
BRANCH_OPTIONS = frozenset({
    "-a", "--all", "-r", "--remotes", "-l", "--list", "--show-current", "-v", "-vv", "--verbose", "--contains", "--no-contains",
    "--merged", "--no-merged", "--points-at", "--column", "--no-column", "--color", "--no-color", "--omit-empty", "-i",
    "--ignore-case", "--sort", "--format", "--abbrev", "--no-abbrev",
})
BRANCH_SHORT_LETTERS = frozenset("arlvi")
#: 手元の枝を消す旗 (= 取り出している code は変わらない。 今取り出している枝は git が自分で断る)
BRANCH_DELETE_OPTIONS = frozenset({"-d", "-D", "--delete", "-f", "--force"})
BRANCH_DELETE_MODES = frozenset({"-d", "-D", "--delete"})
#: この旗が在る時だけ、 `git branch` の引数の語は枝を作る名前でなく絞りの語
BRANCH_LIST_MODES = frozenset({"-l", "--list", "--contains", "--no-contains", "--merged", "--no-merged", "--points-at"})


@dataclass(frozen=True)
class Stopped:
    """止めた 1 件: 当たった clone (= 宣言の書き方) と、 止めた git の形 (`git pull` など)。"""

    clone: str
    form: str


def judge(command: str, cwd: str, clones: list[str], canonical: Callable[[str], str] = os.path.realpath) -> Stopped | None:
    """命令の中の git の呼びが、 clone の中で一覧に無い副命令なら、 最初の 1 件を返す (= 通す時は None)。"""
    if not clones:
        return None
    roots = [(clone, canonical(clone)) for clone in clones]
    found, _ = _scan(command, cwd, roots, canonical, 0)
    return found


def _scan(text: str, cwd: str | None, roots: list[tuple[str, str]], canonical: Callable[[str], str], depth: int) -> tuple[Stopped | None, str | None]:
    """命令の文字列を読み、 止める形と、 読み終えた後の作業の folder (= 解けない時は None) を返す。"""
    if depth > MAX_DEPTH:
        return None, cwd
    outer, bodies = extract_substitutions(without_text(text))
    return _scan_script(outer, bodies, cwd, roots, canonical, depth)


def _scan_script(outer: str, bodies: list[str], cwd: str | None, roots: list[tuple[str, str]], canonical: Callable[[str], str], depth: int) -> tuple[Stopped | None, str | None]:
    """置き換えを印にした 1 つの命令の並びを、 段の順に読む (= `cd` で作業の folder が進む)。"""
    for pipeline in pipelines(outer):
        for stage in pipeline:
            name, args, _ = resolve(stage)
            for body in _marker_bodies(stage, bodies):
                found, _ = _scan_script(body, bodies, cwd, roots, canonical, depth + 1)
                if found:
                    return found, cwd
            script = inner_script(name, args)
            if script:
                found, _ = _scan(script, cwd, roots, canonical, depth + 1)
                if found:
                    return found, cwd
            if name in CD_COMMANDS:
                cwd = _after_cd(args, cwd)
            elif name == "popd":
                cwd = None
            elif name == GIT:
                found = _judge_git(stage, args, cwd, roots, canonical)
                if found:
                    return found, cwd
    return None, cwd


def _marker_bodies(words: list[str], bodies: list[str]) -> list[str]:
    """字句の中の置き換えの印が指す中身。"""
    return [bodies[int(number)] for word in words for number in MARKER.findall(word) if int(number) < len(bodies)]


def _after_cd(args: list[str], cwd: str | None) -> str | None:
    """`cd`・`pushd` の後の作業の folder (= `cd -` は変えず、 解けない path は None)。"""
    positional = [word for word in args if not word.startswith("-") or word == "-"]
    if not positional:
        return os.path.expanduser("~")
    if positional[0] == "-":
        return cwd
    return _join(cwd, positional[0])


def _join(base: str | None, word: str) -> str | None:
    """`base` から見た `word` の path (= `~` と環境変数を解く。 解けない物と、 起点が要るのに無い時は None)。"""
    path = os.path.expandvars(os.path.expanduser(word))
    if "$" in path or SUBSTITUTION_MARK in path:
        return None
    if base is None and not os.path.isabs(path):
        return None
    return os.path.normpath(os.path.join(base or "", path))


def _option_value(args: list[str], index: int, name: str) -> tuple[str | None, int]:
    """`<name> <値>` か `<name>=<値>` の形なら、 その値と次の位置 (= 違えば値は None で位置はそのまま)。"""
    word = args[index]
    if word == name:
        return (args[index + 1] if index + 1 < len(args) else None), index + 2
    if word.startswith(name + "="):
        return word[len(name) + 1:], index + 1
    return None, index


def _env_paths(stage: list[str]) -> tuple[str | None, str | None]:
    """`git` の語より前の `GIT_DIR=`・`GIT_WORK_TREE=` の値。"""
    git_dir = work_tree = None
    for word in stage:
        if os.path.basename(word) == GIT:
            break
        if word.startswith(GIT_DIR_VARIABLE):
            git_dir = word[len(GIT_DIR_VARIABLE):]
        elif word.startswith(WORK_TREE_VARIABLE):
            work_tree = word[len(WORK_TREE_VARIABLE):]
    return git_dir, work_tree


def _judge_git(stage: list[str], args: list[str], cwd: str | None, roots: list[tuple[str, str]], canonical: Callable[[str], str]) -> Stopped | None:
    """git の呼び 1 つが、 clone の中で一覧に無い副命令なら止める。"""
    here = cwd
    git_dir, work_tree = _env_paths(stage)
    index = 0
    while index < len(args) and args[index].startswith("-"):
        word = args[index]
        if word == "-C" and index + 1 < len(args):
            here = _join(here, args[index + 1])
            index += 2
            continue
        value, after = _option_value(args, index, GIT_DIR_OPTION)
        if after != index:
            git_dir, index = value or git_dir, after
            continue
        value, after = _option_value(args, index, WORK_TREE_OPTION)
        if after != index:
            work_tree, index = value or work_tree, after
            continue
        index += 2 if word in GIT_VALUE_OPTIONS else 1
    if index >= len(args):
        return None
    subcommand, rest = args[index], args[index + 1:]
    if is_allowed(subcommand, rest):
        return None
    places = [here, _join(here, git_dir) if git_dir else None, _join(here, work_tree) if work_tree else None]
    for shown, root in roots:
        if any(place is not None and _within(root, place, canonical) for place in places):
            return Stopped(shown, f"{GIT} {subcommand}")
    return None


def _within(root: str, path: str, canonical: Callable[[str], str]) -> bool:
    """`path` が clone の根 `root` そのものか、 その下か (= `<root>.worktrees/` の様な兄弟は外)。"""
    real = canonical(path)
    return real == root or real.startswith(root.rstrip(os.sep) + os.sep)


def is_allowed(subcommand: str, args: list[str]) -> bool:
    """この副命令と引数が、 clone の中でも打ってよい形か (= 読むだけの物と、 本線の checkout を変えない物)。"""
    if subcommand in READ_SUBCOMMANDS:
        return True
    rule = _RULES.get(subcommand)
    return rule(args) if rule else False


def _split(args: list[str]) -> tuple[list[str], list[str]]:
    """引数を旗と、 旗でない語に分ける (= `--` より後は全部語)。"""
    options: list[str] = []
    words: list[str] = []
    ended = False
    for arg in args:
        if ended or not arg.startswith("-") or arg == "-":
            words.append(arg)
        elif arg == "--":
            ended = True
        else:
            options.append(arg)
    return options, words


def _reflog_allowed(args: list[str]) -> bool:
    """`git reflog` が記録を書き換えない形か (= `expire`・`delete` 以外)。"""
    _, words = _split(args)
    return not words or words[0] not in REFLOG_WRITES


def _remote_allowed(args: list[str]) -> bool:
    """`git remote` が `-v`・`show`・`get-url` だけの形か。"""
    options, words = _split(args)
    if not words:
        return set(options) <= REMOTE_READ_OPTIONS
    return words[0] in REMOTE_READS


def _config_allowed(args: list[str]) -> bool:
    """`git config` が読む形か (= `--get` の類・`--list`・`get`・`list`・語 1 つだけの `git config <key>`)。"""
    options, words = _split(args)
    if set(options) & CONFIG_WRITE_OPTIONS or (words and words[0] in CONFIG_WRITE_WORDS):
        return False
    if set(options) & CONFIG_READ_OPTIONS or (words and words[0] in CONFIG_READ_WORDS):
        return True
    return len(words) == 1


def _branch_allowed(args: list[str]) -> bool:
    """`git branch` が一覧と今の枝だけを出す形か (= 引数なし・`-a`・`-r`・`--list`・`--show-current`・`--contains` の類)、
    手元の枝を消すだけの形か (= `-d`・`-D`・`--delete`。 今取り出している枝は git が断るので、 取り出している code は変わらない)。"""
    options, words = _split(args)
    names = {option.split("=", 1)[0] for option in options}
    if names & BRANCH_DELETE_MODES:
        return names <= BRANCH_DELETE_OPTIONS and bool(words)
    for name in names:
        short_group = not name.startswith("--") and len(name) > 2 and set(name[1:]) <= BRANCH_SHORT_LETTERS
        if name not in BRANCH_OPTIONS and not short_group:
            return False
    return not words or bool(names & BRANCH_LIST_MODES)


def _worktree_allowed(args: list[str]) -> bool:
    """`git worktree` が `add`・`list`・`prune`・`remove` か (= 子に渡す worktree はこの clone から切る)。"""
    _, words = _split(args)
    return bool(words) and words[0] in WORKTREE_ALLOWED


def _stash_allowed(args: list[str]) -> bool:
    """`git stash` が `list` か。"""
    _, words = _split(args)
    return bool(words) and words[0] in STASH_READS


_RULES: dict[str, Callable[[list[str]], bool]] = {
    "reflog": _reflog_allowed,
    "remote": _remote_allowed,
    "config": _config_allowed,
    "branch": _branch_allowed,
    "worktree": _worktree_allowed,
    "stash": _stash_allowed,
}
