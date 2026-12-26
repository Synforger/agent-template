#!/bin/bash
# 起動の検査の 3 本の入口 (startup-status.sh・resident-checks.sh・close-checks.sh) と、 起動の hook が読む節 (start_view.py) の試験。
# 3 本の入口がそれぞれ自分の手だけを流すこと、 締めが直せずに残した赤を段ごとの file に置いて 0 件なら消すこと、 集計の手が 24 時間に
# 1 回だけ流れること、 起動の hook が常駐の測りと締めの残りを読み、 1 回の起動の 10 本の part で検査を 1 回だけ流すことを確かめる。
# 手の本体 (steps.sh) 以外の検査の script は、 自分の名前の行を出すだけの作り物に差し替えた使い捨てのエージェントで流す。
#
#   bash .tooling/tests/test-startup-entries.sh   (called by the template's `task ci`)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; sed 's/^/    /' "${T}/out"; fi
}
has() { grep -qF -- "$1" "${T}/out"; }
lacks() { ! grep -qF -- "$1" "${T}/out"; }
count() { [ "$(grep -c -- "$1" "${T}/out")" -eq "$2" ]; }
before() { # <earlier pattern> <later pattern>
    local a b
    a="$(grep -n -- "$1" "${T}/out" | head -1 | cut -d: -f1)"
    b="$(grep -n -- "$2" "${T}/out" | head -1 | cut -d: -f1)"
    [ -n "${a}" ] && [ -n "${b}" ] && [ "${a}" -lt "${b}" ]
}

R="${T}/agent"
H="${T}/home"
P="${T}/platform"
mkdir -p "${R}/.tooling/startup" "${R}/.tooling/lib" "${R}/.tooling/commit" "${R}/.tooling/rules" "${R}/.tooling/distribute" \
    "${R}/.tooling/work" "${R}/rules" "${H}" "${P}/state" "${T}/bin" "${T}/pybin"
# python3 only, as a link in a folder of its own: the real folder of python3 (/opt/homebrew/bin on a machine that has the client) may hold a link to
# the client's `tabs`, which would make "a machine without the client's tabs" untrue
ln -s "$(command -v python3)" "${T}/pybin/python3"
PYBIN="${T}/pybin"
for f in steps.sh startup-status.sh resident-checks.sh close-checks.sh route_by_owner.py owner_routing.py owner_table.py \
    audit_findings.py action_policy.py action-policy.txt unresolved.py close_report.py aggregate_due.py startup_state.py \
    start_view.py once_per_start.py children_done.py; do
    cp "${SRC}/startup/${f}" "${R}/.tooling/startup/"
done
cp "${SRC}/lib/tier_paths.py" "${SRC}/lib/guard-place.sh" "${SRC}/lib/file_last_change.py" "${SRC}/lib/unresolved_streaks.py" \
    "${SRC}/lib/unresolved_store.py" "${SRC}/lib/deck_settle.py" "${SRC}/lib/operator_deck.py" "${SRC}/lib/client_tabs.py" "${SRC}/lib/load_list.py" "${R}/.tooling/lib/"
echo '# stand-in words' > "${R}/rules/anon-words.txt"
: > "${T}/gitconfig"
printf '[core]\n\thooksPath = %s/hooks\n' "${T}" > "${T}/gitconfig"

# 作り物の検査: 自分の行を出し、 STUB_RED が立っていれば pages_orphans だけ赤い行にする
stub_sh() { # <path under .tooling> <body>
    mkdir -p "$(dirname "${R}/.tooling/$1")"
    printf '#!/bin/bash\n%s\n' "$2" > "${R}/.tooling/$1"
    chmod +x "${R}/.tooling/$1"
}
stub_py() { # <path under .tooling> <body>
    mkdir -p "$(dirname "${R}/.tooling/$1")"
    printf '%s\n' "$2" > "${R}/.tooling/$1"
}
stub_sh startup/detect-stale-rules.sh 'echo "stale_rules: total=0 stale(7d)=0"'
stub_sh startup/audit-known.sh 'echo "weekly_audit: ok (stand-in)"'
stub_sh startup/check-deployed-clones.sh 'echo "clone_deploy(stand-in): ok"'
stub_sh commit/detect-company-terms.sh 'echo "company_terms: 0"'
stub_sh distribute/sync-claude-settings.sh 'echo "claude_settings: in sync"'
stub_py rules/rule-hits-summary.py 'print("rule_hits: stand-in")'
stub_py startup/tree_checks.py 'print("docs-check: PASS: 1 WARN: 0 FAIL: 0")'
stub_py startup/check-launch-pins.py 'print("model_pin: ok (stand-in)")'
stub_py startup/check_claude_version.py 'print("claude_code: ok (stand-in)")'
stub_py startup/check_platform.py 'print("platform_check: clean")'
stub_py startup/template_lag.py 'print("template_lag(stand-in): ok")'
stub_py startup/deck_lines.py 'import sys
lines = {"deck": "deck: 0", "deck_to_settle": "deck_to_settle: 0", "operator_deck": "operator_deck: 0"}
names = sys.argv[2:] if sys.argv[1:2] == ["--only"] else list(lines)
print("\n".join(lines[name] for name in names))'
stub_py startup/fixed_cost_summary.py 'print("fixed_cost: stand-in")'
stub_py startup/question_marks.py 'print("question_marks: stand-in")'
stub_py startup/startup_size.py 'print("startup_size: ok stand-in")'
stub_py startup/tab_health.py 'print("tab_health: ok")'
stub_py startup/ticket_stays.py 'print("ticket_stays: none")'
stub_py startup/plans_stale.py 'print("plans_stale: 0")'
stub_py startup/pages_orphans.py 'import os
print("pages_orphans: 2 (雛形だけ 2: ses_a ses_b)" if os.environ.get("STUB_RED") else "pages_orphans: 0")'
stub_py startup/tool_actions.py 'print("tool_actions(stand-in): ok")'
stub_py startup/dep_audit_run.py 'pass'
stub_py startup/dep_audit_status.py 'print("dep_audit(stand-in): ok")'
stub_py startup/merge_runs.py 'print("merge_runs(stand-in): ok")'
stub_py startup/ci_speed.py 'print("ci_speed(stand-in): ok")'
stub_py startup/parent_hands_line.py 'print("parent_hands: tiers/p 7d stand-in")'
stub_py startup/peer_health.py 'print("peer(home): ok")'
stub_py startup/e2e_gate_line.py 'print("e2e_gate: ok (stand-in)")'
stub_py startup/unchecked_repos.py 'print("unchecked_repos: none")'
stub_py startup/pending_approvals.py 'import sys
print("" if "--own-repos" in sys.argv else "pending_approval: none")'
stub_py startup/client_capacity.py 'import sys
lines = {"load": "load: under 1m=1.0 cores=8", "same_login": "same_login: none", "compacted_first": "compacted_first: none (7d)"}
names = sys.argv[2:] if sys.argv[1:2] == ["--only"] else list(lines)
print("\n".join(lines[name] for name in names))'
stub_py work/plan_run.py 'import sys
print("plan_budget(stand-in): ok" if sys.argv[1] == "budget" else "leftovers: repo 0 本・なし")'
: > "${R}/.tooling/work/plan-run.toml"
mkdir -p "${R}/.tooling/startup/local.d" "${R}/tiers/p/.tooling/startup/local.d" "${R}/tiers/other"
printf 'echo "local_watch: ok (stand-in)"\n' > "${R}/.tooling/startup/local.d/watch.sh"
printf 'echo "tier_watch: ok (stand-in)"\n' > "${R}/tiers/p/.tooling/startup/local.d/watch.sh"
echo '# tier' > "${R}/tiers/p/_README.md"
echo '# tier' > "${R}/tiers/other/_README.md"
# 作り物の tabs: 子の一覧は summary と listing の file が在ればそれ (無ければ子は 0)。 一覧を頼まれた回数は listed に残る
cat > "${T}/bin/tabs" <<'SH'
#!/bin/bash
here="$(dirname "$0")"
if [ "$1 $2" = "children --summary" ]; then
    cat "${here}/summary" 2>/dev/null || echo "children: 0 (作業中 0 / 完了 0 / 詰まり 0)"
elif [ "$1" = children ]; then
    echo x >> "${here}/listed"
    cat "${here}/listing" 2>/dev/null
fi
[ "$1 $2" = "deck mine" ] && echo "1. stand-in row"
exit 0
SH
chmod +x "${T}/bin/tabs"

run_entry() { # <entry file> [<VAR=value>...]
    local entry="$1"
    shift
    env -i "$@" HOME="${H}" PATH="${T}/bin:${PYBIN}:/usr/bin:/bin" TMPDIR="${T}" \
        GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1 AGENT_PLATFORM_ROOT="${P}" \
        bash "${R}/.tooling/startup/${entry}" > "${T}/out" 2> "${T}/err"
}

START_ROWS=('^PC: ' '^load: ' '^operator_deck: ' '^remote_sync: ' '^pending_approval: ' '^e2e_gate: ')
RESIDENT_ROWS=('^weekly_audit: ' '^git_guard: ' '^agent_guard: ' '^claude_settings: ' '^anon_words: ' '^model_pin: ' '^claude_code: ' '^guard_deploy: '
    '^clone_deploy(' '^platform_check: ' '^template_lag(' '^tab_health: ' '^ticket_stays: ' '^same_login: ' '^tool_actions(' '^dep_audit(' '^merge_runs('
    '^ci_speed(' '^peer(' '^unchecked_repos: ' '^local_watch: ' '^plan_budget(')
CLOSE_ROWS=('^leftovers: ' '^children: ' '^deck: ' '^deck_to_settle: ' '^plans_stale: ' '^pages_orphans: ' '^parent_hands: ' '^tier_watch: ' '^stale_rules: '
    '^docs-check: ' '^others: company_terms ' '^rule_hits: ' '^question_marks: ')
AGGREGATE_ROWS=('^fixed_cost: ' '^startup_size: ' '^compacted_first: ')

only_these() { # <the rows this entry runs>... : none of the rows of the other entries comes out
    local row
    for row in "${START_ROWS[@]}" "${RESIDENT_ROWS[@]}" "${CLOSE_ROWS[@]}" "${AGGREGATE_ROWS[@]}"; do
        case " $* " in *" ${row} "*) continue ;; esac
        grep -q -- "${row}" "${T}/out" && { echo "unexpected row: ${row}"; return 1; }
    done
    return 0
}
all_of() { # <rows>...
    local row
    for row in "$@"; do grep -q -- "${row}" "${T}/out" || { echo "missing row: ${row}"; return 1; }; done
    return 0
}

# --- 起動: 負荷・承認待ち・取り込みの遅れの 3 本 (と機械の名前) だけ --------------------------------------
run_entry startup-status.sh
check "startup-status exits 0" [ $? -eq 0 ]
check "startup-status prints its steps and the machine's name" all_of "${START_ROWS[@]}"
check "startup-status runs none of the steps of the other two entries" only_these "${START_ROWS[@]}"
check "startup-status prints no reaction rule (the start view applies them)" lacks "action policy:"

# --- 常駐: 機械の状態の手だけ。 持ち主で振らず、 器の更新が file に置けるよう標準出力に出す ----------------------
run_entry resident-checks.sh
check "resident-checks exits 0" [ $? -eq 0 ]
check "resident-checks is executable (the platform calls only an executable file)" [ -x "${R}/.tooling/startup/resident-checks.sh" ]
check "resident-checks prints the machine-state steps and the plan budget" all_of "${RESIDENT_ROWS[@]}"
check "resident-checks runs none of the steps of the other two entries" only_these "${RESIDENT_ROWS[@]}"
check "when every step finishes in time there is no partial line" lacks 'resident_checks: partial'
# the platform update's PATH has no ~/.local/bin, where the client's `tabs` is: the entry adds it itself
cp "${R}/.tooling/startup/client_capacity.py" "${T}/client_capacity.stub"
cp "${SRC}/startup/client_capacity.py" "${R}/.tooling/startup/"
cp "${SRC}/lib/load_line.py" "${SRC}/lib/load_line_store.py" "${R}/.tooling/lib/"
mkdir -p "${H}/.local/bin"
printf '#!/bin/bash\necho '"'"'{"same_login": [], "compacted_first": []}'"'"'\n' > "${H}/.local/bin/tabs"
chmod +x "${H}/.local/bin/tabs"
launchd_run() { env -i HOME="${H}" PATH="${PYBIN}:/usr/bin:/bin" TMPDIR="${T}" GIT_CONFIG_GLOBAL="${T}/gitconfig" \
    GIT_CONFIG_NOSYSTEM=1 AGENT_PLATFORM_ROOT="${P}" bash "${R}/.tooling/startup/resident-checks.sh" > "${T}/out" 2> "${T}/err"; }
launchd_run
check "with a PATH that lacks ~/.local/bin the resident entry still finds tabs (same_login is printed)" all_of '^same_login: none'
rm -f "${H}/.local/bin/tabs"
launchd_run
check "without the client's tabs the resident entry cannot say same_login is none (macOS ships an unrelated /usr/bin/tabs, so a line may still come out as UNKNOWN)" \
    bash -c '! grep -q "^same_login: none" "$1"' _ "${T}/out"
cp "${T}/client_capacity.stub" "${R}/.tooling/startup/client_capacity.py"
check "resident-checks prints no heading or rule" bash -c '! grep -q "^=====" "$1"' _ "${T}/out"

# 終わらない手 1 本は、 締め切りで子の process ごと止め、 終わった手の行は残し、 頭に partial の行と手ごとの秒を出す
printf 'sleep 60 &\necho $! > "%s/slow.pid"\nwait\n' "${T}" > "${R}/.tooling/startup/local.d/slow.sh"
slow_started=$SECONDS
run_entry resident-checks.sh RESIDENT_DEADLINE_S=2 STEP_TIMES_FILE="${T}/times"
slow_exit=$?
slow_seconds=$((SECONDS - slow_started))
check "a step that does not finish in time does not fail the entry" [ "${slow_exit}" -eq 0 ]
check "the entry returns at its deadline, not when the slow step ends" [ "${slow_seconds}" -lt 30 ]
check "the first line names the steps that did not finish" bash -c 'head -1 "$1" | grep -qx "resident_checks: partial (not finished: local)"' _ "${T}/out"
check "the unfinished step says how long it was given and the load" has 'local: not finished in 2 s (load '
check "the steps that finished keep their lines" all_of '^weekly_audit: ' '^git_guard: ' '^platform_check: ' '^tool_actions(' '^plan_budget('
check "the unfinished step's own lines are dropped" lacks 'local_watch: '
check "the stopped step's child process is gone" bash -c '! kill -0 "$(cat "$1")" 2>/dev/null' _ "${T}/slow.pid"
check "the times file has a row per step, > the deadline for the stopped one" bash -c 'grep -qx "local >2" "$1" && grep -Eq "^git_guard [0-9]+$" "$1" && [ "$(wc -l < "$1")" -eq 21 ]' _ "${T}/times"
rm -f "${R}/.tooling/startup/local.d/slow.sh"

# --- 締め: 作業の散らかりの手と、 初回は集計の手。 赤は段ごとの file に置く -----------------------------------
CLOSE_FILE="${P}/state/startup/agent/close/tiers_p.txt"
STAMP="${P}/state/startup/agent/aggregate/tiers_p.stamp"
run_entry close-checks.sh AGENT_TIER=tiers/p
check "close-checks exits 0" [ $? -eq 0 ]
check "close-checks prints the work-tree steps and, the first time, the aggregates" all_of "${CLOSE_ROWS[@]}" "${AGGREGATE_ROWS[@]}"
check "close-checks runs none of the steps of the other two entries" only_these "${CLOSE_ROWS[@]}" "${AGGREGATE_ROWS[@]}"
check "a row owned by normal is counted under others: in a tier" has 'others: company_terms 1 (owner normal)'
run_entry close-checks.sh
check "the same row is shown as it is in normal" has 'company_terms: 0'
run_entry close-checks.sh AGENT_TIER=tiers/p
check "close-checks with nothing red leaves no close file" [ ! -e "${CLOSE_FILE}" ]
check "close-checks says nothing is left red" has "close_report: nothing left red"
check "the aggregates leave their time stamp" [ -f "${STAMP}" ]
run_entry close-checks.sh AGENT_TIER=tiers/p
check "within 24 hours the aggregates are not run again" bash -c '! grep -qE "^(fixed_cost|startup_size|compacted_first): " "$1"' _ "${T}/out"
check "within 24 hours the other close steps still run" all_of "${CLOSE_ROWS[@]}"
touch -t 202001010000 "${STAMP}"
run_entry close-checks.sh AGENT_TIER=tiers/p
check "after 24 hours the aggregates run again" all_of "${AGGREGATE_ROWS[@]}"

run_entry close-checks.sh AGENT_TIER=tiers/p STUB_RED=1
check "a red line is shown with the closing reaction rule below the rule line" before '^====' 'pages_orphans >= 1'
check "the red line is put in the close file of the tier" grep -qF 'pages_orphans: 2' "${CLOSE_FILE}"
check "the close file holds the red line only" [ "$(wc -l < "${CLOSE_FILE}" | tr -d ' ')" = 1 ]
check "the close file is named by the tier path joined with _" [ -f "${P}/state/startup/agent/close/tiers_p.txt" ]
check "the first red close names nothing as unresolved" count '^unresolved:' 0
run_entry close-checks.sh AGENT_TIER=tiers/p STUB_RED=1
check "a line red at two closes in a row is named as unresolved" has 'unresolved: pages_orphans 2 回の締めで続く'
check "the closing record is apart from the start record of the tier" bash -c 'ls "$1"/state/startup-unresolved/agent/*/tiers--p.close.jsonl > /dev/null' _ "${P}"
run_entry close-checks.sh AGENT_TIER=tiers/p
check "when the red is fixed the close file is removed" [ ! -e "${CLOSE_FILE}" ]
run_entry close-checks.sh AGENT_TIER=tiers/p STUB_RED=1
rm -f "${CLOSE_FILE}"
run_entry close-checks.sh AGENT_TIER=tiers/other
check "a close in the root of another tier leaves its own file, not the first tier's" [ ! -e "${CLOSE_FILE}" ]
run_entry close-checks.sh
check "a close in normal is named normal" [ ! -e "${P}/state/startup/agent/close/normal.txt" ]

# --- 報告の済んだ子: 完了を報告して 1 時間を超えた子は、 締めを赤にし、 起動では名指すだけ ------------------------
child_memo() { # <tier folder> <child id> <seconds since the memo was last written>
    mkdir -p "${R}/$1/pages/$2"
    printf -- '- 状態: 完了\n' > "${R}/$1/pages/$2/memo.md"
    python3 -c 'import os, sys, time; then = time.time() - int(sys.argv[2]); os.utime(sys.argv[1], (then, then))' "${R}/$1/pages/$2/memo.md" "$3"
}
rm -f "${CLOSE_FILE}" "${T}/bin/listed"
run_entry close-checks.sh AGENT_TIER=tiers/p
check "with no child done the list of children is not asked for" [ ! -e "${T}/bin/listed" ]
child_memo tiers/p ses_old 7500
child_memo tiers/p ses_new 600
child_memo tiers/p ses_busy 7500
echo "children: 4 (作業中 1 / 完了 3 / 詰まり 0)" > "${T}/bin/summary"
printf '%s\n' 'ses_old  完了  眠り  the old piece' 'ses_new  完了  入力待ち  the new piece' \
    'ses_busy  作業中  作業中  the piece at work' 'ses_lost  完了  眠り  the piece with no memo' > "${T}/bin/listing"
run_entry close-checks.sh AGENT_TIER=tiers/p
check "a child done for over an hour is named with its title and the time" \
    has 'children_done: ses_old reported done 2h05m ago, still open: the old piece'
check "a child done within the hour is not named" lacks 'children_done: ses_new'
check "a child at work is not named" lacks 'children_done: ses_busy'
check "a child whose time cannot be read is said to be UNKNOWN" \
    has 'children_done: ses_lost UNKNOWN (no time for its report), still open: the piece with no memo'
check "the close is red for the child over an hour" grep -qF 'children_done: ses_old' "${CLOSE_FILE}"
check "and for nothing else about the children" [ "$(grep -c '^children' "${CLOSE_FILE}")" = 1 ]
check "the closing rule says to close it" has 'children_done ->'
mv "${R}/tiers/p/pages/ses_old" "${R}/tiers/p/pages/ses_new" "${T}/"
rm -f "${CLOSE_FILE}"
printf '%s\n' 'ses_new  完了  入力待ち  the new piece' > "${T}/bin/listing"
child_memo tiers/p ses_new 600
run_entry close-checks.sh AGENT_TIER=tiers/p
check "a close with only a child done within the hour is not red" [ ! -e "${CLOSE_FILE}" ]
child_memo . ses_root 90000
printf '%s\n' 'ses_root  完了  眠り  the piece of normal' > "${T}/bin/listing"
run_entry startup-status.sh
check "the start names it too" has 'children_done: ses_root reported done 1d01h ago, still open: the piece of normal'
cp "${T}/out" "${T}/status"
check "and nothing of it is red at the start" \
    [ -z "$(python3 "${R}/.tooling/startup/action_policy.py" --red start "${T}/status" | grep '^children')" ]
rm -rf "${T}/bin/summary" "${T}/bin/listing" "${R}/pages/ses_root" "${R}/tiers/p/pages" "${T}/ses_old" "${T}/ses_new" "${CLOSE_FILE}"

# --- 締めの鎖: 段の確かめと、 横の目次の一覧 --------------------------------------------------------------------
tier_script() { # <tier> <name> <body>
    mkdir -p "${R}/$1/.tooling/startup/local.d"
    echo '# tier' > "${R}/$1/_README.md"
    printf '%s\n' "$3" > "${R}/$1/.tooling/startup/local.d/$2"
}
tier_script tiers/p ledger.sh 'echo "first error" >&2; echo "the ledger does not match" >&2; echo >&2; exit 3'
tier_script tiers/p/tiers/s watch.sh 'echo "sub_watch: ok (stand-in)"'
tier_script tiers/p/tiers/s2 watch.sh 'echo "sibling_watch: ok (stand-in)"'
run_entry close-checks.sh AGENT_TIER=tiers/p/tiers/s
check "a close with a failing tier script exits 0" [ $? -eq 0 ]
check "the checks of the chain run, from the upper tier down" before '^tier_watch: ok' '^sub_watch: ok'
check "a failing tier script is one line with its exit code and last error line" \
    count '^tier_check: tiers/p/ledger.sh failed (exit 3: the ledger does not match)$' 1
check "the rule for the failed tier check is shown" has 'tier_check <tier>/<script> failed ->'
check "a sibling of the closing tier does not run" lacks 'sibling_watch'
check "the failed tier check stays in the close file of the tier" grep -qF 'tier_check: tiers/p/ledger.sh failed' "${P}/state/startup/agent/close/tiers_p_tiers_s.txt"
tier_script tiers/other/tiers/q watch.sh 'echo "lower_watch: ok (stand-in)"'
run_entry close-checks.sh AGENT_TIER=tiers/other/tiers/q
check "a close in a tier below a tier in tiers/ runs the checks of its own chain" all_of '^lower_watch: ok'
check "a close in another chain runs no check of the first chain" lacks 'tier_watch'
run_entry close-checks.sh
check "a close in normal runs no tier's checks" bash -c '! grep -q "tier_watch\|sub_watch\|tier_check" "$1"' _ "${T}/out"
rm -f "${R}/tiers/p/.tooling/startup/local.d/ledger.sh"

mkdir -p "${R}/.claude/skills/explainer-pages/scripts" "${R}/pages/ses_a" "${R}/tiers/p/pages/ses_b"
cp "${SRC}/../.claude/skills/explainer-pages/scripts/"*.py "${R}/.claude/skills/explainer-pages/scripts/"
cp "${SRC}/startup/pages_orphans.py" "${R}/.tooling/startup/"
echo '<title>t</title>' > "${R}/pages/ses_a/index.html"
echo '<title>t</title>' > "${R}/tiers/p/pages/ses_b/index.html"
run_entry close-checks.sh
check "the list of the root's pages is written" grep -q 'ses_a/index.html' "${R}/pages/_toc.json"
check "a written list prints no line" count '^page_list:' 0
check "the list of another tier is left alone" [ ! -e "${R}/tiers/p/pages/_toc.json" ]
run_entry close-checks.sh AGENT_TIER=tiers/p
check "the list of the tier the close is in is written" grep -q 'ses_b/index.html' "${R}/tiers/p/pages/_toc.json"
mkdir -p "${R}/tiers/o/tiers/q/pages/ses_c"
echo '<title>t</title>' > "${R}/tiers/o/tiers/q/pages/ses_c/index.html"
run_entry close-checks.sh AGENT_TIER=tiers/o/tiers/q
check "the list of a tier below a tier in tiers/ is written in its own pages/" grep -q 'ses_c/index.html' "${R}/tiers/o/tiers/q/pages/_toc.json"
rm "${R}/pages/_toc.json" && mkdir "${R}/pages/_toc.json"
run_entry close-checks.sh
check "a list that cannot be written is one line" count '^page_list: FAILED (' 1
check "the rule for the failed page list is shown" has 'page_list FAILED ->'
rm -rf "${R}/pages/_toc.json" "${P}/state/startup-unresolved" "${P}/state/startup/agent/close"

# --- 起動の hook の節: 常駐の測りと締めの残りを読み、 反応の決まりを当てる ---------------------------------------
view() { # [<VAR=value>...] : the text of the start section, for the tier AGENT_TIER (a child with AGENT_CHILD=1); VIEW_BIN is put first in PATH
    env -i "$@" HOME="${H}" PATH="${VIEW_BIN:-${T}/bin}:${PYBIN}:/usr/bin:/bin" TMPDIR="${T}" \
        GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1 AGENT_PLATFORM_ROOT="${P}" \
        python3 -c '
import os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1] + "/.tooling/startup")
import start_view
print(start_view.view(Path(sys.argv[1]), os.environ.get("AGENT_TIER", ""), is_child=os.environ.get("AGENT_CHILD") == "1"))
' "${R}" > "${T}/out" 2> "${T}/err"
}
RESIDENT="${P}/state/startup/agent/resident.txt"
rm -rf "${P}/state/startup-unresolved" "${P}/state/startup/agent/close"
view AGENT_TIER=tiers/p
check "without the resident file the start says it was not measured" has 'resident_checks: UNKNOWN (no resident.txt'
check "the start shows the deck rows of the tab" has '1. stand-in row'
check "the start shows the 3 lines measured now" all_of '^load: ' '^remote_sync: '
check "the unwritten resident file gets its reaction rule" has 'resident_checks failed / UNKNOWN / STALE'

printf '%s\n' 'git_guard: DISARMED (no global core.hooksPath on this machine)' 'peer(home): ok' \
    'parent_hands: tiers/other 7d head read/search/test 9 of 10 calls' > "${RESIDENT}"
view AGENT_TIER=tiers/p
check "a resident line of no owner is shown as it is" has 'peer(home): ok'
check "a resident line owned by normal is counted under others: in a tier" has 'others: git_guard 1 (owner normal)'
check "a resident line owned by another tier is not shown to this tier" lacks 'parent_hands: tiers/other'
view
check "a resident line owned by normal is shown as it is in normal" has 'git_guard: DISARMED'
check "a red resident line gets its reaction rule" has "git_guard not 'armed'"
check "a resident file that is fresh is not called old" lacks 'resident_checks: STALE'
touch -t 202001010000 "${RESIDENT}"
view AGENT_TIER=tiers/p
check "a resident file kept long is called old" has 'resident_checks: STALE'
printf '%s\n' 'resident_checks: failed (exit 3)' > "${RESIDENT}"
view AGENT_TIER=tiers/p
check "a failed measurement is shown with its head line" has 'resident_checks: failed (exit 3)'
printf '%s\n' 'resident_checks: partial (not finished: plan_budget)' 'plan_budget: not finished in 240 s (load 31.2)' 'peer(home): ok' > "${RESIDENT}"
view AGENT_TIER=tiers/p
check "a partial measurement is shown with its head line" has 'resident_checks: partial (not finished: plan_budget)'
check "a partial measurement gets its reaction rule" has 'resident_checks partial -> the checks ran'
check "the finished lines are shown beside the head line" has 'peer(home): ok'
view
check "the unfinished step's own line is shown to the tab that owns it" has 'plan_budget: not finished in 240 s (load 31.2)'
view AGENT_TIER=tiers/p
rm -f "${R}/.tooling/startup/resident-checks.sh"
view AGENT_TIER=tiers/p
check "an agent that ships no resident-checks.sh gets no resident line" bash -c '! grep -q "^resident_checks:" "$1"' _ "${T}/out"
cp "${SRC}/startup/resident-checks.sh" "${R}/.tooling/startup/"

mkdir -p "${P}/state/startup/agent/close"
printf '%s\n' 'pages_orphans: 2 (雛形だけ 2: ses_a ses_b)' '  ses_a' > "${P}/state/startup/agent/close/tiers_p.txt"
view AGENT_TIER=tiers/p
check "what the last close left is shown under its head line" before '^close_residue: tiers/p' '^pages_orphans: 2'
check "the residue keeps its indented lines" has '  ses_a'
check "the residue gets its reaction rule" has 'close_residue -> the last close'
view AGENT_TIER=tiers/other
check "the residue of another tier is not shown" lacks 'close_residue:'
view AGENT_TIER=tiers/p
check "a red line that stays over two starts is named as unresolved" has 'unresolved: close_residue 2 回の起動で続く'

view AGENT_TIER=tiers/p AGENT_CHILD=1
check "a child tab gets only its deck rows" has '1. stand-in row'
check "a child tab runs no startup check" bash -c '! grep -q "^load: " "$1"' _ "${T}/out"
mkdir -p "${T}/nobin"
VIEW_BIN="${T}/nobin" view AGENT_TIER=tiers/p
check "a machine without tabs shows no deck section" lacks '[tabs deck mine]'
check "a machine without tabs still shows the checks" all_of '^load: '

# --- 起動の hook: 1 回の起動の 10 本の part で、 検査は 1 回だけ流れる -----------------------------------------
CALLS="${T}/status-calls"
rm -f "${CALLS}"
printf '#!/bin/bash\necho x >> "%s"\necho "load: under stand-in"\n' "${CALLS}" > "${R}/.tooling/startup/startup-status.sh"
part() { # <k> <session id>
    printf '{"session_id":"%s","source":"startup"}' "$2" | env -i HOME="${H}" PATH="${T}/bin:${PYBIN}:/usr/bin:/bin" \
        TMPDIR="${T}" AGENT_TIER=tiers/p AGENT_PLATFORM_ROOT="${P}" python3 "${SRC}/startup/tier_load.py" --agent-dir "${R}" --part "$1"
}
for k in 1 2 3; do part "${k}" s1 > "${T}/part-${k}"; done
check "three parts of one start run the checks once" [ "$(wc -l < "${CALLS}" | tr -d ' ')" = 1 ]
cat "${T}/part-1" "${T}/part-2" "${T}/part-3" > "${T}/out"
check "the start section reaches the printed parts" has 'load: under stand-in'
check "the start section is printed once over the parts" count 'load: under stand-in' 1
part 1 s2 > /dev/null
check "another start (another session) runs the checks again" [ "$(wc -l < "${CALLS}" | tr -d ' ')" = 2 ]
printf '{"session_id":"s3","source":"resume"}' | env -i HOME="${H}" PATH="${T}/bin:${PYBIN}:/usr/bin:/bin" TMPDIR="${T}" AGENT_TIER=tiers/p \
    python3 "${SRC}/startup/tier_load.py" --agent-dir "${R}" --part 1 > "${T}/out"
check "a resumed conversation prints nothing and runs nothing" bash -c '[ ! -s "$1" ] && [ "$(wc -l < "$2" | tr -d " ")" = 2 ]' _ "${T}/out" "${CALLS}"
rm -f "${R}/.tooling/startup/startup-status.sh"
part 1 s4 > "${T}/out"
check "an agent without startup-status.sh gets no start section" lacks '起動の検査'

echo "test-startup-entries: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
