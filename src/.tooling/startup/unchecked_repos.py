#!/usr/bin/env python3
"""番人の照合の外にある repo の一覧を、 このタブが読める境界の分だけ起動の検査の行にする。

`startup-status.sh` が起動のたびに呼ぶ (= 起動の検査の `step_unchecked_repos`)。 一覧は番人の doctor が書き
(週次の監査の回と `doctor.sh --machine --save` の時)、 置き場は番人の監査の記録の folder の `unchecked-repos.txt`。
在処は `startup-status.sh` が shell の `guard_place audit-logs` で出し、 `UNCHECKED_REPOS_FILE` で渡す
(= python から番人の部品を呼ばない。 番人は、 命令が走らせる python の中の中身の分からない呼び出しに渡す path を書き先に数え、
境界を読んだタブの起動の検査を止めるため)。 形は 1 行目が `# written <UTC の時刻> by doctor.sh --machine`、 続いて 1 本 1 行の
`outside<TAB><境界の名前><TAB><repo><TAB><理由>`。 境界の名前は、 境界の外なら `-`、 除外の folder なら `_exempt`。
`kept<TAB>…` の行は持ち主がわざと外に置くと決めた repo で、 直す物ではないので数えず、 出さない。
repo の path がもう在らない行も、 直す物が無いので数えず、 出さない (= 一覧は週次の監査の時に書かれ、 次の書き直しまで
消えた repo の行が全タブの起動に出続けるため)。 消えた数は頭の行の括弧に足す。

repo の path は境界の folder の名前を含むので、 path を出すのはこのタブが読める境界の行と `-`・`_exempt` の行だけで、
ほかは数だけにする (= 番人の doctor が画面に出す時と同じ割り方)。 読める境界は入口の番人に訊く (`audit_findings.load_reach`)。
訊けない時は、 境界の行は全部数だけにする。 行の持ち主は振り分けない (= どのタブも、 自分の読める分を見る)。

出す行 (一覧が無い機械では何も出さない):
  unchecked_repos: none (written <時刻>[; <K> listed repo(s) gone])
  unchecked_repos: <N> repo(s) outside the guard's matching (written <時刻>[; <K> listed repo(s) gone])
    repo: <path> (area <名前>; <理由>)      読める行ごと
    <K> more in areas this tab does not read

走らせ方:
  UNCHECKED_REPOS_FILE=<一覧の path> python3 .tooling/startup/unchecked_repos.py
  (`UNCHECKED_REPOS_FILE` が無ければ何も出さない。 `AREA_GUARD_HOOK` で番人の在処を差し替えられる)
"""
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from audit_findings import load_reach  # noqa: E402

# どのタブにも path を出してよい境界の名前 (= 境界の外と、 除外の folder)
OPEN_AREAS = frozenset({"-", "_exempt"})


def list_file() -> Path | None:
    """一覧の在処 (= `UNCHECKED_REPOS_FILE`)。 渡されていなければ None。"""
    named = os.environ.get("UNCHECKED_REPOS_FILE")
    return Path(named) if named else None


def parse(text: str) -> tuple[str, list[tuple[str, str, str]]]:
    """一覧の本文 → (書いた時刻, [(境界, repo, 理由)])。 読めない行は捨てる。"""
    written = "?"
    rows: list[tuple[str, str, str]] = []
    for line in text.splitlines():
        if line.startswith("# written "):
            written = line.split()[2]
            continue
        fields = line.split("\t")
        if len(fields) >= 4 and fields[0] == "outside":
            rows.append((fields[1], fields[2], fields[3]))
    return written, rows


def status_lines(written: str, rows: list[tuple[str, str, str]], reach: set[str] | None, gone_count: int = 0) -> list[str]:
    """一覧のうち在る repo の行から、 このタブに出す行。 `reach` は読める境界 (= 訊けなければ None)、 `gone_count` は消えた repo の数。"""
    when = f"written {written}" + (f"; {gone_count} listed repo(s) gone" if gone_count else "")
    if not rows:
        return [f"unchecked_repos: none ({when})"]
    readable = OPEN_AREAS | (reach or set())
    shown = [row for row in rows if row[0] in readable]
    lines = [f"unchecked_repos: {len(rows)} repo(s) outside the guard's matching ({when})"]
    lines += [f"  repo: {repo} (area {area}; {reason})" for area, repo, reason in shown]
    hidden = len(rows) - len(shown)
    if hidden:
        lines.append(f"  {hidden} more in areas this tab does not read")
    return lines


def main() -> int:
    path = list_file()
    if path is None or not path.is_file():
        return 0
    written, rows = parse(path.read_text(encoding="utf-8", errors="replace"))
    present = [row for row in rows if Path(row[1]).expanduser().exists()]
    print("\n".join(status_lines(written, present, load_reach(), len(rows) - len(present))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
