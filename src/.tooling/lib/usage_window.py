"""7 日枠の記録の行と、会話ごとの量から、計画の予算の今 (使った %・上限までの残り・1% あたりの $) を計算する。

file にも時計にも触らない判定だけの file で、呼ぶのは work/plan_run.py。行は statusline が書く
`rate-limits.jsonl` の形 (`timestamp`・`session_id`・`account_id`・`seven_day_pct`・`seven_day_resets_at`)。
開いたままの session は古い値の行を書き続けるので、ある時刻の % は、その直前の 1 時間に値が動いた session の
一番新しい行で読み、どれも動いていなければ最後に値が動いた行で読む (`_pct_at`)。
口座の契約を変えると、窓の途中で枠の大きさが変わり % が測り直される (= 51% から 1% へ落ちた実例)。
その所を「1 時間ごとの % が前の 1 時間より `RESIZE_DROP_PCT` 以上落ちた所」で見つけ、% はその後の値で読む
(測り直された % は窓の頭からの全部を新しい大きさで言い直した値なので、会話の $ は窓の頭から数える)。
落ちをまたぐ進みは、前の値を落ちの比で今の大きさに直してから引く。
窓の戻る時刻が途中で早まる事がある (12-07 に 12-13 19:00 の窓の行が止まり、12-12 18:00 の窓の行が続いた実例)。
後から来た行に戻る時刻を早められた窓は「置き換わった窓」として、今の窓にも物差しの窓にも数えない (`_superseded`)。
古い値を書き続ける session の行は、自分の時刻より前に戻った窓を名乗るので、置き換わりの判定には数えない。
"""

from bisect import bisect_right
from dataclasses import dataclass

#: 戻り終えた窓で物差しを測る時に要る、窓の中で進んだ % (この値を下回る窓は丸めの幅が大きく、割ると外れる)
MIN_PCT_FOR_YARDSTICK = 10.0
#: 今の窓の自分の組で物差しを測る時に要る % (公式の値は整数なので、これより小さいと 1 の丸めで 3 割以上動く)
MIN_PCT_FOR_CURRENT_YARDSTICK = 3.0
WEEK_S = 7 * 24 * 3600
#: 2 台で使う口座の物差しを測る、今から遡る間
RECENT_S = 24 * 3600
#: 枠の大きさが変わったと読む、1 時間ごとの % の落ち幅
RESIZE_DROP_PCT = 10.0
BUCKET_S = 3600
#: 公式の値と会話からの値が離れたと言う倍率と、公式の値が整数に丸められている分の幅 (% の点)
DIVERGE_RATIO = 1.1
ROUNDING_PCT = 1.0


@dataclass(frozen=True)
class YardstickWindow:
    """物差しを測る組: 窓の戻る時刻・会話の $ を数え始める時刻 (窓の頭。直近の組はその間の頭)・その間に進んだ %・枠の大きさが変わった窓か・今の窓か。"""

    resets_at: int
    begins: int
    pct: float
    after_resize: bool
    is_current: bool


@dataclass(frozen=True)
class WindowUse:
    """口座 1 つの、計画の起点から後の 7 日枠の使われ方。"""

    account: str
    started: bool
    used_pct: float
    resets_at: int | None
    window_changed: bool


@dataclass(frozen=True)
class _Point:
    """窓の行 1 つ: 時刻・書いた session (id が無ければ None)・%・同じ session の 1 つ前の行から % が変わった行か。"""

    stamp: int
    session: str | None
    pct: float
    moved: bool


@dataclass(frozen=True)
class _Resize:
    """枠の大きさの変わり目 1 つ: 落ちた 1 時間の頭・その中で % が落ちた時刻・前の 1 時間の %・落ちた 1 時間の %。"""

    hour: int
    at: int
    before_pct: float
    after_pct: float


def _latest_window(rows: list[dict], account: str) -> tuple[int | None, list[dict]]:
    """その口座の一番新しい窓 (戻る時刻が一番後の物) と、その窓の行を返す。

    長く開いたままの session は古い値の行を書き続けるので、窓は最後の行でなく戻る時刻の最大で決める。
    """
    mine = _account_rows(rows, account)
    if not mine:
        return None, []
    superseded = _superseded(mine)
    resets_at = max((r["seven_day_resets_at"] for r in mine if r["seven_day_resets_at"] not in superseded),
                    default=max(r["seven_day_resets_at"] for r in mine))
    return resets_at, [r for r in mine if r["seven_day_resets_at"] == resets_at]


def window_use(rows: list[dict], account: str, start: int) -> WindowUse:
    """起点 `start` (epoch 秒) より後に戻る窓のうち一番新しい物の % を返す。% は窓の最後の行の時刻で読む (`_pct_at`)。

    そういう窓の行が無ければ `started=False`。起点の後に窓が 2 つ以上在れば `window_changed=True`
    (予算は 1 つの窓の中で数える)。
    """
    resets_at, _ = _latest_window(rows, account)
    if resets_at is None or resets_at <= start:
        return WindowUse(account, False, 0.0, None, False)
    superseded = _superseded(_account_rows(rows, account))
    later = {r["seven_day_resets_at"] for r in rows if r.get("account_id") == account and (r.get("seven_day_resets_at") or 0) > start
             and r["seven_day_resets_at"] not in superseded}
    points = _window_points(rows, account, resets_at)
    return WindowUse(account, True, _pct_at(points, points[-1].stamp), resets_at, len(later) > 1)


def cost_per_pct(total_cost: float, used_pct: float) -> float | None:
    """口座の全部の会話の $ と、同じ間に進んだ % から、1% あたりの $ を返す。% が `MIN_PCT_FOR_CURRENT_YARDSTICK` 未満の間は None。"""
    if used_pct < MIN_PCT_FOR_CURRENT_YARDSTICK or total_cost <= 0:
        return None
    return total_cost / used_pct


def remaining_to_cap(plan_pct: float, cap_pct: float) -> float:
    """計画の上限までの残りの %。超えていれば負。"""
    return cap_pct - plan_pct


def resize_at(rows: list[dict], account: str, resets_at: int) -> int | None:
    """その窓の中で枠の大きさが変わった一番後の時刻 (= % が落ちた 1 時間の頭)。変わっていなければ None。"""
    resizes = _resizes(_window_points(rows, account, resets_at))
    return resizes[-1].hour if resizes else None


def yardstick_window(rows: list[dict], account: str, now: float) -> YardstickWindow | None:
    """物差しを測る窓を返す: 戻り終えた窓のうち、% が `MIN_PCT_FOR_YARDSTICK` 以上進んだ一番新しい物。

    今の窓の自分の組で割ると、会話から積んだ値が公式の値と作りの上で等しくなり、離れたかを見られないので、戻り終えた窓を先に使う。
    そういう窓が無い時だけ今の窓 (`current_window`)。どちらも足りなければ None。
    測る会話は窓の頭から。窓の % はその窓の最後の行の時刻で読み、枠の大きさが変わった窓は変わった後の行だけで読む。
    """
    for window in _measured_windows(rows, account, now):
        if not window.is_current and window.pct >= MIN_PCT_FOR_YARDSTICK:
            return window
    return current_window(rows, account, now)


def current_window(rows: list[dict], account: str, now: float) -> YardstickWindow | None:
    """今の窓 (戻る時刻が今より後の一番新しい窓) の自分の組。% が `MIN_PCT_FOR_CURRENT_YARDSTICK` に届かなければ None。"""
    current = next((window for window in _measured_windows(rows, account, now) if window.is_current), None)
    return current if current is not None and current.pct >= MIN_PCT_FOR_CURRENT_YARDSTICK else None


def recent_window(rows: list[dict], account: str, now: float) -> YardstickWindow | None:
    """今の窓の直近の組: `RECENT_S` の間に進んだ %。会話の $ を数え始める時刻 (`begins`) はその間の頭。

    その間の進みが `MIN_PCT_FOR_CURRENT_YARDSTICK` に届かない時と、その間に窓が始まったか枠の大きさが変わった時
    (= 間の $ が 2 つの大きさにまたがる) は、窓の頭からの組 (`current_window`)。それも届かなければ None。
    """
    window = current_window(rows, account, now)
    if window is None:
        return None
    since = now - RECENT_S
    before = _pct_at(_window_points(rows, account, window.resets_at), since)
    resized = resize_at(rows, account, window.resets_at)
    if before is None or (resized is not None and resized > since) or window.pct - before < MIN_PCT_FOR_CURRENT_YARDSTICK:
        return window
    return YardstickWindow(window.resets_at, int(since), window.pct - before, False, True)


def plan_since(start: float, resets_at: int) -> float:
    """計画の会話を数え始める時刻: 計画の起点と、窓の戻り (= 窓の戻る時刻の 7 日前) の遅い方。前の窓の会話は今の窓の % に入らない。"""
    return max(start, float(resets_at - WEEK_S))


def pct_progress(rows: list[dict], account: str, since: int) -> float | None:
    """`since` から後に、その口座の一番新しい窓の % が何 % 進んだかを返す。

    今の値から `since` の時の値を引く。窓が `since` の後に始まっていれば今の値そのまま。`since` の後に枠の大きさが
    変わっていれば、`since` の時の値に落ちの比 (落ちの後 ÷ 落ちの前) を順に掛け、今の大きさに直してから引く。行が無ければ None。
    """
    resets_at, window = _latest_window(rows, account)
    if not window:
        return None
    points = _window_points(rows, account, resets_at)
    current = _pct_at(points, points[-1].stamp)
    earlier = _pct_at(points, since)
    if earlier is None:
        return current
    for resize in _resizes(points):
        if resize.at > since:
            earlier *= resize.after_pct / resize.before_pct
    return current - earlier


def diverges(official_pct: float, estimate_pct: float) -> bool:
    """公式の値と会話から積んだ値が `DIVERGE_RATIO` 倍より離れているか。公式の値の丸めの幅の分は離れたと数えない。"""
    high = official_pct + ROUNDING_PCT
    low = max(official_pct - ROUNDING_PCT, 0.0)
    return estimate_pct > high * DIVERGE_RATIO or estimate_pct * DIVERGE_RATIO < low


def _measured_windows(rows: list[dict], account: str, now: float) -> list[YardstickWindow]:
    """その口座の窓を、戻る時刻の新しい順に返す。置き換わった窓は入れない。"""
    mine = _account_rows(rows, account)
    superseded = _superseded(mine)
    resets = sorted({int(r["seven_day_resets_at"]) for r in mine} - superseded, reverse=True)
    return [_measured_window(rows, account, resets_at, now) for resets_at in resets]


def _measured_window(rows: list[dict], account: str, resets_at: int, now: float) -> YardstickWindow:
    begins = resets_at - WEEK_S
    resized = resize_at(rows, account, resets_at)
    floor = begins if resized is None else resized
    points = [point for point in _window_points(rows, account, resets_at) if point.stamp >= floor]
    pct = _pct_at(points, points[-1].stamp) if points else 0.0
    return YardstickWindow(resets_at, begins, pct, resized is not None, resets_at > now)


def _superseded(mine: list[dict]) -> set[int]:
    """置き換わった窓の戻る時刻: その窓の最後の行より後に、戻る時刻の早い窓の行が来た物。
    自分の時刻より前に戻った窓を名乗る行 (古い値を書き続ける session の行) は数えない。"""
    last: dict[int, int] = {}
    for row in mine:
        resets_at, stamp = int(row["seven_day_resets_at"]), int(row.get("timestamp") or 0)
        if resets_at > stamp:
            last[resets_at] = max(last.get(resets_at, 0), stamp)
    return {resets_at for resets_at, stamp in last.items()
            if any(other < resets_at and later > stamp for other, later in last.items())}


def _account_rows(rows: list[dict], account: str) -> list[dict]:
    return [r for r in rows if r.get("account_id") == account and r.get("seven_day_pct") is not None and r.get("seven_day_resets_at")]


def _window_points(rows: list[dict], account: str, resets_at: int) -> list[_Point]:
    """その窓の行を時刻の順に返す。値が動いたかは、窓をまたいで同じ session の 1 つ前の行と比べる。
    session の id の無い行はそれぞれ別の session なので、動いた行にならない。"""
    previous: dict[str, float] = {}
    points: list[_Point] = []
    for row in sorted(_account_rows(rows, account), key=lambda r: r.get("timestamp") or 0):
        session = row.get("session_id") or None
        pct = float(row["seven_day_pct"])
        moved = session is not None and previous.get(session, pct) != pct
        if session is not None:
            previous[session] = pct
        if row["seven_day_resets_at"] == resets_at:
            points.append(_Point(int(row.get("timestamp") or 0), session, pct, moved))
    return points


def _pct_at(points: list[_Point], at: float) -> float | None:
    """時刻 `at` の窓の %: `at` までの 1 時間に値が動いた session の、一番新しい行の値。どの session も動いていなければ、
    最後に値が動いた行の値で、それも無ければ一番新しく書かれた行の値。`at` までの行が無ければ None。"""
    end = bisect_right(points, at, key=lambda point: point.stamp)
    if not end:
        return None
    recent = points[bisect_right(points, at - BUCKET_S, key=lambda point: point.stamp):end]
    movers = {point.session for point in recent if point.moved}
    if movers:
        return next(point.pct for point in reversed(recent) if point.session in movers)
    return next((points[index].pct for index in range(end - 1, -1, -1) if points[index].moved), points[end - 1].pct)


def _resizes(points: list[_Point]) -> list[_Resize]:
    """窓の中の枠の大きさの変わり目を古い順に返す。1 時間ごとの % は、その 1 時間の最後の行の時刻で読んだ値。"""
    last_stamps = {point.stamp // BUCKET_S * BUCKET_S: point.stamp for point in points}
    resizes: list[_Resize] = []
    previous = None
    for hour, stamp in last_stamps.items():
        pct = _pct_at(points, stamp)
        if previous is not None and pct <= previous - RESIZE_DROP_PCT:
            fallen = previous - RESIZE_DROP_PCT
            at = next(point.stamp for point in points if point.stamp >= hour and _pct_at(points, point.stamp) <= fallen)
            resizes.append(_Resize(hour, at, previous, pct))
        previous = pct
    return resizes
