#!/usr/bin/env python3
"""test-close-announce-gate.sh が呼ぶ。 作り物の会話の記録と Stop の payload を `hooks/close_announce_gate.py` に渡し、 止めた所と通した所を見る。
締めの予告と、 操作者の居ない turn が問いで閉じる形の 2 つ。 `tabs` と番人は作り物。

外れた所ごとに FAIL を 1 行出し、 最後に 1 行 (件数と hook 1 回の所要 ms) を出す。 終了コードは外れた数。
"""
import json
import os
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HOOK = Path(__file__).resolve().parents[2] / "hooks" / "close_announce_gate.py"
BIG_BYTES = 300 * 1024  # 末尾から読む最初の量 (= 256 KiB) を超える 1 行
TAB = "ses_this"
MACHINE = "here"  # 作り物の client の設定が答える、 この機械の名前
NOTICE = "This message comes from the client"  # 作り物の番人が「client が打つ 1 行目」と答える文
# 作り物の `tabs`: 呼ばれた引数を calls に足し、 rows の file (無ければ落ちる) を答える
FAKE_TABS = '''#!/bin/sh
echo "$*" >> "$FAKE_DECK/calls"
cat "$FAKE_DECK/rows" 2>/dev/null
'''


def user(text: str) -> dict:
    return {"type": "user", "message": {"role": "user", "content": text}}


def meta(text: str) -> dict:
    return {"type": "user", "isMeta": True, "message": {"role": "user", "content": [{"type": "text", "text": text}]}}


def said(text: str) -> dict:
    return {"type": "assistant", "message": {"role": "assistant", "content": [{"type": "text", "text": text}]}}


def tool(name: str, **call) -> dict:
    return {"type": "assistant", "message": {"role": "assistant", "content": [{"type": "tool_use", "name": name, "input": call}]}}


def result(text: str = "ok") -> dict:
    return {"type": "user", "message": {"role": "user", "content": [{"type": "tool_result", "content": text}]}}


def queued(text: str) -> dict:
    return {"type": "attachment", "attachment": {"type": "queued_command", "prompt": text}}


def typed_while_working(text: str) -> dict:
    return {"type": "attachment", "attachment": {"type": "queued_command", "commandMode": "prompt", "prompt": text}}


def relayed(body: str = "終わりました。") -> dict:
    return user(f"{NOTICE}\n<agent-message from=\"AP\" session=\"ses_other\">\n{body}\n</agent-message>")


def row(**fields) -> dict:
    return {"id": 1, "counterpart_tab": TAB, "waiting_on": "operator", "assignee": "agent:tiers/x", "state": "waiting", **fields}


class Cases:
    def __init__(self, work: Path) -> None:
        self.work = work
        self.fails = 0
        self.count = 0
        self.millis: list[float] = []
        (work / "tabs").write_text(FAKE_TABS)
        (work / "tabs").chmod(0o755)
        (work / "client.json").write_text(json.dumps({"machine_name": MACHINE}))
        (work / "order.py").write_text(f"print('> {NOTICE}')\n")
        self.deck([])

    def deck(self, items: list[dict] | None) -> None:
        """作り物の `tabs deck list` の答えを置く。 None は読めない時 (何も答えない)。 呼ばれた記録は空にする。"""
        (self.work / "rows").unlink(missing_ok=True)
        (self.work / "calls").unlink(missing_ok=True)
        if items is not None:
            (self.work / "rows").write_text(json.dumps({"ok": True, "items": items, "unreachable_books": []}))

    def deck_calls(self) -> int:
        path = self.work / "calls"
        return len(path.read_text().splitlines()) if path.exists() else 0

    def run(self, rows: list[dict] | str, *, active: bool = False, child: bool = False, last: str | None = None, raw: str | None = None) -> str:
        path = self.work / f"t{self.count}.jsonl"
        path.write_text(rows if isinstance(rows, str) else "".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows))
        payload = {"hook_event_name": "Stop", "session_id": "s", "transcript_path": str(path), "stop_hook_active": active}
        if last is not None:
            payload["last_assistant_message"] = last
        env = {**os.environ, "AGENT_CHILD": "1" if child else "0", "PWA_SID": TAB, "FAKE_DECK": str(self.work),
               "STRANDED_QUESTION_TABS": str(self.work / "tabs"),
               "STRANDED_QUESTION_CLIENT_CONFIG": str(self.work / "client.json"), "CLIENT_OPENINGS_PY": str(self.work / "order.py")}
        began = time.perf_counter()
        done = subprocess.run([sys.executable, str(HOOK)], input=raw if raw is not None else json.dumps(payload), capture_output=True, text=True, env=env)
        self.millis.append((time.perf_counter() - began) * 1000)
        self.printed = done.stdout
        if done.returncode != 0:
            return f"EXIT {done.returncode}: {done.stderr}"
        return "block" if '"decision": "block"' in done.stdout else ("pass" if not done.stdout.strip() else f"ODD {done.stdout}")

    def expect(self, case: str, want: str, got: str) -> None:
        self.count += 1
        if got != want:
            print(f"FAIL {case}: want={want} got={got}")
            self.fails += 1

    def turn(self, case: str, want: str, text: str, *middle: dict, **options) -> None:
        self.expect(case, want, self.run([user("頼み"), *middle, said(text)], **options))


def announcements(cases: Cases) -> None:
    for text in ["この後で締めます。", "結論です。次で締めて引き継ぎます。", "すぐに締めます。", "この返事を出した後、すぐに締めます。",
                 "締めに入ります。", "締めて入れ替わります。", "全部入れました。\n\n- 残りは無し\n- この後で締めます"]:
        cases.turn(f"予告「{text[:16]}」は止める", "block", text)
    for case, text in {
        "条件 (たら)": "引き金が来たら締める。",
        "条件 (操作者の言葉)": "操作者が締めてよいと言ったら締めます。",
        "条件 (時は)": "終了の発話が来た時は締めます。",
        "疑問 (ますか)": "締めますか。",
        "疑問 (ましょうか)": "締めましょうか？",
        "過去": "締めました。",
        "済 (ています)": "もう締めています。",
        "否定": "今は締めません。",
        "ほかのタブ (否定の過去)": "そのタブが締めなかった。",
        "ほかのタブ (入らなかった)": "まとめの段が締めに入らなかった。",
        "ほかのタブ (主語が子)": "子が締めます。",
        "ほかのタブ (主語が段)": "まとめの段は締めて引き継ぎます。",
        "「」の中の引用": "決まりに「この後で締めます」と書いて止まる形があります。",
        "code の中の引用": "`この後で締めます` と書いた turn を止める hook です。",
        "言及 (と書いた)": "締めますと書いて turn を閉じた例です。",
        "予告の無い文": "実装を進めます。試験を流します。",
    }.items():
        cases.turn(f"当てない: {case}", "pass", text)
    cases.turn("この後の締めの前置きだけの文は通す", "pass", "締めの手順は skill session-end が持ちます。")


def traces(cases: Cases) -> None:
    announce = said("この後で締めます。")
    for case, call in {
        "Skill で session-end を呼ぶ": tool("Skill", skill="session-end"),
        "Skill で名前空間つきの session-end を呼ぶ": tool("Skill", skill="x:session-end"),
        "session-end の SKILL.md を Read": tool("Read", file_path="/a/.claude/skills/session-end/SKILL.md"),
        "tabs rollover を打つ": tool("Bash", command="tabs rollover continue"),
        "journal へ Write": tool("Write", file_path="/a/tiers/AP/journal/2026-12-21/session-01.md", content="x"),
        "log.md へ Edit": tool("Edit", file_path="/a/tiers/AP/log.md", old_string="a", new_string="b"),
        "journal へ Bash の追記": tool("Bash", command="echo x >> tiers/AP/journal/2026-12-21/a.md"),
        "締めの script を打つ": tool("Bash", command="bash .tooling/session-end/close-checks.sh tiers/AP/journal"),
    }.items():
        cases.expect(f"跡 {case} で通る", "pass", cases.run([user("頼み"), call, result(), announce]))
    for case, call in {
        "別の file の Read": tool("Read", file_path="/a/README.md"),
        "journal を読むだけの Bash": tool("Bash", command="cat tiers/AP/journal/2026-12-21/a.md"),
        "別の skill": tool("Skill", skill="code-writing"),
    }.items():
        cases.expect(f"跡でない {case} は止める", "block", cases.run([user("頼み"), call, result(), announce]))
    cases.expect("前の turn の締めは今の turn の跡に数えない", "block",
                 cases.run([user("頼み"), tool("Skill", skill="session-end"), result(), said("済"), user("次の頼み"), announce]))
    cases.expect("道具が差し込んだ文 (isMeta) は turn を区切らない", "pass",
                 cases.run([user("頼み"), tool("Skill", skill="session-end"), result(), meta("Base directory for this skill"), announce]))
    cases.expect("割り込みで届いた発話は turn を区切る", "block",
                 cases.run([user("頼み"), tool("Skill", skill="session-end"), result(), queued("追加"), announce]))
    cases.expect("送られた発話 (client) で turn が始まる", "block",
                 cases.run([user("Message from another session"), announce]))
    cases.expect("予告は最後の文だけを見る (前の文の予告は数えない)", "pass",
                 cases.run([user("頼み"), said("この後で締めます。"), tool("Read", file_path="/a"), result(), said("続けます。")]))


def passes(cases: Cases) -> None:
    rows = [user("頼み"), said("この後で締めます。")]
    cases.expect("stop_hook_active は通す", "pass", cases.run(rows, active=True))
    cases.expect("子のタブは通す", "pass", cases.run(rows, child=True))
    cases.expect("payload の最後の文が予告なら止める", "block", cases.run([user("頼み"), said("済")], last="次で締めます。"))
    cases.expect("壊れた記録は通す", "pass", cases.run("not json\n{\n\x00\x01"))
    cases.expect("空の記録は通す", "pass", cases.run(""))
    cases.expect("形の違う行は通す", "pass", cases.run('[1,2]\n{"type":"user","message":3}\n{"type":"assistant","message":{"content":5}}\n'))
    cases.expect("記録の path が無い payload は通す", "pass", cases.run(rows, raw=json.dumps({"stop_hook_active": False})))
    cases.expect("壊れた payload は通す", "pass", cases.run(rows, raw="not json"))
    cases.expect("存在しない記録は通す", "pass", cases.run(rows, raw=json.dumps({"transcript_path": "/nonexistent/x.jsonl"})))
    big = result("x" * BIG_BYTES)
    cases.expect("末尾の窓を超える turn でも頭まで読んで止める", "block", cases.run([user("頼み"), tool("Read", file_path="/a"), big, said("この後で締めます。")]))
    cases.expect("窓の外の跡も数える", "pass", cases.run([user("頼み"), tool("Skill", skill="session-end"), big, said("この後で締めます。")]))


def stranded_questions(cases: Cases) -> None:
    def closes(case: str, want: str, rows: list[dict], *, items: list[dict] | None = (), asks: int, **options) -> None:
        cases.deck(None if items is None else list(items))
        cases.expect(case, want, cases.run(rows, **options))
        cases.expect(f"{case}: tabs を呼ぶ回数", str(asks), str(cases.deck_calls()))

    ask = said("2 つの案が残っています。どちらにしますか？")
    closes("別のタブの連絡で始まった turn の問いは知らせる", "block", [relayed(), ask], asks=1)
    closes("知らせで始まった turn の問いは知らせる", "block",
           [user("<task-notification>\n<status>completed</status>\n</task-notification>"), ask], asks=1)
    for text in ["この形で入れてよいでしょうか。", "A と B のどちらかを選んでください。", "**入れますか**",
                 "どちらにしますか？\n\n- A: 今の形\n- B: 新しい形"]:
        closes(f"問いの終わり方「{text[:14]}」は知らせる", "block", [relayed(), said(text)], asks=1)
    closes("操作者の発話で始まった turn は何も言わず、 tabs を呼ばない", "pass", [user("どう進める？"), ask], asks=0)
    closes("途中で操作者が打った turn は何も言わない", "pass",
           [relayed(), typed_while_working("それは何の話"), ask], asks=0)
    closes("操作者が打った slash の命令で始まった turn は何も言わない", "pass",
           [user("<command-name>/loop</command-name>"), ask], asks=0)
    closes("問いで終わらない turn は tabs を呼ばない", "pass", [relayed(), said("どちらにするかは決めました。入れます。")], asks=0)
    closes("「」の中の問いは数えない", "pass", [relayed(), said("受けた文は「入れますか？」でした。")], asks=0)
    closes("子のタブは何も言わない", "pass", [relayed(), ask], asks=0, child=True)
    closes("止めた後の続きの turn は通す (知らせるのは 1 回)", "pass", [relayed(), ask], asks=0, active=True)
    closes("このタブの問いが操作者待ちなら何も言わない", "pass", [relayed(), ask], items=[row()], asks=1)
    closes("このタブが作ったやるの行が在れば何も言わない", "pass", [relayed(), ask],
           items=[row(waiting_on=None, assignee="operator", state="todo")], asks=1)
    closes("別のタブの操作者待ちの行は数えない", "block", [relayed(), ask], items=[row(counterpart_tab="ses_other")], asks=1)
    closes("帳面が別の機械に在り、 相手がこの機械の名前つきで返る行も数える", "pass", [relayed(), ask],
           items=[row(counterpart_tab=f"{MACHINE}:{TAB}")], asks=1)
    closes("別の機械の同じ id のタブの行は数えない", "block", [relayed(), ask], items=[row(counterpart_tab=f"there:{TAB}")], asks=1)
    closes("Deck を読めない時は何も言わない", "pass", [relayed(), ask], items=None, asks=1)
    cases.deck([])
    cases.run([relayed(), ask])
    cases.expect("知らせの文は tabs deck ask を名指す", "True", str("tabs deck ask で出す" in cases.printed))


def main() -> int:
    with tempfile.TemporaryDirectory() as folder:
        cases = Cases(Path(folder))
        announcements(cases)
        traces(cases)
        passes(cases)
        stranded_questions(cases)
    if cases.fails:
        return cases.fails
    cases.millis.sort()
    typical = statistics.median(cases.millis)
    print(f"test-close-announce-gate: all passed ({cases.count} cases, hook per call: median {typical:.0f} ms, max {cases.millis[-1]:.0f} ms)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
