"""もう 1 台の機械だけが知る名前を、 平文を書かずに伏せる・見つける部品。 呼ぶのは `peer_terms_scan.py` (= commit の番人の入口)、
`session-end/extract-operator-words.py` (= 締めの伏せ)、 `startup/anon-dist-local.sh` (= 一覧の書き出し)。

git に載せない階層の名前は、 その機械の folder からしか出ない。 そこで各機械が自分だけが知る名前を **塩つきの hash** の
一覧にして git へ置き (`rules/local-terms/<機械の名前>.txt`)、 もう 1 台はその一覧で自分の知らない名前を伏せ・止める。
一覧に平文の名前は 1 つも書かない (= 語の文字数と hash だけ。 行は並べ替えて、 語の順も漏れない)。

一覧の形:
    # hashed names only this machine's folders know (.tooling/lib/peer_terms.py); no name is written here
    salt <32 桁の hex>
    <正規化した語の文字数> <sha256(salt + 正規化した語) の hex>

正規化は `unicodedata.normalize("NFKC", s).casefold()`。 突き合わせは、 正規化した text の、 一覧に在る文字数の窓を全部
hash して行う。 語が英数字 (`[0-9a-z_]`) だけなら、 前後の文字が `[0-9a-z_]` でない時だけ当てる (= 語の一部では止めない)。
当たりの位置は、 正規化の前の text の位置で返す。 位置を持てない時 (= 正規化が文字をまたいで組み替える) は text 全体を当たりにする。
"""

from __future__ import annotations

import hashlib
import os
import re
import secrets
import subprocess
import unicodedata
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import NamedTuple

LIST_FOLDER = Path("rules") / "local-terms"
PC_LABELS = Path(".tooling") / "startup" / "pc-labels.txt"
# 機械の名前を引く時の hostname を決める環境変数 (= 試験が架空の機械を名乗る口。 無ければ scutil / hostname)
HOST_ENV = "PEER_TERMS_HOST"
SALT_HEX_LENGTH = 32
HASH_HEX_LENGTH = 64
LIST_HEADER = "# hashed names only this machine's folders know (.tooling/lib/peer_terms.py); no name is written here"
SALT_LINE = re.compile(rf"salt ([0-9a-f]{{{SALT_HEX_LENGTH}}})")
ENTRY_LINE = re.compile(rf"([1-9][0-9]*) ([0-9a-f]{{{HASH_HEX_LENGTH}}})")
WORD_CHARS = re.compile(r"[0-9a-z_]+")
# 直前の文字と組み合わさって 1 つの文字になる物 (= 結合記号・半角の濁点・ハングルの母音と終声)
HALFWIDTH_MARKS = "ﾞﾟ"
HANGUL_TAIL_FIRST, HANGUL_TAIL_LAST = "ᅠ", "ᇿ"


class Hit(NamedTuple):
    """当たり 1 件。 `start`・`end` は渡した text の位置 (= 半開区間)、 `machine` は一覧を書いた機械の名前。"""

    start: int
    end: int
    machine: str


@dataclass(frozen=True)
class PeerList:
    """もう 1 台の機械の一覧 1 本。 `hashes` は語の文字数ごとの hash の集まり。"""

    machine: str
    salt: str
    hashes: dict[int, frozenset[str]]


@dataclass(frozen=True)
class _Normalized:
    """正規化した text と、 その 1 文字ごとの元の text の位置 (`starts[i]` から `ends[i]` まで)。"""

    text: str
    starts: Sequence[int]
    ends: Sequence[int]


def normalize(text: str) -> str:
    """一覧に載せる・突き合わせる時の語の正規形。"""
    return unicodedata.normalize("NFKC", text).casefold()


def digest(salt: str, word: str) -> str:
    """正規化した語の hash (= 塩を前に付けた sha256 の hex)。"""
    return hashlib.sha256((salt + word).encode("utf-8", "surrogatepass")).hexdigest()


def export(names: Iterable[str], path: Path) -> bool:
    """`names` の一覧を `path` へ書く。 中身が変わった時だけ True。 塩は file が在って読めればそれを使い続ける。"""
    salt = _salt_of(path) or secrets.token_hex(SALT_HEX_LENGTH // 2)
    words = {normalize(name).strip() for name in names}
    entries = sorted(f"{len(word)} {digest(salt, word)}" for word in words if word)
    content = "\n".join([LIST_HEADER, f"salt {salt}", *entries]) + "\n"
    if path.is_file() and path.read_text(encoding="utf-8") == content:
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    scratch = path.with_name(f".{path.name}.writing")
    scratch.write_text(content, encoding="utf-8")
    scratch.replace(path)
    return True


def load_peers(root: Path, own: str | None) -> list[PeerList]:
    """`root` の `rules/local-terms/` にある、 `own` 以外の機械の一覧を全部。 形の崩れた一覧は `ValueError` (= どの file の何行目か付き)。"""
    folder = root / LIST_FOLDER
    paths = sorted(folder.glob("*.txt")) if folder.is_dir() else []
    return [_read_list(path) for path in paths if path.stem != own]


def own_machine(root: Path) -> str | None:
    """この機械の名前 (= `pc-labels.txt` で hostname から引く。 起動の検査の `PC:` の行と同じ出どころ)。 引けなければ None。"""
    labels = root / PC_LABELS
    if not labels.is_file():
        return None
    host = os.environ.get(HOST_ENV) or _hostname()
    for line in labels.read_text(encoding="utf-8").splitlines():
        fields = line.split()
        if len(fields) >= 2 and not line.lstrip().startswith("#") and fields[0] == host:
            return fields[1]
    return None


def find_hits(text: str, peers: Sequence[PeerList]) -> list[Hit]:
    """`text` の中の、 一覧に在る名前の当たりを全部 (= 位置順)。"""
    if not any(peer.hashes for peer in peers):
        return []
    normalized = _normalize_with_positions(text)
    body = normalized.text
    # 窓の両端が空白の物は、 名前になり得ない (= 書き出しで前後の空白を落とす)ので hash しない。 1 窓ごとの手間が全体の所要を決める
    blocked = [character.isspace() for character in body]
    encoded = body.encode("utf-8", "surrogatepass") if body.isascii() else None
    hits: set[Hit] = set()
    for peer in peers:
        prefix = peer.salt.encode("ascii")
        for length, known in peer.hashes.items():
            for start in range(len(body) - length + 1):
                if blocked[start] or blocked[start + length - 1]:
                    continue
                chunk = encoded[start : start + length] if encoded is not None else body[start : start + length].encode("utf-8", "surrogatepass")
                if hashlib.sha256(prefix + chunk).hexdigest() not in known:
                    continue
                window = body[start : start + length]
                if "\n" not in window and _is_whole_word(body, start, length, window):
                    hits.add(Hit(normalized.starts[start], normalized.ends[start + length - 1], peer.machine))
    return sorted(hits)


def find(text: str, peers: Sequence[PeerList]) -> list[tuple[int, int]]:
    """`text` の中の、 一覧に在る名前の位置 (= 開始, 終わり の半開区間。 位置順で、 同じ位置は 1 つ)。"""
    return sorted({(hit.start, hit.end) for hit in find_hits(text, peers)})


def mask(text: str, peers: Sequence[PeerList], label: str) -> str:
    """`text` の、 一覧に在る名前の当たりを `label` に置き換えた写し (= 重なる当たりは 1 つの `label` にする)。"""
    pieces: list[str] = []
    cursor = 0
    for start, end in find(text, peers):
        if start >= cursor:
            pieces.append(text[cursor:start])
            pieces.append(label)
            cursor = end
        elif end > cursor:
            cursor = end
    pieces.append(text[cursor:])
    return "".join(pieces)


def _hostname() -> str:
    for command in (["scutil", "--get", "LocalHostName"], ["hostname", "-s"]):
        try:
            done = subprocess.run(command, capture_output=True, encoding="utf-8", check=True)
        except (OSError, subprocess.CalledProcessError):
            continue
        return done.stdout.strip()
    return ""


def _salt_of(path: Path) -> str | None:
    if not path.is_file():
        return None
    for line in path.read_text(encoding="utf-8").splitlines():
        if match := SALT_LINE.fullmatch(line):
            return match.group(1)
    return None


def _read_list(path: Path) -> PeerList:
    salt: str | None = None
    hashes: dict[int, set[str]] = {}
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        if not line.strip() or line.startswith("#"):
            continue
        if salt is None and (match := SALT_LINE.fullmatch(line)):
            salt = match.group(1)
        elif match := ENTRY_LINE.fullmatch(line):
            hashes.setdefault(int(match.group(1)), set()).add(match.group(2))
        else:
            raise ValueError(f"{path}:{number}: not a salt line or a '<length> <hash>' line")
    if salt is None:
        raise ValueError(f"{path}: no salt line")
    return PeerList(path.stem, salt, {length: frozenset(found) for length, found in hashes.items()})


def _is_whole_word(body: str, start: int, length: int, window: str) -> bool:
    """英数字だけの語は、 前後が英数字でない時だけ当てる。 それ以外の語は、 どこに在っても当てる。"""
    if not WORD_CHARS.fullmatch(window):
        return True
    before = body[start - 1] if start > 0 else ""
    after = body[start + length] if start + length < len(body) else ""
    return not (WORD_CHARS.fullmatch(before) or WORD_CHARS.fullmatch(after))


def _normalize_with_positions(text: str) -> _Normalized:
    if text.isascii():
        return _Normalized(text.lower(), range(len(text)), range(1, len(text) + 1))
    starts: list[int] = []
    ends: list[int] = []
    pieces: list[str] = []
    for begin, finish in _cluster_bounds(text):
        piece = _normalize_cluster(text[begin:finish])
        pieces.append(piece)
        starts.extend([begin] * len(piece))
        ends.extend([finish] * len(piece))
    whole = normalize(text)
    if "".join(pieces) == whole:
        return _Normalized(whole, starts, ends)
    # 正規化が文字のかたまりをまたいで組み替えた: 位置を持てないので text 全体を当たりにする
    return _Normalized(whole, [0] * len(whole), [len(text)] * len(whole))


@lru_cache(maxsize=4096)
def _normalize_cluster(cluster: str) -> str:
    return normalize(cluster)


def _continues_cluster(character: str) -> bool:
    return unicodedata.combining(character) != 0 or character in HALFWIDTH_MARKS or HANGUL_TAIL_FIRST <= character <= HANGUL_TAIL_LAST


def _cluster_bounds(text: str) -> list[tuple[int, int]]:
    """基になる 1 文字と、 後ろに付く結合記号までを 1 つにした、 text の区切り。"""
    bounds: list[tuple[int, int]] = []
    begin = 0
    for index in range(1, len(text) + 1):
        if index == len(text) or not _continues_cluster(text[index]):
            bounds.append((begin, index))
            begin = index
    return bounds
