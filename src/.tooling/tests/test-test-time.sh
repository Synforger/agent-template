#!/bin/bash
# test-test-time.sh - lib/test_time.py の判定 (= file・状態に触らない計算) を直に呼んで確かめる。
# 試験の命令と閉じる手と重い流し (= 試験と build) の見分け・段の folder・基準の鍵・鳴る線・遅い所の行・入口の 1 行 (並列の数も) の読み。 hook の動き (= 記録・鳴らす・止める)
# は tests/test-test-time-gate.sh が持ち、 この file は hook の無い派生にも降りる。
#
#   bash .tooling/tests/test-test-time.sh
set -u
LIB="$(cd "$(dirname "$0")/../lib" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
T="$(cd -P "${T}" && pwd)"
REPO="${T}/repo"
mkdir -p "${REPO}/sub" "${T}/plain"
export LIB REPO PLAIN="${T}/plain"
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
# judge <Python の式> [C] [C2] [O]: lib の口を呼んだ式が真なら 0。 式の中では C・C2 (命令)・O (出力)・R (repo)・P (git の外の folder) を使える
judge() {
    C="${2:-}" C2="${3:-}" O="${4:-}" python3 -c 'import os, sys
from pathlib import Path
sys.path.insert(0, os.environ["LIB"])
from test_time import *
C, C2, O = os.environ["C"], os.environ["C2"], os.environ["O"]
R, P = Path(os.environ["REPO"]), Path(os.environ["PLAIN"])
sys.exit(0 if eval(sys.argv[1]) else 1)' "$1"
}

# --- 試験の命令の見分け -------------------------------------------------------------------------------
for command in "pytest -q" "python -m pytest" "uv run pytest tests" "task test" "task test:unit" "task ci" "npm test" "pnpm test" \
    "yarn test" "vitest run" "npx vitest" "bats tests" "go test ./..." "cargo test" "cd sub && pytest" "task -d sub test" \
    "FOO=1 pytest -q | tail -5" "git -C ${REPO} status; pytest"; do
    check "試験として見分ける: ${command}" judge 'len(test_runs(C, R)) == 1' "${command}"
done
for command in "pip install pytest" "echo pytest" "npm run build" "grep -n 'go test' Makefile" "task lint" "ls" "git commit -m 'pytest fix'"; do
    check "試験でない命令は見分けない: ${command}" judge 'test_runs(C, R) == []' "${command}"
done

# --- 命令の読み方: 引用・heredoc・注釈の中は命令でなく、 包みの命令 (= direnv exec・env など) の中は命令 ----------------
NOT_A_TEST=('gh issue comment 1 --body "checks pass; task ci runs in Actions.; done"'
    $'echo "checks pass\npytest -q\ndone"'
    $'cat > note.md <<\'X\'\nit\'s a note\npytest -q\ngit commit -m x\nX'
    'ls # then; pytest -q')
for command in "${NOT_A_TEST[@]}"; do
    check "文の中の試験の名前は試験に数えない: ${command}" judge 'test_runs(C, R) == []' "${command}"
done
for command in "direnv exec ${REPO} pytest -q" "env -u PWA_SID pytest -q" "timeout 60 pytest -q" "pytest -q 2>&1 | tail -1"; do
    check "包みの中の試験は数える: ${command}" judge 'len(test_runs(C, R)) == 1' "${command}"
done
REAL_CLOSING=('git commit -m "a; b" -- f'
    $'git commit -q -m "subject\n\nbody; with | marks\n\nCo-Authored-By: x" -- f'
    $'git diff --stat && git commit -q -m "subject\n\nbody" -- f'
    'direnv exec /tools gh pr create --title t'
    $'direnv exec /tools gh pr create --title t --body "$(cat <<\'X\'\nit is a body; with marks\nX\n)" 2>&1 | tail -1'
    'direnv exec /tools /agent/.tooling/work/pr-land.sh 5 --squash > land.log 2>&1'
    'env -u GH_TOKEN gh pr merge 5 --squash')
REAL_CLOSING+=($'gh pr create --body "$(cat <<\'X\'\nit\'s a "body; with an odd quote\nX\n)"')
NOT_CLOSING=($'echo "steps\ngit commit -m x\ndone"'
    $'cat > note.md <<\'X\'\ngit commit -m x\ntabs report done f.md\nX'
    'ls # then; git commit -m x')
for command in "${REAL_CLOSING[@]}"; do
    check "実際の形の閉じる手を見分ける: ${command}" judge 'is_closing_hand(C)' "${command}"
done
for command in "${NOT_CLOSING[@]}"; do
    check "文の中の閉じる手は閉じる手に数えない: ${command}" judge 'not is_closing_hand(C)' "${command}"
done

# --- folder を変数で渡す形 (= `W=<worktree>; cd "$W" && pytest`) も、 その folder の試験として数える ---------------------
for command in "W=${REPO}/sub; cd \"\$W\" && pytest -q" "export W=${REPO}"$'\n'"cd \"\${W}/sub\" && pytest -q" "R=${REPO}; W=\$R/sub; task -d \"\$W\" test"; do
    check "変数の folder の試験を、 その folder の試験として数える: ${command}" judge '[f for f, _ in test_runs(C, P)] == [R / "sub"]' "${command}"
done

# --- 基準の鍵は試験の段の folder と命令だけ (= 前後の段・cd の書き方では割れない) ---------------------------------
check "前後の段が違っても同じ試験の名前" judge 'runs_label(str(R), test_runs(C, R)) == runs_label(str(R), test_runs(C2, R))' \
    "pytest -q" "printf x > f.txt && pytest -q 2>&1 | tail -1"
check "別の folder で流した同じ命令は別の名前" judge 'runs_label(str(R), test_runs(C, R)) != runs_label(str(R), test_runs(C2, R))' \
    "cd ${REPO}/sub && pytest -q" "pytest -q"
check "cd で入っても cwd で居ても同じ folder なら同じ名前 (sub: pytest -q)" \
    judge 'runs_label(str(R), test_runs(C, R)) == runs_label(str(R), test_runs(C2, R / "sub")) == "sub: pytest -q"' \
    "cd ${REPO}/sub && pytest -q" "pytest -q | tail -1"

# --- 鳴る線と基準の更新 ---------------------------------------------------------------------------------
check "線ちょうど (8 → 13 秒) は鳴らない" judge 'not rings(8.0, 13.0)'
check "初めての試験の時間を基準にする" judge 'next_base(None, 10.0) == 10.0'
check "線の内 (基準 10 → 12 秒) なら基準は動かさない" judge 'next_base(10.0, 12.0) == 10.0'
check "短くなったら基準を下げる (10 → 8 秒)" judge 'next_base(10.0, 8.0) == 8.0'

# --- 遅い所の行 -----------------------------------------------------------------------------------------
check "vitest の報告の遅い所の行も読む" judge '"1430 ms  src/a.test.js > waits" in "\n".join(slowest_lines(O))' "" "" \
    "$(printf ' Test Files  3 passed\n\nslowest 2 tests\n   1430 ms  src/a.test.js > waits\n     12 ms  src/b.test.js > quick\n')"
DURATIONS="$(printf '== slowest 10 durations ==\n'; for n in 1 2 3 4 5 6 7 8 9 10 11 12; do printf '%d.50s call     tests/x.py::test_n%d\n' $((20 - n)) "${n}"; done)"
check "pytest の遅い所を上から 10 本読む" \
    judge '(lambda s: "test_n10" in s and "test_n11" not in s and "19.50s call" in s)("\n".join(slowest_lines(O)))' "" "" "${DURATIONS}"

# --- 基準の鍵は (repo の根, 命令, 選んだ area の組)。 入口の 1 行 `test-select:` から取る --------------------------------
SEL_NONE=$'test-select: kind=none areas=- files=0\n'
sel_part() { printf 'test-select: kind=part areas=%s files=3\n' "$1"; }
check "area の並びが違っても同じ組" \
    judge 'baseline_key(str(R), "task ci", merged_selection(parse_selections(C))) == baseline_key(str(R), "task ci", merged_selection(parse_selections(C2)))' \
    "$(sel_part a,b)" "$(sel_part b,a)"
check "1 つの命令の複数の 1 行は束の組で読む (none と part は part)" \
    judge 'merged_selection(parse_selections(C)).kind == KIND_PART and baseline_key(str(R), "task ci", merged_selection(parse_selections(C))) == baseline_key(str(R), "task ci", merged_selection(parse_selections(C2)))' \
    $'run 1\n'"${SEL_NONE}$(sel_part core)" "$(sel_part core)"
check "1 行の無い流しの鍵は area の組を持たない (今と同じ)" judge 'baseline_key(str(R), "task ci", merged_selection(parse_selections(O))).count(chr(9)) == 1' "" "" "all green"

# --- 並列の数は、 1 行に在る時だけ鍵に入れる (= 並列の違う流しどうしを比べない) ------------------------------------------
sel_parallel() { printf 'test-select: kind=part areas=core files=3 parallel=%s\n' "$1"; }
check "並列の数の違う流しは別の鍵" \
    judge 'baseline_key(str(R), "task ci", merged_selection(parse_selections(C))) != baseline_key(str(R), "task ci", merged_selection(parse_selections(C2)))' \
    "$(sel_parallel 2)" "$(sel_parallel 8)"
check "並列の数の在る流しは、 無い流しと別の鍵" \
    judge 'baseline_key(str(R), "task ci", merged_selection(parse_selections(C))) != baseline_key(str(R), "task ci", merged_selection(parse_selections(C2)))' \
    "$(sel_parallel 4)" "$(sel_part core)"
check "並列の数の無い 1 行の鍵は今の形 (= 末尾は area の組だけ)" \
    judge 'baseline_key(str(R), "task ci", merged_selection(parse_selections(C))).endswith("\tareas=core")' "$(sel_part core)"
check "並列の数を読む" judge 'merged_selection(parse_selections(C)).parallel == 4 and selection_label(merged_selection(parse_selections(C))) == "areas=core parallel=4"' "$(sel_parallel 4)"
check "1 つの命令の複数の 1 行の並列は一番大きい値" \
    judge 'merged_selection(parse_selections(C)).parallel == 6' "$(sel_parallel 2)"$'\n'"$(sel_parallel 6)"$'\n'"$(sel_part core)"
check "all の 1 行の並列も読む" judge 'selection_label(merged_selection(parse_selections(C))) == "all parallel=3"' $'test-select: kind=all areas=- files=9 parallel=3\n'
check "parallel 付きの行は area の組と kind を保つ" \
    judge 'parse_selections(C) == [RunSelection(KIND_PART, ("a", "b"), 8)]' $'test-select: kind=part areas=b,a files=2 parallel=8\n'
check "形の違う並列の行は読まない" judge 'parse_selections(C) == []' $'test-select: kind=all areas=- files=9 parallel=x\n'

# --- 負荷の線で止める重い流し (= 試験と build。 裏か前かは見ない) ------------------------------------------------------
for command in "pytest -q" "task ci" "cmake --build build -j3" "cmake --build ." "make -j8" "make -C sub all" "ninja -C out" \
    "xcodebuild -scheme App build" "cargo build --release" "go build ./..." "npm run build" "pnpm build" "pnpm run build" \
    "yarn build" "./gradlew assemble" "nohup make all > build.log 2>&1" "while ! pytest -x tests/test_a.py; do :; done" \
    "cd sub && env FOO=1 make" "LOAD_GATE_ASK=1 pytest -q" "timeout 600 cargo test" "xcrun xcodebuild -scheme App build" \
    "xcrun --sdk iphoneos xcodebuild build"; do
    check "重い流しと見分ける: ${command}" judge 'is_heavy_run(C)' "${command}"
done
for command in "cmake -S . -B out" "python3 scripts/declarations.py --workers 8" "python3 -c 'while True: pass'" "git status" \
    "ls" "echo make" "grep -n 'make' Makefile" "bash scripts/repeat_until_fail.sh" "git commit -m 'make build'" "tabs capacity"; do
    check "重くない命令は見分けない: ${command}" judge 'not is_heavy_run(C)' "${command}"
done

# --- 命令の頭の包みと shell の文字列の中 (= 後ろの命令をそのまま走らせる物は外し、 `bash -c '…'` の中身は外の命令と同じに読む) ----
for command in "nice -n 10 task test:backend" "nice task test:backend" "nice -10 pytest" "nice --adjustment=5 pytest" "caffeinate -i task test:backend" \
    "caffeinate -t 3600 pytest" "ionice -c 3 pytest" "taskpolicy -b pytest" "time pytest" "env -u X pytest" \
    "(task test:backend > /tmp/a 2>&1; echo \$?) &" "(cd sub; task test)" "{ task test; }" \
    "bash -c 'task test:backend'" "sh -c 'pytest backend'" "zsh -c 'cargo test'" "bash -lc 'pytest'" "bash -o pipefail -c 'pytest'" \
    "bash -c \"bash -c 'task ci'\"" "bash -c 'cd sub && (nice -n 5 pytest -q)'" "echo start; bash -c 'echo x; pytest'" \
    "python3 .tooling/runners/heavy_run.py --label x --where local -- bash -c 'nice -n 10 task test:backend'" \
    "python3 .tooling/runners/heavy_run.py --label x -- nice -n 10 task test:backend"; do
    check "包みの中の試験は試験として見分ける: ${command}" judge 'len(test_runs(C, R)) >= 1' "${command}"
    check "包みの中の試験は重い流しと見分ける: ${command}" judge 'is_heavy_run(C)' "${command}"
done
for command in "nice -n 10 task test:backend" "(task test:backend > /tmp/a 2>&1; echo \$?) &" "bash -c 'task test:backend'" "bash -c 'nice -n 10 pytest'" \
    "caffeinate -i task test:backend" "sh -c 'pytest backend'" "bash -c \"bash -c 'task ci'\""; do
    check "包みの中の包んでいない重い流しも、 負荷の線の対象に数える: ${command}" judge 'is_unwrapped_heavy_run(C)' "${command}"
done
for command in "python3 .tooling/runners/heavy_run.py --label x --where local -- bash -c 'nice -n 10 task test:backend'" \
    "python3 .tooling/runners/heavy_run.py --label x -- nice -n 10 task test:backend" "bash -c 'heavy-run --label x -- task test:backend'" \
    "nice heavy-run --label x -- task test:backend"; do
    check "受付の命令で包んだ包みの中の流しは、 包んでいない重い流しに数えない: ${command}" judge 'not is_unwrapped_heavy_run(C)' "${command}"
done
for command in "bash t.sh" "bash -c 'echo hi'" "bash -c 'echo x; ls'" "nice -n 10 ls" "caffeinate -i sleep 1" "(cd sub; ls)" "bash -c 'unbalanced \""; do
    check "包みの中が試験でも build でもなければ見分けない: ${command}" judge 'test_runs(C, R) == [] and not is_heavy_run(C)' "${command}"
done
check "nice の値の旗 (-n 10) を飛ばして命令を読む" judge 'command_words(C.split()) == ["task", "test:backend"]' "nice -n 10 task test:backend"
check "貼り付いた ( を外し、 閉じの ) も外す" judge 'command_words(C.split()) == ["task", "test"]' "(task test)"
check "包みの中の試験の名前は、 包まない同じ試験と同じ" judge 'runs_label(str(R), test_runs(C, R)) == runs_label(str(R), test_runs(C2, R))' \
    "nice -n 10 bash -c 'pytest -q'" "pytest -q"
check "bash -c の中の試験の段が試験の秒を測る" judge 'is_timed_alone(C)' "bash -c 'task test:backend' | tail -3"

# --- 受付の命令の包み (= `--` の後ろを命令として読む) -----------------------------------------------------------------
for command in "python3 .tooling/runners/heavy_run.py --label t -- pytest -q" "python3 /abs/path/heavy_run.py --label t --where sub -- task test" \
    ".tooling/runners/heavy_run.py --label t -- npm test" "FOO=1 python3 .tooling/runners/heavy_run.py --label t -- bats tests" \
    "cd sub && python3 .tooling/runners/heavy_run.py --label t -- pytest" "heavy-run --label t -- pytest -q" \
    "FOO=1 heavy-run --label t --where sub -- task test" "/home/u/.local/bin/heavy-run --label t -- bats tests" \
    "cd sub && heavy-run --label t -- pytest"; do
    check "受付の命令で包んだ試験は試験として見分ける: ${command}" judge 'len(test_runs(C, R)) == 1' "${command}"
    check "受付の命令で包んだ試験は重い流しと見分ける: ${command}" judge 'is_heavy_run(C)' "${command}"
done
for command in "python3 .tooling/runners/heavy_run.py --label t" "python3 .tooling/runners/heavy_run.py --label t -- echo pytest" \
    "python3 .tooling/runners/heavy_run.py --label t -- ls" "heavy-run --label t" "heavy-run --label t -- echo pytest" \
    "heavy-run --label x -- bash t.sh"; do
    check "包む命令が試験でない受付の命令は試験に数えない: ${command}" judge 'test_runs(C, R) == []' "${command}"
    check "包む命令が重くない受付の命令は重い流しに数えない: ${command}" judge 'not is_heavy_run(C)' "${command}"
done
check "受付の命令で包んだ build は重い流しと見分ける" judge 'is_heavy_run(C)' "python3 .tooling/runners/heavy_run.py --label b -- pnpm build"
check "heavy-run は包みとして外し、 中の命令の語を読む" judge 'command_words(C.split()) == ["bash", "t.sh"]' "heavy-run --label x -- bash t.sh"
check "heavy-run で包んだ build は重い流しと見分ける" judge 'is_heavy_run(C)' "heavy-run --label b -- pnpm build"
check "包んだ試験の名前は、 包まない同じ試験と同じ" judge 'runs_label(str(R), test_runs(C, R)) == runs_label(str(R), test_runs(C2, R))' \
    "python3 .tooling/runners/heavy_run.py --label t -- pytest -q" "pytest -q"
check "包んだ試験の folder は、 前の段の cd で決まる" judge '[f for f, _ in test_runs(C, P)] == [R / "sub"]' \
    "cd ${REPO}/sub && python3 .tooling/runners/heavy_run.py --label t -- pytest"
check "包んだ試験の段が試験の秒を測る" judge 'is_timed_alone(C)' "python3 .tooling/runners/heavy_run.py --label t -- pytest -q | tail -3"

# --- 負荷の線で止めるのは、 受付の命令で包んでいない重い流しだけ -----------------------------------------------------------
for command in "pytest -q" "task ci" "pnpm build" "python3 .tooling/runners/heavy_run.py --label a -- pytest && pytest" \
    "pytest; python3 .tooling/runners/heavy_run.py --label a -- pnpm build" "heavy_run.py --label a -- ls && make" \
    "heavy-run --label a -- pytest && pytest" "heavy-run --label a -- ls && make"; do
    check "包んでいない重い流しが在る: ${command}" judge 'is_unwrapped_heavy_run(C)' "${command}"
done
for command in "python3 .tooling/runners/heavy_run.py --label t -- pytest -q" "FOO=1 python3 /abs/heavy_run.py --label t --where sub -- task test" \
    ".tooling/runners/heavy_run.py --label t -- pnpm build" "cd sub && python3 .tooling/runners/heavy_run.py --label t -- bats tests | tail -3" \
    "heavy-run --label t -- pytest -q" "FOO=1 heavy-run --label t --where sub -- task test" "cd sub && heavy-run --label t -- bats tests | tail -3" \
    "python3 .tooling/runners/heavy_run.py --label t" "heavy-run --label t" "git status" "ls"; do
    check "包んだ流しと重くない命令は、 包んでいない重い流しに数えない: ${command}" judge 'not is_unwrapped_heavy_run(C)' "${command}"
done
check "包んだ流しは、 重い流しの見分けでは今も重い" judge 'is_heavy_run(C)' "python3 .tooling/runners/heavy_run.py --label t -- pytest -q"

# --- 全体の流しの理由と夜の窓 (= 時計は TZ=UTC の秒で渡す) --------------------------------------------------------------
export TZ=UTC
for pair in "night:FULL_RUN_REASON=night task ci" "release:FULL_RUN_REASON=release pytest" "operator:FULL_RUN_REASON=operator task ci" \
    "night:python3 .tooling/runners/heavy_run.py --label t -- env FULL_RUN_REASON=night task ci"; do
    check "理由の印を読む: ${pair}" judge 'full_run_reason(C2) == C' "${pair%%:*}" "${pair#*:}"
done
for command in "task ci" "FULL_RUN_REASON=holiday task ci" "echo 'FULL_RUN_REASON=night x' && task ci" "XFULL_RUN_REASON=night task ci"; do
    check "理由として読まない: ${command}" judge 'full_run_reason(C) is None' "${command}"
done
for hour in 23 0 3 6; do
    check "夜の窓の中: ${hour} 時" judge "is_night(${hour} * 3600 + 1800)"
done
for hour in 7 12 22; do
    check "夜の窓の外: ${hour} 時" judge "not is_night(${hour} * 3600)"
done
check "release は昼でも通す" judge 'full_run_refusal(REASON_RELEASE, "r", 12 * 3600) is None'
check "operator は昼でも通す" judge 'full_run_refusal(REASON_OPERATOR, "r", 12 * 3600) is None'
check "夜の night は通す" judge 'full_run_refusal(REASON_NIGHT, "r", 3 * 3600) is None'
check "昼の night は断り、 夜の窓の外と書く" judge '"時計の外" in full_run_refusal(REASON_NIGHT, "r", 12 * 3600)'
check "理由が無ければ断り、 選ぶ口を次の手に書く" judge '"選ぶ口" in full_run_refusal(None, "r", 3 * 3600)'
check "断る文に、 名指した呼びは通ると書く" judge '"名指した呼びは通る" in full_run_refusal(None, "r", 3 * 3600)'
check "断る文に repo の名前と 3 つの理由を書く" judge 'all(word in full_run_refusal(None, "myrepo", 0) for word in ("myrepo", "=night", "=release", "=operator"))'

# --- 記録を書いた claude の process が居るか (= 居ない記録は終わった物) ----------------------------------------------
# owner <記録の dict> <居るか True|False> <今の始まりの時刻 (取れなければ None)>
owner() { judge "is_owner_gone($1, lambda pid: $2, lambda pid: $3)"; }
kept_owner() { judge "not is_owner_gone($1, lambda pid: $2, lambda pid: $3)"; }
RECORD='{"claude_pid": 4242, "claude_started": "Sun Dec 13 02:00:00 2026"}'
SAME='"Sun Dec 13 02:00:00 2026"'
OTHER='"Sun Dec 13 03:00:00 2026"'
check "居ない pid の記録は終わった物" owner "${RECORD}" False None
check "同じ pid で始まりの時刻が違う記録は終わった物 (= pid の使い回し)" owner "${RECORD}" True "${OTHER}"
check "pid も始まりの時刻も同じ記録は残る" kept_owner "${RECORD}" True "${SAME}"
check "今の始まりの時刻が取れなければ pid だけで判定する" kept_owner "${RECORD}" True None
check "始まりの時刻の無い記録は pid だけで判定する (居る)" kept_owner '{"claude_pid": 4242}' True "${OTHER}"
check "始まりの時刻の無い記録は pid だけで判定する (居ない)" owner '{"claude_pid": 4242}' False None
for record in '{}' '{"claude_pid": None}' '{"claude_pid": "4242"}' '{"claude_pid": 0}' '{"claude_pid": -1}'; do
    check "pid の欄の無い・数でない記録は process を見ずに残す: ${record}" kept_owner "${record}" False None
done

# --- 手元で e2e を打つ段の見分け (= `e2e_runs`。 通すか止めるかの判定は tests/test-e2e-gate.sh) ------------------------------
for command in "npx playwright test" "pnpm exec playwright test --project=x" "pnpm dlx playwright test" "yarn playwright test" \
    "bunx playwright test" "node_modules/.bin/playwright test" "npx -y playwright test" "npx playwright@1.50 test" "pnpm e2e" "pnpm run e2e" \
    "pnpm test:e2e" "npm run e2e" "npm run test:e2e" "yarn e2e" "task e2e" "task test:e2e" "make e2e" "make -j 4 e2e" "pnpm -C web e2e" \
    "pnpm --filter web run e2e" "pnpm -r run e2e" "pnpm install && pnpm e2e" "env CI=1 nice -n 5 timeout 9 pnpm e2e" "direnv exec . pnpm e2e" \
    "bash -c 'cd web && pnpm e2e'" "sh -c 'npm run test:e2e'" "caffeinate -i pnpm e2e"; do
    check "e2e を打つ段と見分ける: ${command}" judge 'len(e2e_runs(C)) == 1 and not e2e_runs(C)[0].wrapped' "${command}"
done
for command in "heavy-run --label x -- pnpm e2e --project=x" "python3 .tooling/runners/heavy_run.py --label a -- npx playwright test" \
    "heavy-run --label x -- bash -c 'cd web && pnpm e2e'" "nice heavy-run --label x -- task e2e"; do
    check "受付の命令で包んだ e2e は包みの中と見分ける: ${command}" judge 'len(e2e_runs(C)) == 1 and e2e_runs(C)[0].wrapped' "${command}"
done
check "包みの外の e2e は、 受付の命令が前の段に在っても包みの外と見分ける" judge '[run.wrapped for run in e2e_runs(C)] == [False]' "heavy-run -- true; pnpm e2e"
check "e2e が 2 段在る命令は 2 つに数える" judge 'len(e2e_runs(C)) == 2' "pnpm e2e --project=a && heavy-run -- pnpm e2e"
for command in "grep e2e foo" "cat e2e.spec.ts" "gh run view 1 --log | grep e2e" "git commit -m 'pnpm e2e'" "echo playwright test" "pnpm add e2e-kit" \
    "pnpm test" "make -C d build" "task build" "git log --oneline e2e" "npx playwright install" "pnpm exec playwright install chromium" \
    "grep playwright test" "heavy-run --label e2e-gate -- bash tests/x.sh" "npm install" "ls e2e" "# pnpm e2e" $'cat <<X\npnpm e2e\nX'; do
    check "e2e を走らせない命令は見分けない: ${command}" judge 'e2e_runs(C) == []' "${command}"
done

# --- commit の門が枠を越えた記録の行 --------------------------------------------------------------------------------
GATE_ROW="gate_over_row(datetime.fromisoformat('2026-12-20T05:00:00+00:00'), 75.4, 60.0, ['b.sh', 'a.sh'], ['slow.sh'], {'slow.sh': ['x/2', 'x/1'], 'a.sh': ['x/1']}, 'narrow')"
check "持ち越しの行は、 時刻・秒・枠・流した試験・持ち越した試験を持つ" judge "(row := ${GATE_ROW})['at'] == '2026-12-20T05:00:00+00:00' and row['gate_seconds'] == 75.4 and row['budget_seconds'] == 60.0 and row['ran'] == ['a.sh', 'b.sh'] and row['deferred'] == ['slow.sh']" "" "" ""
check "選びの理由は試験ごとに、 選んだ path を並べて持つ" judge "${GATE_ROW}['selected_by'] == {'a.sh': ['x/1'], 'slow.sh': ['x/1', 'x/2']}" "" "" ""
check "持ち越しが在る時の理由の文は、 本数と枠と負荷の線を言い、 流す場を言う" judge "all(word in ${GATE_ROW}['reason'] for word in ('1 of 3', '60s budget', 'narrow', 'CI runs them'))" "" "" ""
check "記録の行は呼んだ所の名前を持ち、 既定は commit の門" judge "${GATE_ROW}['source'] == 'commit gate' and gate_over_row(datetime.fromisoformat('2026-12-20T00:00:00+00:00'), 61.0, 60.0, [], [], {}, 'under', source='sync')['source'] == 'sync'" "" "" ""
check "持ち越しが無く門が長かった時の理由の文は、 試験の外の段が長かったと言う" judge "'every selected test finished' in gate_over_row(datetime.fromisoformat('2026-12-20T00:00:00+00:00'), 61.0, 60.0, ['a.sh'], [], {}, 'under')['reason']" "" "" ""

echo "test-test-time: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
