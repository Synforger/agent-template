#!/usr/bin/env python3
"""道具 1 回の所要から、 呼んだエージェントの文脈に返す 1 行を作る判定の部品 (= file にも状態にも触らない)。

呼ぶのは `hooks/tool_time_line.py`。 行は `[time] <道具の名前> <秒>s`。
1 秒に満たない呼び出しは行を出さない。 実測 (PostToolUse の `duration_ms`) で、 Read 4 ms・Write 3 ms・Edit 4 ms・
Glob 13 ms・Grep 15 ms・Skill 9 ms・Bash の ls 28 ms・git status 18 ms・python3 の起動 32 ms は全部 50 ms 未満で、
読む側が次の手を変えられる呼び出し (= 試験・build・待ち・網) は 1 秒を越える。 50 ms の行は文脈を埋めるだけで判断を変えない。
試験は tests/test-tool-time-line.sh。
"""

from __future__ import annotations

SHOW_FROM_MS = 1000
WHOLE_SECONDS_FROM_MS = 100_000


def time_line(tool_name: str, duration_ms: object) -> str | None:
    """行 (= `[time] Bash 12.3s`)。 `SHOW_FROM_MS` に満たない・数でない・負の所要は None。"""
    if isinstance(duration_ms, bool) or not isinstance(duration_ms, (int, float)) or duration_ms < SHOW_FROM_MS:
        return None
    seconds = duration_ms / 1000
    shown = f"{round(seconds)}s" if duration_ms >= WHOLE_SECONDS_FROM_MS else f"{seconds:.1f}s"
    return f"[time] {tool_name or 'tool'} {shown}"
