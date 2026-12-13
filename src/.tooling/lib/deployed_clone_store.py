"""配備の clone の一覧 (`.tooling/startup/deployed-clones.txt`) を読む (= 読み書きの層。 判定は `lib/deployed_clone.py`)。

呼ぶのは `hooks/deployed_clone_gate.py`。 形式は `startup/check-deployed-clones.sh` と同じ: 空白区切りで `<名前> <clone の場所> <追う branch> …`、 `#` 始まりと空行は読み飛ばす。
ここで使うのは 2 列目 (= clone の場所) だけ。 先頭の `~` は home、 `$AGENT_PLATFORM_ROOT` (`${…}` も) は器の根 (= 環境変数、 無ければ `~/agent-platform`) に解く。
file が無い・読めない・列が足りない行は、 clone を 1 つも返さない (= 何も止めない)。 試験は環境変数 `DEPLOYED_CLONES_FILE` で file を差し替える (= `check-deployed-clones.sh` と同じ名前)。
"""
import os

FILE_ENV = "DEPLOYED_CLONES_FILE"
ROOT_ENV = "AGENT_PLATFORM_ROOT"
DEFAULT_ROOT = "~/agent-platform"
CLONE_COLUMN = 1
#: 一覧の file の、 `.tooling/` の下の置き場
RELATIVE_FILE = os.path.join("startup", "deployed-clones.txt")


def clones_file(tooling: str) -> str:
    """一覧の file の path (= 環境変数があればそれ。 無ければ `<tooling>/startup/deployed-clones.txt`)。"""
    return os.environ.get(FILE_ENV) or os.path.join(tooling, RELATIVE_FILE)


def load_clones(path: str) -> list[str]:
    """一覧の file の 2 列目を、 `~` と `$AGENT_PLATFORM_ROOT` を解いた path にして返す (= 読めない時は空)。"""
    try:
        with open(path, encoding="utf-8") as handle:
            lines = handle.read().splitlines()
    except (OSError, ValueError):
        return []
    clones: list[str] = []
    for line in lines:
        columns = line.split()
        if len(columns) > CLONE_COLUMN and not columns[0].startswith("#"):
            clones.append(_expand(columns[CLONE_COLUMN]))
    return clones


def _expand(declared: str) -> str:
    """宣言の書き方の `~` と `$AGENT_PLATFORM_ROOT` を解いた path。"""
    root = os.path.expanduser(os.environ.get(ROOT_ENV) or DEFAULT_ROOT)
    for form in (f"${{{ROOT_ENV}}}", f"${ROOT_ENV}"):
        declared = declared.replace(form, root)
    return os.path.expanduser(declared)
