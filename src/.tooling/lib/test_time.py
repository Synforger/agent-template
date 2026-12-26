#!/usr/bin/env python3
"""試験の時間の判定 (= file・状態・外の命令に触らない計算)。

呼ぶのは `hooks/test_time_gate.py` (= 試験の時間を測って鳴らす hook) と `work/test-time.py` (= 受け入れの命令) と、
`commit/run_gate_tests.py` (= commit の門と取り込みが 1 分の枠を越えた時の記録の行 `gate_over_row`)。
命令の見分け・鳴る線の計算・基準の更新・pytest の遅い所の行の読み・鳴らす文を作る。 記録した呼び出しが終わったかの判定
(= 会話の記録の行と、 記録を書いた claude の process) もここ。 状態と process の読み書きは `test_time_store.py`。
段の字句を読む部品 (= `command_words`・`step_assignments`・`expanded`・`without_redirections`) は `hooks/skill_triggers.py` も使う。
入口が流しの出力に出す 1 行 `test-select: kind=<none|part|all> areas=<area をカンマで|-> files=<数> [parallel=<数>]` も、 ここで読む
(= 基準の鍵に選んだ area の組と並列の数を入れ、 同じ仕事を同じ並列で流した物どうしでだけ比べる。 `all` どうしだけが別の session の流しと止め合う)。
負荷の線で止める重い流しの見分け (= 試験の頭と build の頭。 `is_heavy_run`) も、 同じ段の読みで、 ここに置く。
受付の命令 (`heavy-run --label <名> [--where …] -- <命令>`。 repo の型の中では `python3 .tooling/runners/heavy_run.py …` の形も打てる) は包みで、 `--` の後ろを命令として読む
(= 試験の見分け・段の folder・重い流しの見分け・全体の流しの門・時間の測りが、 包んだ命令の物になる)。
負荷の線で止めるのは包んでいない重い流しだけ (`is_unwrapped_heavy_run`)。 包んだ流しは受付の命令が空きを待つ。
全体の流し (= 入口の 1 行が `kind=all`) を断る判定 (`full_run_reason`・`is_night`・`full_run_refusal`) も、 hook が呼ぶのでここに置く。
手元で e2e (playwright) を打つ段の見分け (`e2e_runs`) も、 同じ段の読みで、 ここに置く。 通すか止めるかの判定は `e2e_gate.py`。
段の割り方は `shell_segments.py`。 `bash -c '<命令>'` の中身は外の命令と同じに読む (= 入れ子も)。 読まない形 = `eval`・`$(…)` の中で動く命令と、 割れない命令 (= 通す)。
包み (`nice`・`caffeinate`・`env`・`time`・`timeout` など) と、 語に貼り付いた `(`・`{` は外して、 後ろの命令を読む。
判定の試験 = tests/test-test-time.sh、 hook を通す試験 = tests/test-test-time-gate.sh
"""

from __future__ import annotations

import json
import math
import os
import re
import shlex
from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

from shell_segments import segments, without_text

#: 鳴る線の倍率と増え幅。 `elapsed > max(base × RING_RATIO, base + RING_EXTRA_SECONDS)` の時だけ鳴る
RING_RATIO = 1.25
RING_EXTRA_SECONDS = 5.0
#: 試験がぶつかったと数える、 別の session の終わっていない記録の長さの上限 (これを越えた記録は捨てる)
COLLISION_WINDOW_SECONDS = 30 * 60
SLOWEST_COUNT = 10

#: 入口の 1 行。 `areas` は area の名前をカンマでつなぐか、 無ければ `-`
#: `parallel` は入口が選んだ並列の数で、 在る時だけ鍵に入れる (= 負荷で並列が変わると、 秒を同じ並列の流しとだけ比べる)
SELECTION_LINE = re.compile(
    r"^test-select:\s+kind=(none|part|all)\s+areas=(\S+)\s+files=(\d+)(?:\s+parallel=(\d+))?\s*$", re.MULTILINE)
KIND_NONE, KIND_PART, KIND_ALL = "none", "part", "all"
#: `all` の鍵の組の名前 (= 全部の流しは area の中身によらず 1 つの組)
ALL_AREAS_LABEL = "all"

#: 試験の段の外に在っても、 命令の全体の秒を試験の秒と読める段の頭の命令 (= 試験の前後の folder の移動と出力の絞り)。
#: 代入だけの段も軽い。 これ以外 (git・gh・sleep・build など) が 1 つでも在る命令は測らない
LIGHT_HEADS = frozenset((
    "cd", "echo", "printf", "true", ":", "export", "tail", "head", "grep", "tee", "cat", "wc", "sed", "awk", "sort",
    "date", "test", "[",
))
#: 命令の前に立つ shell の語 (= その後ろが命令)
SHELL_LEADS = ("do", "then", "else", "elif", "if", "while", "until", "!", "{", "(")
#: 後ろの命令をそのまま走らせる包み → (値を取る旗, 命令の前に置く値の数)
WRAPPERS = {
    "env": (("-u", "--unset"), 0),
    "timeout": (("-k", "--kill-after", "-s", "--signal"), 1),
    "gtimeout": (("-k", "--kill-after", "-s", "--signal"), 1),
    "nohup": ((), 0),
    "time": ((), 0),
    "command": ((), 0),
    "exec": ((), 0),
    "xcrun": (("-sdk", "--sdk", "-toolchain", "--toolchain"), 0),
    "nice": (("-n", "--adjustment"), 0),
    "caffeinate": (("-t", "-w"), 0),
    "ionice": (("-c", "--class", "-n", "--classdata"), 0),
    "taskpolicy": (("-d", "-g", "-c"), 0),
}
#: `-c '<命令>'` で命令を文字列に取って走らせる shell (= 文字列の中身を、 外の命令と同じに読む)
SCRIPT_SHELLS = ("bash", "sh", "zsh", "dash")
#: 命令の文字列を取る旗 (= `-c`・`-lc`・`-ec` のように他の旗と束ねた形も)
SCRIPT_FLAG = re.compile(r"^-[A-Za-z]*c[A-Za-z]*$")
#: 値を 1 つ取る shell の旗 (= `bash -o pipefail -c '…'`)
SCRIPT_SHELL_VALUE_FLAGS = ("-o", "+o", "-O", "+O")
#: 出力と入力の向け先の字句 (= `2>&1`・`>log`・`&>/dev/null`・`<in`)。 向け先を次の字句に持つ形 (= `>`・`2>>`) は ALONE
REDIRECTION = re.compile(r"^(\d*|&)(>>?|<)(&\d+|\S*)$")
REDIRECTION_ALONE = re.compile(r"^(\d*|&)(>>?|<)$")
#: 鳴りが消えるまで止める「閉じる手」 (= 命令の頭の字句の並び)
CLOSING_HEADS = (
    ("git", "commit"),
    ("gh", "pr", "create"),
    ("gh", "pr", "merge"),
    ("tabs", "report"),
    ("tabs", "deck", "done"),
    ("tabs", "rollover"),
)
#: 受付の命令の名前 (= 器が置く `heavy-run` と、 repo の型の file の名 `heavy_run.py`。 前の物を包みとして外し、 `--` の後ろを命令と読む)
INTAKE_COMMANDS = ("heavy-run", "heavy_run.py")
INTAKE_SEPARATOR = "--"
PYTHON_COMMANDS = ("python", "python3")
#: 全体の流しを通す理由の印 (= 命令の頭の代入)。 夜の窓は時計で確かめ、 ほかは申告のまま通して記録に残す
FULL_RUN_REASON_VARIABLE = "FULL_RUN_REASON"
REASON_NIGHT, REASON_RELEASE, REASON_OPERATOR = "night", "release", "operator"
FULL_RUN_REASON = re.compile(rf"(?:^|\s){FULL_RUN_REASON_VARIABLE}=({REASON_NIGHT}|{REASON_RELEASE}|{REASON_OPERATOR})(?=\s)")
#: 夜の窓 (= 時計の時で、 開始の時以上か終わりの時未満)
NIGHT_START_HOUR, NIGHT_END_HOUR = 23, 7
#: 前の段の folder を変える旗 (= 値を 1 つ取る)
FOLDER_FLAGS = ("-C", "-d", "--dir", "--directory", "--prefix")
GIT_OPTIONS_WITH_VALUE = ("-c", "--git-dir", "--work-tree", "--namespace", "--exec-path")
#: 試験を選んで名前を言うだけで、 流さない task (= `task test:<名前>` の形でも試験の流しに数えない)
LISTING_TASKS = ("test:select",)
#: `<runner> <単語>` の形で試験になる runner の頭の字句 (= 値の旗を飛ばした後の並び)
TEST_HEADS = (
    ("pytest",),
    ("python", "-m", "pytest"),
    ("python3", "-m", "pytest"),
    ("uv", "run", "pytest"),
    ("uv", "run", "python", "-m", "pytest"),
    ("task", "test"),
    ("task", "ci"),
    ("npm", "test"),
    ("pnpm", "test"),
    ("yarn", "test"),
    ("vitest",),
    ("npx", "vitest"),
    ("bats",),
    ("go", "test"),
    ("cargo", "test"),
)
#: `TEST_HEADS` のうち pytest を呼ぶ物と、 試験の名前を集めるだけで流さない pytest の旗
PYTEST_HEADS = tuple(head for head in TEST_HEADS if head[-1] == "pytest")
PYTEST_COLLECT_ONLY_FLAGS = ("--collect-only", "--co")
#: build の頭 (= 値の旗を飛ばした後の並び)。 試験の時間は測らず、 負荷の線で止める重い流しの見分けにだけ使う
BUILD_HEADS = (
    ("make",),
    ("gmake",),
    ("ninja",),
    ("xcodebuild",),
    ("cargo", "build"),
    ("go", "build"),
    ("swift", "build"),
    ("npm", "run", "build"),
    ("pnpm", "build"),
    ("pnpm", "run", "build"),
    ("yarn", "build"),
    ("yarn", "run", "build"),
    ("task", "build"),
    ("gradle", "build"),
    ("gradlew",),
    ("bazel", "build"),
)
#: e2e を打つ段の見分け。 playwright を直に呼ぶ頭と、 package の script・task・make の名前に `e2e` を含む物
E2E_WORD = "e2e"
PLAYWRIGHT_NAME, PLAYWRIGHT_SUBCOMMAND = "playwright", "test"
#: playwright を道具の包みで呼ぶ頭 → 値を取る旗
LAUNCHERS = {"npx": ("-p", "--package"), "bunx": ("-p", "--package"), "pnpx": ("-p", "--package")}
#: package manager → 値を取る旗 (= `pnpm -C <dir> e2e`・`pnpm --filter web e2e`)
PACKAGE_MANAGERS = {
    "pnpm": ("-C", "--dir", "--filter", "-F", "--filter-prod", "--workspace-concurrency", "--reporter"),
    "npm": ("--prefix", "-C", "-w", "--workspace", "--loglevel"),
    "yarn": ("--cwd",),
    "bun": ("--cwd",),
}
#: package manager が playwright を呼ぶ口 (`pnpm exec playwright test`・`pnpm dlx …`) と、 script を名指す口 (`npm run e2e`)
PACKAGE_EXEC_WORDS = ("exec", "dlx", "x")
PACKAGE_RUN_WORDS = ("run", "run-script")
#: task・make の名前 → 値を取る旗。 `-j` は値が数の時だけ取る (= make の `-j` は値を省ける)
TARGET_RUNNERS = {
    "task": ("-d", "--dir", "-t", "--taskfile", "--concurrency", "-o", "--output"),
    "make": ("-C", "-f", "-I", "--directory", "--file"),
    "gmake": ("-C", "-f", "-I", "--directory", "--file"),
}
#: 頭の後ろの旗で build になる命令 → その旗 (= `cmake -S . -B out` は構成で、 `cmake --build out` が build)
BUILD_FLAGS = {"cmake": "--build"}
#: 遅い所の 1 行 = pytest の `12.34s call tests/x.py::test_y` か、 vitest の報告の `   1234 ms  src/x.test.js > 名前`
DURATION_LINE = re.compile(
    r"^\s*(\d+(?:\.\d+)?s\s+(?:call|setup|teardown)\s+\S+.*?|\d+\s+ms\s+\S+.*?)\s*$", re.MULTILINE)
#: 遅い所の見出し = pytest の `slowest 10 durations` か、 vitest の報告の `slowest 10 tests`
SLOWEST_MARK = re.compile(r"slowest\s+\d*\s*(?:durations|tests)", re.IGNORECASE)
#: 同じ命令の中の代入 (= `W=/path`) と、 その値を指す `$W`・`${W}`
ASSIGNMENT = re.compile(r"^([A-Za-z_]\w*)=(.*)$", re.DOTALL)
VARIABLE = re.compile(r"\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))")
TOOL_USE_ID = re.compile(r"<tool-use-id>\s*([^<\s]+)\s*</tool-use-id>")
OUTPUT_FILE = re.compile(r"<output-file>\s*([^<\n]+?)\s*</output-file>")
STATUS = re.compile(r"<status>\s*([^<\s]+)\s*</status>")


@dataclass(frozen=True)
class RunSelection:
    """1 回の流しが選んだ範囲。 kind は `none` (流さない)・`part` (area の一部)・`all` (全部)、 areas は選んだ area の名前 (= `all` と `none` では空)。
    parallel は入口が選んだ並列の数 (= 1 行に無ければ None)。"""

    kind: str
    areas: tuple[str, ...] = ()
    parallel: int | None = None


@dataclass(frozen=True)
class TaskNotification:
    """会話の記録に残った、 background の命令の終わりの知らせ。 ended_at は記録の行の時刻 (epoch 秒)。"""

    ended_at: float
    output_file: str
    status: str


def normalize(command: str) -> str:
    """空白を 1 つに詰めた命令の文字列 (= 基準の鍵の片方)。"""
    return " ".join(command.split())


def parse_selections(output: str) -> list[RunSelection]:
    """流しの出力にある入口の 1 行を、 出た順に全部読む (= 1 行も無ければ空。 形の違う行は読まない)。"""
    found: list[RunSelection] = []
    for match in SELECTION_LINE.finditer(output):
        kind, areas = match[1], match[2]
        chosen = () if kind != KIND_PART or areas == "-" else tuple(sorted(set(areas.split(","))))
        found.append(RunSelection(kind, chosen, int(match[4]) if match[4] else None))
    return found


def merged_selection(selections: list[RunSelection]) -> RunSelection | None:
    """1 つの命令の中の複数の 1 行を 1 つにする。 1 つでも `all` なら `all`、 そうでなく 1 つでも `part` なら area の和の `part`、
    全部 `none` なら `none`。 1 行も無ければ None (= 入口を通らない流しで、 鍵は今のまま)。
    並列の数は、 1 行に在る物の一番大きい値 (= 命令の中の一番広い流しの並列。 どの行にも無ければ None)。"""
    if not selections:
        return None
    counts = [selection.parallel for selection in selections if selection.parallel is not None]
    parallel = max(counts) if counts else None
    if any(selection.kind == KIND_ALL for selection in selections):
        return RunSelection(KIND_ALL, parallel=parallel)
    parts = [selection for selection in selections if selection.kind == KIND_PART]
    if parts:
        return RunSelection(KIND_PART, tuple(sorted({area for selection in parts for area in selection.areas})), parallel)
    return RunSelection(KIND_NONE, parallel=parallel)


def selection_label(selection: RunSelection | None) -> str:
    """選んだ範囲の名前 (= 鍵の末尾と鳴らす文に使う。 入口の 1 行が無ければ空)。 並列の数が在れば ` parallel=<数>` を後ろに付ける。"""
    if selection is None:
        return ""
    if selection.kind == KIND_ALL:
        label = ALL_AREAS_LABEL
    else:
        label = "areas=" + ",".join(selection.areas) if selection.areas else selection.kind
    return label if selection.parallel is None else f"{label} parallel={selection.parallel}"


def baseline_key(repo_root: str, command: str, selection: RunSelection | None = None) -> str:
    """基準の鍵 = repo の根と、 空白を詰めた命令の文字列と、 選んだ area の組 (= 並列の数が在ればそれも)。
    入口の 1 行が無い流し (selection が None) の鍵は、 area の組を持たない今の形のまま (= 今ある基準をそのまま読む)。
    並列の数の無い 1 行の鍵も今の形のまま。"""
    key = f"{repo_root}\t{normalize(command)}"
    return key if selection is None else f"{key}\t{selection_label(selection)}"


def collides(kind: str | None, other_kind: str | None) -> bool:
    """同じ repo の 2 つの流しが止め合うか。 どちらかが `none`・`part` と分かっていれば止めない (= 短い流しは混ませても偽の赤を作らない)。
    `all` どうしと、 種別の分からない (= 入口の 1 行を持たない) 流しは今のまま止め合う。"""
    return kind in (None, KIND_ALL) and other_kind in (None, KIND_ALL)


def ring_limit(base_seconds: float) -> float:
    """前回までの基準から、 鳴る線の秒数。"""
    return max(base_seconds * RING_RATIO, base_seconds + RING_EXTRA_SECONDS)


def rings(base_seconds: float | None, elapsed_seconds: float) -> bool:
    """基準があって、 今回が線を越えた時だけ真 (= 基準の無い初めての試験は鳴らない)。"""
    return base_seconds is not None and elapsed_seconds > ring_limit(base_seconds)


def next_base(base_seconds: float | None, elapsed_seconds: float) -> float:
    """線の内に収まった時の基準。 無ければ今回、 今回の方が短ければ今回に下げ、 長くても線の内なら動かさない。"""
    if base_seconds is None or elapsed_seconds < base_seconds:
        return elapsed_seconds
    return base_seconds


def is_seconds(value: float | None) -> bool:
    """打たれた秒数が、 正の有限の数か。"""
    return value is not None and math.isfinite(value) and value > 0


def accepted_base(base_seconds: float, elapsed_seconds: float, after_seconds: float, *, has_grown: bool) -> float:
    """受け入れた時の基準。 試験が増えた時だけ上がり、 それも測った秒と縮める手を試した後の秒の短い方まで。 増えていなければ、
    遅いのは機械の混みかもしれないので上げない (= 混んだ日ごとに基準が緩むと、 本当に遅くなった試験が鳴らない)。"""
    reached = min(elapsed_seconds, after_seconds)
    return reached if has_grown else min(base_seconds, reached)


def _segments(command: str) -> list[list[str]]:
    """命令を引用・heredoc・注釈の外の区切りで段に割り、 段ごとに実際に走る命令の字句にする (= 割れなければ空)。"""
    found = (command_words(words) for words in _steps(command))
    return [words for words in found if words]


def _is_intake(rest: list[str]) -> bool:
    """段の頭が受付の命令か (= `heavy-run`・`heavy_run.py` を直に打つ形と、 `python3 <path>/heavy_run.py` の形)。"""
    if os.path.basename(rest[0]) in INTAKE_COMMANDS:
        return True
    return os.path.basename(rest[0]) in PYTHON_COMMANDS and os.path.basename(rest[1] if len(rest) > 1 else "") in INTAKE_COMMANDS


def _after_separator(rest: list[str]) -> list[str]:
    """受付の命令の字句から、 最初の `--` の後ろ (= 包んだ命令)。 `--` が無ければ空 (= 包む命令が無い)。"""
    return rest[rest.index(INTAKE_SEPARATOR) + 1:] if INTAKE_SEPARATOR in rest else []


def _shell_script(words: list[str]) -> str | None:
    """段が `bash -c '<命令>'` の形なら、 その命令の文字列 (= `command_words` を通した字句を渡す。 script の file を走らせる形と、 `-c` の無い形は None)。"""
    if not words or os.path.basename(words[0]) not in SCRIPT_SHELLS:
        return None
    rest = iter(words[1:])
    for word in rest:
        if SCRIPT_FLAG.match(word):
            return next(rest, None)
        if word in SCRIPT_SHELL_VALUE_FLAGS:
            next(rest, None)
        elif not word.startswith(("-", "+")):
            return None
    return None


def _steps(command: str, *, unwrap_intake: bool = True) -> list[list[str]]:
    """命令を段に割り、 `bash -c '<命令>'` の段は中の命令の段に置き換える (= 入れ子も。 段の字句は包みを外す前の物)。"""
    found: list[list[str]] = []
    for step in segments(without_text(command)):
        script = _shell_script(command_words(step, unwrap_intake=unwrap_intake))
        if script is None:
            found.append(step)
        else:
            found.extend(_steps(script, unwrap_intake=unwrap_intake))
    return found


def command_words(words: list[str], *, unwrap_intake: bool = True) -> list[str]:
    """段の頭の代入・shell の語・包みの命令 (= `direnv exec <dir>`・`env`・`nice`・`timeout`・受付の命令など) を外した字句。
    語に貼り付いた `(`・`{` (= `(task test`) と、 段の最後の語に貼り付いた閉じの `)` も外す。
    `unwrap_intake` が偽なら、 受付の命令は外さずに頭に残す (= 包まれた命令かを見分けるため)。"""
    rest = list(words)
    while rest:
        head = os.path.basename(rest[0])
        if rest[0][:1] in ("(", "{"):
            opened = rest[0].lstrip("({")
            rest = ([opened] if opened else []) + rest[1:]
        elif rest[0] in SHELL_LEADS or ("=" in rest[0] and not rest[0].startswith("-")):
            rest = rest[1:]
        elif head == "direnv" and rest[1:2] == ["exec"]:
            rest = rest[3:]
        elif unwrap_intake and _is_intake(rest):
            rest = _after_separator(rest)
        elif head in WRAPPERS:
            flags_with_value, value_count = WRAPPERS[head]
            rest = rest[1:]
            while rest and rest[0].startswith("-"):
                rest = rest[2 if rest[0] in flags_with_value else 1:]
            rest = rest[value_count:]
        else:
            break
    if rest and rest[-1].count(")") > rest[-1].count("("):
        closed = rest[-1].rstrip(")")
        rest = rest[:-1] + ([closed] if closed else [])
    return rest


def _positional(words: list[str]) -> list[str]:
    """値を取る旗と、 runner の後ろの `-` で始まる旗を飛ばした字句の並び (= 先頭は command の名前だけにする)。
    `task test:<名前>` は `task test` として数え、 選ぶだけの task (`LISTING_TASKS`) は並びから落とす (= 一緒に打った流す task は残る)。"""
    positional: list[str] = []
    rest = list(words)
    while rest:
        word = rest.pop(0)
        if word in FOLDER_FLAGS or word in GIT_OPTIONS_WITH_VALUE:
            if rest:
                rest.pop(0)
            continue
        if word.startswith("-") and positional and positional[-1] not in ("python", "python3"):
            continue
        positional.append(word)
    if positional:
        positional[0] = os.path.basename(positional[0])
    if positional and positional[0] == "task":
        positional = [word for word in positional if word not in LISTING_TASKS]
    if len(positional) > 1 and positional[0] == "task" and positional[1].startswith("test:"):
        positional[1] = "test"
    return positional


def _matches_head(words: list[str], heads: tuple[tuple[str, ...], ...]) -> bool:
    """字句の頭が、 heads のどれかに当たれば真。"""
    positional = _positional(words)
    return any(tuple(positional[: len(head)]) == head for head in heads)


def _is_test_words(words: list[str]) -> bool:
    """1 段の字句が、 試験を流す命令か (= 名前を集めるだけの pytest は流さないので偽。 `--` の後ろは旗と読まない)。"""
    if not _matches_head(words, TEST_HEADS):
        return False
    if not _matches_head(words, PYTEST_HEADS):
        return True
    names = [os.path.basename(word) for word in words]
    arguments = words[names.index("pytest") + 1:]
    if "--" in arguments:
        arguments = arguments[:arguments.index("--")]
    return not any(word in PYTEST_COLLECT_ONLY_FLAGS for word in arguments)


def _folder_after(words: list[str], current: Path) -> Path:
    """段の中の `-C <dir>` などの旗が指す folder (= 旗が無ければ今の folder)。"""
    folder = current
    rest = list(words)
    while rest:
        word = rest.pop(0)
        if word in FOLDER_FLAGS and rest:
            folder = (current / os.path.expanduser(rest.pop(0))).resolve()
        else:
            for flag in FOLDER_FLAGS:
                if word.startswith(flag + "=") and flag.startswith("--"):
                    folder = (current / os.path.expanduser(word.split("=", 1)[1])).resolve()
    return folder


def test_runs(command: str, cwd: Path) -> list[tuple[Path, str]]:
    """命令の中で試験を流す段ごとに、 その作業の folder と、 その段だけの命令 (= 空白を詰めた物) を返す (= 無ければ空)。
    前の段の `cd` と、 段の中の `-C`・`-d`・`--dir` も folder に数え、 その値の変数は同じ命令の前の代入で展開する。 前後の段 (`cd`・`| tail` など) は段の命令に入れない。"""
    runs: list[tuple[Path, str]] = []
    current = cwd
    variables = {"HOME": os.path.expanduser("~")}
    for step in _steps(command):
        variables.update(step_assignments(step, variables))
        words = command_words(step)
        if len(words) >= 2 and words[0] == "cd":
            current = (current / os.path.expanduser(expanded(words[1], variables))).resolve()
            continue
        if _is_test_words(words):
            folder = _folder_after([expanded(word, variables) for word in words], current)
            runs.append((folder, normalize(shlex.join(without_redirections(words)))))
    return runs


def _is_heavy_words(words: list[str]) -> bool:
    """1 段の字句が、 試験か build の命令か。"""
    if _matches_head(words, TEST_HEADS) or _matches_head(words, BUILD_HEADS):
        return True
    flag = BUILD_FLAGS.get(os.path.basename(words[0]))
    return bool(flag and flag in words)


def is_heavy_run(command: str) -> bool:
    """命令の中に、 機械の負荷の線で止める重い流し (= 試験か build) の段が 1 つでも在れば真 (= 受付の命令で包んだ段は、 包んだ命令で見る)。
    裏で流すか前で流すかは見ない。"""
    return any(_is_heavy_words(words) for words in _segments(command))


def is_unwrapped_heavy_run(command: str) -> bool:
    """受付の命令で包んでいない重い流し (= 試験か build) の段が 1 つでも在れば真。 包んだ段は、 受付の命令が空きを待つので数えない。"""
    for step in _steps(command, unwrap_intake=False):
        words = command_words(step, unwrap_intake=False)
        if words and not _is_intake(words) and _is_heavy_words(words):
            return True
    return False


@dataclass(frozen=True)
class E2eRun:
    """命令の中で e2e を打つ 1 段。 `words` は包みを外した段の字句、 `wrapped` は受付の命令 (`heavy-run`) の包みの中か。"""

    words: tuple[str, ...]
    wrapped: bool


def e2e_runs(command: str) -> list[E2eRun]:
    """命令の中で手元の e2e を打つ段を全部 (= 無ければ空)。 受付の命令の包みの中は `wrapped` を真にして、 包んだ命令を読む。"""
    runs: list[E2eRun] = []
    for step in _steps(command, unwrap_intake=False):
        words = command_words(step, unwrap_intake=False)
        if not words:
            continue
        if _is_intake(words):
            inner = _after_separator(words)
            runs += [E2eRun(run.words, True) for run in e2e_runs(shlex.join(inner))] if inner else []
        elif _is_e2e_words(words):
            runs.append(E2eRun(tuple(words), False))
    return runs


def _is_e2e_words(words: list[str]) -> bool:
    """1 段の字句が、 e2e を打つ命令か (= `playwright test`・名前に e2e を含む script か task か make の target)。"""
    head = os.path.basename(words[0])
    if head in LAUNCHERS:
        return _runs_playwright_test(_after_flags(words[1:], LAUNCHERS[head]))
    if head in PACKAGE_MANAGERS:
        value_flags = PACKAGE_MANAGERS[head]
        rest = _after_flags(words[1:], value_flags)
        if rest[:1] and rest[0] in PACKAGE_EXEC_WORDS:
            return _runs_playwright_test(_after_flags(rest[1:], LAUNCHERS["npx"]))
        if rest[:1] and rest[0] in PACKAGE_RUN_WORDS:
            rest = _after_flags(rest[1:], value_flags)
        return bool(rest) and (E2E_WORD in rest[0].lower() or _runs_playwright_test(rest))
    if head in TARGET_RUNNERS:
        return any(E2E_WORD in target.lower() for target in _targets(words[1:], TARGET_RUNNERS[head]))
    return _runs_playwright_test(words)


def _after_flags(words: list[str], value_flags: tuple[str, ...]) -> list[str]:
    """先頭の旗 (= 値を取る旗は値も) を飛ばした残り。 `--` は旗として飛ばさず、 そこで止める。"""
    rest = list(words)
    while rest and rest[0].startswith("-") and rest[0] != INTAKE_SEPARATOR:
        rest = rest[2 if rest[0] in value_flags else 1:]
    return rest


def _runs_playwright_test(words: list[str]) -> bool:
    """字句が `playwright test` で始まるか (= 頭の `--` と `playwright@<版>` も読む。 `playwright` を後ろの語にだけ持つ命令は偽)。"""
    rest = words[1:] if words[:1] == [INTAKE_SEPARATOR] else words
    if not rest or os.path.basename(rest[0]).split("@")[0] != PLAYWRIGHT_NAME:
        return False
    return _after_flags(rest[1:], ())[:1] == [PLAYWRIGHT_SUBCOMMAND]


def _targets(words: list[str], value_flags: tuple[str, ...]) -> list[str]:
    """task・make の字句から、 旗・値・代入 (`VAR=値`) を除いた target の名前 (= `--` から後ろは数えない)。"""
    targets: list[str] = []
    rest = list(words)
    while rest and rest[0] != INTAKE_SEPARATOR:
        word = rest.pop(0)
        if word in value_flags or (word == "-j" and rest and rest[0].isdigit()):
            rest = rest[1:]
        elif not word.startswith("-") and "=" not in word:
            targets.append(word)
    return targets


def is_timed_alone(command: str) -> bool:
    """命令の全体の秒を試験の秒と読めるか (= 試験の段の外が軽い段だけなら真)。"""
    return all(_is_test_words(words) or os.path.basename(words[0]) in LIGHT_HEADS for words in _segments(command))


def step_assignments(step: list[str], variables: dict[str, str]) -> dict[str, str]:
    """段の頭の代入 (= `W=/path`・`export W=/path`) の名前と値。 値の中の前の代入は展開する。"""
    found: dict[str, str] = {}
    for word in step[1:] if step[:1] == ["export"] else step:
        match = ASSIGNMENT.match(word)
        if not match:
            break
        found[match[1]] = expanded(match[2], {**variables, **found})
    return found


def expanded(word: str, variables: dict[str, str]) -> str:
    """字句の中の `$名前`・`${名前}` を、 分かっている値に置く (= 知らない名前はそのまま)。"""
    return VARIABLE.sub(lambda match: variables.get(match[1] or match[2], match[0]), word)


def without_redirections(words: list[str]) -> list[str]:
    """段の字句から出力と入力の向け先 (= `2>&1`・`> log`・`2>/dev/null`) を外す (= 向け先の違いで別の試験にしない)。"""
    kept: list[str] = []
    rest = list(words)
    while rest:
        word = rest.pop(0)
        if REDIRECTION.match(word):
            if REDIRECTION_ALONE.match(word) and rest:
                rest.pop(0)
            continue
        kept.append(word)
    return kept


def test_label(repo_root: str, folder: Path, test_command: str) -> str:
    """基準の鍵と鳴らす文に使う試験の名前 = repo の根からの folder と、 段の命令 (= 根で流した時は命令だけ)。"""
    relative = os.path.relpath(Path(folder).resolve(), Path(repo_root).resolve())
    return test_command if relative == "." else f"{relative}: {test_command}"


def runs_label(repo_root: str, runs: list[tuple[Path, str]]) -> str:
    """命令 1 つが流す試験の名前。 測れる秒は命令の全体なので、 試験が複数なら束で 1 つの名前にする。"""
    return "; ".join(test_label(repo_root, folder, test_command) for folder, test_command in runs)


def is_closing_hand(command: str) -> bool:
    """命令の中に、 作業を閉じる手 (= commit・PR の作成と merge・`pr-land.sh`・`tabs report` ほか) が 1 つでも在れば真。"""
    for words in _segments(command):
        if os.path.basename(words[0]) == "pr-land.sh" or (
            words[0] in ("bash", "sh") and len(words) > 1 and os.path.basename(words[1]) == "pr-land.sh"
        ):
            return True
        if _matches_head(words, CLOSING_HEADS):
            return True
    return False


def slowest_lines(output: str, count: int = SLOWEST_COUNT) -> list[str]:
    """pytest の `slowest durations` の行 (例 `12.34s call tests/x.py::test_y`) を上から count 本。 無ければ空。"""
    mark = SLOWEST_MARK.search(output)
    if not mark:
        return []
    return [match.group(1) for match in DURATION_LINE.finditer(output, mark.end())][:count]


def find_task_notification(transcript_text: str, tool_use_id: str) -> TaskNotification | None:
    """会話の記録の末尾から、 tool_use_id の `<task-notification>` を持つ `queue-operation` の `enqueue` の行を探す (= 無ければ None)。
    途中で切れた行・別の形の行は飛ばす。"""
    for line in transcript_text.splitlines():
        if tool_use_id not in line or "queue-operation" not in line:
            continue
        try:
            row = json.loads(line)
            content = row["content"]
            notified_id = TOOL_USE_ID.search(content)
            ended_at = datetime.fromisoformat(row["timestamp"].replace("Z", "+00:00")).timestamp()
        except (ValueError, KeyError, TypeError, AttributeError):
            continue
        if row.get("type") != "queue-operation" or row.get("operation") != "enqueue":
            continue
        if "<task-notification>" not in content or not notified_id or notified_id.group(1) != tool_use_id:
            continue
        output_file, status = OUTPUT_FILE.search(content), STATUS.search(content)
        return TaskNotification(ended_at, output_file.group(1) if output_file else "", status.group(1) if status else "")
    return None


def has_ended(transcript_text: str, tool_use_id: str, *, background: bool) -> bool:
    """会話の記録に、 その呼び出しの結果の行が在れば真 (= 終わりの hook が来なかった呼び出しも終わっている)。
    background は起動の返りも結果の行になるので、 誤りの結果 (= 起動しなかった) だけを数える。"""
    for line in transcript_text.splitlines():
        if tool_use_id not in line or "tool_result" not in line:
            continue
        try:
            content = json.loads(line)["message"]["content"]
        except (ValueError, KeyError, TypeError):
            continue
        for part in content if isinstance(content, list) else []:
            if not isinstance(part, dict) or part.get("type") != "tool_result" or part.get("tool_use_id") != tool_use_id:
                continue
            if not background or part.get("is_error"):
                return True
    return False


def is_owner_gone(record: dict, is_alive: Callable[[int], bool], started_of: Callable[[int], str | None]) -> bool:
    """記録を書いた claude の process がもう居なければ真 (= pid が居ないか、 同じ pid でも始まりの時刻が違う = 使い回し)。
    閉じたタブは会話の記録に結果の行を書かないので、 process で見る。 pid の欄の無い記録は偽、 始まりの時刻が
    記録に無いか今取れなければ pid だけで見る。"""
    pid = record.get("claude_pid")
    if not isinstance(pid, int) or pid <= 0:
        return False
    if not is_alive(pid):
        return True
    recorded, current = record.get("claude_started"), started_of(pid)
    return bool(recorded and current and recorded != current)


def format_duration(seconds: float) -> str:
    """経過の秒数を人が読む形にする (= 90 秒未満は秒、 以上は分と秒)。"""
    if seconds < 90:
        return f"{seconds:.0f}秒"
    minutes, rest = divmod(int(seconds), 60)
    return f"{minutes}分{rest}秒"


def ring_message(
    repo_name: str,
    command: str,
    base_seconds: float,
    elapsed_seconds: float,
    slowest: list[str],
    accept_command: str,
    scope: str = "",
) -> str:
    """試験が線を越えた時に、 流した本人へ出す文 (= いつもの秒数・今回の秒数・遅い所・鳴りが消える 2 つの道)。
    accept_command は受け入れの命令 (= 置き場は呼ぶ側が知る)。
    scope は選んだ範囲の名前 (= 入口の 1 行を持つ流しだけ。 同じ範囲の流しの「いつもの」と比べたと分かるようにする)。"""
    if slowest:
        names = "遅い所 (上から " + str(len(slowest)) + " 本):\n" + "\n".join(f"  {line}" for line in slowest)
    else:
        names = "遅い所の名前が出力に無い。 試験の設定に `--durations=10` を足すと名前が出る。"
    return (
        f"[test-time] {repo_name} の試験 `{normalize(command)[:100]}`{f' ({scope})' if scope else ''} が、 いつもの {base_seconds:.1f}秒 を越えた"
        f" (今回 {elapsed_seconds:.1f}秒、 鳴る線 {ring_limit(base_seconds):.1f}秒)。\n"
        f"{names}\n"
        "鳴りが消えるまで、 commit・PR の作成と merge・`pr-land.sh`・`tabs report`・`tabs deck done`・`tabs rollover` は止まる。"
        " 読む・直す・試験を流し直す手は止まらない。 消える道は 2 つ:\n"
        "  (a) 既定は縮める (並列・時計の待ち・重い準備の使い回し)。 縮めて同じ命令を流し直し、 線の内に収まれば消える\n"
        "  (b) 縮める手を試しても縮まらなかった時だけ、 試した手を書いて受け入れる:"
        f' `{accept_command} accept --tried "<試した手>" --before <いつもの秒> --after <縮める手を試した後の秒>`'
        '\n      受け入れは今回の鳴りを消すだけで、 基準は上がらない。 試験そのものが増えた時だけ `--grown "<増えた試験>"` を足すと上がる'
    )


def closing_deny_message(ringing: list[dict], accept_command: str) -> str:
    """鳴りが残っている間に閉じる手を打った時の止める文。 受け入れの命令 (accept_command) が次に受ける 1 件
    (= 一番新しい鳴り) を名指す。"""
    lines = "\n".join(
        f"  {Path(ring['repo']).name}: `{ring['command'][:80]}`{' (' + ring['scope'] + ')' if ring.get('scope') else ''} いつも {ring['base']:.1f}秒 → 今回 {ring['elapsed']:.1f}秒"
        for ring in ringing
    )
    return (
        "試験の時間が、 いつもの時間を越えたまま閉じられません (commit・PR・報告・Deck の done・rollover):\n"
        f"{lines}\n"
        "縮めて同じ命令を流し直し線の内に収める (既定)。 縮める手を試しても縮まらなかった時だけ、"
        f' `{accept_command} accept --tried "<試した手>" --before <いつもの秒> --after <縮める手を試した後の秒>` で受け入れる'
        " (最後に載った 1 件ずつ受ける)。"
    )


def collision_message(repo_name: str, running_seconds: float) -> str:
    """同じ repo の試験が別の session で流れている時に、 後から流す側を止める文。"""
    return (
        f"{repo_name} の試験が {format_duration(running_seconds)} 前から別の session で流れている。"
        "終わってから流すか、 触った所の試験だけを流す。"
    )


def gate_over_row(
    at: datetime, gate_seconds: float, budget_seconds: float, ran: list[str], deferred: list[str],
    selected_by: dict[str, list[str]], machine_state: str, *, source: str = "commit gate",
) -> dict:
    """commit の門と取り込み (`source`) が枠の秒を越えた時の記録の行 (= 時刻・秒・流した試験・持ち越した試験・選びの理由)。
    `selected_by` は試験ごとの、 それを選んだ stage の path。 理由の文は、 持ち越しが在る時と門の他の段が長かった時で分ける。"""
    if deferred:
        reason = (f"{len(deferred)} of {len(ran) + len(deferred)} selected tests did not finish within the {budget_seconds:g}s budget"
                  f" (machine load line: {machine_state}); the template's CI runs them, or run them by hand before pushing")
    else:
        reason = (f"the {source} took {gate_seconds:.0f}s over the {budget_seconds:g}s budget although every selected test finished;"
                  f" the steps outside the tests took the rest (machine load line: {machine_state})")
    return {
        "at": at.isoformat(), "source": source, "gate_seconds": round(gate_seconds, 1), "budget_seconds": budget_seconds,
        "ran": sorted(ran), "deferred": sorted(deferred),
        "selected_by": {test: sorted(paths) for test, paths in sorted(selected_by.items())},
        "reason": reason,
    }


def full_run_reason(command: str) -> str | None:
    """命令の中の `FULL_RUN_REASON=<理由>` の理由 (= 引用の中は読まない。 無い・知らない語なら None)。"""
    found = FULL_RUN_REASON.search(without_text(command))
    return found[1] if found else None


def is_night(now: float) -> bool:
    """時計が夜の窓 (`NIGHT_START_HOUR` 時から `NIGHT_END_HOUR` 時まで) の中か。"""
    hour = datetime.fromtimestamp(now).astimezone().hour
    return hour >= NIGHT_START_HOUR or hour < NIGHT_END_HOUR


def full_run_refusal(reason: str | None, repo_name: str, now: float) -> str | None:
    """全体の流し (`kind=all`) を断る文 (= 通す時は None)。 理由が無い・夜でない `night` は断る。"""
    if reason in (REASON_RELEASE, REASON_OPERATOR) or (reason == REASON_NIGHT and is_night(now)):
        return None
    why = (
        f"`{FULL_RUN_REASON_VARIABLE}={REASON_NIGHT}` は夜 ({NIGHT_START_HOUR} 時から {NIGHT_END_HOUR} 時) の時計の外では通らない。"
        if reason == REASON_NIGHT else "理由が付いていない。"
    )
    return (
        f"{repo_name} の全体の試験 (= 入口の 1 行が kind=all) は毎回は流さない。 {why}\n"
        "触った所の試験は選ぶ口 (= 差分から範囲を選ぶ入口) で流す。 試験の file・`path::名前`・名前の絞り (`bats -f`・`pytest -k`) で名指した呼びは通る。 全体を流すのは次の 3 つの時だけ: "
        f"夜の空いた時 (`{FULL_RUN_REASON_VARIABLE}={REASON_NIGHT}`)・版を切る前 (`{FULL_RUN_REASON_VARIABLE}={REASON_RELEASE}`)・"
        f"操作者の頼み (`{FULL_RUN_REASON_VARIABLE}={REASON_OPERATOR}`) で、 命令の頭に付けて受付の命令を通す。"
    )
