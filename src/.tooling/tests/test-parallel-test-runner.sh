#!/bin/bash
# test-parallel-test-runner.sh - lib/parallel_test_runner.py (= 型の取り込みが派生の試験を並列で流す口) を、 作り物の試験 script で確かめる。
# 2 本が同時に流れる事 (= 互いの印の file を待ち合う 2 本が、 並列でだけ緑になる。 秒の比べはしない)・負荷の線が narrow か stop の間は
# 1 本ずつ流す事 (= 同じ 2 本が赤になる)・赤の script の名前を 1 行ずつ出して終了コードが赤の数になる事・
# `GIT_*` とタブの変数が script に渡らず、 ほかの変数は渡る事・stdin が /dev/null で出力が捨てられる事・
# 時間の枠 (`--budget`) で、 終わらない script を組ごと止めて持ち越し (= 赤でない) にし、 始めていない script は始めない事。
#
#   bash .tooling/tests/test-parallel-test-runner.sh
set -u
LIB="$(cd "$(dirname "$0")/../lib" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

AGENT="${T}/agent"
TESTS="${AGENT}/.tooling/tests"
MARKS="${T}/marks"
MACHINE="${T}/machine"
mkdir -p "${TESTS}" "${MACHINE}/state/platform" "${MACHINE}/manifest"
: > "${MACHINE}/manifest/load-line.toml"

# 機械が線のどこに在るかを、 新しい B の file で決める (= 古い B は機械の CPU を読み直すので、 時刻は今にする)
set_machine_state() { # <under|narrow|stop>
    printf '{"at": "%s", "cores": 8, "state": "%s"}\n' \
        "$(python3 -c 'from datetime import datetime, timezone; print(datetime.now(timezone.utc).isoformat())')" "$1" \
        > "${MACHINE}/state/platform/load-line.json"
}

# 互いの印を待ち合う script を書く: 自分の start を置き、 相手の start を待ち、 saw を置き、 相手の saw を待つ。
# 相手と同時に流れた時だけ両方が最後まで進む (= 待つ上限 <ticks> × 0.1 秒を過ぎれば赤)
write_peer() { # <名前> <相手の名前> <待つ上限の回数>
    cat > "${TESTS}/test-$1.sh" <<EOF
d="${MARKS}"
wait_for() { for _ in \$(seq 1 $3); do [ -e "\$d/\$1" ] && return 0; sleep 0.1; done; return 1; }
touch "\$d/$1.start"
wait_for $2.start || exit 1
touch "\$d/$1.saw"
wait_for $2.saw
EOF
}
clear_scripts() { rm -rf "${TESTS}" "${MARKS}"; mkdir -p "${TESTS}" "${MARKS}"; }

# 流す: 出力は ${T}/out、 終了コードは rc。 stdin は 4 秒で閉じる pipe (= runner が script に /dev/null を渡す事の確かめ)
run_runner() { # <runner の引数...>
    AGENT_PLATFORM_ROOT="${MACHINE}" python3 "${LIB}/parallel_test_runner.py" --root "${AGENT}" "$@" > "${T}/out" 2>&1 < <(sleep 4)
    rc=$?
}
all_scripts() { ls "${TESTS}"/test-*.sh; }

# --- 同時に流れる (= 緑の機械) -------------------------------------------------------------
clear_scripts
set_machine_state under
write_peer a b 300
write_peer b a 300
run_runner --jobs 2 $(all_scripts)
check "2 本は同時に流れ、 互いの印を見て緑になる (exit 0)" [ "${rc}" -eq 0 ]
check "同時に流した数を言う" grep -qE "^  ran 2 scripts, 2 at a time, in [0-9]+s \(load line: under\)$" "${T}/out"
check "緑なら script の名前を出さない" [ "$(grep -c FAIL "${T}/out")" -eq 0 ]

# --- 線の上 (narrow・stop) は 1 本ずつ (= 同じ 2 本は待ち合えず赤になる) -------------------------
for line_state in narrow stop; do
    clear_scripts
    set_machine_state "${line_state}"
    write_peer a b 10
    write_peer b a 10
    run_runner --jobs 2 $(all_scripts)
    check "${line_state}: 1 本ずつ流すので、 待ち合う 2 本は赤になる (exit 2)" [ "${rc}" -eq 2 ]
    check "${line_state}: 並列の数 1 と線の state を言う" grep -qE "^  ran 2 scripts, 1 at a time, in [0-9]+s \(load line: ${line_state}\)$" "${T}/out"
done

# --- 赤の script の名前と終了コード -------------------------------------------------------
clear_scripts
set_machine_state under
echo 'exit 0' > "${TESTS}/test-ok.sh"
for name in red-a red-b red-c; do echo 'exit 3' > "${TESTS}/test-${name}.sh"; done
run_runner $(all_scripts)
check "終了コードは赤の数" [ "${rc}" -eq 3 ]
for name in red-a red-b red-c; do
    check "赤の script を root からの path で 1 行ずつ名指す (${name})" grep -qxF "  FAIL .tooling/tests/test-${name}.sh (run it to see why)" "${T}/out"
done
check "緑の script は名指さない" [ "$(grep -c 'test-ok' "${T}/out")" -eq 0 ]
check "本数と並列の数を 1 行で言う" grep -qE "^  ran 4 scripts, [0-9]+ at a time, in [0-9]+s \(load line: under\)$" "${T}/out"

# --- 環境変数: GIT_* とタブの変数は渡さず、 ほかは渡す ---------------------------------------
clear_scripts
cat > "${TESTS}/test-env.sh" <<'EOF'
for name in AGENT_CHILD AGENT_TIER PWA_SID PWA_NOTE PWA_PORT PWA_FAVORITES GIT_DIR GIT_FOO_BAR; do
    [ -z "${!name+x}" ] || exit 1
done
[ "${KEEP_ME:-}" = "yes" ]
EOF
(
    export GIT_DIR=/nonexistent GIT_FOO_BAR=1 AGENT_CHILD=1 AGENT_TIER=tier PWA_SID=s PWA_NOTE=n PWA_PORT=1 PWA_FAVORITES=f KEEP_ME=yes
    run_runner $(all_scripts)
    exit "${rc}"
)
env_rc=$?
check "GIT_* とタブの変数は script に渡らず、 ほかの変数は渡る" [ "${env_rc}" -eq 0 ]

# --- stdin は /dev/null、 出力は捨てる -------------------------------------------------------
clear_scripts
cat > "${TESTS}/test-quiet.sh" <<'EOF'
echo "NOISE-ON-STDOUT"
echo "NOISE-ON-STDERR" >&2
read -t 2 -r _ ; [ $? -eq 1 ]
EOF
run_runner $(all_scripts)
check "stdin は /dev/null (= 読むとすぐ EOF)" [ "${rc}" -eq 0 ]
check "script の出力は捨てる" [ "$(grep -c NOISE "${T}/out")" -eq 0 ]

# --- 時間の枠 (--budget): 終わらない script は止めて持ち越し、 始めていない script は始めない。 持ち越しは赤でない ------
clear_scripts
set_machine_state under
echo 'exit 0' > "${TESTS}/test-fast.sh"
echo 'exit 3' > "${TESTS}/test-red.sh"
cat > "${TESTS}/test-slow.sh" <<EOF
sleep 300 &
echo \$! > "${MARKS}/slow-child.pid"
wait
EOF
run_runner --budget 2 $(all_scripts)
check "枠を越えた script は持ち越しで、 終了コードは赤の数だけ (= 赤 1 本で 1)" [ "${rc}" -eq 1 ]
check "枠の中で終わらない script を持ち越しとして 1 行で名指す" grep -qxF "  DEFERRED .tooling/tests/test-slow.sh (not finished within the budget)" "${T}/out"
check "赤は今まで通り名指す" grep -qxF "  FAIL .tooling/tests/test-red.sh (run it to see why)" "${T}/out"
check "緑の script は名指さない" [ "$(grep -c 'test-fast' "${T}/out")" -eq 0 ]
check "止めるまでの秒が枠の近くで、 script の 300 秒を待たない" grep -qE "^  ran 3 scripts, [0-9]+ at a time, in [2-9]s " "${T}/out"
slow_child="$(cat "${MARKS}/slow-child.pid" 2>/dev/null || true)"
check "止める時は script が立てた process も止まる (= 組ごと)" bash -c '[ -n "$1" ] && ! kill -0 "$1" 2>/dev/null' _ "${slow_child}"
[ -z "${slow_child}" ] || kill "${slow_child}" 2>/dev/null || true

clear_scripts
set_machine_state narrow
echo 'sleep 300' > "${TESTS}/test-a-slow.sh"
echo "touch \"${MARKS}/b-ran\"" > "${TESTS}/test-b-later.sh"
run_runner --budget 2 $(all_scripts)
check "1 本ずつ流す機械で、 枠が尽きた後の script は始めずに持ち越す (exit 0)" [ "${rc}" -eq 0 ]
check "始めていない script も持ち越しとして名指す" grep -qxF "  DEFERRED .tooling/tests/test-b-later.sh (not finished within the budget)" "${T}/out"
check "始めていない script は流れていない" [ ! -e "${MARKS}/b-ran" ]

clear_scripts
set_machine_state under
echo 'exit 0' > "${TESTS}/test-fast.sh"
run_runner --budget 30 $(all_scripts)
check "枠の中で終わる script は持ち越さない" [ "$(grep -c DEFERRED "${T}/out")" -eq 0 ]
check "枠の中で終われば緑 (exit 0)" [ "${rc}" -eq 0 ]

echo "test-parallel-test-runner: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
