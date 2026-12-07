#!/usr/bin/env python3
"""番人が名乗りの検査をかけ、 締めの commit で初めて止まる階層を、 起動の検査の行にする。

`startup-status.sh` が起動のたびに呼ぶ (= 起動の検査の `step_pending_approvals`)。 階層の列挙は `tier_paths.py`。
行の持ち主はその階層で、 `owner_routing.py` がその階層のタブにだけ出す (= ほかの階層の分は `others:` へ)。

見つける形は今 1 つ。 階層 (= org・project・subproject) の folder が自分の `.git` を持ち (= エージェントの git から外した階層)、 その repo を番人が
名乗りの検査をかける種類 (`no-remote`・`enforced`・`synforger`) と判定する。 その repo ではエージェントの名前の commit が止まる。
種類は番人の `dispatcher::detect_repo_kind` に訊き、 判定は持たない (= 番人の決めが変われば、 この段もそれに付いて行く)。
訊くのは shell の `guard_repo_kind` (`.tooling/lib/guard-place.sh`) で、 この file は番人の部品を呼ばない
(= 番人は、 命令が走らせる python の中の中身の分からない呼び出しに渡す path を書き先に数え、 境界を読んだタブの起動の検査を止めるため)。
なので 2 段で動く。 `--own-repos` が自分の `.git` を持つ階層を 1 行 1 つ出し、 shell がそれぞれの種類を訊いて
`<階層><TAB><種類>` の行にし、 引数なしの回が標準入力からそれを読んで行を出す。
番人の部品の在処は `GUARD_DISPATCHER_COMMON` で差し替えられ、 部品が無い機械では種類が空になり何も当たらない。

出す行:
  pending_approval: guard.scope <階層>   当たる階層ごとに 1 行
  pending_approval: none                 当たる階層が無い

走らせ方 (= `startup-status.sh` の `step_pending_approvals` と同じ):
  python3 .tooling/startup/pending_approvals.py --root <agent の folder> --own-repos \
    | while IFS= read -r tier; do printf '%s\t%s\n' "$tier" "$(guard_repo_kind "<agent の folder>/$tier")"; done \
    | python3 .tooling/startup/pending_approvals.py --root <agent の folder>
"""
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from tier_paths import tier_folders  # noqa: E402

GIT_TIMEOUT_SEC = 10
SCOPE_KEY = "guard.scope"
# 番人が名乗り (= 個人の名前) の検査をかける repo の種類
CHECKED_KINDS = frozenset({"no-remote", "enforced", "synforger"})


def git_output(folder: Path, *args: str) -> str:
    """`git -C <folder> <args>` の標準出力 (= 動かせない・失敗・超過は空)。"""
    try:
        done = subprocess.run(["git", "-C", str(folder), *args], capture_output=True, text=True,
                              timeout=GIT_TIMEOUT_SEC, check=False)
    except (OSError, subprocess.SubprocessError):
        return ""
    return done.stdout.strip() if done.returncode == 0 else ""


def is_own_repo(folder: Path) -> bool:
    """階層の folder が自分の repo の一番上か。"""
    top_level = git_output(folder, "rev-parse", "--show-toplevel")
    return bool(top_level) and Path(top_level).resolve() == folder.resolve()


def pending_tiers(lines: list[str]) -> list[str]:
    """`<階層><TAB><種類>` の行 → 番人が名乗りの検査をかける階層。 読めない行は捨てる。"""
    rows = (line.split("\t") for line in lines)
    return [row[0] for row in rows if len(row) == 2 and row[1].strip() in CHECKED_KINDS]


def main(argv: list[str]) -> int:
    root = Path(argv[1]) if argv[:1] == ["--root"] and len(argv) > 1 else Path(__file__).resolve().parents[2]
    if "--own-repos" in argv:
        for folder in tier_folders(root):
            if is_own_repo(folder):
                print(folder.relative_to(root).as_posix())
        return 0
    pending = pending_tiers(sys.stdin.read().splitlines())
    for tier in pending:
        print(f"pending_approval: {SCOPE_KEY} {tier}")
    if not pending:
        print("pending_approval: none")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
