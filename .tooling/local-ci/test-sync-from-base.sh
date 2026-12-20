#!/bin/bash
# .tooling/distribute/sync-from-base.sh の test。 作り物の base と派生を組み、 base の列挙が派生に何も書かなくても
# 全部降りる事、 base が後から足した path も降りる事、 理由つきの `!` は外れて理由が並ぶ事、 理由の無い `!` は
# 名指して何も写さずに止まる事、 base の `!` は降ろさない事を確かめる。 base が git の repo の時は、 前の取り込みの
# 版を記録し、 その後に派生だけが変えた file を名指して止まる事、 記録が無い時は base の履歴に無い版で止まる事、 最後の docs-check が赤なら commit の案内を出さない
# 事、 その後に、 写して変わった file が選んだ試験だけを流し (= 選ばれない試験は流さない)、 落ちた物があれば名指して commit の案内を出さない事も確かめる。
# docs-check か試験が赤で止まる時は、 写した物を写す前の状態 (= 手元の直しも、 無かった file も、 `.synced-paths.txt` も)
# へ戻して終わる事と、 SYNC_KEEP_ON_FAIL=1 の時だけ写したまま残る事を、 2 つの赤の派生で確かめる。
#
#   bash .tooling/local-ci/test-sync-from-base.sh   (= `task ci` が呼ぶ)
set -uo pipefail

SYNC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/distribute/sync-from-base.sh"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

BASE="${T}/base"
AGENT="${T}/agent"

check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# 作り物の base: 列挙する file 2 本と、 派生の持ち物として `!` で宣言する file 1 本
setup() {
    rm -rf "${BASE}" "${AGENT}"
    mkdir -p "${BASE}/src/.tooling/startup" "${BASE}/src/.tooling/lib" "${AGENT}/.tooling/distribute"
    echo "status v2" > "${BASE}/src/.tooling/startup/status.sh"
    echo "helper v2" > "${BASE}/src/.tooling/lib/helper.sh"
    echo "example" > "${BASE}/src/.tooling/startup/labels.example.txt"
    printf '%s\n' "# base" ".tooling/startup/status.sh" ".tooling/lib/helper.sh" \
        "!.tooling/startup/labels.example.txt   # each agent keeps its own" > "${BASE}/.synced-paths.txt"
    cp "${SYNC}" "${AGENT}/.tooling/distribute/"
    git -C "${AGENT}" init -q
}

# 試験を持つ作り物の base に、 選んで流す本物の道具 (= 取り込みが写して呼ぶ lib と commit の入口) と、 どの file がどの試験を選ぶかの表を載せる
add_test_runner() {
    local src="$(dirname "${SYNC}")/../../src/.tooling" name
    mkdir -p "${BASE}/src/.tooling/lib" "${BASE}/src/.tooling/commit"
    for name in parallel_test_runner load_line load_line_store test_time test_time_log shell_segments; do
        cp "${src}/lib/${name}.py" "${BASE}/src/.tooling/lib/"
        echo ".tooling/lib/${name}.py" >> "${BASE}/.synced-paths.txt"
    done
    for name in run_gate_tests select_tests synced_copy; do
        cp "${src}/commit/${name}.py" "${BASE}/src/.tooling/commit/"
        echo ".tooling/commit/${name}.py" >> "${BASE}/.synced-paths.txt"
    done
    printf '%s\n' "startup/status.sh | tests/test-ok.sh | status runs ok" "startup/status.sh | tests/test-red.sh | status runs red" \
        "lib/never-synced.sh | tests/test-other.sh | a file this sync does not change" > "${BASE}/src/.tooling/contracts.base.txt"
    echo ".tooling/contracts.base.txt" >> "${BASE}/.synced-paths.txt"
}

# 出力に <文字列> が無い
lacks() { ! grep -qF -- "$1" "${T}/out"; }

sync() { BASE_REPO_PATH="${BASE}" bash "${AGENT}/.tooling/distribute/sync-from-base.sh" "$@" > "${T}/out" 2>&1; }

# --- --help は説明だけを出して何も写さず、 知らない引数は断る ------------------------------
setup
printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
sync --help
check "--help は exit 0" [ $? -eq 0 ]
check "--help は Usage を出す" grep -qF "Usage:" "${T}/out"
check "--help は何も写さない" [ ! -e "${AGENT}/.tooling/startup/status.sh" ]
sync --bogus
check "知らない引数は exit 2" [ $? -eq 2 ]
check "知らない引数を名指す" grep -qF "unknown argument '--bogus'" "${T}/out"
check "知らない引数では何も写さない" [ ! -e "${AGENT}/.tooling/startup/status.sh" ]

# --- 例外を書かない派生は、 base の列挙を全部受け取る ---------------------------------
setup
printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
sync
check "例外の無い派生は exit 0" [ $? -eq 0 ]
check "通った時は予期しない止まりの戻しを言わない" lacks "stopped unexpectedly"
check "base の列挙を写す (1)" [ "$(cat "${AGENT}/.tooling/startup/status.sh" 2>/dev/null)" = "status v2" ]
check "base の列挙を写す (2)" [ "$(cat "${AGENT}/.tooling/lib/helper.sh" 2>/dev/null)" = "helper v2" ]
check "base の ! は写さない" [ ! -e "${AGENT}/.tooling/startup/labels.example.txt" ]

# --- base が後から足した file は、 派生が何もしなくても降りる (= この変更が実証する本体) -------
setup
printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
sync
mkdir -p "${BASE}/src/.claude/skills/new-skill"
echo "new skill" > "${BASE}/src/.claude/skills/new-skill/SKILL.md"
echo ".claude/skills/new-skill/SKILL.md" >> "${BASE}/.synced-paths.txt"
sync
check "base が足した path が在っても止まらない" [ $? -eq 0 ]
check "base が足した path が降りる" [ "$(cat "${AGENT}/.claude/skills/new-skill/SKILL.md" 2>/dev/null)" = "new skill" ]

# --- 理由つきの ! は外れて、 理由が並ぶ -------------------------------------------------
setup
printf '%s\n' "!.tooling/lib/helper.sh   # this agent keeps its own" > "${AGENT}/.synced-paths.txt"
sync
check "理由つきの ! は通る" [ $? -eq 0 ]
check "理由つきの ! で外した path は写さない" [ ! -e "${AGENT}/.tooling/lib/helper.sh" ]
check "外した path の残りは写す" [ "$(cat "${AGENT}/.tooling/startup/status.sh" 2>/dev/null)" = "status v2" ]
check "外した path を理由つきで並べる" grep -qxF "    .tooling/lib/helper.sh  # this agent keeps its own" "${T}/out"

# --- base の列挙を、 理由の無い ! で外している ------------------------------------------
setup
printf '%s\n' "!.tooling/lib/helper.sh" > "${AGENT}/.synced-paths.txt"
sync
check "理由の無い ! は止まる" [ $? -ne 0 ]
check "理由の無い ! の行を名指す" grep -qxF "    !.tooling/lib/helper.sh" "${T}/out"
check "止まった時は何も写さない" [ ! -e "${AGENT}/.tooling/startup/status.sh" ]

setup
printf '%s\n' "!.tooling/lib/helper.sh   #   " > "${AGENT}/.synced-paths.txt"
sync
check "# の後ろが空白だけの ! も理由の無い ! として止まる" [ $? -ne 0 ]

# --- base が列挙していない path の ! は理由が無くても通る (= base の ! と同じ宣言) ------------
setup
printf '%s\n' "!.tooling/startup/labels.example.txt" > "${AGENT}/.synced-paths.txt"
sync
check "base が列挙しない path の理由の無い ! は通る" [ $? -eq 0 ]

# --- 派生が足す path と、 base の宣言を全部写した古い派生の file ---------------------------
setup
printf '%s\n' ".tooling/startup/labels.example.txt" > "${AGENT}/.synced-paths.txt"
sync
check "派生が列挙した path は base の ! でも受け取る" [ "$(cat "${AGENT}/.tooling/startup/labels.example.txt" 2>/dev/null)" = "example" ]

setup
cp "${BASE}/.synced-paths.txt" "${AGENT}/.synced-paths.txt"
sync
check "base の宣言を全部写した派生の file は今までどおり通る" [ $? -eq 0 ]
check "同じ path を 2 か所が列挙しても 1 回だけ写す" grep -qF "sync 2 paths" "${T}/out"

# --- 最後の行が注釈の宣言 ----------------------------------------------------------
setup
printf '%s\n' "!.tooling/lib/helper.sh   # this agent keeps its own" "# trailing note" > "${AGENT}/.synced-paths.txt"
sync
check "最後の行が注釈の宣言でも通る" [ $? -eq 0 ]

# --- 機械全体の印 `# @machine-wide`: 印つきの path を `!@machine-wide` の 1 行で外す ---------------------
mark_base() {
    setup
    mkdir -p "${BASE}/src/.tooling/hooks"
    echo "gate v2" > "${BASE}/src/.tooling/hooks/gate.py"
    echo "gate test v2" > "${BASE}/src/.tooling/hooks/test-gate.sh"
    printf '%s\n' ".tooling/hooks/gate.py   # @machine-wide the account settings call one copy" \
        ".tooling/hooks/test-gate.sh   # @machine-wide" >> "${BASE}/.synced-paths.txt"
}

mark_base
printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
sync
check "印つきの path も、 何も書かない派生には降りる" [ "$(cat "${AGENT}/.tooling/hooks/gate.py" 2>/dev/null)" = "gate v2" ]

mark_base
printf '%s\n' "!@machine-wide  # this machine's hooks come from another agent" > "${AGENT}/.synced-paths.txt"
sync
check "!@machine-wide に理由があれば通る" [ $? -eq 0 ]
check "!@machine-wide で印つきの path を外す (1)" [ ! -e "${AGENT}/.tooling/hooks/gate.py" ]
check "!@machine-wide で印つきの path を外す (2)" [ ! -e "${AGENT}/.tooling/hooks/test-gate.sh" ]
check "!@machine-wide でも印の無い path は写す" [ "$(cat "${AGENT}/.tooling/lib/helper.sh" 2>/dev/null)" = "helper v2" ]
check "!@machine-wide を理由つきで並べる" grep -qxF "    @machine-wide  # this machine's hooks come from another agent" "${T}/out"

mark_base
printf '%s\n' "!@machine-wide" > "${AGENT}/.synced-paths.txt"
sync
check "理由の無い !@machine-wide は止まる" [ $? -ne 0 ]
check "理由の無い !@machine-wide を名指す" grep -qxF "    !@machine-wide" "${T}/out"
check "理由の無い !@machine-wide では何も写さない" [ ! -e "${AGENT}/.tooling/startup/status.sh" ]

# 本物の宣言: 約束の表の `?` (= 機械全体の物) の対象とテストは全部印を持つ (= 欠けると、 外した派生に部品の無い物だけが降りる)
REAL="$(cd "$(dirname "${SYNC}")/../.." && pwd)"
machine_wide="$(sed -nE 's/^\?([^[:space:]|]+)[^|]*\|[[:space:]]*([^[:space:]|]+).*/\1 \2/p' "${REAL}/src/.tooling/contracts.base.txt" | tr ' ' '\n' | sort -u)"
unmarked="$(for p in ${machine_wide}; do grep -qE "^\.tooling/${p}[[:space:]]+#.*@machine-wide" "${REAL}/.synced-paths.txt" || printf '%s ' "${p}"; done)"
check "約束の表の機械全体の物を読めている" [ -n "${machine_wide}" ]
check "約束の表の機械全体の物は全部印を持つ (無い: ${unmarked})" [ -z "${unmarked}" ]

# --- 宣言を持たない古い base -------------------------------------------------------
setup
rm "${BASE}/.synced-paths.txt"
printf '%s\n' ".tooling/startup/status.sh" > "${AGENT}/.synced-paths.txt"
sync
check "宣言を持たない base からは派生の列挙を写す" [ "$(cat "${AGENT}/.tooling/startup/status.sh" 2>/dev/null)" = "status v2" ]
check "宣言を持たない base からは派生が列挙しない path を写さない" [ ! -e "${AGENT}/.tooling/lib/helper.sh" ]

# --- base が git の repo: 前の取り込みの版を記録し、 派生だけの変更で止まる -----------------------
GIT_ID=(-c user.name=test -c user.email=noreply@github.com -c commit.gpgsign=false)

base_commit() { git "${GIT_ID[@]}" -C "${BASE}" add -A && git "${GIT_ID[@]}" -C "${BASE}" commit -qm "$1"; }

# 単体の file 2 本と、 folder ごと配る skill 1 本を持つ git の base
setup_git() {
    setup
    mkdir -p "${BASE}/src/.claude/skills/demo"
    echo "demo v1" > "${BASE}/src/.claude/skills/demo/SKILL.md"
    echo ".claude/skills/demo/" >> "${BASE}/.synced-paths.txt"
    git -C "${BASE}" init -q
    base_commit "base v1"
    printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
}

recorded_sha() { sed -n 's/^# synced from base: \([0-9a-f]\{40\}\)$/\1/p' "${AGENT}/.synced-paths.txt"; }

setup_git
sync
check "git の base からの最初の取り込みは通る" [ $? -eq 0 ]
check "最初の取り込みは記録が無いと言う" grep -qF "has no record of the last sync" "${T}/out"
check "取り込んだ base の版を記録する" [ "$(recorded_sha)" = "$(git -C "${BASE}" rev-parse HEAD)" ]
check "記録の行は 1 本だけ" [ "$(grep -c '^# synced from base: ' "${AGENT}/.synced-paths.txt")" -eq 1 ]
check "folder の path も写す" [ "$(cat "${AGENT}/.claude/skills/demo/SKILL.md" 2>/dev/null)" = "demo v1" ]
check "commit の案内は path を名指す形で、 一覧の file に頼らない" grep -qF "git commit -m 'chore: sync from agent-template' -- \\" "${T}/out"
check "案内に記録が並ぶ" grep -qF ".synced-paths.txt" "${T}/out"
check "案内に写した path が並ぶ" grep -qF ".tooling/startup/status.sh" "${T}/out"
check "案内は --pathspec-from-file を使わない" lacks "pathspec-from-file"

# base だけが変えた: 止まらず、 記録が進む
echo "status v3" > "${BASE}/src/.tooling/startup/status.sh"
base_commit "base v3"
sync
check "base だけが変えた時は通る" [ $? -eq 0 ]
check "base の新しい版が降りる" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status v3" ]
check "記録が今の base の版へ進む" [ "$(recorded_sha)" = "$(git -C "${BASE}" rev-parse HEAD)" ]
check "記録の行は進めても 1 本だけ" [ "$(grep -c '^# synced from base: ' "${AGENT}/.synced-paths.txt")" -eq 1 ]

# 派生だけが変えた: 名指して何も写さずに止まる
setup_git
sync
echo "helper changed in the agent" > "${AGENT}/.tooling/lib/helper.sh"
echo "status v4" > "${BASE}/src/.tooling/startup/status.sh"
base_commit "base v4"
before="$(recorded_sha)"
sync
check "派生だけが変えた file があると止まる" [ $? -ne 0 ]
check "派生だけが変えた file を名指す" grep -qE "changed here +\.tooling/lib/helper\.sh" "${T}/out"
check "写す前に止まる時は戻した事を言わない (戻す物が無い)" lacks "rolled back"
check "止まった時は base の新しい版も写さない" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status v2" ]
check "止まった時は派生の直しを残す" [ "$(cat "${AGENT}/.tooling/lib/helper.sh")" = "helper changed in the agent" ]
check "止まった時は記録を進めない" [ "$(recorded_sha)" = "${before}" ]

# SYNC_OVERWRITE=1 は名指した上で上書きする
SYNC_OVERWRITE=1 BASE_REPO_PATH="${BASE}" bash "${AGENT}/.tooling/distribute/sync-from-base.sh" > "${T}/out" 2>&1
check "SYNC_OVERWRITE=1 は通る" [ $? -eq 0 ]
check "SYNC_OVERWRITE=1 も上書きする file を名指す" grep -qE "changed here +\.tooling/lib/helper\.sh" "${T}/out"
check "SYNC_OVERWRITE=1 は base の版で上書きする" [ "$(cat "${AGENT}/.tooling/lib/helper.sh")" = "helper v2" ]

# 両方が変えた
setup_git
sync
echo "helper changed in the agent" > "${AGENT}/.tooling/lib/helper.sh"
echo "helper v5" > "${BASE}/src/.tooling/lib/helper.sh"
base_commit "base v5"
sync
check "両方が変えた file があると止まる" [ $? -ne 0 ]
check "両方が変えた file を名指す" grep -qE "changed here and in the base +\.tooling/lib/helper\.sh" "${T}/out"

# folder の中に派生が足した file (= rsync --delete で消える物) と、 派生が消した file
setup_git
printf '%s\n' "*.pyc" > "${AGENT}/.gitignore"
sync
echo "agent note" > "${AGENT}/.claude/skills/demo/notes.md"
echo "ignored" > "${AGENT}/.claude/skills/demo/cache.pyc"
rm "${AGENT}/.tooling/startup/status.sh"
sync
check "派生が足した・消した file があると止まる" [ $? -ne 0 ]
check "folder の中に派生が足した file を名指す" grep -qE "added here +\.claude/skills/demo/notes\.md" "${T}/out"
check "派生が消した file を名指す" grep -qE "deleted here +\.tooling/startup/status\.sh" "${T}/out"
check "git が無視する file は名指さない" lacks "cache.pyc"

# 記録の版が base から消えた (= 履歴の書き換え): base の履歴で見分ける
drop_record() {
    grep -v '^# synced from base: ' "${AGENT}/.synced-paths.txt" > "${T}/sp"
    cat "${T}/sp" > "${AGENT}/.synced-paths.txt"
}
setup_git
sync
drop_record
echo "# synced from base: 0123456789abcdef0123456789abcdef01234567" >> "${AGENT}/.synced-paths.txt"
sync
check "記録の版が base に無くても、 派生が変えていなければ進む" [ $? -eq 0 ]
check "記録の版が base に無いと言う" grep -qF "no longer has the last synced version" "${T}/out"
check "記録を今の版で書き直す" [ "$(recorded_sha)" = "$(git -C "${BASE}" rev-parse HEAD)" ]
drop_record
echo "# synced from base: 0123456789abcdef0123456789abcdef01234567" >> "${AGENT}/.synced-paths.txt"
echo "helper changed in the agent" > "${AGENT}/.tooling/lib/helper.sh"
sync
check "記録の版が base に無い時も、 派生の直しで止まる" [ $? -ne 0 ]
check "記録の版が base に無い時も、 派生の直しを名指す" grep -qE "changed here +\.tooling/lib/helper\.sh" "${T}/out"

# --- 記録が無い (= 初めての取り込み): base の履歴に在った版かで見る -------------------------
# base の古い版を持つだけの file は上書きしてよい
setup_git
printf '%s\n' "*.pyc" > "${AGENT}/.gitignore"
sync
drop_record
echo "status v3" > "${BASE}/src/.tooling/startup/status.sh"
base_commit "base v3"
rm "${AGENT}/.tooling/lib/helper.sh"
echo "ignored" > "${AGENT}/.claude/skills/demo/cache.pyc"
sync
check "記録が無くても、 base の古い版を持つだけなら通る" [ $? -eq 0 ]
check "記録が無い時は、 履歴で見ると言う" grep -qF "has no record of the last sync" "${T}/out"
check "記録が無い時も base の新しい版が降りる" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status v3" ]
check "記録が無い時、 派生が消した file は写して戻す" [ "$(cat "${AGENT}/.tooling/lib/helper.sh" 2>/dev/null)" = "helper v2" ]
check "記録が無い時も、 git が無視する file は名指さない" lacks "cache.pyc"
check "記録が無い取り込みの後は記録が在る" [ "$(recorded_sha)" = "$(git -C "${BASE}" rev-parse HEAD)" ]

# base が持ったことの無い版は、 派生の直しとして止まる
setup_git
sync
drop_record
echo "helper changed in the agent" > "${AGENT}/.tooling/lib/helper.sh"
echo "agent note" > "${AGENT}/.claude/skills/demo/notes.md"
echo "status v3" > "${BASE}/src/.tooling/startup/status.sh"
base_commit "base v3"
sync
check "記録が無い時、 base に無かった版を持つ file で止まる" [ $? -ne 0 ]
check "記録が無い時、 base に無かった版を言う" grep -qF "a version the base never had" "${T}/out"
check "記録が無い時、 派生が変えた file を名指す" grep -qE "changed here +\.tooling/lib/helper\.sh" "${T}/out"
check "記録が無い時、 folder に派生が足した file を名指す" grep -qE "added here +\.claude/skills/demo/notes\.md" "${T}/out"
check "記録が無い時も、 止まったら何も写さない" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status v2" ]

# base に commit していない変更がある時は記録しない
setup_git
sync
before="$(recorded_sha)"
echo "status uncommitted" > "${BASE}/src/.tooling/startup/status.sh"
sync
check "base に commit していない変更があっても写す" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status uncommitted" ]
check "base に commit していない変更がある時は記録を進めない" [ "$(recorded_sha)" = "${before}" ]

# --- 最後の docs-check -------------------------------------------------------------
setup
printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
mkdir -p "${AGENT}/.tooling/docs-check"
printf '%s\n' 'printf "\033[31m  FAIL: layout: demo is not declared\033[0m\n"' 'echo "FAIL: 1"' 'exit 1' > "${AGENT}/.tooling/docs-check/docs-check.sh"
sync
check "docs-check が赤なら exit 1" [ $? -ne 0 ]
check "docs-check の FAIL の行を色なしで出す" grep -qxF "  FAIL: layout: demo is not declared" "${T}/out"
check "docs-check が赤なら commit の案内を出さない" lacks "git add -A"
check "docs-check が赤なら、 写した物を戻す (既定)" [ ! -e "${AGENT}/.tooling/startup/status.sh" ]
check "docs-check が赤なら、 戻した事を言う" grep -qF "rolled back 2 synced path(s)" "${T}/out"
check "docs-check が赤なら、 次の手を言う" grep -qF "SYNC_KEEP_ON_FAIL=1" "${T}/out"

SYNC_KEEP_ON_FAIL=1 sync
check "SYNC_KEEP_ON_FAIL=1 でも docs-check が赤なら exit 1" [ $? -ne 0 ]
check "SYNC_KEEP_ON_FAIL=1 なら docs-check が赤でも取り込みは済んでいる" [ "$(cat "${AGENT}/.tooling/startup/status.sh" 2>/dev/null)" = "status v2" ]
check "SYNC_KEEP_ON_FAIL=1 は戻した事を言わない" lacks "rolled back"

printf '%s\n' 'exit 0' > "${AGENT}/.tooling/docs-check/docs-check.sh"
sync
check "docs-check が緑なら通る" [ $? -eq 0 ]
check "docs-check が緑なら commit の案内を出す" grep -qF "git add -- " "${T}/out"

# --- docs-check の後の、 写した file に当たる試験だけ ----------------------------------------
setup
mkdir -p "${BASE}/src/.tooling/tests"
add_test_runner
printf '%s\n' '[ -z "${AGENT_CHILD:-}" ]' > "${BASE}/src/.tooling/tests/test-ok.sh"
printf '%s\n' 'exit 1' > "${BASE}/src/.tooling/tests/test-red.sh"
printf '%s\n' ".tooling/tests/test-ok.sh" ".tooling/tests/test-red.sh" >> "${BASE}/.synced-paths.txt"
# a test this agent has and the sync does not touch: no copied file selects it, so it must not run even though it fails
mkdir -p "${AGENT}/.tooling/tests"
printf '%s\n' 'touch "${SYNC_TEST_MARK:?}"; exit 1' > "${AGENT}/.tooling/tests/test-other.sh"
printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
OTHER_MARK="${T}/other-ran"
rm -f "${OTHER_MARK}"
SYNC_TEST_MARK="${OTHER_MARK}" AGENT_CHILD=1 sync
check "写した file が選んだ試験が落ちれば exit 1" [ $? -ne 0 ]
check "落ちた試験を名指す" grep -qxF "tooling test failed: .tooling/tests/test-red.sh (run it to see why)" "${T}/out"
check "写した file が選ばなかった試験は、 落ちる物でも流さない" [ ! -e "${OTHER_MARK}" ]
check "選んだ試験の数を見出しに言う" grep -qE "^==> tooling tests \(the ones the [0-9]+ changed .tooling files select\)$" "${T}/out"
check "通った試験は名指さない (= タブの変数を外して流す)" lacks "tooling test failed: .tooling/tests/test-ok.sh"
check "試験が赤なら commit の案内を出さない" lacks "git add -A"

printf '%s\n' 'exit 0' > "${BASE}/src/.tooling/tests/test-red.sh"
SYNC_TEST_MARK="${OTHER_MARK}" AGENT_CHILD=1 sync
check "選んだ試験が全部通れば exit 0" [ $? -eq 0 ]
check "流した本数 (= 選んだ 2 本。 派生が持つ全部の 3 本ではない) を言う" grep -qE "^tooling tests: 2 of 3 passed in [0-9]+s$" "${T}/out"
check "取り込みの試験の段の秒を言う" grep -qE "^  selected tests passed in [0-9]+s$" "${T}/out"
check "60 秒の枠を越えていなければ記録を足さない" lacks "(budget 60s)"
check "試験が緑なら commit の案内を出す" grep -qF "git add -- " "${T}/out"

# --- 6・7 で止まる時は、 写す前の状態へ戻す --------------------------------------------------
# 派生の木の今の状態 (= 全部の file の中身と folder の並び。 .git は見ない)
agent_state() {
    (cd "${AGENT}" && find . -path ./.git -prune -o -print | sort | while IFS= read -r f; do
        if [ -f "${f}" ]; then printf '%s %s\n' "${f}" "$(cksum < "${f}")"; else printf '%s\n' "${f}"; fi
    done)
}

# 赤で止まる派生: 前の取り込みの後に、 base が変える・消す・奥の新しい folder へ足す物と、 派生の手元の直しと足した file がある。
# 手元の直しは SYNC_OVERWRITE=1 を付けて初めて進める形 (= 戻す物に、 手元の直しの在る file が入る)
setup_rollback() { # <赤にする段: docs-check | tests>
    setup_git
    echo "old" > "${BASE}/src/.claude/skills/demo/old.md"
    base_commit "base v1b"
    sync
    echo "status v3" > "${BASE}/src/.tooling/startup/status.sh"
    rm "${BASE}/src/.claude/skills/demo/old.md"
    mkdir -p "${BASE}/src/.new/deep"
    echo "new" > "${BASE}/src/.new/deep/x.txt"
    echo ".new/deep/x.txt" >> "${BASE}/.synced-paths.txt"
    if [ "$1" = "tests" ]; then
        mkdir -p "${BASE}/src/.tooling/tests"
        add_test_runner
        printf '%s\n' 'exit 1' > "${BASE}/src/.tooling/tests/test-red.sh"
        echo ".tooling/tests/test-red.sh" >> "${BASE}/.synced-paths.txt"
    fi
    base_commit "base v2"
    echo "status local fix" > "${AGENT}/.tooling/startup/status.sh"
    echo "agent note" > "${AGENT}/.claude/skills/demo/notes.md"
    if [ "$1" = "docs-check" ]; then
        mkdir -p "${AGENT}/.tooling/docs-check"
        printf '%s\n' 'printf "  FAIL: layout: demo is not declared\n"' 'exit 1' > "${AGENT}/.tooling/docs-check/docs-check.sh"
    fi
    state_before="$(agent_state)"
    record_before="$(recorded_sha)"
}

# 戻った後の確かめ <赤にする段> <写した path の数>
check_rolled_back() {
    local stage="$1" count="$2"
    check "${stage}: 赤なら exit 1" [ "${rc}" -ne 0 ]
    check "${stage}: 止まった理由の行を出す" grep -qF "✗ synced, but" "${T}/out"
    check "${stage}: 戻した path の数を言う" grep -qF "↩ rolled back ${count} synced path(s)" "${T}/out"
    check "${stage}: 次の手に SYNC_KEEP_ON_FAIL=1 を出す" grep -qF "SYNC_KEEP_ON_FAIL=1" "${T}/out"
    check "${stage}: 赤なら commit の案内を出さない" lacks "git add -- "
    check "${stage}: 戻すのは 1 回だけ (予期しない止まりの戻しを重ねない)" lacks "stopped unexpectedly"
    check "${stage}: 写す前の状態へ戻る (全 file の中身と folder の並び)" [ "$(agent_state)" = "${state_before}" ]
    check "${stage}: 手元の直しがその直しのまま戻る" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status local fix" ]
    check "${stage}: 派生が足した file が戻る (rsync --delete で消えた物)" [ "$(cat "${AGENT}/.claude/skills/demo/notes.md")" = "agent note" ]
    check "${stage}: base が消した file が戻る" [ "$(cat "${AGENT}/.claude/skills/demo/old.md")" = "old" ]
    check "${stage}: 写す前に無かった file と folder が無い" [ ! -e "${AGENT}/.new" ]
    check "${stage}: .synced-paths.txt の記録が進まない" [ "$(recorded_sha)" = "${record_before}" ]
}

setup_rollback docs-check
SYNC_OVERWRITE=1 sync
rc=$?
check_rolled_back docs-check 4
printf '%s\n' 'exit 0' > "${AGENT}/.tooling/docs-check/docs-check.sh"
SYNC_OVERWRITE=1 sync
check "docs-check を直して取り込み直せば通る" [ $? -eq 0 ]
check "取り込み直しは base の新しい版を写す" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status v3" ]
check "取り込み直しは奥の新しい folder の file も写す" [ -f "${AGENT}/.new/deep/x.txt" ]

setup_rollback docs-check
SYNC_KEEP_ON_FAIL=1 SYNC_OVERWRITE=1 sync
rc=$?
check "docs-check: SYNC_KEEP_ON_FAIL=1 でも exit 1" [ "${rc}" -ne 0 ]
check "docs-check: SYNC_KEEP_ON_FAIL=1 は写したまま残す (1)" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status v3" ]
check "docs-check: SYNC_KEEP_ON_FAIL=1 は写したまま残す (2)" [ -f "${AGENT}/.new/deep/x.txt" ]
check "docs-check: SYNC_KEEP_ON_FAIL=1 は記録も進んだまま" [ "$(recorded_sha)" = "$(git -C "${BASE}" rev-parse HEAD)" ]
check "docs-check: SYNC_KEEP_ON_FAIL=1 は戻した事を言わない" lacks "rolled back"

setup_rollback tests
SYNC_OVERWRITE=1 sync
rc=$?
check "tests: 落ちた試験を名指す" grep -qxF "tooling test failed: .tooling/tests/test-red.sh (run it to see why)" "${T}/out"
check_rolled_back tests 15
check "tests: 試験の folder が残らない" [ ! -e "${AGENT}/.tooling/tests" ]

setup_rollback tests
SYNC_KEEP_ON_FAIL=1 SYNC_OVERWRITE=1 sync
rc=$?
check "tests: SYNC_KEEP_ON_FAIL=1 でも exit 1" [ "${rc}" -ne 0 ]
check "tests: SYNC_KEEP_ON_FAIL=1 は写したまま残す (1)" [ -f "${AGENT}/.tooling/tests/test-red.sh" ]
check "tests: SYNC_KEEP_ON_FAIL=1 は写したまま残す (2)" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status v3" ]
check "tests: SYNC_KEEP_ON_FAIL=1 は戻した事を言わない" lacks "rolled back"

# --- 写している途中 (= 6・7 の前) で予期しない止まりがあっても、 写す前へ戻る -------------------------
# base の folder の path に、 派生の側で同じ名前の file が在ると、 folder を写す `mkdir -p` が落ちる。
# folder は列挙の最後なので、 その前の 2 本は写した後に落ちる
setup_midway() {
    setup
    mkdir -p "${BASE}/src/.claude/skills/demo" "${AGENT}/.claude/skills" "${AGENT}/.tooling/startup"
    echo "demo v1" > "${BASE}/src/.claude/skills/demo/SKILL.md"
    echo ".claude/skills/demo/" >> "${BASE}/.synced-paths.txt"
    echo "a file where the base has a folder" > "${AGENT}/.claude/skills/demo"
    echo "status local fix" > "${AGENT}/.tooling/startup/status.sh"
    printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
    state_before="$(agent_state)"
}

setup_midway
sync
check "途中で落ちると exit 1" [ $? -ne 0 ]
check "途中で落ちたら、 戻した事と止まりの番号を言う" grep -qF "stopped unexpectedly (exit 1) while syncing; rolled back" "${T}/out"
check "途中で落ちたら、 先に写した path も含めて写す前の状態へ戻る" [ "$(agent_state)" = "${state_before}" ]
check "途中で落ちたら、 先に写した file の手元の直しが戻る" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status local fix" ]
check "途中で落ちたら、 先に写した新しい file が消える" [ ! -e "${AGENT}/.tooling/lib/helper.sh" ]
check "途中で落ちたら、 新しい folder が残らない" [ ! -e "${AGENT}/.tooling/lib" ]
check "途中で落ちたら、 commit の案内を出さない" lacks "git add -- "

setup_midway
SYNC_KEEP_ON_FAIL=1 sync
check "SYNC_KEEP_ON_FAIL=1 でも途中で落ちると exit 1" [ $? -ne 0 ]
check "SYNC_KEEP_ON_FAIL=1 なら途中で落ちても先に写した file が残る" [ "$(cat "${AGENT}/.tooling/startup/status.sh")" = "status v2" ]
check "SYNC_KEEP_ON_FAIL=1 なら途中で落ちても戻した事を言わない" lacks "stopped unexpectedly"

# --- 中身の同じ file は書かない (= 更新時刻を動かさない。 skill の gate が更新時刻で読み直しを決める) ----------
setup
mkdir -p "${BASE}/src/.claude/skills/demo"
echo "demo v1" > "${BASE}/src/.claude/skills/demo/SKILL.md"
echo "gone" > "${BASE}/src/.claude/skills/demo/old.md"
printf '%s\n' ".claude/skills/demo/" >> "${BASE}/.synced-paths.txt"
printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
sync
touch -d 2020-01-01T00:00:00Z "${AGENT}/.tooling/startup/status.sh" "${AGENT}/.claude/skills/demo/SKILL.md"
mtime() { python3 -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$1"; }
old="$(mtime "${AGENT}/.tooling/startup/status.sh")"
echo "helper v3" > "${BASE}/src/.tooling/lib/helper.sh"
rm "${BASE}/src/.claude/skills/demo/old.md"
sync
check "中身の同じ単体の file は更新時刻が動かない" [ "$(mtime "${AGENT}/.tooling/startup/status.sh")" = "${old}" ]
check "中身の同じ folder の中の file は更新時刻が動かない" [ "$(mtime "${AGENT}/.claude/skills/demo/SKILL.md")" = "${old}" ]
check "中身の違う file は写す" [ "$(cat "${AGENT}/.tooling/lib/helper.sh")" = "helper v3" ]
check "base が folder から消した file は消える" [ ! -e "${AGENT}/.claude/skills/demo/old.md" ]

# --- 案内は今変わっている file を名指し、 新しい file も入り、 階層の folder の物は分ける ---------------
setup
mkdir -p "${BASE}/src/.tooling/checks" "${BASE}/src/tiers/_template-tier" "${BASE}/src/orgs/_template-org"
echo "c1" > "${BASE}/src/.tooling/checks/check_one.py"
echo "tpl" > "${BASE}/src/tiers/_template-tier/README.md"
echo "org tpl" > "${BASE}/src/orgs/_template-org/README.md"
printf '%s\n' ".tooling/checks/" "tiers/_template-tier/" "orgs/_template-org/" >> "${BASE}/.synced-paths.txt"
printf '%s\n' "# exceptions only" > "${AGENT}/.synced-paths.txt"
git -C "${AGENT}" "${GIT_ID[@]}" add -A && git -C "${AGENT}" "${GIT_ID[@]}" commit -qm init
sync
# 型が足した新しい file (= folder の中の新しい file) を次の取り込みで受ける
echo "c2" > "${BASE}/src/.tooling/checks/check_new.py"
sync
check "新しい file が案内に入る" grep -qF ".tooling/checks/check_new.py" "${T}/out"
check "案内の git add は path を名指す" grep -qF "git add -- \\" "${T}/out"
check "根の物の節が在る" grep -qF "root files" "${T}/out"
check "階層の folder の物は別に並べる" grep -qF "files under tiers/" "${T}/out"
check "階層の folder の物は根の案内の add に入らない" [ "$(sed -n '/git add -- /,/git commit/p' "${T}/out" | grep -c 'tiers/')" -eq 0 ]
check "階層の folder の物は別の節に出る" [ "$(sed -n '/files under tiers\//,$p' "${T}/out" | grep -c '_template-tier/README.md')" -eq 1 ]
check "org の folder の物も根の案内の add に入らない" [ "$(sed -n '/git add -- /,/git commit/p' "${T}/out" | grep -c 'orgs/')" -eq 0 ]
check "org の folder の物も階層の節に出る" [ "$(sed -n '/files under tiers\//,$p' "${T}/out" | grep -c 'orgs/_template-org/README.md')" -eq 1 ]
# 案内の命令をそのまま打つと、 新しい file も commit に入る
cmds="$(sed -n '/git add -- /,/^$/p' "${T}/out" | sed '/^$/d')"
( cd "${AGENT}" && eval "${cmds//git commit/git ${GIT_ID[*]} commit}" ) > /dev/null 2>&1
check "案内の命令で新しい file が commit される" git -C "${AGENT}" ls-files --error-unmatch .tooling/checks/check_new.py > /dev/null 2>&1
check "案内の命令の後、 根の物に untracked が残らない" [ -z "$(git -C "${AGENT}" ls-files -o --exclude-standard -- .tooling .synced-paths.txt)" ]

# --- a declaration is a path relative to the agent's root ----------------------------
for shape in "../sample" "/sample" "./sample" "a//b" "a/.git/b"; do
    setup
    printf '%s\n' "${shape}" > "${AGENT}/.synced-paths.txt"
    sync
    check "refuses the declaration ${shape}" [ $? -ne 0 ]
    check "names the declaration ${shape}" grep -qF "'${shape}' is not a path relative" "${T}/out"
    check "copies nothing for ${shape}" [ ! -e "${AGENT}/.tooling/startup/status.sh" ]
done

echo "test-sync-from-base: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
