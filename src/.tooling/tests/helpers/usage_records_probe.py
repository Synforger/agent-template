"""test-usage-records-cache.sh が呼ぶ probe: 会話の記録 1 本を窓を変えて読み、数えた応答の数と、file を開いた回数を出す。

HOME の下の `.claude/projects/-Users-x-agents-alpha/s1.jsonl` を使い、引数は lib の folder と file の path。
"""

import builtins
import os
import sys
import tomllib

LIB_FOLDER, RECORD = sys.argv[1], sys.argv[2]
sys.path.insert(0, LIB_FOLDER)

import usage_cost  # noqa: E402
import usage_records  # noqa: E402

PRICES = usage_cost.price_table(tomllib.loads("[models.m-test]\ninput = 1.0\noutput = 5.0\ncache_read = 0.1\n"))
LIMIT_LOG = os.path.join(os.environ["AGENT_PLATFORM_ROOT"], "state", "statusline", "rate-limits.jsonl")
OPEN_COUNT = {"count": 0, "limit": 0}
REAL_OPEN = builtins.open


def counting_open(path, *args, **kwargs):  # type: ignore[no-untyped-def]
    """記録と 7 日枠の行の file を開いた回数を数える open。"""
    if str(path) == RECORD:
        OPEN_COUNT["count"] += 1
    if str(path) == LIMIT_LOG:
        OPEN_COUNT["limit"] += 1
    return REAL_OPEN(path, *args, **kwargs)


def answers_in(since: float, until: float | None = None) -> str:
    """窓 (`since`, `until`) で数えた応答の数と $ (小数 4 桁) を `n=… cost=…` の形で返す。"""
    uses = usage_records.load_session_uses(since, PRICES, until)
    return f"n={sum(item.answers for item in uses)} cost={sum(item.cost for item in uses):.4f}"


def append_answer(identifier: str, iso_time: str, output_tokens: int) -> None:
    """記録の末尾に応答を 1 行足す (= file の大きさが変わる)。"""
    with REAL_OPEN(RECORD, "a", encoding="utf-8") as handle:
        handle.write(
            f'{{"type": "assistant", "timestamp": "{iso_time}", "message": {{"id": "{identifier}", "model": "m-test", '
            f'"usage": {{"output_tokens": {output_tokens}, "service_tier": "standard"}}}}}}\n'
        )


builtins.open = counting_open
os.utime(RECORD, (4_000_000_000, 4_000_000_000))
print("wide", answers_in(0))
print("narrow", answers_in(1500))
print("until", answers_in(0, 1500))
print("opens_after_3_windows", OPEN_COUNT["count"])
print("again", answers_in(0))
print("opens_after_again", OPEN_COUNT["count"])
append_answer("late", "1970-01-01T00:50:00+00:00", 1_000_000)
print("grown", answers_in(0))
print("opens_after_growth", OPEN_COUNT["count"])

os.makedirs(os.path.dirname(LIMIT_LOG), exist_ok=True)
with REAL_OPEN(LIMIT_LOG, "w", encoding="utf-8") as handle:
    handle.write('{"timestamp": 1, "session_id": "s1", "account_id": "personal"}\n')
print("limit_rows", len(usage_records.load_limit_rows()), len(usage_records.load_limit_rows()))
print("limit_opens", OPEN_COUNT["limit"])
returned = usage_records.load_limit_rows()
returned.clear()
print("limit_rows_after_caller_clears", len(usage_records.load_limit_rows()))
with REAL_OPEN(LIMIT_LOG, "a", encoding="utf-8") as handle:
    handle.write('{"timestamp": 2, "session_id": "s1", "account_id": "personal"}\n')
print("limit_rows_grown", len(usage_records.load_limit_rows()))
print("limit_opens_after_growth", OPEN_COUNT["limit"])
