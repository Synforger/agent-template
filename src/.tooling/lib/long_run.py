"""長い前の命令の判定 (= file・状態・外の命令に触らない計算)。

呼ぶのは `hooks/long_run_gate.py`。 命令から鍵の材料 (= 作業の folder と命令の頭) を読み、 記録した秒と今から、
打つ前に止めるか・測り直すか・記録を捨てるかを決め、 返す文を組む。 記録の読み書きと、 git の根・script の更新時刻を
引くのは `long_run_store.py`。
命令の頭は、 `cd`・`pushd`・`export`・`source`・shell の設定だけを変える段 (`set`・`shopt`・`trap`・`umask`・`unset`)・代入だけの段を飛ばした
残りの段で読む。 段の頭の代入と、 後ろの命令をそのまま走らせる包み (`time`・`nohup`・`exec`・`command`・`uv run`) は外す。
どれかの段が script を走らせる (= 解釈系の後ろの最初の語か、 `/` を含むか script の拡張子で終わる命令の名前) なら、 最初のその script の
絶対 path を頭にする。 時間を食うのは script で、 前後の段 (`date`・出力の絞り) は時間を食わないため。 script の無い命令は、 `;`・`&&`・`||` で
区切った命令ごとに pipe の最初の段 (後ろの段は出力の絞りで時間を食わない) の字句を全部 (旗も値も向け先も含む) 区切り ` ; ` と空白 1 つで
繋いだ物にし、 同じ命令を打った時だけ当たる。 最初の段だけで読むと、 `date; 重い命令` の記録が `date` で始まる別の命令を全部止めるため。 字句が `KEY_WORDS_LIMIT` 字を超える時は
`<最初の段の命令の名前> sha1:<字句の sha1 の頭 12 字>` にする (記録の file を膨らませない)。 script の無い命令が heredoc か here-string
(= `<<`) を持つ時は、 字句の後ろに `stdin-sha1:<命令の文字の sha1 の頭 12 字>` を足す。 段の読みは heredoc の中身を落とすので、 足さないと
`python3 - <<'PY'` や `bash -s <<EOF` が中身によらず同じ鍵になり、 1 本の長い記録が中身の違う短い命令を全部止めるため。
打ち切りは、 Claude Code が出す結果の印 (`timedOutAfterMs`) か、 結果か `error` の文の頭で読む。 命令の出力 (stdout・stderr) の中身は
命令の物なので読まない。 打ち切りの文を含む file を表示した命令を、 打ち切りと読まないため。
試験と build (= `test_time.py` の `is_heavy_run` が重いと読む命令) は対象の外で、 試験の時間の門番の記録を真値にする。
`test_time` は読み込みに数 ms かかるので、 記録に当たった時と線を超えた時だけ読む。
段の割り方は `shell_segments.py`。 試験 = tests/test-long-run-gate.sh
"""

from __future__ import annotations

import os

#: 段を飛ばす命令 (= folder か変数か shell の設定を変えるだけで、 長い仕事の頭にならない)。 `set -euo pipefail` を頭に読むと、
#: それで始まる命令が中身によらず全部同じ鍵になり、 別の命令を止める
SKIPPED_HEADS = frozenset(("cd", "pushd", "export", "source", ".", "set", "shopt", "trap", "umask", "unset"))
#: folder を変える命令
FOLDER_HEADS = frozenset(("cd", "pushd"))
#: 後ろの命令をそのまま走らせる包み (= 値を取らない物だけ)
PLAIN_WRAPPERS = frozenset(("time", "nohup", "exec", "command"))
#: 後ろの命令を走らせる 2 語の包み
TWO_WORD_WRAPPERS = (("uv", "run"),)
#: 後ろの最初の語が走らせる script になる解釈系 (= `python3.12` のような版つきの名前も python の頭で読む)
INTERPRETERS = frozenset(("python", "bash", "sh", "zsh", "node", "ruby", "perl"))
PYTHON_PREFIX = "python"
#: 命令の名前がこの拡張子で終われば、 `/` が無くても script (= `uv run x.py` の `x.py`)
SCRIPT_SUFFIXES = (".py", ".sh", ".bash", ".zsh", ".js", ".mjs", ".ts", ".rb", ".pl")
#: 解釈系の旗のうち、 次の語が script でなく中身 (= module の名前か命令の文字列) になる物
INLINE_FLAGS = frozenset(("-m", "-c"))
#: 鍵の字句で段と段の間に置く区切り
SEGMENT_SEPARATOR = ";"
#: Bash の道具の結果の文。 打ち切りで裏へ移された時 (PostToolUse) と、 打ち切りで殺された時 (PostToolUseFailure)
MOVED_ON_TIMEOUT_TEXT = "Command did not complete within its"
KILLED_ON_TIMEOUT_TEXT = "Command timed out after"
#: script でない命令の鍵の字句の長さの上限 (= 記録の `command` に残す字数と同じ)。 超えたら sha1 の頭に縮める
KEY_WORDS_LIMIT = 200
KEY_DIGEST_LENGTH = 12
#: 標準入力に code を渡す形 (= heredoc と here-string) の印と、 その命令の鍵に足す字句の頭
STDIN_CODE_MARK = "<<"
STDIN_KEY_PREFIX = "stdin-sha1:"
SECONDS_PER_DAY = 24 * 60 * 60
MILLISECONDS_PER_SECOND = 1000

#: 打つ前の決め
BEFORE_BLOCK, BEFORE_REMEASURE, BEFORE_EXPIRE = "block", "remeasure", "expire"


class LongRunConfig:
    """門番の設定 (= `hooks/long-run.toml` の値)。 線の秒と、 script でない命令の記録を捨てるまでの日数。"""

    __slots__ = ("line_seconds", "stale_days")

    def __init__(self, line_seconds: float, stale_days: float) -> None:
        self.line_seconds = line_seconds
        self.stale_days = stale_days

    @classmethod
    def from_table(cls, table: dict) -> LongRunConfig | None:
        """toml の表から作る (= 値が正の数でなければ None)。"""
        line, days = table.get("line_seconds"), table.get("stale_days")
        if not all(_is_positive_number(value) for value in (line, days)):
            return None
        return cls(float(line), float(days))


class CommandHead:
    """命令の頭 1 つ。 作業の folder (= 頭の段の前の `cd` を辿った物)・script の絶対 path か、 包みを外した段の字句 (段の間は `;`)。"""

    __slots__ = ("folder", "script", "words")

    def __init__(self, folder: str, *, script: str | None = None, words: tuple[str, ...] = ()) -> None:
        self.folder = folder
        self.script = script
        self.words = words

    def label(self) -> str:
        """鍵と記録に書く頭の名前 (= `script <絶対 path>` か、 字句を空白 1 つで繋いだ物か、 長ければ `<命令> sha1:<頭 12 字>`)。"""
        if self.script:
            return f"script {self.script}"
        joined = " ".join(self.words)
        if len(joined) <= KEY_WORDS_LIMIT:
            return joined
        return f"{self.words[0]} sha1:{_digest(joined)}"


def command_head(command: str, cwd: str) -> CommandHead | None:
    """命令の頭を読む。 script を走らせる段が在れば最初のその script、 無ければ命令ごとの pipe の最初の段の字句 (割れない命令・残る段が無い命令は None)。"""
    from shell_segments import pipelines, without_text

    folder = cwd
    firsts: list[CommandHead] = []
    for stages in pipelines(without_text(command)):
        first: CommandHead | None = None
        for words in stages:
            words = _without_assignments(words)
            if not words:
                continue
            if words[0] in SKIPPED_HEADS:
                if words[0] in FOLDER_HEADS and len(words) >= 2:
                    folder = _absolute(words[1], folder)
                continue
            head = _head_of(_without_wrappers(words), folder)
            if head is not None and head.script:
                return head
            first = first or head
        if first is not None:
            firsts.append(first)
    if not firsts:
        return None
    joined: list[str] = []
    for head in firsts:
        if joined:
            joined.append(SEGMENT_SEPARATOR)
        joined.extend(head.words)
    if STDIN_CODE_MARK in command:
        joined.append(STDIN_KEY_PREFIX + _digest(command))
    return CommandHead(firsts[0].folder, words=tuple(joined))


def key_text(root: str, head: CommandHead) -> str:
    """記録の鍵 (= 作業の folder の git の根か作業の folder と、 頭の名前)。"""
    return f"{root} :: {head.label()}"


def is_out_of_scope(command: str) -> bool:
    """試験か build の命令なら真 (= この門番では記録も止めもしない)。"""
    from test_time import is_heavy_run

    return is_heavy_run(command)


def elapsed_seconds(duration_ms: object) -> float | None:
    """payload の `duration_ms` を秒にする (= 数でない・負の所要は None)。"""
    if isinstance(duration_ms, bool) or not isinstance(duration_ms, (int, float)) or duration_ms < 0:
        return None
    return duration_ms / MILLISECONDS_PER_SECOND


def ended_on_timeout(response: object, error: object) -> bool:
    """Bash の道具の打ち切りで終わったか。 裏へ移された時は結果の `timedOutAfterMs` か結果の文の頭、 殺された時は `error` の文の頭で読む。
    結果の stdout・stderr は命令の出力なので読まない (打ち切りの文を含む file を表示しただけの命令を、 打ち切りと読まない)。"""
    if isinstance(response, dict) and response.get("timedOutAfterMs") is not None:
        return True
    text = response.lstrip() if isinstance(response, str) else ""
    errors = error.lstrip() if isinstance(error, str) else ""
    return text.startswith((MOVED_ON_TIMEOUT_TEXT, KILLED_ON_TIMEOUT_TEXT)) or errors.startswith(KILLED_ON_TIMEOUT_TEXT)


def is_over_line(seconds: float, config: LongRunConfig) -> bool:
    """所要が線を超えたら真。"""
    return seconds > config.line_seconds


def judge_before(record: dict, now: float, script_mtime: float | None, config: LongRunConfig) -> str:
    """記録の在る命令を打つ前の決め。 script の file が記録の後に書き換わっていれば測り直し (= 1 回通す)、
    script でない (= file の時刻を引けない物も含む) 記録が日数を過ぎていれば捨てて通し、 それ以外は止める。"""
    at = record.get("at")
    if not _is_positive_number(at):
        return BEFORE_EXPIRE
    if record.get("script") and script_mtime is not None:
        return BEFORE_REMEASURE if script_mtime > at else BEFORE_BLOCK
    return BEFORE_EXPIRE if now - at > config.stale_days * SECONDS_PER_DAY else BEFORE_BLOCK


def live_records(records: dict, now: float, config: LongRunConfig) -> dict:
    """script でない記録のうち日数を過ぎた物と、 時刻の読めない物を落とした記録 (= 書く時に古い物を一緒に捨てる)。"""
    limit = config.stale_days * SECONDS_PER_DAY
    return {
        key: record for key, record in records.items()
        if isinstance(record, dict) and _is_positive_number(record.get("at"))
        and (record.get("script") or now - record["at"] <= limit)
    }


def new_record(head: CommandHead, command: str, seconds: float, now: float, *, timed_out: bool) -> dict:
    """記録 1 件 (= 秒・時刻・script の path・命令の頭の 200 字・打ち切りで終わったか)。"""
    return {
        "seconds": round(seconds, 1), "at": now, "script": head.script, "command": command[:200], "timed_out": timed_out,
    }


def record_line(seconds: float, config: LongRunConfig) -> str:
    """記録した時に文脈へ返す 1 行。"""
    return (
        f"[long-run] Bash {_shown(seconds)}s を前で打った (線 {_shown(config.line_seconds)}s)。"
        "次から同じ命令は run_in_background で打ち、完了の知らせで受ける"
    )


def block_message(seconds: float) -> str:
    """打つ前に止めた時の文。"""
    return (
        f"前回 {_shown(seconds)}s かかった命令です。run_in_background で打ち、完了の知らせで受けてください。"
        "途中の進みが要る時は Monitor で見ます"
    )


def _head_of(words: list[str], folder: str) -> CommandHead | None:
    """包みを外した段の字句から頭を作る。"""
    if not words:
        return None
    program = words[0]
    if "/" in program or program.endswith(SCRIPT_SUFFIXES):
        return CommandHead(folder, script=_absolute(program, folder))
    if program in INTERPRETERS or program.startswith(PYTHON_PREFIX):
        rest = words[1:]
        while rest and rest[0].startswith("-") and rest[0] not in INLINE_FLAGS:
            rest = rest[1:]
        if rest and rest[0] not in INLINE_FLAGS:
            return CommandHead(folder, script=_absolute(rest[0], folder))
    return CommandHead(folder, words=tuple(words))


def _digest(text: str) -> str:
    """鍵に入れる文字の sha1 の頭 `KEY_DIGEST_LENGTH` 字。"""
    import hashlib

    return hashlib.sha1(text.encode()).hexdigest()[:KEY_DIGEST_LENGTH]


def _without_assignments(words: list[str]) -> list[str]:
    """段の頭の代入 (= `A=1 B=2 命令`) を外した字句。"""
    index = 0
    while index < len(words) and _is_assignment(words[index]):
        index += 1
    return words[index:]


def _without_wrappers(words: list[str]) -> list[str]:
    """後ろの命令をそのまま走らせる包みを外した字句。"""
    rest = list(words)
    while rest:
        if rest[0] in PLAIN_WRAPPERS:
            rest = _without_assignments(rest[1:])
        elif any(tuple(rest[: len(wrapper)]) == wrapper for wrapper in TWO_WORD_WRAPPERS):
            rest = rest[2:]
            while rest and rest[0].startswith("-"):
                rest = rest[1:]
        else:
            break
    return rest


def _is_assignment(word: str) -> bool:
    name, separator, _ = word.partition("=")
    return bool(separator) and name.isidentifier()


def _absolute(path: str, folder: str) -> str:
    return os.path.normpath(os.path.join(folder, os.path.expanduser(path)))


def _is_positive_number(value: object) -> bool:
    return not isinstance(value, bool) and isinstance(value, (int, float)) and value > 0


def _shown(seconds: float) -> str:
    return str(round(seconds))
