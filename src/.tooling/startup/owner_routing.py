"""起動の検査の行を、 持ち主の階層で「このタブに出す物」と「ほかの階層の持ち物」に振り分ける判定。 file にも外の命令にも触らない。

`route_by_owner.py` が呼ぶ。 持ち主の対応表は `owner_table.py`。 lib の `tier_paths.py` が import できる path に居る前提。

行は、 字下げの無い頭の行 1 本と、 続く字下げの詳細の行の組。 振り分けは頭の行の名前で決める。

持ち主を「normal」と書く所は型の既定で、 派生の宣言 (`row_owners`) がある行はそちらが勝つ。 宣言が名指せるのは
`owner_table.NORMAL_ROWS` の鍵の行と、 道具を名指す行 `tool_actions(<道具>)`・`template_lag(<道具>)`・`ci_speed(<道具>)`。
道具の行の持ち主は、 派生の宣言、 配備の宣言の道具の持ち主、 normal の順に引く。

- 持ち主の表に無い行 (stale_rules・weekly_audit・children ほか): そのまま出す
- 持ち主の既定が normal の行 (`NORMAL_ROWS`) と、 行が名指す階層が持ち主の tool_actions・template_lag・pending_approval の行: 健全な行はそのまま、
  警告は持ち主のタブだけにそのまま出し、 ほかの階層には `others: <行の名前> <件数> (owner <階層>)` の 1 行にまとめる
- plan_budget の行: 持ち主は行が名指す計画の、 台帳の `owner` の欄の階層。 欄の無い計画と、 計画を名指さない行の持ち主は normal。
  健全な行 (上限まで残りが正か、 起点の前) はそのまま、 警告は持ち主のタブだけにそのまま出し、 ほかの階層は `others:` にまとめる
- dep_audit の行: 道具ごとの問題の行 `dep_audit(<道具>): …` の持ち主は、 tool_actions と同じく行が名指す道具の階層。 全体の行
  `dep_audit: <n> of <m> repo(s) clean …` はそのまま、 結果が無い `NO RUN` は normal が持つ。 警告は持ち主のタブだけにそのまま出し、
  ほかの階層は `others:` にまとめる
- merge_runs の行: 持ち主は行の末尾の `[tier <階層>]` の階層 (= merge を打った checkout の階層)。 健全な行 `merge_runs: ok` はそのまま、
  警告は持ち主のタブだけにそのまま出し、 ほかの階層は `others:` にまとめる
- ci_speed の行: 持ち主は行が名指す道具の階層。 警告ではなく持ち主が読む数字なので、 持ち主のタブにだけそのまま出し、
  ほかの階層では出さず `others:` にも数えない
- parent_hands の行: 持ち主は行が名指す階層。 ci_speed と同じく、 持ち主のタブにだけそのまま出す
- docs-check: FAIL ごとの詳細の行 `  fail: <本文>` で持ち主を決め、 このタブの分だけ数え直す
- duplicates: 組ごとの詳細の行 `  pair: <file> <file>` の 2 つの file の階層を持ち主とし、 2 つの階層にまたがる組は両方の持ち物にする。
  このタブの階層を含む組だけで `dup_pairs` を数え直し、 ほかの組は持ち主の階層ごとに `others:` にまとめる。 組が 0 の行はそのまま出す
- static_capacity: 溢れた階層ごとに持ち主を決め、 このタブの階層の分だけ出す
"""
import re
from collections import Counter
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field

from owner_table import (
    DEP_AUDIT_HEALTHY,
    MERGE_RUNS_HEALTHY,
    NORMAL,
    NORMAL_ROWS,
    PLAN_BUDGET_HEALTHY,
    TEMPLATE_LAG_HEALTHY,
    TOOL_ACTIONS_HEALTHY,
)
from tier_paths import tier_prefix

ROW_NAME = re.compile(r"[A-Za-z][\w-]*")
# A line that names one tool: the tool's owner is the line's owner
TOOL_NAME = re.compile(r"^(?:tool_actions|template_lag|ci_speed|dep_audit)\((?P<tool>[^)]+)\)")
PENDING_ROW = re.compile(r"^pending_approval: \S+ (?P<tier>.+)$")
PENDING_HEALTHY = r"^pending_approval: none"
# `merge_runs(<repo>): RED … [tier <階層>]` の末尾の持ち主
MERGE_TIER = re.compile(r"\[tier (?P<tier>[^\]]+)\]\s*$")
HANDS_ROW = re.compile(r"^parent_hands: (?P<tier>\S+) ")
PLAN_ROW = re.compile(r"^plan_budget\((?P<account>[^)]+)\): (?P<rest>.*)$")
PAIR_COUNT = re.compile(r"dup_pairs=\d+")
PAIR_DETAIL_PREFIX = "pair: "
FAIL_COUNT = re.compile(r"FAIL: \d+")
FAIL_DETAIL_PREFIX = "fail: "
OVERFLOW_LINE = re.compile(r"^  - (?P<name>.+?)(?P<skills> skills listing)?: \d+ B > \d+ B$")
AGENT_PARENT_NAME = "agent parent"
# docs-check の本文から path を拾う。 `/` を含み、 引用符・括弧・矢印・区切りで切れる 1 語
PATH_TOKEN = re.compile(r"[^\s`'\"()\[\],;:→]+/[^\s`'\"()\[\],;:→]*")
FAIL_TEXT_LIMIT = 200
HIDDEN_OWNER = "(別の境界)"


@dataclass
class Row:
    """頭の行 1 本と、 続く字下げの行。"""

    head: str
    detail: list[str] = field(default_factory=list)

    def lines(self) -> list[str]:
        return [self.head, *self.detail]


@dataclass
class Routed:
    """振り分けた結果。 このタブに出す行と、 ほかの階層の持ち物の (行の名前, 持ち主) ごとの数。"""

    lines: list[str]
    others: Counter[tuple[str, str]]


def split_rows(text: str) -> list[Row]:
    """出力の本文を、 頭の行と詳細の組に割る。 空行は捨てる。"""
    rows: list[Row] = []
    for line in text.splitlines():
        if not line.strip():
            continue
        if line[0].isspace() and rows:
            rows[-1].detail.append(line)
        else:
            rows.append(Row(line))
    return rows


def row_name(head: str) -> str:
    """頭の行の名前 (`docs-check: …` → `docs-check`、 `clone_deploy(x): …` → `clone_deploy`)。"""
    found = ROW_NAME.match(head)
    return found.group(0) if found else ""


def capacity_owner(display_name: str) -> str:
    """static_capacity の溢れの表示名から持ち主の階層。 表示名は `agent parent` (= normal) か、 階層の path そのまま。"""
    return NORMAL if display_name == AGENT_PARENT_NAME else display_name


def capacity_files(tier: str, profiles: Sequence[str], shared: Sequence[str]) -> list[str]:
    """階層の常時 load の file。 check-static-capacity.sh が数える物と同じ組。

    `profiles` は操作者を紹介する file、 `shared` は全部のエージェントが共有する file で、 どちらも根の組だけに入る
    (`lib/load_list.py` が返す物を呼び手が渡す)。"""
    if tier == NORMAL:
        return ["CLAUDE.md", *profiles, *shared, "rules/always.md"]
    return [f"{tier}/_README.md", f"{tier}/rules/always.md"]


def docs_fail_owner(message: str, tiers: frozenset[str]) -> str:
    """docs-check の FAIL の本文から持ち主を決める。 本文の path を含む一番深い階層、 どこにも入らなければ normal。"""
    overflow = OVERFLOW_LINE.match(f"  - {message}")
    if overflow:
        return capacity_owner(overflow["name"])
    deepest: tuple[str, ...] = ()
    for token in PATH_TOKEN.findall(message):
        prefix = tier_prefix([*token.split("/"), ""])
        # 実在しない階層名は、 実在する一番近い親の階層まで戻す
        while prefix and "/".join(prefix) not in tiers:
            prefix = prefix[:-2]
        if len(prefix) > len(deepest):
            deepest = prefix
    return "/".join(deepest) if deepest else NORMAL


def tool_owner(head: str, tool_owners: dict[str, str], row_owners: dict[str, str]) -> str:
    """`tool_actions(<道具>): …`・`template_lag(<道具>): …`・`ci_speed(<道具>): …`・`dep_audit(<道具>): …` の持ち主。

    派生の宣言がその行を名指していればその階層、 無ければ道具の持ち主、 どちらにも書かれていなければ normal。"""
    found = TOOL_NAME.match(head)
    if not found:
        return NORMAL
    return row_owners.get(found.group(0), tool_owners.get(found["tool"], NORMAL))


def pending_owner(head: str) -> str:
    """`pending_approval: guard.scope <階層>` の持ち主で、 行が名指す階層。"""
    found = PENDING_ROW.match(head)
    return found["tier"] if found else NORMAL


def hands_owner(head: str) -> str:
    """`parent_hands: <階層> 7d …` の持ち主で、 行が名指す階層。 読めない行は normal。"""
    found = HANDS_ROW.match(head)
    return found["tier"] if found else NORMAL


def merge_runs_owner(head: str) -> str:
    """`merge_runs(<repo>): … [tier <階層>]` の持ち主で、 merge を打った階層。 欄の無い行は normal。"""
    found = MERGE_TIER.search(head)
    return found["tier"].strip("/") or NORMAL if found else NORMAL


def plan_owner(head: str, plan_owners: dict[tuple[str, str], str]) -> str:
    """`plan_budget(<口座>): <計画> …` の持ち主で、 台帳のその計画の `owner`。 台帳に無い計画と、 計画を名指さない行は normal。

    計画の名前は空白を含みうるので、 行の本文の頭に `<名前> ` で当たる一番長い名前を取る。"""
    found = PLAN_ROW.match(head)
    if not found:
        return NORMAL
    names = [name for account, name in plan_owners if account == found["account"] and found["rest"].startswith(f"{name} ")]
    return plan_owners[(found["account"], max(names, key=len))] if names else NORMAL


def file_owner(path: str) -> str:
    """agent の folder からの file の path を持つ階層。 階層の外の file は normal。"""
    prefix = tier_prefix(path.split("/"))
    return "/".join(prefix) if prefix else NORMAL


def route_plain(row: Row, name: str, owner: str, healthy: str, me: str, routed: Routed) -> None:
    """健全な行と、 持ち主が自分の警告はそのまま。 ほかの階層の警告は数えるだけ。"""
    if owner == me or re.match(healthy, row.head):
        routed.lines += row.lines()
    else:
        routed.others[(name, owner)] += 1


def route_docs(row: Row, me: str, tiers: frozenset[str], routed: Routed) -> None:
    """docs-check の頭の行の FAIL を、 このタブの階層の分に数え直す。 詳細の無い行はそのまま。"""
    fails = [line.strip().removeprefix(FAIL_DETAIL_PREFIX) for line in row.detail
             if line.strip().startswith(FAIL_DETAIL_PREFIX)]
    if not fails or not FAIL_COUNT.search(row.head):
        routed.lines += row.lines()
        return
    mine: list[str] = []
    for message in fails:
        owner = docs_fail_owner(message, tiers)
        if owner == me:
            mine.append(message)
        else:
            routed.others[("docs-check", owner)] += 1
    routed.lines.append(FAIL_COUNT.sub(f"FAIL: {len(mine)}", row.head).rstrip())
    routed.lines += [f"  {FAIL_DETAIL_PREFIX}{message[:FAIL_TEXT_LIMIT]}" for message in mine]


def route_duplicates(row: Row, me: str, routed: Routed) -> None:
    """duplicates の頭の行の組を、 このタブの階層を含む組だけに数え直す。 組の詳細の無い行はそのまま。"""
    pairs = [line.strip().removeprefix(PAIR_DETAIL_PREFIX) for line in row.detail
             if line.strip().startswith(PAIR_DETAIL_PREFIX)]
    if not pairs or not PAIR_COUNT.search(row.head):
        routed.lines += row.lines()
        return
    mine: list[str] = []
    for pair in pairs:
        owners = {file_owner(path) for path in pair.split()}
        if me in owners:
            mine.append(pair)
            continue
        for owner in sorted(owners):
            routed.others[("duplicates", owner)] += 1
    if not mine:
        return
    routed.lines.append(PAIR_COUNT.sub(f"dup_pairs={len(mine)}", row.head))
    routed.lines += [f"  {PAIR_DETAIL_PREFIX}{pair}" for pair in mine]


def route_capacity(row: Row, me: str, capacity_detail: Callable[[str, bool], list[str]], routed: Routed) -> None:
    """static_capacity の溢れを、 このタブの階層の分だけにする。 詳細 (削減候補) はこのタブの階層の分を引き直す。"""
    overflows = [(found, line) for line in row.detail if (found := OVERFLOW_LINE.match(line))]
    if not overflows:
        routed.lines += row.lines()
        return
    mine_lines: list[str] = []
    kinds: set[bool] = set()  # False = 常時 load の溢れ、 True = skill の一覧の溢れ
    for found, line in overflows:
        owner = capacity_owner(found["name"])
        if owner == me:
            mine_lines.append(line)
            kinds.add(bool(found["skills"]))
        else:
            routed.others[("static_capacity", owner)] += 1
    if not mine_lines:
        routed.lines.append(f"static_capacity: OK (this tab's tier is within limits; {len(overflows)} over limit"
                            " elsewhere, listed under others:)")
        return
    routed.lines.append(f"static_capacity: {len(mine_lines)} tier(s) over limit")
    routed.lines += mine_lines
    for is_skills in sorted(kinds):
        routed.lines += capacity_detail(me, is_skills)


def route(text: str, me: str, tiers: frozenset[str], capacity_detail: Callable[[str, bool], list[str]],
          tool_owners: dict[str, str], plan_owners: dict[tuple[str, str], str], row_owners: dict[str, str]) -> Routed:
    """出力の本文を、 階層 `me` のタブ向けに振り分ける。

    `tool_owners` は道具の名前 → その道具を持つ階層で、 deployed-clones.txt の 4 列目。
    `plan_owners` は (口座, 計画の名前) → その計画を回す階層で、 台帳の `[[plans]]` の `owner` の欄。 欄の無い計画は載せない。
    `row_owners` は行の名前 → 持ち主の階層で、 派生の宣言 row-owners.txt。
    `capacity_detail(階層, skill の一覧か)` は溢れた階層の削減候補の行を返す。 外の命令を呼ぶので呼び手が渡す。"""
    routed = Routed([], Counter())
    for row in split_rows(text):
        name = row_name(row.head)
        if name == "docs-check":
            route_docs(row, me, tiers, routed)
        elif name == "duplicates":
            route_duplicates(row, me, routed)
        elif name == "static_capacity":
            route_capacity(row, me, capacity_detail, routed)
        elif name == "plan_budget":
            route_plain(row, name, plan_owner(row.head, plan_owners), PLAN_BUDGET_HEALTHY, me, routed)
        elif name == "tool_actions":
            route_plain(row, name, tool_owner(row.head, tool_owners, row_owners), TOOL_ACTIONS_HEALTHY, me, routed)
        elif name == "ci_speed":
            if tool_owner(row.head, tool_owners, row_owners) == me:
                routed.lines += row.lines()
        elif name == "parent_hands":
            if hands_owner(row.head) == me:
                routed.lines += row.lines()
        elif name == "merge_runs":
            route_plain(row, name, merge_runs_owner(row.head), MERGE_RUNS_HEALTHY, me, routed)
        elif name == "dep_audit":
            route_plain(row, name, tool_owner(row.head, tool_owners, row_owners), DEP_AUDIT_HEALTHY, me, routed)
        elif name == "template_lag":
            route_plain(row, name, tool_owner(row.head, tool_owners, row_owners), TEMPLATE_LAG_HEALTHY, me, routed)
        elif name == "pending_approval":
            route_plain(row, name, pending_owner(row.head), PENDING_HEALTHY, me, routed)
        elif name in NORMAL_ROWS:
            route_plain(row, name, row_owners.get(name, NORMAL), NORMAL_ROWS[name], me, routed)
        else:
            routed.lines += row.lines()
    return routed


def others_lines(others: Counter[tuple[str, str]], is_readable: Callable[[str], bool]) -> list[str]:
    """ほかの階層の持ち物を `others:` の行にする。 このタブが読めない階層の名前は伏せる。"""
    lines = []
    for (name, owner), count in others.items():
        shown = owner if owner == NORMAL or is_readable(owner) else HIDDEN_OWNER
        lines.append(f"others: {name} {count} (owner {shown})")
    return lines
