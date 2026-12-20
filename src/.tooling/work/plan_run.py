"""計画を回す時に手で呼ぶ道具の入口。予算の今・会話ごとの量・開いたままの物を、素の値で出す。

  python3 .tooling/work/plan_run.py budget                 口座の台帳の計画ごとに、起点から使った公式の % と上限までの残り、会話から積んだ見当
  python3 .tooling/work/plan_run.py cost --since <時刻>     その時刻から後の会話を重い順に (タブの題と、分かれば %)
  python3 .tooling/work/plan_run.py cost --tab <id[,id...]>  名指したタブと子・子の子の会話の合計を $ と 7 日枠の % の 1 行で (`--since` が無ければ今の窓の頭から)
  python3 .tooling/work/plan_run.py leftovers [--no-pr]     今の段 (AGENT_TIER) が持つ repo に開いたまま残る branch・worktree・stash・書きかけ・PR (持ち主の表は設定の `[leftovers]` の owners、 意図して残す物は `[[leftovers.keep]]`)
  python3 .tooling/work/plan_run.py status                 頭に 操作者が担当の Deck の行の 1 行、設定の計画の単位の表から波ごとの ✅/⬜ の木と数 (実績と、その中央値つき)
  python3 .tooling/work/plan_run.py status <計画の md> [--account <口座>]  計画の消費: 単位ごとの見込み (見積もりの %)・実績 (始まりと終わりの間のそのタブと子の会話の 7 日枠の %)・状態、見込みと実績の計、台帳の計画の上限までの残り、終わった単位の 実績 ÷ 見込み (2 倍超に印)、読めなかった行の数。量は % だけ
  python3 .tooling/work/plan_run.py unit start <番号> [--plan <計画の md>]  単位に入った時刻とタブを記録する (`--at <時刻>` で打ち忘れた時刻を当て、`--tab <id>` で数えるタブを名指す。頭のタブから単位を並べて回す時は、単位ごとに子のタブを名指して実績が重ならないようにする)。打ったタブの口座の台帳の計画のどれかが公式の % ≥ 上限の間は、記録を書かず理由を出して終了コード 1。`--plan` があれば番号は `status <計画の md>` と同じ読み手でその md から引き、記録にその計画の path を残す (end にも同じ --plan を渡す。`status` はその計画の行だけを数える)
  python3 .tooling/work/plan_run.py unit end <番号> [--plan <計画の md>]  単位を閉じ、始まりからの、そのタブと子のタブの会話の量を実績 ($ と公式の %) で記録する
  python3 .tooling/work/plan_run.py session [<session id か記録の path>]  会話 1 本の重さの 3 つの見方 (token の内訳・失敗と結果の無い呼び・文脈が跳ねた所)。無指定は走っている session (無ければこの agent の一番新しい会話)。階層の持ち物でない記録は読まない
  python3 .tooling/work/plan_run.py effect <決まりの ID か skill の名前> --at <日付> [--days N]  その日の前と後の同じ長さ (既定 7 日) の、1 会話あたりの「？」と、決まりの効いた・違反の数か skill の呼ばれた数

設定は隣の plan-run.toml (`--config` で差し替え)、7 日の窓の割り振りは設定の隣の `ledgers/<口座>.toml` (lib/plan_ledger.py)、
model ごとの単価は隣の model-prices.toml。線を越えて止めるのは `unit start` だけ (lib/budget_gate.py)。ほかは読むだけ。
2 台で使う口座 (設定の `[yardstick]` の `shared_accounts`) は、公式の % が 2 台の合計なので、別の機械の $ も聞いて
2 台の $ の和で 1% あたりの $ を出す。別の機械は設定の `peer` で、書かない時は client の設定の `agent_message_peers` の鍵が 1 つの時だけその鍵。
聞けない時と相手が決まらない時はこの機械の $ だけで割り、$ を直した % は上限として「≤」を付けて出す。
書くのは、出すのに数秒かかる物差しの覚え (lib/yardstick_store.py) と、単位の始まりと終わりの記録 (lib/unit_runs.py) だけ。
引数を読んで lib の判定と読みを呼ぶだけの file で、呼ぶのは人とエージェント。
"""

import argparse
import os
import sys
import time
import tomllib
from collections import defaultdict
from dataclasses import dataclass
from datetime import date, datetime
from pathlib import Path

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))

import budget_gate  # noqa: E402
import deployed_clone_store  # noqa: E402
import leftover_keep  # noqa: E402
import operator_deck  # noqa: E402
import pc_label  # noqa: E402
import plan_cost  # noqa: E402
import plan_ledger  # noqa: E402
import plan_units  # noqa: E402
import repo_leftovers  # noqa: E402
import rule_effect  # noqa: E402
import session_views  # noqa: E402
import unit_runs  # noqa: E402
import usage_cost  # noqa: E402
import usage_records  # noqa: E402
import usage_window  # noqa: E402
import yardstick_store  # noqa: E402

AGENT_ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
DEFAULT_CONFIG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "plan-run.toml")
DEFAULT_PRICES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "model-prices.toml")
DEFAULT_TOP = 20
TOOLING = os.path.join(AGENT_ROOT, ".tooling")


@dataclass(frozen=True)
class Yardstick:
    """物差し: 1% あたりの $ (出せない時は None)・出どころの 1 文 (出せない時は理由)・この値で $ を直した % の前に付ける印・
    割られる $ に別の機械の分が入っているか。"""

    usd: float | None
    note: str
    bound: str = ""
    has_peer_cost: bool = False


@dataclass(frozen=True)
class TabUse:
    """タブと子の会話の、ある間の量: 会話の本数・$・口座・7 日枠の % (物差しが出せない時は None)・使った物差し。"""

    sessions: int
    cost: float
    account: str
    pct: float | None
    stick: Yardstick


def main() -> int:
    parser = argparse.ArgumentParser(description="Budget, per-session cost and leftovers for a running plan.")
    parser.add_argument("--config", default=DEFAULT_CONFIG)
    parser.add_argument("--prices", default=DEFAULT_PRICES)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("budget")
    cost = commands.add_parser("cost")
    cost.add_argument("--since", help="ISO time, e.g. 2026-11-28T18:00:00+09:00 (optional with --tab: start of the current 7-day window)")
    cost.add_argument("--tab", help="tab ids, comma separated: one total for these tabs and their descendants")
    cost.add_argument("--account", default="personal")
    cost.add_argument("--top", type=int, default=DEFAULT_TOP)
    leftovers = commands.add_parser("leftovers")
    leftovers.add_argument("--no-pr", action="store_true")
    status = commands.add_parser("status")
    status.add_argument("plan", nargs="?", help="plan md with a units table (columns 単位 and 見積もり): print the plan's cost; without it, the tree of the plan named in the settings")
    status.add_argument("--account", default="personal", help="account whose ledger gives the cap line (with a plan md)")
    unit = commands.add_parser("unit")
    unit.add_argument("action", choices=("start", "end"))
    unit.add_argument("unit_id")
    unit.add_argument("--at", help="ISO time instead of now, e.g. 2026-11-29T15:45:00+09:00")
    unit.add_argument("--plan", help="plan md with a units table (columns 単位 and 見積もり): take the unit number from it, as status <plan md> does, and record the unit under it (pass the same --plan to end). Without it, the plan named in the settings")
    unit.add_argument("--tab", help="start only: count this tab and its descendants instead of the tab running the command (units run side by side from one head tab)")
    session = commands.add_parser("session")
    session.add_argument("record", nargs="?", help="session id or path of a conversation record (default: the running session, else the newest of this agent; a record outside this tier is refused)")
    effect = commands.add_parser("effect")
    effect.add_argument("target", help="a rule id (R-0001) or a skill name")
    effect.add_argument("--at", required=True, type=date.fromisoformat, help="YYYY-MM-DD: the day the rule or skill came in")
    effect.add_argument("--days", type=int, default=rule_effect.DEFAULT_DAYS)
    args = parser.parse_args()
    if args.command == "session":
        return print_session(args.record)
    if args.command == "effect":
        if args.days < 1:
            effect.error("--days must be 1 or more")
        return print_effect(args.target, args.at, args.days)
    tabs: list[str] = []
    if args.command == "cost":
        tabs = [tab.strip() for tab in (args.tab or "").split(",") if tab.strip()]
        if args.tab is not None and not tabs:
            cost.error("--tab needs at least one tab id")
        if args.tab is None and args.since is None:
            cost.error("--since is required without --tab")
    started = time.monotonic()
    with open(args.config, "rb") as handle:
        config = tomllib.load(handle)
    with open(args.prices, "rb") as handle:
        prices = usage_cost.price_table(tomllib.load(handle))
    ledgers = budget_gate.ledger_folder(args.config, config)
    if args.command == "budget":
        print_budget(config, prices, ledgers)
    elif args.command == "cost":
        since = datetime.fromisoformat(args.since).timestamp() if args.since else None
        if not tabs:
            print_cost(config, prices, since, args.account, args.top)
        elif not print_tab_cost(config, prices, tabs, since, args.account):
            return 1
    elif args.command == "status":
        if args.plan is None:
            print_status(config)
        elif not print_plan_cost(config, prices, args.plan, args.account, ledgers):
            return 1
    elif args.command == "unit":
        at = datetime.fromisoformat(args.at).timestamp() if args.at else time.time()
        if args.tab is not None and args.action != "start":
            unit.error("--tab goes with start only (end counts the tab recorded at the start)")
        if not record_unit(config, prices, args.action, args.unit_id, at, ledgers, args.tab, args.plan):
            return 1
    else:
        print_leftovers(config, with_prs=not args.no_pr)
    print(f"elapsed: {time.monotonic() - started:.1f}s")
    return 0


def _agent_root() -> str:
    return os.environ.get("AGENT_ROOT") or AGENT_ROOT


def print_session(wanted: str | None) -> int:
    """会話 1 本の 3 つの見方 (内訳・失敗と未解決・時系列) を出す。見つからなければ 1。"""
    wanted = wanted or os.environ.get("CLAUDE_CODE_SESSION_ID")
    path = session_views.find_record(_agent_root(), wanted)
    if path is None:
        print(f"session: 会話の記録が無い ({wanted or '無指定: この agent の記録の folder に 1 本も無い'})")
        return 1
    tier = os.environ.get("AGENT_TIER") or "normal"
    if not session_views.is_owned_by(path, _agent_root(), tier):
        print(f"session: この階層 ({tier}) の持ち物でない記録は読まない: {path}")
        return 1
    record = session_views.read_session(path)
    print(f"記録: {path}")
    if not record.calls:
        print("呼び: 無し (assistant の応答が 1 つも無い記録)")
        return 0
    print(f"呼び: {len(record.calls)} 回 ({session_views.local_clock(record.calls[0].at)} 〜 {session_views.local_clock(record.calls[-1].at)}) / tool 呼び: {len(record.tools)} 回")
    parts = session_views.breakdown(record)
    whole = sum(tokens for _, tokens in parts)
    print("\n[1 内訳] token (呼びごとの 入力+cache の書き・読み+出力 の和) と割合")
    for label, tokens in parts:
        print(f"  {tokens:>12,.0f}  {100 * tokens / whole:5.1f}%  {label}")
    print(f"  {whole:>12,.0f}  100.0%  全体")
    failed, unresolved = session_views.failures(record)
    print(f"\n[2 失敗と未解決] 失敗 {len(failed)} 件 / 結果の無い tool 呼び {len(unresolved)} 件")
    for item in failed:
        print(f"  失敗  {session_views.local_clock(item.at)}  {item.name}  {item.error_head}")
    for tool in unresolved:
        print(f"  未解決  {session_views.local_clock(tool.at)}  {tool.name}  {tool.target}")
    print(f"\n[3 時系列] 文脈 (入力+cache の書き・読み) が直前の呼びより {session_views.JUMP_TOKENS:,} token を超えて増えた呼び")
    jumped = session_views.jumps(record)
    for jump in jumped:
        print(f"  {session_views.local_clock(jump.at)}  {jump.before_tokens:,} → {jump.after_tokens:,} (+{jump.after_tokens - jump.before_tokens:,})")
        for tool in jump.tools or []:
            size = "結果無し" if tool.result_chars is None else f"結果 {tool.result_chars:,} 字"
            print(f"      直前の tool 呼び: {tool.name}  {tool.target}  ({size})")
        if not jump.tools:
            print("      直前の呼びに tool 呼びは無い (発話・差し込み・cache の作り直し)")
    if not jumped:
        print("  無し")
    return 0


def print_effect(target: str, at: date, days: int) -> int:
    """決まりの ID か skill の名前の、`at` の前と後の同じ長さの期間の値を並べる。"""
    tier = os.environ.get("AGENT_TIER") or "normal"
    root = Path(_agent_root())
    result = rule_effect.effect_of(target, at, days, root, tier, rule_effect.today())
    before, after = result.before, result.after
    print(f"{result.target} ({'決まりの ID' if result.kind == 'rule' else 'skill'}){' = ' + result.note if result.note else ''}")
    print(f"境目 {at} / 前 {before.period.first} 〜 {before.period.last} / 後 {after.period.first} 〜 {after.period.last} (各 {days} 日)")
    if result.after_is_short:
        print(f"注意: 後の期間は今日 ({rule_effect.today()}) で終わっていない")
    print(f"数えた階層: {', '.join(result.searched)}")
    if result.kind == "skill":
        print("注意: skill の回数はこの階層の持ち物の会話の記録だけ (下の階層で動いた会話は入らない)。「？」は上の階層全部")
    rows = [
        ("会話 (発話の記録の本数)", f"{before.conversations}", f"{after.conversations}"),
        ("「？」を含む発話 / 発話", _mark_text(before), _mark_text(after)),
        ("1 会話あたりの「？」を含む発話", _per_conversation(before), _per_conversation(after)),
    ]
    if result.kind == "rule":
        rows += [("発火の記録 (本)", _number(before.hit_records), _number(after.hit_records)),
                 ("効いた (fired)", _number(before.fired), _number(after.fired)),
                 ("違反 (violated)", _number(before.violated), _number(after.violated))]
    else:
        rows.append(("skill が呼ばれた回数", _number(before.skill_calls), _number(after.skill_calls)))
    print(f"{'':<32}{'前':>14}{'後':>14}")
    for label, left, right in rows:
        print(f"{label:<{32 - _wide(label)}}{left:>14}{right:>14}")
    return 0


def _number(value: int | None) -> str:
    return "無し" if value is None else str(value)


def _mark_text(side: rule_effect.Side) -> str:
    return "無し" if side.with_mark is None else f"{side.with_mark} / {side.utterances}"


def _per_conversation(side: rule_effect.Side) -> str:
    return "無し" if not side.conversations or side.with_mark is None else f"{side.with_mark / side.conversations:.2f}"


def _wide(text: str) -> int:
    """全角の字の数 (表示の幅を揃える時に引く)。"""
    return sum(1 for char in text if ord(char) > 0x2E80)


def print_budget(config: dict, prices: usage_cost.PriceTable, ledger_folder: str) -> None:
    """口座の台帳の計画ごとに、公式の % (計画の起点からの進み) と上限までの残りを頭に、会話から積んだ見当を内訳に出す。
    上限は公式の値で見る。台帳に書かれた固定費・日常・予備の割り当ては、その口座の最初の行に添える。"""
    ledgers = plan_ledger.load_ledgers(ledger_folder)
    if not ledgers:
        print(f"plan_budget: 台帳が無い ({ledger_folder}/<口座>.toml。見本は work/ledger.toml.example)")
        return
    rows = usage_records.load_limit_rows()
    uses_since: dict[float, list[usage_records.SessionUse]] = {}
    sticks: dict[str, Yardstick] = {}
    for ledger in ledgers:
        if ledger.problem:
            print(f"plan_budget({ledger.account}): 台帳を読めない ({ledger.path}: {ledger.problem})")
            continue
        shares = " / ".join(f"{name} {ledger.allocations[key]:g}%" for key, name in plan_ledger.ALLOCATIONS if key in ledger.allocations)
        given = f"・割り当て {shares}" if shares else ""
        for plan in ledger.plans:
            _print_plan(ledger.account, plan, rows, prices, config, uses_since, sticks, given)
            given = ""


def _print_plan(
    account: str,
    plan: plan_ledger.LedgerPlan,
    rows: list[dict],
    prices: usage_cost.PriceTable,
    config: dict,
    uses_since: dict[float, list[usage_records.SessionUse]],
    sticks: dict[str, Yardstick],
    given: str,
) -> None:
    account_roots = config.get("account_roots", {})
    start = plan.start
    cap = f"{plan.cap_pct:g}"
    use = usage_window.window_use(rows, account, int(start))
    if not use.started:
        latest = usage_window.window_use(rows, account, 0)
        now_pct = f"今の窓 {latest.used_pct:.0f}%・戻り {_clock(latest.resets_at)}" if latest.started else "この機械に記録なし"
        print(f"plan_budget({account}): {plan.name} 起点 {_clock(start)} の前 ({now_pct})・上限 {cap}%{given}")
        return
    official = usage_window.pct_progress(rows, account, int(start)) or 0.0
    left = usage_window.remaining_to_cap(official, plan.cap_pct)
    notes = _window_notes(rows, account, start, use, official)
    since = usage_window.plan_since(start, use.resets_at or 0)
    if since not in uses_since:
        uses_since[since] = usage_records.load_session_uses(since, prices, account_roots=account_roots)
    mine = _of_account(uses_since[since], account, account_roots)
    by_agent: dict[str, float] = defaultdict(float)
    for item in mine:
        by_agent[item.agent] += item.cost
    if account not in sticks:
        sticks[account] = _yardstick(rows, prices, account, config)
    stick = sticks[account]
    head = f"plan_budget({account}): {plan.name} 公式 {official:.0f}% / 上限 {cap}% (残り {left:.0f}%)"
    if not stick.usd:
        print(f"{head}・会話からの見当は出せない ({stick.note})・窓の戻り {_clock(use.resets_at)}{notes}{given}")
        return
    bound = stick.bound
    local_pct = sum(by_agent.values()) / stick.usd
    plan_pct = sum(by_agent[agent] for agent in plan.agents) / stick.usd
    # 2 台で使う口座は、会話からの見当がこの機械の分で公式の値が 2 台の合計なので、離れたかは比べられない
    is_apart = account not in _shared_accounts(config) and usage_window.diverges(official, local_pct)
    apart = f"・公式と会話からの見当が {_ratio(official, local_pct)} 離れている" if is_apart else ""
    print(f"{head}・会話から {bound}{local_pct:.1f}% (計画 {bound}{plan_pct:.1f}%){apart}・窓の戻り {_clock(use.resets_at)}{notes}{given}")
    shares = " / ".join(f"{agent} {bound}{amount / stick.usd:.1f}%" for agent, amount in sorted(by_agent.items(), key=lambda kv: -kv[1]))
    unpriced = sum(item.unpriced_tokens for item in mine)
    unpriced_note = f"・単価の無い model の {unpriced / 1e6:.1f}M token は数えていない" if unpriced else ""
    print(f"  この機械の会話の計 {bound}{local_pct:.1f}% ({shares or 'なし'})・{stick.note}{unpriced_note}")
    if apart:
        print(f"  離れた時の内訳: model ごとの会話から {_model_shares(mine, stick.usd)}")


def _model_shares(uses: list[usage_records.SessionUse], yardstick: float) -> str:
    """会話から積んだ % を model ごとに大きい順に並べた 1 文 (= どの model の量で公式と離れたかを読むため)。"""
    by_model: dict[str, float] = defaultdict(float)
    for item in uses:
        for model, cost in item.cost_by_model.items():
            by_model[model] += cost
    return " / ".join(f"{model} {cost / yardstick:.1f}%" for model, cost in sorted(by_model.items(), key=lambda kv: -kv[1])) or "なし"


def _window_notes(rows: list[dict], account: str, start: float, use: usage_window.WindowUse, official: float) -> str:
    """公式の値の読み方が変わる時の断り (窓が戻った・枠の大きさが変わった・口座の全部と違う)。"""
    notes = ""
    if use.window_changed:
        notes += "・起点の後に窓が戻った (最後の窓だけの値)"
    resized = usage_window.resize_at(rows, account, use.resets_at or 0)
    if resized is not None and resized > start:
        notes += f"・{_clock(resized)} に枠の大きさが変わった (変わった後の値)"
    if round(use.used_pct) != round(official):
        notes += f"・口座の全部 {use.used_pct:.0f}%"
    return notes


def _ratio(official: float, estimate: float) -> str:
    """離れ方を「公式の何倍か」で書く。公式が 0 の時は向きだけ。"""
    if official <= 0:
        return "(公式 0%)"
    return f"{estimate / official:.2f} 倍 (会話から / 公式)"


def print_cost(config: dict, prices: usage_cost.PriceTable, since: float, account: str, top: int) -> None:
    account_roots = config.get("account_roots", {})
    uses = _of_account(usage_records.load_session_uses(since, prices, account_roots=account_roots), account, account_roots)
    uses = sorted(uses, key=lambda item: -item.cost)
    total = sum(item.cost for item in uses)
    rows = usage_records.load_limit_rows()
    stick = _yardstick(rows, prices, account, config)
    progress = usage_window.pct_progress(rows, account, int(since))
    moved = f"・{account} の枠はこの間に {progress:.0f}% 進んだ" if progress is not None else ""
    print(f"cost: {_clock(since)} から後・会話 {len(uses)} 本・単価で直した計 {total:.2f}${moved}・{stick.note}")
    print("順 | $ | % の見当 | 応答 | agent | 階層 | タブ")
    for index, item in enumerate(uses[:top], 1):
        pct = f"{stick.bound}{item.cost / stick.usd:.2f}%" if stick.usd else "-"
        tab = f"{'子 ' if item.is_child else ''}{item.title or '(題なし)'} {item.tab or item.session[:8]}"
        print(f"{index} | {item.cost:.2f} | {pct} | {item.answers} | {item.agent} | {item.tier or '-'} | {tab}")


def print_tab_cost(config: dict, prices: usage_cost.PriceTable, tabs: list[str], since: float | None, account: str) -> bool:
    """名指したタブと子孫のタブの会話の合計を 1 行で出す。`since` が無ければ今の 7 日の窓の頭から。
    親の分からない子の会話はどのタブの物か決められないので足さず、在れば本数と $ を次の行に出す。
    今の窓の記録が無くて始まりが決まらない時は、理由を 1 行出して False。"""
    now = time.time()
    rows = usage_records.load_limit_rows()
    if since is None:
        window = usage_window.window_use(rows, account, int(now))
        if not window.started:
            print(f"cost: {account} の今の 7 日の窓の記録が無く、始まりが決まらない (--since で時刻を当てる)")
            return False
        since = usage_window.plan_since(0, window.resets_at)
    account_roots = config.get("account_roots", {})
    uses = usage_records.load_session_uses(since, prices, now, account_roots=account_roots)
    # 子孫は口座で絞る前にたどる (間のタブが別の口座でも、その下を落とさない)
    mine = _of_account(usage_records.uses_of_tabs(uses, tabs), account, account_roots)
    total = sum(item.cost for item in mine)
    stick = _yardstick(rows, prices, account, config)
    shown = f"{stick.bound}{total / stick.usd:.2f}%" if stick.usd else "% に直せない"
    tab_count = len({item.tab for item in mine})
    print(f"cost: {_clock(since)} から {_clock(now)} まで・タブ {tab_count}・会話 {len(mine)} 本 (子を含む)・{total:.2f}$・{shown}・{stick.note}")
    counted = {item.session for item in mine}
    orphans = [item for item in _of_account(uses, account, account_roots)
               if item.is_child and not item.parent_tab and item.session not in counted]
    if orphans:
        print(f"親の分からない子の会話 {len(orphans)} 本・計 {sum(item.cost for item in orphans):.2f}$ (数えていない)")
    return True


def _of_account(uses: list[usage_records.SessionUse], account: str, account_roots: dict[str, str]) -> list[usage_records.SessionUse]:
    """その口座の会話だけを返す。設定に記録の根が無い口座は分けられないので、全部の会話を返す。"""
    if account not in account_roots:
        return uses
    return [item for item in uses if item.account == account]


def _shared_accounts(config: dict) -> list[str]:
    """2 台の機械で使う口座の名前。"""
    return config.get("yardstick", {}).get("shared_accounts", [])


def _peer_of(config: dict) -> usage_records.PeerChoice:
    """別の機械。設定の `peer` を書いてあればその値、書かない (空も同じ) 時は client の設定から決める。"""
    written = config.get("yardstick", {}).get("peer")
    if isinstance(written, str) and written:
        return usage_records.PeerChoice(written)
    return usage_records.client_peer()


def _yardstick(rows: list[dict], prices: usage_cost.PriceTable, account: str, config: dict) -> Yardstick:
    """口座の物差しを返し、出せた値を口座ごとの今の物差しの file へ書く (client が Deck の見通しに使う)。"""
    stick = _measure_yardstick(rows, prices, account, config)
    if stick.usd:
        yardstick_store.save_now(usage_records.platform_root(), account, stick.usd)
    return stick


def _measure_yardstick(rows: list[dict], prices: usage_cost.PriceTable, account: str, config: dict) -> Yardstick:
    """口座の物差しを出す。

    戻り終えた窓の組 (窓の頭からの会話の $ ÷ その窓の公式の %) から出す。そういう窓が無い時だけ今の窓の組を使い、その事を出す。
    前の窓を使う時は、参考に今の窓の組も並べる (離れの判定には使わない)。2 台で使う口座は `_shared_yardstick`。
    """
    account_roots = config.get("account_roots", {})
    if account in _shared_accounts(config):
        return _shared_yardstick(rows, prices, account, account_roots, _peer_of(config))
    now = time.time()
    window = usage_window.yardstick_window(rows, account, now)
    if window is None:
        return Yardstick(None, "物差しなし (10% 以上進んだ前の窓も、3% 以上進んだ今の窓も無い)")
    yardstick = _window_yardstick(window, prices, account, account_roots)
    if yardstick is None:
        return Yardstick(None, "物差しなし (その窓の会話の記録が無い)")
    which = f"{_clock(window.resets_at)} に戻る今の窓" if window.is_current else f"{_clock(window.resets_at)} に戻った窓"
    span = "、枠の大きさが変わった窓の変わった後" if window.after_resize else ""
    note = "・前の窓が無い、または 10% 未満しか進まなかったので今の窓の組を使った" if window.is_current else _current_pair(rows, prices, account, account_roots, now)
    return Yardstick(yardstick, f"物差し 1% = {yardstick:.1f}$ ({which}{span}の {window.pct:.0f}% の実績。この機械の会話だけで測った値{note})")


def _shared_yardstick(
    rows: list[dict], prices: usage_cost.PriceTable, account: str, account_roots: dict[str, str], peer: usage_records.PeerChoice
) -> Yardstick:
    """2 台で使う口座の物差し。割る % は 2 台の合計なので、割られる $ もこの機械と `peer` の和にする。
    `peer` が決まらないか、その $ が聞けない時は、この機械の $ だけで割る (値は下限になり、この値で $ を直した % は上限)。
    戻り終えた窓は使わず、今の窓の直近の組から出す。"""
    window = usage_window.recent_window(rows, account, time.time())
    if window is None:
        return Yardstick(None, "物差しなし (直近 24 時間も今の窓も 3% 以上進んでいない)")
    is_whole_window = window.begins == window.resets_at - usage_window.WEEK_S
    span = "今の窓の頭から今まで" if is_whole_window else "直近 24 時間"
    here = _window_cost(window, prices, account, account_roots)
    there = usage_records.load_peer_cost(peer.name, account, window.begins) if peer.name else None
    peer_usd = there.usd if there is not None else None
    yardstick = usage_window.cost_per_pct(here + (peer_usd or 0.0), window.pct)
    if there is None:
        why = f"。相手の機械が決まらない: {peer.problem}"
    else:
        why = f"。{peer.name} の分が取れない: {there.problem}" if peer_usd is None else ""
    if yardstick is None:
        return Yardstick(None, f"物差しなし (その間の会話の記録が無い{why})")
    if peer_usd is None:
        note = f"物差し 1% ≥ {yardstick:.1f}$ ({span}の、この機械の $ ÷ 2 台の %。% の見当は上限{why})"
        return Yardstick(yardstick, note, plan_units.UPPER_BOUND_MARK)
    unpriced = f"。{peer.name} の単価の無い model の {there.unpriced_tokens / 1e6:.1f}M token は入っていない" if there.unpriced_tokens else ""
    parts = f"この機械 {here:.1f}$ + {peer.name} {peer_usd:.1f}$ を {window.pct:.0f}% で割った"
    note = f"物差し 1% = {yardstick:.1f}$ ({span}の、2 台の $ ÷ 2 台の %: {parts}{unpriced})"
    return Yardstick(yardstick, note, has_peer_cost=True)


def _window_cost(window: usage_window.YardstickWindow, prices: usage_cost.PriceTable, account: str, account_roots: dict[str, str]) -> float:
    """物差しを測る間の、この機械のその口座の会話の $。"""
    until = None if window.is_current else window.resets_at
    uses = usage_records.load_session_uses(window.begins, prices, until, account_roots=account_roots)
    return sum(item.cost for item in _of_account(uses, account, account_roots))


def _window_yardstick(window: usage_window.YardstickWindow, prices: usage_cost.PriceTable, account: str, account_roots: dict[str, str]) -> float | None:
    """窓 1 つの 1% あたりの $。戻り終えた窓は、窓と % が同じ間は覚えた値を返し、7 日ぶんの会話の記録を読み直さない (今の窓は会話が増え続けるので覚えない)。"""
    platform_root = usage_records.platform_root()
    key = yardstick_store.window_key(account, window.resets_at, window.begins, window.pct)
    yardstick = None if window.is_current else yardstick_store.load(platform_root, key)
    if yardstick is not None:
        return yardstick
    yardstick = usage_window.cost_per_pct(_window_cost(window, prices, account, account_roots), window.pct)
    if yardstick is not None and not window.is_current:
        yardstick_store.save(platform_root, key, yardstick)
    return yardstick


def _current_pair(rows: list[dict], prices: usage_cost.PriceTable, account: str, account_roots: dict[str, str], now: float) -> str:
    """参考の 1 文: 今の窓の自分の組の 1% あたりの $ (無い時は空)。"""
    current = usage_window.current_window(rows, account, now)
    yardstick = _window_yardstick(current, prices, account, account_roots) if current is not None else None
    return f"・参考 今の窓の組 1% = {yardstick:.1f}$ ({current.pct:.0f}%)" if current is not None and yardstick is not None else ""


def _plan_file(path: str) -> str:
    """計画の md の path。`~` を開き、相対 path は agent の folder からの path として絶対にする。"""
    path = os.path.expanduser(path)
    return path if os.path.isabs(path) else os.path.join(AGENT_ROOT, path)


def _plan_key(path: str) -> str:
    """単位の記録の `plan` の欄に書く、agent の folder からの相対 path。"""
    return os.path.relpath(os.path.normpath(_plan_file(path)), AGENT_ROOT)


def _default_plan_key(config: dict) -> str:
    """設定の計画の `plan` の欄の値 (`plan` の欄の無い行はこの計画の行)。設定に計画が無ければ空。"""
    path = config.get("status", {}).get("plan", "")
    return _plan_key(path) if path else ""


def _plan(config: dict) -> tuple[str, list[plan_units.Unit], dict[str, str]] | None:
    """計画の file の path・単位・波の名前。読めない時と表が無い時は理由を 1 行出して None。"""
    settings = config.get("status", {})
    path = _plan_file(settings.get("plan", ""))
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
    except OSError:
        print(f"plan_status: 計画の file を読めない ({path})")
        return None
    units = plan_units.parse_units(text, settings.get("units_heading", ""))
    if not units:
        print(f"plan_status: 単位の表が見つからない ({path} の「{settings.get('units_heading', '')}」)")
        return None
    return path, units, plan_units.parse_wave_names(text, settings.get("waves_heading", ""))


def print_status(config: dict) -> None:
    waiting = operator_deck.operator_line()
    if waiting is not None:
        print(waiting)
    plan = _plan(config)
    if plan is None:
        return
    _, units, wave_names = plan
    default_key = _default_plan_key(config)
    runs = plan_units.runs_of_plan(unit_runs.load_runs(), default_key, default_key)
    # 2 台の $ の和で直した実績は上限ではないので、口座で上限を決める判定には口座を外して渡す
    judged = [{**run, "account": None} if run.get("has_peer_cost") else run for run in runs]
    upper_bounds = plan_units.upper_bound_units(judged, _shared_accounts(config))
    for line in plan_units.status_lines(units, wave_names, plan_units.actual_pcts(runs), upper_bounds):
        print(line)


def _unit_ids(config: dict, plan_arg: str | None) -> tuple[str, set[str]] | None:
    """単位の番号を引く計画の path と、その番号の集まり。`plan_arg` があれば `status <md>` と同じ読み手で、無ければ設定の計画。読めない時は理由を出して None。"""
    if plan_arg is None:
        plan = _plan(config)
        return None if plan is None else (plan[0], {unit.unit_id for unit in plan[1]})
    path = _plan_file(plan_arg)
    try:
        with open(path, encoding="utf-8") as handle:
            units, _ = plan_cost.read_units(handle.read())
    except OSError:
        print(f"unit: 計画の file を読めない ({path})")
        return None
    if not units:
        print(f"unit: 見積もりの表が見つからない ({path} に、見出しの行が `単位` と `見積もり` の列を持つ表が無い)")
        return None
    return path, {unit.unit_id for unit in units}


def record_unit(
    config: dict, prices: usage_cost.PriceTable, action: str, unit_id: str, at: float, ledger_folder: str,
    tab: str | None = None, plan_arg: str | None = None,
) -> bool:
    """単位の始まりか終わりを 1 行足す。始まりの tab は、名指した物か、打ったタブ。表に無い番号・タブの外・始まりの無い終わり・線を超えた間の始まりは、理由を出して何も書かない。
    `plan_arg` の計画で打った行は `plan` の欄にその計画の path を持ち、終わりは同じ計画の最後の始まりを使う。"""
    found = _unit_ids(config, plan_arg)
    if found is None:
        return False
    plan_path, unit_ids = found
    if unit_id not in unit_ids:
        print(f"unit: {unit_id} は単位の表に無い ({plan_path})")
        return False
    tab = tab if tab is not None else os.environ.get("PWA_SID", "")
    if not tab:
        print("unit: タブの中で打つか --tab で名指す (どのタブの会話を数えるか決まらない)")
        return False
    plan_key = _plan_key(plan_path)
    plan_field = {"plan": plan_key} if plan_arg is not None else {}
    if action == "start":
        account = budget_gate.tab_account(os.environ.get("CLAUDE_CONFIG_DIR"), config.get("account_roots", {}))
        overs = budget_gate.plans_over_cap(plan_ledger.load_ledgers(ledger_folder), usage_records.load_limit_rows(), {account})
        if overs:
            print(f"unit: {unit_id} を始めない\n{budget_gate.stop_reason(overs)}")
            return False
        unit_runs.add_run({"ts": at, "unit": unit_id, "event": "start", "tab": tab, **plan_field})
        print(f"unit: {unit_id} start {_clock(at)} (タブ {tab})")
        return True
    runs = plan_units.runs_of_plan(unit_runs.load_runs(), plan_key, _default_plan_key(config))
    start = plan_units.last_start(runs, unit_id)
    if start is None:
        print(f"unit: {unit_id} の始まりが無い (先に unit start を打つ。打ち忘れた時は --at で時刻を当てる。--plan で始めた単位は end にも同じ --plan を渡す)")
        return False
    measured = _measure_tab(config, prices, start["tab"], start["ts"], at)
    unit_runs.add_run({"ts": at, "unit": unit_id, "event": "end", "tab": start["tab"], "account": measured.account,
                       "sessions": measured.sessions, "cost_usd": round(measured.cost, 4),
                       "pct": round(measured.pct, 4) if measured.pct is not None else None,
                       "has_peer_cost": measured.stick.has_peer_cost, **plan_field})
    stick = measured.stick
    shown = f"{stick.bound}{measured.pct:.2f}%" if measured.pct is not None else "% に直せない"
    print(f"unit: {unit_id} end {_clock(at)}・{_clock(start['ts'])} から・会話 {measured.sessions} 本 (子を含む)・{measured.cost:.2f}$・{shown}・{stick.note}")
    return True


def _measure_tab(config: dict, prices: usage_cost.PriceTable, tab: str, since: float, until: float) -> TabUse:
    """そのタブと子・子の子のタブの会話を、`since` から `until` の間だけ数えて、その口座の物差しで 7 日枠の % にする。"""
    uses = usage_records.load_session_uses(since, prices, until, account_roots=config.get("account_roots", {}))
    mine = usage_records.uses_of_tabs(uses, [tab])
    account = mine[0].account if mine and mine[0].account else "personal"
    cost = sum(item.cost for item in mine)
    stick = _yardstick(usage_records.load_limit_rows(), prices, account, config)
    return TabUse(len(mine), cost, account, cost / stick.usd if stick.usd else None, stick)


def print_plan_cost(config: dict, prices: usage_cost.PriceTable, plan_arg: str, account: str, ledger_folder: str) -> bool:
    """計画の md の単位ごとの見込み・実績・状態と、計・上限までの残り・見積もりのずれを出す。数えるのはその計画の行だけ。読めない時は理由を 1 行出して False。"""
    plan_path = _plan_file(plan_arg)
    waiting = operator_deck.operator_line()
    if waiting is not None:
        print(waiting)
    try:
        with open(plan_path, encoding="utf-8") as handle:
            units, unreadable = plan_cost.read_units(handle.read())
    except OSError:
        print(f"plan_cost: 計画の file を読めない ({plan_path})")
        return False
    if not units:
        print(f"plan_cost: 見積もりの表が見つからない ({plan_path} に、見出しの行が `単位` と `見積もり` の列を持つ表が無い。読めなかった行 {unreadable} 行)")
        return False
    runs = plan_units.runs_of_plan(unit_runs.load_runs(), _plan_key(plan_path), _default_plan_key(config))
    states = plan_cost.unit_states(runs)
    recorded = plan_units.actual_pcts(runs)
    # 2 台の $ の和で直した実績は上限ではないので、口座で上限を決める判定には口座を外して渡す
    judged = [{**run, "account": None} if run.get("has_peer_cost") else run for run in runs]
    bounds = plan_units.upper_bound_units(judged, _shared_accounts(config))
    actuals: dict[str, plan_cost.Actual] = {}
    now = time.time()
    for unit in units:
        state = states.get(unit.unit_id)
        if state == plan_cost.STATE_DONE:
            actuals[unit.unit_id] = plan_cost.Actual(recorded.get(unit.unit_id), unit.unit_id in bounds)
        elif state == plan_cost.STATE_RUNNING:
            start = plan_units.last_start(runs, unit.unit_id)
            measured = _measure_tab(config, prices, start["tab"], start["ts"], now)
            actuals[unit.unit_id] = plan_cost.Actual(measured.pct, bool(measured.stick.bound))
    print(f"plan_cost: {plan_path} (単位 {len(units)})")
    for line in plan_cost.cost_lines(units, unreadable, states, actuals, _cap_line(ledger_folder, account, now)):
        print(line)
    return True


def _cap_line(ledger_folder: str, account: str, now: float) -> str:
    """その口座の台帳の、今の計画 (起点が今より前で一番新しい物) の公式の % と上限までの残りの 1 行。"""
    ledgers = [ledger for ledger in plan_ledger.load_ledgers(ledger_folder) if ledger.account == account]
    if not ledgers or ledgers[0].problem:
        return f"上限: {account} の台帳が無いか読めない ({ledger_folder})"
    started = [plan for plan in ledgers[0].plans if plan.start <= now]
    if not started:
        return f"上限: {account} の台帳に、起点が今より前の計画が無い"
    plan = max(started, key=lambda item: item.start)
    rows = usage_records.load_limit_rows()
    if not usage_window.window_use(rows, account, int(plan.start)).started:
        return f"上限: {plan.name} (上限 {plan.cap_pct:g}%) の起点からの公式の % が、この機械に記録なし"
    official = usage_window.pct_progress(rows, account, int(plan.start)) or 0.0
    return f"上限: {plan.name} 公式 {official:.0f}% / 上限 {plan.cap_pct:g}% → 残り {usage_window.remaining_to_cap(official, plan.cap_pct):.0f}%"


def print_leftovers(config: dict, with_prs: bool) -> None:
    settings = config.get("leftovers", {})
    roots = [os.path.expanduser(root) for root in settings.get("roots", [])]
    owners = {os.path.expanduser(path): tier for path, tier in settings.get("owners", {}).items()}
    tier = os.environ.get("AGENT_TIER") or repo_leftovers.DEFAULT_OWNER
    gh_command = [os.path.expanduser(part) for part in settings.get("gh", [])] if with_prs else []
    counts: dict[str, int] = defaultdict(int)
    repos, other_tiers_repos = repo_leftovers.split_by_tier(repo_leftovers.find_repos(roots), owners, tier)
    deployed = {os.path.realpath(clone) for clone in deployed_clone_store.load_clones(deployed_clone_store.clones_file(TOOLING))}
    deployed_stashes = 0
    keeps, broken_keeps = leftover_keep.parse_keeps(settings.get("keep", []))
    broken = leftover_keep.broken_of_tier(broken_keeps, owners, tier)
    if any(keep.pc for keep in keeps):
        keeps = leftover_keep.keeps_for_machine(keeps, pc_label.load_pc_label(Path(_agent_root())))
    kept_count = 0
    for repo in repos:
        is_deployed = os.path.realpath(repo) in deployed
        if is_deployed:
            deployed_stashes += repo_leftovers.stash_count(repo)
        items = repo_leftovers.list_leftovers(repo, gh_command or None, count_stash=not is_deployed)
        items, kept_here = leftover_keep.apply_keeps(repo, items, keeps)
        kept_count += kept_here
        for item in items:
            counts[item.kind] += 1
            print(f"{item.repo} | {item.kind} | {item.name} | {item.detail}")
    for item in broken:
        counts[item.kind] += 1
        print(f"{item.repo} | {item.kind} | {item.name} | {item.detail}")
    summary = " / ".join(f"{kind} {count}" for kind, count in sorted(counts.items())) or "なし"
    notes = f"・意図して残す {kept_count} 件" if kept_count else ""
    notes += f"・配備の clone の stash {deployed_stashes} 本は数えない" if deployed_stashes else ""
    notes += f"・ほかの段の repo {len(other_tiers_repos)} 本は数えない" if other_tiers_repos else ""
    print(f"leftovers: repo {len(repos)} 本・{summary}{notes}")


def _clock(epoch: float | None) -> str:
    return datetime.fromtimestamp(epoch).strftime("%m-%d %H:%M") if epoch else "不明"


if __name__ == "__main__":
    sys.exit(main())
