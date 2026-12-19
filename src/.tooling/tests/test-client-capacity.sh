#!/bin/bash
# .tooling/startup/client_capacity.py の test。 作り物の `GET /capacity` の答え (= 環境変数 CLIENT_CAPACITY_JSON の file) で、
# 2 つの鍵が空なら 2 行とも none、 1 件ずつなら 2 行とも WARN (形まで)、 鍵が無い・壊れた答え・読めない file なら UNKNOWN、
# `machine_load` の state が under で長い束が無ければ `load: under`、 線の上か長い束が在れば `load: WARN` (= 長さは器の設定の file の
# age_minutes)、 state が unknown なら見張りが書いていない理由の UNKNOWN に値を続け、 末尾に直近 7 日の通す口の数 `passes7d`
# (= 読めなければ `?`) を出し、 `tabs` の命令が無い機械 (= 答えの file も無い) では何も出ない事を確かめる。
#
#   bash .tooling/tests/test-client-capacity.sh
set -uo pipefail

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/startup/client_capacity.py"
PYTHON="$(command -v python3)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0
ANSWER="${T}/answer.json"
FAKE_BIN="${T}/bin"
mkdir -p "${FAKE_BIN}"
NL=$'\n'
WARN_NOTE="one login; the usage is one account's, a fallback gains nothing"
NO_SAME="same_login: UNKNOWN (the answer has no same_login list)"
NO_COMPACTED="compacted_first: UNKNOWN (the answer has no compacted_first list; an older client)"
NOT_READ="the capacity answer could not be read"
NO_LOAD="load: UNKNOWN (the answer has no machine_load part with a state; an older client) passes7d=0"
export AGENT_PLATFORM_ROOT="${T}/platform"

expect() { # <名前> <出力> <期待の出力 (= 全行)>
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s\n  got: %s\n' "$1" "${2//$'\n'/ | }"; fi
}

# 作り物の答えの file を渡して流す
check() { # <名前> <期待の出力 (= 全行)>
    expect "$1" "$(CLIENT_CAPACITY_JSON="${ANSWER}" "${PYTHON}" "${CHECK}")" "$2"
}

# `tabs` の身代わりだけを PATH に置いて流す (= 答えの file は渡さない)
check_tabs() { # <名前> <PATH> <期待の出力>
    expect "$1" "$(env -u CLIENT_CAPACITY_JSON PATH="$2" "${PYTHON}" "${CHECK}")" "$3"
}

echo '{"same_login": [], "compacted_first": []}' > "${ANSWER}"
check "2 つとも空" "same_login: none${NL}compacted_first: none (7d)${NL}${NO_LOAD}"

cat > "${ANSWER}" <<'JSON'
{"same_login": [["personal", "work"]],
 "compacted_first": [
   {"at": "2026-12-06T10:00:00+00:00", "session": "ses_a", "uuid": "u-1", "pre_tokens": 367000, "line_pct": 50, "asks": 0},
   {"at": "2026-12-05T10:00:00+00:00", "session": "ses_b", "uuid": "u-2", "pre_tokens": null, "line_pct": null, "asks": 1}]}
JSON
check "1 件ずつ" "same_login: WARN personal=work (${WARN_NOTE})${NL}compacted_first: WARN 2 in 7d (latest 2026-12-06T10:00 ses_a pre_tokens=367000 line 50%)${NL}${NO_LOAD}"

echo '{"same_login": [["a", "b"], ["c", "d"]], "compacted_first": []}' > "${ANSWER}"
check "組が複数" "same_login: WARN a=b; c=d (${WARN_NOTE})${NL}compacted_first: none (7d)${NL}${NO_LOAD}"

echo '{"machine": "company"}' > "${ANSWER}"
check "鍵が無い (古い client)" "${NO_SAME}${NL}${NO_COMPACTED}${NL}${NO_LOAD}"

echo '{"same_login": [], "machine": "company"}' > "${ANSWER}"
check "片方の鍵だけ無い" "same_login: none${NL}${NO_COMPACTED}${NL}${NO_LOAD}"

echo 'not json {' > "${ANSWER}"
check "壊れた JSON" "same_login: UNKNOWN (the answer is not a JSON object)${NL}compacted_first: UNKNOWN (the answer is not a JSON object)${NL}load: UNKNOWN (the answer is not a JSON object) passes7d=0"

rm -f "${ANSWER}"
check "答えの file が読めない" "same_login: UNKNOWN (${NOT_READ}: FileNotFoundError)${NL}compacted_first: UNKNOWN (${NOT_READ}: FileNotFoundError)${NL}load: UNKNOWN (${NOT_READ}: FileNotFoundError) passes7d=0"

# --- load: の行 (= 機械の部分 `machine`) -----------------------------------------------------------------------
EMPTY='"same_login": [], "compacted_first": []'
TOP_LONG='{"outside": false, "name": "build tab", "tier": "tiers/AP", "tab": "ses_a", "parent": null, "cwd": "/w", "command": "cmake --build out -j8", "processes": 9, "cpu_percent": 640.0, "age_seconds": 900, "orphaned": false}'
TOP_SHORT='{"outside": false, "name": "test tab", "tier": "normal", "tab": "ses_b", "parent": "ses_p", "cwd": "/w", "command": "pytest -n 4", "processes": 5, "cpu_percent": 300.0, "age_seconds": 120, "orphaned": true}'
TOP_OUT='{"outside": true, "name": "VM", "tier": null, "tab": null, "parent": null, "cwd": null, "command": "qemu", "processes": 1, "cpu_percent": 110.0, "age_seconds": 9000, "orphaned": false}'
machine() { # <state> <top の並び>
    printf '{%s, "machine": "home", "machine_load": {"at": "2026-12-07T19:00:00+09:00", "cores": 8, "load1": 13.2, "load5": 9.8, "pressure": 1, "outside_load": 1.1, "tab_load": 12.1, "state": "%s", "tab_heavy_bundles": 2, "top": [%s]}}\n' "${EMPTY}" "$1" "$2" > "${ANSWER}"
}
VALUES="1m=13.2 cores=8 tab_load=12.1 outside=1.1 pressure=1 heavy_bundles=2"
FIRST="same_login: none${NL}compacted_first: none (7d)${NL}"
machine under "${TOP_SHORT}, ${TOP_OUT}"
check "線の下で長いタブの束が無ければ WARN を出さない (= タブの外の長い束は数えない)" "${FIRST}load: under ${VALUES} passes7d=0"
machine under "${TOP_LONG}, ${TOP_SHORT}"
check "線の下でも 10 分を超えたタブの束は WARN で名指す" "${FIRST}load: WARN under ${VALUES}; long>10m: tab ses_a 640.0% 15m passes7d=0"
machine stop "${TOP_SHORT}, ${TOP_OUT}"
check "stop は上位の束を名指す" "${FIRST}load: WARN stop ${VALUES}; top: tab ses_b 300.0% 2m orphaned, VM (outside tabs) 110.0% 150m passes7d=0"
machine under "${TOP_LONG}"
export PWA_SID=ses_a
check "このタブの束だけは命令の頭を出す" "${FIRST}load: WARN under ${VALUES}; long>10m: this tab (ses_a) \`cmake --build out -j8\` 640.0% 15m passes7d=0"
unset PWA_SID
machine narrow ""
check "narrow で束が無い" "${FIRST}load: WARN narrow ${VALUES}; top: none passes7d=0"
machine bogus ""
check "知らない state は UNKNOWN" "${FIRST}${NO_LOAD}"
mkdir -p "${AGENT_PLATFORM_ROOT}/manifest"
printf '[bundles]\nage_minutes = 20\n' > "${AGENT_PLATFORM_ROOT}/manifest/load-line.toml"
machine under "${TOP_LONG}"
check "長さは器の設定の file の age_minutes" "${FIRST}load: under ${VALUES} passes7d=0"
rm -rf "${AGENT_PLATFORM_ROOT}/manifest"
machine unknown "${TOP_SHORT}"
check "unknown は見張りが書いていない理由の UNKNOWN に値を続ける" "${FIRST}load: UNKNOWN (the load watch wrote no fresh state) ${VALUES} passes7d=0"
machine unknown "${TOP_LONG}"
check "unknown でも長いタブの束は名指す" "${FIRST}load: UNKNOWN (the load watch wrote no fresh state) ${VALUES}; long>10m: tab ses_a 640.0% 15m passes7d=0"
printf '{%s, "machine": "home"}\n' "${EMPTY}" > "${ANSWER}"
check "machine が機械の名前だけの答えは古い client の UNKNOWN" "${FIRST}${NO_LOAD}"

# --- 通す口の数 (= state/platform/load-gate/passes/ の印の時刻が直近 7 日の物) ----------------------------------------
PASSES="${AGENT_PLATFORM_ROOT}/state/platform/load-gate/passes"
mkdir -p "${PASSES}"
python3 -c 'import sys, time; now = time.time()
for name, age in (("s1", 60), ("s2", 6 * 86400), ("s3", 8 * 86400)):
    open(sys.argv[1] + "/" + name, "w").write(str(now - age))
open(sys.argv[1] + "/broken", "w").write("x")' "${PASSES}"
machine under "${TOP_SHORT}"
check "直近 7 日に始まった許可だけ数える (= 壊れた印は数えない)" "${FIRST}load: under ${VALUES} passes7d=2"
rm -rf "${PASSES}"
mkdir -p "$(dirname "${PASSES}")"
echo x > "${PASSES}"
check "印の folder が読めなければ ?" "${FIRST}load: under ${VALUES} passes7d=?"
rm -f "${PASSES}"
expect "器の根が無ければ ?" "$(env -u AGENT_PLATFORM_ROOT CLIENT_CAPACITY_JSON="${ANSWER}" "${PYTHON}" "${CHECK}")" "${FIRST}load: under ${VALUES} passes7d=?"

# `tabs` の身代わり: 答える時と、 失敗で終わる時
printf '#!/bin/bash\necho '"'"'{"same_login": [], "compacted_first": []}'"'"'\n' > "${FAKE_BIN}/tabs"
chmod +x "${FAKE_BIN}/tabs"
check_tabs "tabs が答える" "${FAKE_BIN}:/usr/bin:/bin" "same_login: none${NL}compacted_first: none (7d)${NL}${NO_LOAD}"

# `--only` は名指した行だけを出す (= 起動は load、 常駐は same_login、 締めの集計は compacted_first)
only() { env -u CLIENT_CAPACITY_JSON PATH="${FAKE_BIN}:/usr/bin:/bin" "${PYTHON}" "${CHECK}" --only "$@"; }
expect "--only load は負荷の行だけ" "$(only load)" "${NO_LOAD}"
expect "--only same_login は口座の組の行だけ" "$(only same_login)" "same_login: none"
expect "--only compacted_first は要約の行だけ" "$(only compacted_first)" "compacted_first: none (7d)"
expect "--only は複数の名前を並べられる" "$(only same_login compacted_first)" "same_login: none${NL}compacted_first: none (7d)"

printf '#!/bin/bash\nexit 3\n' > "${FAKE_BIN}/tabs"
check_tabs "tabs が失敗で終わる" "${FAKE_BIN}:/usr/bin:/bin" "same_login: UNKNOWN (${NOT_READ}: CalledProcessError)${NL}compacted_first: UNKNOWN (${NOT_READ}: CalledProcessError)${NL}load: UNKNOWN (${NOT_READ}: CalledProcessError) passes7d=0"

# `tabs` が PATH に無く、 答えの file も無い (= client の外) 時は何も出ない
rm -f "${FAKE_BIN}/tabs"
check_tabs "client の外" "${FAKE_BIN}" ""
# OS の folder の `tabs` (= macOS の端末のタブ幅の命令) は client の `tabs` ではないので、 それだけの PATH でも client の外と同じに何も出ない
check_tabs "OS の folder の tabs だけ" "/usr/bin:/bin:/usr/sbin:/sbin" ""

echo "client-capacity: pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
