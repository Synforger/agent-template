#!/bin/bash
# 起動の検査の持ち主の振り分け (.tooling/startup/route_by_owner.py ← owner_routing.py ← owner_table.py) と、
# 道具の Actions の段 (tool_actions.py ← actions_verdict.py) と merge の速さの段 (ci_speed.py ← lib/ci_runs.py) の test。
# 作り物の階層・作り物の段の出力・番人と gh の身代わり・temp に向けた器の根の記録で、
# 持ち主のタブにだけ今の行が出てほかの階層は `others:` にまとまる事、 docs-check の FAIL が path の一番深い階層に振られる事、
# duplicates の組が 2 つの file の階層に振られる事、 plan_budget の警告が台帳の計画の `owner` に振られ健全な行は全部に出る事、
# 溢れた階層が名前で振られる事、 読めない階層の名前が伏せられる事、 Actions の ok / RED / UNKNOWN と merge の後の全部の流しの赤、
# ci_speed の行の中央値と漏れの数と持ち主だけへの表示、 parent_hands の行が名指す階層だけへの表示、 承認待ちの設定が自分の repo を持ち guard.scope の無い階層だけに出る事、
# 派生の宣言 row-owners.txt に書いた行の持ち主がその階層になり配備の宣言より勝つ事を確かめる。
#
#   bash .tooling/tests/test-startup-owners.sh
set -uo pipefail

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROUTE="${TOOLING}/startup/route_by_owner.py"
ACTIONS="${TOOLING}/startup/tool_actions.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); printf 'FAIL: %s\n  got: %s\n' "$1" "${2//$'\n'/ | }"; }

# --- 作り物の agent の folder: 階層 P1・P1/S1・T1/tool と、 本物の .tooling への link ---
AGENT="${T}/agent"
CLIENT_TIER='tiers/T1/tiers/tool'
mkdir -p "${AGENT}/tiers/P1/tiers/S1" "${AGENT}/${CLIENT_TIER}" "${AGENT}/rules" "${AGENT}/profile"
for tier in tiers/P1 tiers/P1/tiers/S1 tiers/T1 "${CLIENT_TIER}"; do
    : > "${AGENT}/${tier}/_README.md"
done
# 道具の持ち主は、 配備の宣言の 4 列目が真値
export DEPLOYED_CLONES_FILE="${T}/owners-declared.txt"
printf 'claude-pwa-client  ~/x/claude-pwa-client  develop  %s\nother-tool  ~/x/other  develop\n' "${CLIENT_TIER}" > "${DEPLOYED_CLONES_FILE}"
# 行の持ち主の宣言は 2e の節だけが置く (= .tooling が link なので、 差し替えないと派生の本物の宣言を読む)
export ROW_OWNERS_FILE="${T}/row-owners.txt"
ln -s "${TOOLING}" "${AGENT}/.tooling"
# merge の記録 (= state/ci-runs/) は temp の器の根から読む (= 本物の state に触らない)
export AGENT_PLATFORM_ROOT="${T}/platform"
RECORDS="${AGENT_PLATFORM_ROOT}/state/ci-runs"
mkdir -p "${RECORDS}"
printf '# a\n\n## big section\n\n%s\n\n## small\n\nx\n' "$(head -c 300 /dev/zero | tr '\0' 'x')" > "${AGENT}/CLAUDE.md"
cp "${AGENT}/CLAUDE.md" "${AGENT}/tiers/P1/_README.md"

# 番人の身代わり: `reach` は GUARD_WORK_FOLDER の .fake-reach の中身、 無ければ FAKE_REACH (空白区切り) を 1 行ずつ返す
HOOK="${T}/area-guard.py"
cat > "${HOOK}" <<'PY'
import os, sys
from pathlib import Path
if sys.argv[1:] != ["reach"]:
    sys.exit(2)
marker = Path(os.environ.get("GUARD_WORK_FOLDER", "/nonexistent")) / ".fake-reach"
if marker.exists():
    print(marker.read_text())
else:
    for name in os.environ.get("FAKE_REACH", "").split():
        print(name)
PY

# --- 作り物の各段の出力 ---
STEPS="${T}/steps"
cat > "${STEPS}" <<EOF
remote_sync: BEHIND 4 commit(s) vs origin/master (ahead 0)
stale_rules: total=18 stale(7d)=8
static_capacity: 3 tier(s) over limit
  - agent parent: 50000 B > 49152 B
  - tiers/P1: 21000 B > 20480 B
  - tiers/P1/tiers/S1 skills listing: 3000 B > 2048 B
  削減候補 (= foreign detail that must not be shown to other tiers):
    999 B  発火  0  違反  tiers/P1/tiers/S1/rules/always.md :: foreign section
docs-check: PASS: 10 WARN: 2 FAIL: 4
  fail: layout: nothing matches _archive in the line of tiers/**/.claude/skills
  fail: tiers/P1/: hierarchy interface missing file → vision.md
  fail: tiers/P1/tiers/S1/rules/always.md: something wrong
  fail: tiers/P1/tiers/S1: 11000 B > 10240 B
git_guard: armed (no repo-local hooksPath overrides)
claude_settings: 2 target(s) drifted (run with --apply)
clone_deploy(claude-pwa-client): BEHIND 1 commit(s) vs origin/develop (abc fix)
clone_deploy(pptx-agent-maker): ok (HEAD has origin/develop abc)
tool_actions(claude-pwa-client): RED PR #12
tool_actions(pptx-agent-maker): ok (develop abc: 1 run(s); 0 open PR(s), none red)
tool_actions(unlisted-tool): UNKNOWN (gh exited 1)
ci_speed(claude-pwa-client): checks median 30s (14d, n=3) / push-to-merge median 400s / misses 1
ci_speed(other-tool): checks median 8s (14d, n=2) / push-to-merge median none / misses 0
parent_hands: normal 7d head read/search/test 10 of 30 calls (33%; read 8 search 2 test 0) / child units 0 / turns at 12+ 0 (0 calls)
parent_hands: tiers/P1 7d head read/search/test 20 of 40 calls (50%; read 15 search 3 test 2) / child units 4 / turns at 12+ 1 (14 calls)
template_lag(claude-pwa-client): BEHIND 3 file(s) vs develop abc1234 of the repo template
template_lag(unlisted-tool): UNKNOWN (.tooling/repo/template-lock.txt is not lines of '<mode> <blob> <path>')
dep_audit(claude-pwa-client): RED pip-audit 1, pnpm audit 21, gitleaks 44 (3d ago); not checked: ios (Package.resolved: no scanner for Swift packages)
dep_audit(other-tool): STALE (last run 12d ago)
dep_audit: 4 of 6 repo(s) clean (oldest result 12d ago); not checked: claude-pwa-client: ios (Package.resolved: no scanner for Swift packages)
weekly_audit: NEW in 1 repo(s) (log, 0d ago)
  new: /work/repo -> commit messages: wordone
children: 0
operator_deck: 2 (一番古い personal#4・ses_x・7 時間 32 分)
deck_to_settle: 1 (personal#1 overdue since 2026-11-24)
e2e_gate: 2 blocked in the last 24h (ses_kid tiers/P1 x2 child of ses_p)
EOF

# route <階層> [FAKE_REACH] : その階層のタブへの出力
route() { AGENT_TIER="$1" AREA_GUARD_HOOK="${HOOK}" FAKE_REACH="${2:-}" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}"; }
has() { local out; out="$(route "$2" "${4:-}")"; if grep -qE -- "$3" <<< "${out}"; then ok; else bad "$1 (want: $3)" "${out}"; fi; }
lacks() { local out; out="$(route "$2" "${4:-}")"; if grep -qE -- "$3" <<< "${out}"; then bad "$1 (must not match: $3)" "${out}"; else ok; fi; }

# 1. normal: 機械とエージェントの行はそのまま、 docs-check は normal の分だけ数え、 ほかの階層は others へ
has 'normal keeps its own warning rows' normal '^remote_sync: BEHIND 4'
has 'normal keeps the claude_settings row' normal '^claude_settings: 2 target'
has 'normal counts only its own docs-check FAIL' normal '^docs-check: PASS: 10 WARN: 2 FAIL: 1$'
has 'normal sees its own docs-check fail line' normal '^  fail: layout: nothing matches _archive'
lacks 'normal does not see another tier fail line' normal 'vision\.md|something wrong'
has 'docs-check FAIL of P1 goes to P1' normal '^others: docs-check 1 \(owner tiers/P1\)$'
has 'docs-check FAILs of S1 (a path and a capacity name) go to S1' normal '^others: docs-check 2 \(owner tiers/P1/tiers/S1\)$'
has 'normal keeps only its own capacity overflow' normal '^static_capacity: 1 tier\(s\) over limit$'
has 'normal sees the parent overflow line' normal '^  - agent parent: 50000 B'
has 'normal gets candidates of its own files' normal '削減候補'
printf '# who\n\n## the operator section\n\n%s\n' "$(head -c 900 /dev/zero | tr '\0' 'x')" > "${AGENT}/who.md"
printf 'profile who.md\n' > "${AGENT}/load.txt"
has 'normal gets candidates of the file a profile line names' normal 'who\.md :: the operator section'
rm "${AGENT}/who.md" "${AGENT}/load.txt"
printf '# shared\n\n## the shared section\n\n%s\n' "$(head -c 900 /dev/zero | tr '\0' 'x')" > "${AGENT}/rules/base.md"
printf 'shared rules/base.md\n' > "${AGENT}/load.txt"
has 'normal gets candidates of the file a shared line names' normal 'rules/base\.md :: the shared section'
rm "${AGENT}/rules/base.md" "${AGENT}/load.txt"
lacks 'normal is not shown the foreign candidate detail' normal 'foreign section'
has 'overflow of P1 goes to P1' normal '^others: static_capacity 1 \(owner tiers/P1\)$'
has 'overflow of the skill listing of S1 goes to S1' normal '^others: static_capacity 1 \(owner tiers/P1/tiers/S1\)$'
has 'a tool row goes to the tier that owns the tool' normal "^others: tool_actions 1 \\(owner ${CLIENT_TIER}\\)\$"
lacks 'normal has no others line for its own rows' normal '^others: (remote_sync|claude_settings|clone_deploy)'
has 'a tool missing from the table is normal own' normal '^tool_actions\(unlisted-tool\): UNKNOWN'
has 'a speed line of a tool with no owner is normal own' normal '^ci_speed\(other-tool\): checks median 8s'
lacks 'normal is not shown the speed line of a tool another tier owns, not even as others' normal 'ci_speed[ (]claude-pwa-client|^others: ci_speed'
has 'normal says the Deck rows that wait for the operator' normal '^operator_deck: 2 \(一番古い personal#4'
has 'normal says the e2e runs the gate stopped' normal '^e2e_gate: 2 blocked in the last 24h'

# 2. 階層のタブ: 自分の階層の分だけ今の行、 normal の警告は others
has 'tier P1 sees docs-check FAIL: 1 with its line' tiers/P1 '^docs-check: PASS: 10 WARN: 2 FAIL: 1$'
has 'tier P1 sees its own fail line' tiers/P1 '^  fail: tiers/P1/: hierarchy interface missing file'
lacks 'tier P1 is not shown the foreign fail line' tiers/P1 'something wrong|nothing matches _archive'
has 'tier P1 sees its own capacity overflow' tiers/P1 '^  - tiers/P1: 21000 B > 20480 B$'
has 'tier P1 gets candidates of its own README' tiers/P1 '削減候補'
lacks 'tier P1 is not shown the parent overflow' tiers/P1 'agent parent'
has 'tier P1 gets normal warnings as others' tiers/P1 '^others: claude_settings 1 \(owner normal\)$'
has 'every tier is shown that the shared checkout is behind' tiers/P1 '^remote_sync: BEHIND 4'
has 'tier P1 gets the normal docs-check FAIL as others' tiers/P1 '^others: docs-check 1 \(owner normal\)$'
lacks 'tier P1 is not shown the normal warning rows' tiers/P1 '^(claude_settings|clone_deploy\(claude)'
has 'a tier tab counts the operator Deck rows only as others' tiers/P1 '^others: operator_deck 1 \(owner normal\)$'
lacks 'a tier tab does not read out the operator Deck rows' tiers/P1 '^operator_deck:'
has 'a tier tab counts the stopped e2e runs only as others' tiers/P1 '^others: e2e_gate 1 \(owner normal\)$'
lacks 'a tier tab does not read out the stopped e2e runs' tiers/P1 '^e2e_gate:'
has 'a tier tab says its own Deck rows to settle' tiers/P1 '^deck_to_settle: 1 \(personal#1 overdue'
has 'tier P1 still sees healthy rows of normal' tiers/P1 '^clone_deploy\(pptx-agent-maker\): ok'
has 'tier S1 sees its docs-check FAIL: 2 and skill overflow' tiers/P1/tiers/S1 '^docs-check: PASS: 10 WARN: 2 FAIL: 2$'
has 'tier S1 sees its skill listing overflow line' tiers/P1/tiers/S1 '^  - tiers/P1/tiers/S1 skills listing: 3000 B'
has 'the tool owner tier sees its RED line as it is' "${CLIENT_TIER}" '^tool_actions\(claude-pwa-client\): RED PR #12$'
has 'the tool owner tier sees its speed line as it is' "${CLIENT_TIER}" '^ci_speed\(claude-pwa-client\): checks median 30s \(14d, n=3\) / push-to-merge median 400s / misses 1$'
lacks 'a tier tab is not shown the speed line of a normal tool' tiers/P1 'ci_speed'
has 'the tier named by a hands line sees it as it is' tiers/P1 '^parent_hands: tiers/P1 7d head read/search/test 20 of 40 calls \(50%; read 15 search 3 test 2\) / child units 4 / turns at 12\+ 1 \(14 calls\)$'
lacks 'a tier tab is not shown the hands line of another tier, not even as others' tiers/P1 'parent_hands: normal|^others: parent_hands'
has 'normal sees its own hands line' normal '^parent_hands: normal 7d '
lacks 'normal is not shown the hands line of a tier, not even as others' normal 'parent_hands: tiers|^others: parent_hands'
lacks 'a tier with no hands line of its own sees none' tiers/P1/tiers/S1 'parent_hands'
lacks 'the tool owner tier has no others line for its own tool' "${CLIENT_TIER}" "^others: tool_actions [0-9]+ \\(owner ${CLIENT_TIER}"
has 'a tier with no overflow of its own is told it is within limits' "${CLIENT_TIER}" '^static_capacity: OK \(this tab.s tier is within limits; 3 over limit elsewhere'

# 2a. dep_audit: 道具ごとの赤は、 その道具を持つ階層のタブにだけ今の行で出る。 ほかの階層は `others:` の数だけで、 全体の 1 行は全部に出る
has 'the tool owner tier sees its dep_audit RED line as it is' "${CLIENT_TIER}" '^dep_audit\(claude-pwa-client\): RED pip-audit 1, pnpm audit 21, gitleaks 44 \(3d ago\); not checked: ios \(Package.resolved'
lacks 'the tool owner tier has no others line for its own dep_audit' "${CLIENT_TIER}" "^others: dep_audit [0-9]+ \\(owner ${CLIENT_TIER}"
lacks 'a tier that owns no tool is not shown the dep_audit RED line' tiers/P1 '^dep_audit\(claude-pwa-client\)'
has 'a tier that owns no tool sees the dep_audit RED as others of the owner' tiers/P1 "^others: dep_audit 1 \\(owner ${CLIENT_TIER}\\)\$"
lacks 'normal is not shown the dep_audit RED line of a tool another tier owns' normal '^dep_audit\(claude-pwa-client\)'
has 'a tool with no owner in the deploy declaration is normal own for dep_audit' normal '^dep_audit\(other-tool\): STALE \(last run 12d ago\)$'
lacks 'a tier is not shown the dep_audit line of a normal tool' "${CLIENT_TIER}" '^dep_audit\(other-tool\)'
has 'every tier sees the whole dep_audit line, with what was not checked' tiers/P1/tiers/S1 '^dep_audit: 4 of 6 repo\(s\) clean \(oldest result 12d ago\); not checked: claude-pwa-client: ios'

# 2b. template_lag: a line that names a repository goes to the tier that owns it; the others show as they are
has 'the owner tier sees that its repo is behind' "${CLIENT_TIER}" '^template_lag\(claude-pwa-client\): BEHIND 3'
lacks 'the owner tier is not shown a repo normal owns' "${CLIENT_TIER}" '^template_lag\(unlisted-tool\)'
has 'another tier gets the repo behind as others, naming its owner' tiers/P1 "^others: template_lag 1 \\(owner ${CLIENT_TIER}\\)\$"
has 'another tier gets the repo of normal as others' tiers/P1 '^others: template_lag 1 \(owner normal\)$'
lacks 'another tier is not shown a repo name' tiers/P1 '^template_lag'
has 'normal sees the unreadable lock of a repo no tier is declared for' normal '^template_lag\(unlisted-tool\): UNKNOWN'
lag_line() { printf '%s\n' "$2" > "${STEPS}.lag"; AGENT_TIER="$1" AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}.lag"; }
for line in 'template_lag: ok (2 repo(s) with a lock hold what develop abc1234 of the repo template ships)' \
    "template_lag: not checked (none of the 3 clone(s) in the platform's repo list holds a lock)"; do
    out="$(lag_line tiers/P1 "${line}")"
    if [ "${out}" = "${line}" ]; then ok; else bad 'a healthy template_lag line is shown to every tier' "${out}"; fi
done
out="$(lag_line tiers/P1 'template_lag: UNKNOWN (no repo template clone at /x)')"
if [ "${out}" = 'others: template_lag 1 (owner normal)' ]; then ok; else bad 'a check that could not run belongs to normal' "${out}"; fi

# 2c. duplicates: 組の 2 つの file の階層が持ち主 (= 2 つの階層にまたがる組は両方の物)。 このタブの分だけ数え直す
cat > "${STEPS}.owned" <<'EOF'
duplicates: files=9 chunks=40 dup_pairs=3
  pair: tiers/P1/.claude/skills/a/SKILL.md tiers/P1/tiers/S1/.claude/skills/b/SKILL.md
  pair: tiers/P1/tiers/S1/.claude/skills/b/SKILL.md tiers/P1/tiers/S1/.claude/skills/c/SKILL.md
  pair: CLAUDE.md .claude/skills/d/SKILL.md
plan_budget(work): ap-improvement 公式 61% / 上限 40% (残り -21%)・会話から 50.0% (計画 30.0%)・窓の戻り 12/10 09:00
plan_budget(work): free-plan 公式 10% / 上限 10% (残り 0%)・会話から 9.0% (計画 4.0%)・窓の戻り 12/10 09:00
plan_budget(work): healthy-plan 公式 5% / 上限 40% (残り 35%)・会話から 5.0% (計画 2.0%)・窓の戻り 12/10 09:00
plan_budget(work): later-plan 起点 12/20 00:00 の前 (今の窓 30%・戻り 12/10 09:00)・上限 20%
plan_budget(broken): 台帳を読めない (/x/broken.toml: TOMLDecodeError: bad)
EOF
# 計画の持ち主は台帳の `owner` の欄 (= 欄の無い計画は normal)。 台帳は temp に置き、 本物の .tooling/work/ledgers を読まない
export PLAN_LEDGERS_DIR="${T}/ledgers"
mkdir -p "${PLAN_LEDGERS_DIR}"
cat > "${PLAN_LEDGERS_DIR}/work.toml" <<'EOF'
[[plans]]
name = "ap-improvement"
start = 2026-12-03T09:00:00+09:00
cap_pct = 40
agents = ["agent-a"]
owner = "tiers/P1"

[[plans]]
name = "free-plan"
start = 2026-12-03T09:00:00+09:00
cap_pct = 10

[[plans]]
name = "healthy-plan"
start = 2026-12-03T09:00:00+09:00
cap_pct = 40
owner = "tiers/P1"

[[plans]]
name = "later-plan"
start = 2026-12-20T00:00:00+09:00
cap_pct = 20
owner = "tiers/P1"
EOF
owned() { AGENT_TIER="$1" AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}.owned"; }
has_owned() { local out; out="$(owned "$2")"; if grep -qE -- "$3" <<< "${out}"; then ok; else bad "$1 (want: $3)" "${out}"; fi; }
lacks_owned() { local out; out="$(owned "$2")"; if grep -qE -- "$3" <<< "${out}"; then bad "$1 (must not match: $3)" "${out}"; else ok; fi; }
S1='tiers/P1/tiers/S1'
lacks_owned 'a tier that owns no pair is not shown the duplicates line' "${CLIENT_TIER}" '^duplicates:|pair:'
has_owned 'a pair of two files of one tier goes to that tier' "${CLIENT_TIER}" "^others: duplicates 2 \\(owner ${S1}\\)\$"
has_owned 'a pair across two tiers is counted for both' "${CLIENT_TIER}" '^others: duplicates 1 \(owner tiers/P1\)$'
has_owned 'a pair of the parent files goes to normal' "${CLIENT_TIER}" '^others: duplicates 1 \(owner normal\)$'
has_owned 'a tier that owns pairs sees its count of pairs' tiers/P1 '^duplicates: files=9 chunks=40 dup_pairs=1$'
has_owned 'a tier that owns a pair sees the pair line' tiers/P1 '^  pair: tiers/P1/.claude/skills/a/SKILL.md '
lacks_owned 'a tier is not shown the pair lines of other tiers' tiers/P1 'skills/c/|skills/d/'
has_owned 'a tier with pairs of its own still counts the rest as others' tiers/P1 "^others: duplicates 1 \\(owner ${S1}\\)\$"
has_owned 'both pairs of S1 are counted for S1' "${S1}" '^duplicates: files=9 chunks=40 dup_pairs=2$'
has_owned 'normal sees its own pair' normal '^duplicates: files=9 chunks=40 dup_pairs=1$'
has_owned 'normal sees the pair line of the parent files' normal '^  pair: CLAUDE.md .claude/skills/d/SKILL.md$'
printf 'duplicates: files=9 chunks=40 dup_pairs=0\n' > "${STEPS}.nopairs"
out="$(AGENT_TIER="${CLIENT_TIER}" AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}.nopairs")"
if [ "${out}" = 'duplicates: files=9 chunks=40 dup_pairs=0' ]; then ok; else bad 'a duplicates line with no pair is shown to every tier as it is' "${out}"; fi

# 2d. plan_budget: 警告は台帳が名指す計画の持ち主にだけ今の行で出し、 健全な行はどの階層にもそのまま出す
has_owned 'the owner of a plan over its cap sees the line' tiers/P1 '^plan_budget\(work\): ap-improvement 公式 61% / 上限 40% \(残り -21%\)'
lacks_owned 'another tier is not shown a plan over its cap' "${S1}" '^plan_budget\(work\): (ap-improvement|free-plan)'
has_owned 'another tier gets the plan over its cap as others' "${S1}" '^others: plan_budget 1 \(owner tiers/P1\)$'
has_owned 'a plan with no owner and an unreadable ledger belong to normal' tiers/P1 '^others: plan_budget 2 \(owner normal\)$'
has_owned 'normal sees the plan with no owner at its cap' normal '^plan_budget\(work\): free-plan 公式 10% / 上限 10% \(残り 0%\)'
has_owned 'normal sees the unreadable ledger' normal '^plan_budget\(broken\): 台帳を読めない'
has_owned 'normal gets the plan another tier owns as others' normal '^others: plan_budget 1 \(owner tiers/P1\)$'
for tier in normal tiers/P1 "${S1}" "${CLIENT_TIER}"; do
    has_owned "a plan within its cap is shown to ${tier}" "${tier}" '^plan_budget\(work\): healthy-plan 公式 5% / 上限 40% \(残り 35%\)'
    has_owned "a plan before its start is shown to ${tier}" "${tier}" '^plan_budget\(work\): later-plan 起点 12/20 00:00 の前'
done
printf 'plan_budget: 台帳が無い (/x/ledgers/<口座>.toml。見本は work/ledger.toml.example)\n' > "${STEPS}.noledger"
out="$(AGENT_TIER=tiers/P1 AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}.noledger")"
if [ "${out}" = 'others: plan_budget 1 (owner normal)' ]; then ok; else bad 'a missing ledger belongs to normal' "${out}"; fi

# 2e. 派生の宣言 row-owners.txt: 書いた行の持ち主はその階層になり、 書かない行は今のまま
cat > "${STEPS}.declared" <<'EOF'
guard_deploy: STALE (running abc, origin/develop def)
platform_check: 1 finding(s)
clone_deploy(claude-pwa-client): BEHIND 1 commit(s) vs origin/develop (abc fix)
git_guard: DISARMED
template_lag(manifest): BEHIND 2 file(s) vs develop abc1234 of the repo template
template_lag(claude-pwa-client): BEHIND 3 file(s) vs develop abc1234 of the repo template
tool_actions(claude-pwa-client): RED PR #12
ci_speed(claude-pwa-client): checks median 30s (14d, n=3) / push-to-merge median 400s / misses 1
ci_speed(other-tool): checks median 8s (14d, n=2) / push-to-merge median none / misses 0
ticket_stays: 46 (outside_boundary 45, opener_removed 1)
EOF
declared() { AGENT_TIER="$1" AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}.declared"; }
has_declared() { local out; out="$(declared "$2")"; if grep -qE -- "$3" <<< "${out}"; then ok; else bad "$1 (want: $3)" "${out}"; fi; }
lacks_declared() { local out; out="$(declared "$2")"; if grep -qE -- "$3" <<< "${out}"; then bad "$1 (must not match: $3)" "${out}"; else ok; fi; }
without_declaration="$(declared normal)"

printf 'ticket_stays tiers/P1\n' > "${ROW_OWNERS_FILE}"
has_declared 'the declared tier sees the left tickets as they are' tiers/P1 '^ticket_stays: 46 \(outside_boundary 45, opener_removed 1\)$'
lacks_declared 'normal is not shown the left tickets of a declared tier' normal '^ticket_stays:'
has_declared 'normal gets the left tickets as others, naming the owner' normal '^others: ticket_stays 1 \(owner tiers/P1\)$'
if grep -qE '^ticket_stays: 46 ' <<< "${without_declaration}"; then ok; else bad 'with no declaration the left tickets belong to normal' "${without_declaration}"; fi

printf '# a comment\n\nguard_deploy tiers/P1\n' > "${ROW_OWNERS_FILE}"
has_declared 'the declared tier sees the guard_deploy warning as it is' tiers/P1 '^guard_deploy: STALE \(running abc'
has_declared 'normal gets the declared row as others, naming its owner' normal '^others: guard_deploy 1 \(owner tiers/P1\)$'
lacks_declared 'normal is not shown the declared row' normal '^guard_deploy:'
has_declared 'a row the declaration does not name stays with normal' normal '^git_guard: DISARMED'
has_declared 'the declared tier gets an undeclared row as others of normal' tiers/P1 '^others: git_guard 1 \(owner normal\)$'

printf 'template_lag(manifest) tiers/P1   # trailing comment\nclone_deploy\ttiers/P1/\n' > "${ROW_OWNERS_FILE}"
has_declared 'the declared tier sees that the named repo is behind' tiers/P1 '^template_lag\(manifest\): BEHIND 2'
lacks_declared 'normal is not shown the repo declared for a tier' normal '^template_lag\(manifest\)'
has_declared 'normal gets the declared repo as others' normal '^others: template_lag 1 \(owner tiers/P1\)$'
has_declared 'a row with a name in parentheses is declared by its row name, with a tab and a closing slash' tiers/P1 '^clone_deploy\(claude-pwa-client\): BEHIND 1'

printf '%s tiers/P1\n' 'template_lag(claude-pwa-client)' 'tool_actions(claude-pwa-client)' 'ci_speed(claude-pwa-client)' > "${ROW_OWNERS_FILE}"
for row in 'template_lag\(claude-pwa-client\): BEHIND 3' 'tool_actions\(claude-pwa-client\): RED' 'ci_speed\(claude-pwa-client\): checks'; do
    has_declared "the row declaration wins over the deploy declaration: ${row}" tiers/P1 "^${row}"
    lacks_declared "the tier of the deploy declaration no longer sees it: ${row}" "${CLIENT_TIER}" "^${row}"
done
has_declared 'the tier of the deploy declaration gets it as others of the declared tier' "${CLIENT_TIER}" '^others: tool_actions 1 \(owner tiers/P1\)$'

printf 'tool_actions(claude-pwa-client) tiers/P1\n' > "${ROW_OWNERS_FILE}"
has_declared 'a declaration of one line of a tool leaves its other lines with the deploy declaration' "${CLIENT_TIER}" '^template_lag\(claude-pwa-client\): BEHIND 3'

printf 'tool_actions(claude-pwa-client) normal\nci_speed(other-tool) tiers/P1\n' > "${ROW_OWNERS_FILE}"
has_declared 'a row can be declared back to normal' normal '^tool_actions\(claude-pwa-client\): RED'
has_declared 'a tool with no owner in the deploy declaration can be declared' tiers/P1 '^ci_speed\(other-tool\): checks'

printf 'guard_deploy\nguard_deploy tiers/P1 extra\n' > "${ROW_OWNERS_FILE}"
out="$(declared normal)"
if [ "${out}" = "${without_declaration}" ]; then ok; else bad 'lines that are not two words are skipped' "${out}"; fi
printf 'guard_deploy tiers/P1 \377\n' > "${ROW_OWNERS_FILE}"
out="$(declared normal)"
if [ "${out}" = "${without_declaration}" ]; then ok; else bad 'a declaration that is not utf-8 changes nothing' "${out}"; fi
rm "${ROW_OWNERS_FILE}"
mkdir "${ROW_OWNERS_FILE}"
out="$(declared normal)"
if [ "${out}" = "${without_declaration}" ]; then ok; else bad 'a declaration that cannot be read changes nothing' "${out}"; fi
rmdir "${ROW_OWNERS_FILE}"
# 見本の file は型が配る物で、 派生は自分の宣言 (`row-owners.txt`) だけを持ってよい (= layout の `?row-owners.example.txt`)。 在る時だけ確かめる
if [ -f "${TOOLING}/startup/row-owners.example.txt" ]; then
    cp "${TOOLING}/startup/row-owners.example.txt" "${ROW_OWNERS_FILE}"
    out="$(declared normal)"
    if [ "${out}" = "${without_declaration}" ]; then ok; else bad 'the example file as it ships declares nothing' "${out}"; fi
    rm "${ROW_OWNERS_FILE}"
fi

# 差し替えの無い時に読むのは agent の folder の .tooling/startup/row-owners.txt
PLACED="${T}/placed"
mkdir -p "${PLACED}/.tooling/startup" "${PLACED}/tiers/P1"
printf 'guard_deploy tiers/P1\n' > "${PLACED}/.tooling/startup/row-owners.txt"
out="$(env -u ROW_OWNERS_FILE AGENT_TIER=normal AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${PLACED}" "${STEPS}.declared")"
if grep -qE '^others: guard_deploy 1 \(owner tiers/P1\)$' <<< "${out}"; then ok; else bad 'the declaration is read from the agent folder' "${out}"; fi

# 3. どの階層にも持ち主の無い行はそのまま出る
has 'weekly_audit is never routed' tiers/P1 '^weekly_audit: NEW in 1 repo'
has 'weekly_audit detail follows its row' tiers/P1 '^  new: /work/repo'
has 'stale_rules is never routed' tiers/P1 '^stale_rules: total=18'
has 'children is never routed' tiers/P1 '^children: 0$'

# 4. 階層の名前は、 このタブがその階層のタブの読む境界を全部読める時だけ書く
has 'a readable owner is named' tiers/P1 '^others: docs-check 1 \(owner normal\)$' 'zone-a'
printf 'secret-zone\n' > "${AGENT}/tiers/P1/tiers/S1/.fake-reach"
has 'an owner reading a boundary this tab cannot is hidden' normal '^others: docs-check 2 \(owner \(別の境界\)\)$' ''
lacks 'a hidden owner is not named' normal 'others:.*owner tiers/P1/tiers/S1'
has 'a boundary this tab also reads is named again' normal '^others: docs-check 2 \(owner tiers/P1/tiers/S1\)$' 'secret-zone'
rm -f "${AGENT}/tiers/P1/tiers/S1/.fake-reach"
out="$(AGENT_TIER=normal AREA_GUARD_HOOK="${T}/no-guard.py" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}")"
if grep -qE '^others: docs-check 2 \(owner \(別の境界\)\)$' <<< "${out}"; then ok; else bad 'with no guard every owner but normal is hidden' "${out}"; fi
if grep -qE '^others: claude_settings' <<< "$(AGENT_TIER=tiers/P1 AREA_GUARD_HOOK="${T}/no-guard.py" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}")"; then ok; else bad 'normal is named even with no guard' ''; fi

# 5. docs-check の FAIL の持ち主: path の一番深い階層、 実在しない階層は近い親、 path が無ければ normal
owner_of() { python3 "${TOOLING}/tests/helpers/docs_fail_owner.py" "$1" tiers/P1 tiers/P1/tiers/S1; }
expect_owner() { local got; got="$(owner_of "$2")"; if [ "${got}" = "$3" ]; then ok; else bad "$1 (want $3)" "${got}"; fi; }
expect_owner 'a rule file of the parent is normal' 'rules/always.md: too long' normal
expect_owner 'no path is normal' 'something without any path' normal
expect_owner 'a glob that is no tier is normal' 'layout: nothing matches x in tiers/**/.claude/skills' normal
expect_owner 'a project file goes to the project' 'tiers/P1/_README.md: bad' tiers/P1
expect_owner 'a tier folder named with a trailing slash is that tier' 'tiers/P1/tiers/S1/: missing' tiers/P1/tiers/S1
expect_owner 'a tier folder named without a slash is that tier' 'link: tiers/P1/tiers/S1 broken' tiers/P1/tiers/S1
expect_owner 'the deepest tier among several paths wins' 'tiers/P1/a.md → tiers/P1/tiers/S1/b.md (not found)' tiers/P1/tiers/S1
expect_owner 'a tier that does not exist falls back to its nearest parent' 'tiers/P1/tiers/GONE/a.md: bad' tiers/P1
expect_owner 'a template folder is normal own' 'tiers/_template-tier/a.md: bad' normal
expect_owner 'a capacity name is its tier' 'tiers/P1/tiers/S1: 11000 B > 10240 B' tiers/P1/tiers/S1
expect_owner 'the parent capacity name is normal' 'agent parent skills listing: 7000 B > 6144 B' normal

# 5b. tiers/ の段 (= tiers/<A>[/tiers/<B>...])。 tiers/ の段と同じ規則
DEEP_TIER='tiers/O1/tiers/W1/tiers/X1'
owner_in_tiers() { python3 "${TOOLING}/tests/helpers/docs_fail_owner.py" "$1" tiers/O1 tiers/O1/tiers/W1 "${DEEP_TIER}"; }
expect_tiers_owner() { local got; got="$(owner_in_tiers "$2")"; if [ "${got}" = "$3" ]; then ok; else bad "$1 (want $3)" "${got}"; fi; }
expect_tiers_owner 'a file of a tier in tiers/ goes to that tier' 'tiers/O1/rules/always.md: bad' tiers/O1
expect_tiers_owner 'a file of a tier below goes to that tier' 'tiers/O1/tiers/W1/vision.md: bad' tiers/O1/tiers/W1
expect_tiers_owner 'a third tier is the deepest' "${DEEP_TIER}/_README.md: bad" "${DEEP_TIER}"
expect_tiers_owner 'a tier that does not exist falls back to the one above' 'tiers/O1/tiers/GONE/a.md: bad' tiers/O1
expect_tiers_owner 'the tiers/ folder of a tier belongs to the tier' 'tiers/O1/tiers/_README.md: bad' tiers/O1
expect_tiers_owner 'a capacity name of a deep tier is its path' "${DEEP_TIER} skills listing: 3000 B > 2048 B" "${DEEP_TIER}"
expect_tiers_owner 'a capacity name of a top tier is its path' 'tiers/O1: 21000 B > 20480 B' tiers/O1
mkdir -p "${AGENT}/${DEEP_TIER}"
printf '%s\n' 'static_capacity: 2 tier(s) over limit' '  - tiers/O1: 21000 B > 20480 B' \
    "  - ${DEEP_TIER} skills listing: 3000 B > 2048 B" 'docs-check: PASS: 10 WARN: 0 FAIL: 2' \
    '  fail: tiers/O1/tiers/W1/: hierarchy interface missing file → vision.md' \
    "  fail: ${DEEP_TIER}/rules/always.md: something wrong" > "${STEPS}.tiers"
tiers_route() { AGENT_TIER="$1" AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}.tiers"; }
tiers_has() { local out; out="$(tiers_route "$2")"; if grep -qE -- "$3" <<< "${out}"; then ok; else bad "$1 (want: $3)" "${out}"; fi; }
tiers_has 'normal gets the FAIL of a tier below as others' normal '^others: docs-check 1 \(owner tiers/O1/tiers/W1\)$'
tiers_has 'normal gets the overflow of a top tier as others' normal '^others: static_capacity 1 \(owner tiers/O1\)$'
tiers_has 'the top tier tab sees its own overflow line' tiers/O1 '^  - tiers/O1: 21000 B > 20480 B$'
tiers_has 'the top tier tab gets the FAILs of the tiers under it as others' tiers/O1 "^others: docs-check 1 \\(owner ${DEEP_TIER}\\)$"
tiers_has 'a deep tier tab counts its own FAIL' "${DEEP_TIER}" '^docs-check: PASS: 10 WARN: 0 FAIL: 1$'
tiers_has 'a deep tier tab sees its skill listing overflow' "${DEEP_TIER}" "^  - ${DEEP_TIER} skills listing: 3000 B"

# 6. 道具の Actions の段 (= gh の身代わり)
FAKEGH="${T}/fake-gh.sh"
cat > "${FAKEGH}" <<'SH'
#!/bin/bash
d="${FAKE_GH_DIR}"
[ -f "${d}/fail" ] && { echo "HTTP 401: bad credentials" >&2; exit 1; }
[ -f "${d}/slow" ] && sleep 5
# barrier: 前の結果に頼らない 3 本 (branch の commit・merge した PR・開いている PR) が同時に走っている時だけ答える
if [ -f "${d}/barrier" ] && [[ "$1 $2" == "api repos/"* || "$1 $2" == "pr list" ]]; then
    : > "${d}/arrived.$$"
    for _ in $(seq 50); do
        [ "$(find "${d}" -name 'arrived.*' | wc -l)" -ge 3 ] && break
        sleep 0.1
    done
    [ "$(find "${d}" -name 'arrived.*' | wc -l)" -ge 3 ] || { echo "calls were not concurrent" >&2; exit 1; }
fi
case "$1 $2" in
    "api repos/"*) cat "${d}/api.json" ;;
    "run list") cat "${d}/runs.json" ;;
    "pr list") if [[ " $* " == *" merged "* ]]; then cat "${d}/merged.json"; else cat "${d}/open.json"; fi ;;
esac
SH
mkdir -p "${T}/clones/tool-a" "${T}/gh"
git -C "${T}/clones/tool-a" init -q
git -C "${T}/clones/tool-a" remote add origin git@github-x:Org/tool-a.git
printf '# a comment\ntool-a  %s/clones/tool-a  develop\n' "${T}" > "${T}/declared.txt"
SHA=0123456789abcdef0123456789abcdef01234567
gh_case() { # <runs> <merged> <open> : 3 つの JSON を置く
    printf '{"sha":"%s"}' "${SHA}" > "${T}/gh/api.json"
    printf '%s' "$1" > "${T}/gh/runs.json"; printf '%s' "$2" > "${T}/gh/merged.json"; printf '%s' "$3" > "${T}/gh/open.json"
    rm -f "${T}/gh/fail" "${T}/gh/slow" "${T}/gh/barrier" "${T}"/gh/arrived.*
}
# 前の回の行 (= 器の state の tool_actions.json) を消す / 古さを分で動かす
forget_last() { rm -rf "${AGENT_PLATFORM_ROOT}/state/startup"; }
age_last() { python3 - "${AGENT_PLATFORM_ROOT}/state/startup" "$1" <<'PY'
import json, pathlib, sys, time
for path in pathlib.Path(sys.argv[1]).rglob("tool_actions.json"):
    data = json.loads(path.read_text())
    for entry in data.values():
        entry["at"] = time.time() - float(sys.argv[2]) * 60
    path.write_text(json.dumps(data))
PY
}
actions() { FAKE_GH_DIR="${T}/gh" TOOL_ACTIONS_GH="bash ${FAKEGH}" DEPLOYED_CLONES_FILE="${T}/declared.txt" TOOL_ACTIONS_TIMEOUT_SEC="${1:-20}" python3 "${ACTIONS}"; }
expect_actions() { local out; out="$(actions "${3:-20}")"; if grep -qE -- "$2" <<< "${out}"; then ok; else bad "$1 (want: $2)" "${out}"; fi; }
MERGED_GREEN="[{\"number\":5,\"mergeCommit\":{\"oid\":\"${SHA}\"},\"statusCheckRollup\":[{\"conclusion\":\"SUCCESS\"}]}]"
MERGED_RED="[{\"number\":5,\"mergeCommit\":{\"oid\":\"${SHA}\"},\"statusCheckRollup\":[{\"conclusion\":\"FAILURE\"}]}]"

gh_case '[]' "${MERGED_GREEN}" '[]'
expect_actions 'a green merged PR and no open PR is ok' '^tool_actions\(tool-a\): ok \(develop 0123456: 1 check\(s\) of merged PR #5; 0 open PR\(s\)'
gh_case '[]' "${MERGED_RED}" '[]'
expect_actions 'a red merged PR makes develop RED' '^tool_actions\(tool-a\): RED develop \(0123456: merged PR #5\)$'
gh_case '[]' '[{"number":4,"mergeCommit":{"oid":"ffff"},"statusCheckRollup":[{"conclusion":"FAILURE"}]}]' '[]'
expect_actions 'a red PR that did not make the tip is not read' '^tool_actions\(tool-a\): ok \(develop 0123456: no run and no merged PR to read'
gh_case '[{"workflowName":"CI","conclusion":"success"},{"workflowName":"CI","conclusion":"failure"}]' '[]' '[]'
expect_actions 'a rerun that passed replaces the failed run' '^tool_actions\(tool-a\): ok \(develop 0123456: 2 run\(s\)'
gh_case '[{"workflowName":"CI","conclusion":"failure"},{"workflowName":"CI","conclusion":"success"}]' '[]' '[]'
expect_actions 'the newest run of a workflow decides: red' '^tool_actions\(tool-a\): RED develop \(0123456: CI\)$'
gh_case '[]' "${MERGED_GREEN}" '[{"number":7,"statusCheckRollup":[{"conclusion":"FAILURE"}]},{"number":8,"statusCheckRollup":[{"conclusion":"CANCELLED"},{"state":"SUCCESS"}]},{"number":9,"statusCheckRollup":[{"state":"ERROR"}]}]'
expect_actions 'open PRs with a failure or an error are RED, a cancelled one is not' '^tool_actions\(tool-a\): RED PR #7, RED PR #9$'
gh_case '[]' "${MERGED_RED}" '[{"number":7,"statusCheckRollup":[{"conclusion":"TIMED_OUT"}]}]'
expect_actions 'develop and a PR both red are listed together' '^tool_actions\(tool-a\): RED develop \(0123456: merged PR #5\), RED PR #7$'
gh_case '[]' "${MERGED_GREEN}" '[]'
forget_last
touch "${T}/gh/fail"
expect_actions 'a gh that fails is UNKNOWN with the reason' '^tool_actions\(tool-a\): UNKNOWN \(.*HTTP 401'
rm -f "${T}/gh/fail"; touch "${T}/gh/slow"
expect_actions 'a gh that outlasts the limit is UNKNOWN with the load of the machine' '^tool_actions\(tool-a\): UNKNOWN \(not finished in 1s, load [0-9]+\.[0-9]\)$' 1
rm -f "${T}/gh/slow"
# 3 本の gh (= branch の commit・merge した PR・開いている PR) は並べて打つ (= barrier は 3 本が同時に走る時だけ答える)
forget_last
touch "${T}/gh/barrier"
expect_actions 'the three independent gh calls run at the same time' '^tool_actions\(tool-a\): ok \(develop 0123456'
rm -f "${T}/gh/barrier" "${T}"/gh/arrived.*
# 前の回の行: 締め切りに間に合わなかった回だけ、 古さを付けて出す
forget_last
expect_actions 'a fresh result is remembered and printed as it is' '^tool_actions\(tool-a\): ok \(develop 0123456[^[]*\)$'
touch "${T}/gh/slow"
expect_actions 'a missed deadline prints the last line with its age' '^tool_actions\(tool-a\): ok \(develop 0123456.*\) \[0 min ago\]$' 1
age_last 25
expect_actions 'the age is counted in minutes' '\) \[25 min ago\]$' 1
age_last 181
expect_actions 'a last line older than the limit is not used: UNKNOWN with the load' '^tool_actions\(tool-a\): UNKNOWN \(not finished in 1s, load ' 1
rm -f "${T}/gh/slow"
gh_case '[]' "${MERGED_RED}" '[]'
forget_last
actions 20 > /dev/null
touch "${T}/gh/slow"
expect_actions 'a red last line is also printed with its age' '^tool_actions\(tool-a\): RED develop \(0123456: merged PR #5\) \[0 min ago\]$' 1
rm -f "${T}/gh/slow"
gh_case '[]' "${MERGED_GREEN}" '[]'
forget_last
actions 20 > /dev/null
touch "${T}/gh/fail"
expect_actions 'a failing gh is not hidden by the last line' '^tool_actions\(tool-a\): UNKNOWN \(.*HTTP 401' 
rm -f "${T}/gh/fail"
forget_last
# merge の後の全部の流し (= private の repo の記録): その repo の green か red の最後の行が赤なら RED merge-run、 緑なら今の行のまま
printf '%s\n' '{"ts":"2026-12-07T01:00:00Z","repo":"Org/tool-a","commit":"abcdef0123","result":"red","seconds":9,"prs_since_green":[3,4]}' \
    '{"ts":"2026-12-07T02:00:00Z","repo":"Org/other","commit":"999","result":"green","seconds":9,"prs_since_green":[8]}' > "${RECORDS}/merge-runs.jsonl"
expect_actions 'a red full run after the merge is RED merge-run with the PRs since green' '^tool_actions\(tool-a\): RED merge-run abcdef0 \(PRs #3,#4\)$'
printf '%s\n' '{"ts":"2026-12-07T02:30:00Z","repo":"Org/tool-a","commit":"1234567890","result":"unknown","reason":"same tree as abcdef0 already red","seconds":0,"prs_since_green":[3,4,6]}' >> "${RECORDS}/merge-runs.jsonl"
expect_actions 'a skipped merge of the same tree (unknown) does not hide the red before it' '^tool_actions\(tool-a\): RED merge-run abcdef0 \(PRs #3,#4\)$'
gh_case '[]' "${MERGED_RED}" '[{"number":7,"statusCheckRollup":[{"conclusion":"FAILURE"}]}]'
expect_actions 'the merge-run red is listed with the other reds' '^tool_actions\(tool-a\): RED develop \(0123456: merged PR #5\), RED merge-run abcdef0 \(PRs #3,#4\), RED PR #7$'
gh_case '[]' "${MERGED_GREEN}" '[]'
printf '%s\n' '{"ts":"2026-12-07T03:00:00Z","repo":"Org/tool-a","commit":"fedcba9876","result":"green","seconds":9,"prs_since_green":[5]}' >> "${RECORDS}/merge-runs.jsonl"
expect_actions 'a green latest full run clears the merge-run red' '^tool_actions\(tool-a\): ok \(develop 0123456'

# ci_speed: 14 日の窓の pr-land.jsonl の中央値と、 merge の後の全部の流しの赤 (= merge-runs.jsonl + push の run) の数
SPEED="${TOOLING}/startup/ci_speed.py"
ago() { python3 -c 'import sys; from datetime import datetime, timedelta, timezone; print((datetime.now(timezone.utc) - timedelta(days=float(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"; }
D1="$(ago 1)"; D2="$(ago 2)"; D3="$(ago 3)"; OLD="$(ago 30)"
printf '%s\n' "{\"ts\":\"${D3}\",\"repo\":\"Org/tool-a\",\"pr\":1,\"checks_wait_sec\":10,\"push_to_merge_sec\":100,\"merge_commit\":\"c1\"}" \
    "{\"ts\":\"${D2}\",\"repo\":\"Org/tool-a\",\"pr\":2,\"checks_wait_sec\":90,\"push_to_merge_sec\":null,\"merge_commit\":\"c2\"}" \
    "{\"ts\":\"${D1}\",\"repo\":\"Org/tool-a\",\"pr\":3,\"checks_wait_sec\":20,\"push_to_merge_sec\":300,\"merge_commit\":\"c3\"}" \
    "{\"ts\":\"${OLD}\",\"repo\":\"Org/tool-a\",\"pr\":0,\"checks_wait_sec\":999,\"push_to_merge_sec\":999,\"merge_commit\":\"c0\"}" \
    "{\"ts\":\"${D1}\",\"repo\":\"Org/other\",\"pr\":8,\"checks_wait_sec\":5,\"push_to_merge_sec\":5,\"merge_commit\":\"o1\"}" > "${RECORDS}/pr-land.jsonl"
printf '%s\n' "{\"ts\":\"${D3}\",\"repo\":\"Org/tool-a\",\"commit\":\"c1\",\"result\":\"red\",\"seconds\":9,\"prs_since_green\":[1]}" \
    "{\"ts\":\"${D2}\",\"repo\":\"Org/tool-a\",\"commit\":\"c1\",\"result\":\"red\",\"seconds\":9,\"prs_since_green\":[1]}" \
    "{\"ts\":\"${D1}\",\"repo\":\"Org/tool-a\",\"commit\":\"c2\",\"result\":\"green\",\"seconds\":9,\"prs_since_green\":[1,2]}" \
    "{\"ts\":\"${OLD}\",\"repo\":\"Org/tool-a\",\"commit\":\"c0\",\"result\":\"red\",\"seconds\":9,\"prs_since_green\":[0]}" > "${RECORDS}/merge-runs.jsonl"
# push の run (= 新しい順): s1 は最新が赤、 s2 は緑、 s3 は private で skip、 30 日前の赤は窓の外
printf '[{"headSha":"s1","workflowName":"CI","conclusion":"failure","createdAt":"%s"},{"headSha":"s1","workflowName":"CI","conclusion":"success","createdAt":"%s"},{"headSha":"s2","workflowName":"CI","conclusion":"success","createdAt":"%s"},{"headSha":"s3","workflowName":"CI","conclusion":"skipped","createdAt":"%s"},{"headSha":"s0","workflowName":"CI","conclusion":"failure","createdAt":"%s"}]' \
    "${D1}" "${D2}" "${D2}" "${D3}" "${OLD}" > "${T}/gh/runs.json"
speed() { FAKE_GH_DIR="${T}/gh" TOOL_ACTIONS_GH="bash ${FAKEGH}" DEPLOYED_CLONES_FILE="${T}/declared.txt" python3 "${SPEED}"; }
expect_speed() { local out; out="$(speed)"; if grep -qE -- "$2" <<< "${out}"; then ok; else bad "$1 (want: $2)" "${out}"; fi; }
expect_speed 'the speed line has the medians of 14 days and the misses of both kinds of full run' '^ci_speed\(tool-a\): checks median 20s \(14d, n=3\) / push-to-merge median 200s / misses 2$'
touch "${T}/gh/fail"
expect_speed 'a gh that fails leaves the misses unknown with the reason' '^ci_speed\(tool-a\): checks median 20s \(14d, n=3\) / push-to-merge median 200s / misses unknown \(.*HTTP 401'
rm -f "${T}/gh/fail"
grep -v '"Org/tool-a"' "${RECORDS}/pr-land.jsonl" > "${RECORDS}/pr-land.kept"; mv "${RECORDS}/pr-land.kept" "${RECORDS}/pr-land.jsonl"
expect_speed 'a repo with only full-run records shows no median' '^ci_speed\(tool-a\): checks median none \(14d, n=0\) / push-to-merge median none / misses 2$'
grep -v '"Org/tool-a"' "${RECORDS}/merge-runs.jsonl" > "${RECORDS}/merge-runs.kept"; mv "${RECORDS}/merge-runs.kept" "${RECORDS}/merge-runs.jsonl"
if [ -z "$(speed)" ]; then ok; else bad 'a repo with no record in 14 days prints no speed line' "$(speed)"; fi
rm -f "${RECORDS}"/*.jsonl

printf 'tool-b  %s/no-such-clone  develop\n' "${T}" > "${T}/declared.txt"
expect_actions 'a clone that is not a repo is UNKNOWN' '^tool_actions\(tool-b\): UNKNOWN'
rm -f "${T}/declared.txt"
if [ -z "$(actions)" ]; then ok; else bad 'no declaration prints nothing' "$(actions)"; fi
if grep -q 'direnv exec' "${ACTIONS}"; then ok; else bad 'gh runs through direnv exec on the tools folder' "$(grep -n GH_COMMAND "${ACTIONS}")"; fi

# 7. 承認待ちの設定 (= pending_approvals.py): 自分の .git を持つ階層のうち、 番人が名乗りの検査をかける種類の物だけが出る
PENDING="${TOOLING}/startup/pending_approvals.py"
# 番人の部品の作り物: .fake-kind があればその種類、 無ければ no-remote (= 番人の鍵は書かない。 鍵を書く命令は番人が hook を切る形と読んで止める)
export GUARD_DISPATCHER_COMMON="${T}/fake-dispatcher-common.sh"
cat > "${GUARD_DISPATCHER_COMMON}" <<'FAKE'
dispatcher::detect_repo_kind() {
    if [ -f .fake-kind ]; then cat .fake-kind; else echo no-remote; fi
}
FAKE
# shellcheck source=../lib/guard-place.sh
source "${TOOLING}/lib/guard-place.sh"
# startup-status.sh の step_pending_approvals と同じ 2 段 (= 自分の repo の階層 → shell が種類を訊く → 判定)
pending() {
    python3 "${PENDING}" --root "${AGENT}" --own-repos \
        | while IFS= read -r tier; do printf '%s\t%s\n' "$tier" "$(guard_repo_kind "${AGENT}/$tier")"; done \
        | python3 "${PENDING}" --root "${AGENT}"
}
out="$(pending)"
if [ "${out}" = "pending_approval: none" ]; then ok; else bad 'tiers inside the parent repo print none' "${out}"; fi
git -C "${AGENT}/tiers/P1" init -q                      # 自分の repo、 番人は no-remote と答える
git -C "${AGENT}/tiers/P1/tiers/S1" init -q       # 自分の repo、 番人は corpus と答える
printf 'corpus\n' > "${AGENT}/tiers/P1/tiers/S1/.fake-kind"
out="$(pending)"
if [ "${out}" = "pending_approval: guard.scope tiers/P1" ]; then ok; else bad 'only the tier the guard checks for names is named' "${out}"; fi
printf 'corpus\n' > "${AGENT}/tiers/P1/.fake-kind"      # 番人が置き場から corpus と決める (guard.scope 無し)
out="$(pending)"
if [ "${out}" = "pending_approval: none" ]; then ok; else bad 'a tier the guard judges corpus by its place is not named' "${out}"; fi
rm -f "${AGENT}/tiers/P1/.fake-kind"
out="$(GUARD_DISPATCHER_COMMON="${T}/no-such-common.sh" pending)"
if [ "${out}" = "pending_approval: none" ]; then ok; else bad 'a machine without the guard names nothing' "${out}"; fi
git -C "${AGENT}/tiers/O1" init -q                        # tiers/ の段が自分の repo を持つ
out="$(pending)"
want="$(printf 'pending_approval: guard.scope tiers/O1\npending_approval: guard.scope tiers/P1')"
if [ "${out}" = "${want}" ]; then ok; else bad 'a tier in tiers/ with its own repo is named too, before the ones in tiers/' "${out}"; fi
rm -rf "${AGENT}/tiers/O1/.git"
printf '%s\n' "$(pending)" > "${STEPS}.pending"
has_pending() { local out; out="$(AGENT_TIER="$2" AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${AGENT}" "${STEPS}.pending")"; if grep -qE -- "$3" <<< "${out}"; then ok; else bad "$1 (want: $3)" "${out}"; fi; }
has_pending 'the tier owns its pending_approval line' tiers/P1 '^pending_approval: guard.scope tiers/P1$'
has_pending 'normal gets the pending_approval of a tier as others' normal '^others: pending_approval 1 \(owner tiers/P1\)$'
has_pending 'another tier gets it as others too' tiers/P1/tiers/S1 '^others: pending_approval 1 \(owner tiers/P1\)$'
printf 'pending_approval: none\n' > "${STEPS}.pending"
has_pending 'none is shown as it is' normal '^pending_approval: none$'

# 8. 起動の検査の手は steps.sh が持ち、 3 本の入口 (起動・常駐・締め) が名指して流す。 行は route_by_owner.py を通る (= 起動と締めは入口が、 常駐は起動の組み立てが)
STARTUP_DIR="${TOOLING}/startup"
START="${STARTUP_DIR}/startup-status.sh"
STEPS_SH="${STARTUP_DIR}/steps.sh"
RESIDENT_SH="${STARTUP_DIR}/resident-checks.sh"
CLOSE_SH="${STARTUP_DIR}/close-checks.sh"
if grep -q 'tool_actions.py' "${STEPS_SH}" && grep -q 'pending_approvals.py' "${STEPS_SH}" && grep -q 'route_by_owner.py' "${START}" \
    && grep -q 'route_by_owner.py' "${CLOSE_SH}" && grep -q 'route_by_owner.py' "${STARTUP_DIR}/start_view.py"; then ok; else bad 'the steps call tool_actions.py and pending_approvals.py, and every line reaches route_by_owner.py' "$(grep -ln 'route_by_owner' "${STARTUP_DIR}"/*.sh "${STARTUP_DIR}"/start_view.py)"; fi
# 番人の部品を呼ぶのは shell の側だけ (= python の起動の道具が番人の部品の path を持つと、 境界を読んだタブで番人が止める)
leaks="$(grep -lE 'guard_places\.py|dispatcher-common\.sh' "${TOOLING}/startup/unchecked_repos.py" "${PENDING}" || true)"
if [ -z "${leaks}" ]; then ok; else bad 'the startup python tools do not call the guard parts' "${leaks}"; fi
if grep -q 'guard_repo_kind' "${STEPS_SH}" && grep -q 'guard_place audit-logs' "${STEPS_SH}"; then ok; else bad 'steps.sh asks the guard parts in shell' "$(grep -n 'pending_approvals\|unchecked_repos' "${STEPS_SH}")"; fi
# 手と入口の対応: 手は 1 つの入口だけが流し、 steps.sh の手は全部どれかの入口が流す
entry_steps() { sed -e ':a' -e '/\\$/N; s/\\\n//; ta' "$1" | grep -E '^[[:space:]]*run_steps ' | sed -E 's/^[[:space:]]*run_steps //'; }
for pair in "ci_speed ${RESIDENT_SH}" "template_lag ${RESIDENT_SH}" "tool_actions ${RESIDENT_SH}" "parent_hands ${CLOSE_SH}"; do
    set -- ${pair}
    if grep -q "^step_$1() {" "${STEPS_SH}" && grep -q "python3 .tooling/startup/$(case $1 in parent_hands) echo parent_hands_line ;; *) echo "$1" ;; esac).py" "${STEPS_SH}" \
        && entry_steps "$2" | tr ' ' '\n' | grep -qx "$1"; then ok; else bad "$(basename "$2") runs the $1 step" "$(entry_steps "$2")"; fi
done
defined="$(grep -oE '^step_[a-z_0-9]+\(\)' "${STEPS_SH}" | sed -E 's/^step_//; s/\(\)$//' | sort -u)"
aggregate_steps="$(grep '^AGGREGATE_STEPS' "${STARTUP_DIR}/aggregate_due.py" | grep -oE '"[a-z_]+"' | tr -d '"')"
run_by_entries="$({ entry_steps "${START}"; entry_steps "${RESIDENT_SH}"; entry_steps "${CLOSE_SH}"; printf '%s\n' "${aggregate_steps}"; } | tr ' ' '\n' | grep -v '^$\|^[$]' | sort)"
never_run="$(comm -23 <(printf '%s\n' "${defined}") <(printf '%s\n' "${run_by_entries}" | sort -u) | grep -vx 'client_capacity' || true)"
twice="$(printf '%s\n' "${run_by_entries}" | uniq -d)"
if [ -n "${defined}" ] && [ -z "${never_run}" ]; then ok; else bad 'every step of steps.sh is run by one of the 3 entries' "never run: ${never_run}"; fi
if [ -z "${twice}" ]; then ok; else bad 'no step is run by two entries' "run twice: ${twice}"; fi

# 9. merge_runs: merge の後の全部の流しが赤か流せなかった repo を、 merge を打った階層のタブにだけ出す。 道具の repo (= tool_actions の行が持つ) は出さない
MERGE_RUNS="${TOOLING}/startup/merge_runs.py"
MERGE_STEPS="${STEPS}.merge"
{
    # tool-a は deployed-clones.txt の道具 (= origin が Org/tool-a): 赤でも tool_actions の行が持つので、 ここには出ない
    echo '{"ts":"2026-12-07T00:00:00Z","repo":"Org/tool-a","commit":"aaaaaaa1111","result":"red","seconds":9,"prs_since_green":[1],"tier":"tiers/P1"}'
    # 客先の repo の赤: 打ったのは P1。 緑の後の赤で、 PR は前の緑の後の 2 本
    echo '{"ts":"2026-12-07T01:00:00Z","repo":"acme/cust","commit":"c0ffee00112233","result":"green","seconds":9,"prs_since_green":[1],"tier":"tiers/P1"}'
    echo '{"ts":"2026-12-07T02:00:00Z","repo":"acme/cust","commit":"abcdef0123456789","result":"red","seconds":9,"prs_since_green":[3,4],"tier":"tiers/P1"}'
    # 流せなかった最新の merge: 負荷の線の上のまま。 打ったのは S1
    echo '{"ts":"2026-12-07T01:00:00Z","repo":"acme/unk","commit":"11111111","result":"green","seconds":9,"prs_since_green":[],"tier":"tiers/P1/tiers/S1"}'
    echo '{"ts":"2026-12-07T02:00:00Z","repo":"acme/unk","commit":"2222222233","result":"unknown","reason":"the machine stayed over its load line for 7200s","seconds":0,"prs_since_green":[5],"tier":"tiers/P1/tiers/S1"}'
    # tier の欄の無い古い行の赤は normal が持つ
    echo '{"ts":"2026-12-07T01:00:00Z","repo":"acme/legacy","commit":"9999999abc","result":"red","seconds":9,"prs_since_green":[2]}'
    # 関所で流さなかった unknown は、 答えを持つ別の行が在るので問題にしない
    echo '{"ts":"2026-12-07T01:00:00Z","repo":"acme/skip","commit":"33333333","result":"green","seconds":9,"prs_since_green":[]}'
    echo '{"ts":"2026-12-07T02:00:00Z","repo":"acme/skip","commit":"44444444","result":"unknown","reason":"same tree as 3333333 already green","seconds":0,"prs_since_green":[]}'
    echo '{"ts":"2026-12-07T03:00:00Z","repo":"acme/skip","commit":"55555555","result":"unknown","reason":"superseded by the newer merge 6666666; its run covers this commit","seconds":0,"prs_since_green":[]}'
    # 赤の後の緑は赤を消す
    echo '{"ts":"2026-12-07T01:00:00Z","repo":"acme/fixed","commit":"77777777","result":"red","seconds":9,"prs_since_green":[1],"tier":"tiers/P1"}'
    echo '{"ts":"2026-12-07T02:00:00Z","repo":"acme/fixed","commit":"88888888","result":"green","seconds":9,"prs_since_green":[2],"tier":"tiers/P1"}'
} > "${RECORDS}/merge-runs.jsonl"
# merge の記録: cust は赤の流しの commit の merge の後に 1 本 (= S1 が打った) 、 newrepo は全部の試験が 1 度も無い
{
    echo '{"ts":"2026-12-07T01:55:00Z","repo":"acme/cust","pr":3,"merge_commit":"abcdef0123456789","tier":"tiers/P1"}'
    echo '{"ts":"2026-12-07T02:30:00Z","repo":"acme/cust","pr":5,"merge_commit":"cccccccc","tier":"tiers/P1/tiers/S1"}'
    echo '{"ts":"2026-12-07T03:00:00Z","repo":"acme/newrepo","pr":1,"merge_commit":"dddddddd","tier":"tiers/P1"}'
    echo '{"ts":"2026-12-07T04:00:00Z","repo":"acme/newrepo","pr":2,"merge_commit":"eeeeeeee","tier":"tiers/P1"}'
} > "${RECORDS}/pr-land.jsonl"
printf 'tool-a  %s/clones/tool-a  develop\n' "${T}" > "${T}/merge-declared.txt"
merge_entry() { DEPLOYED_CLONES_FILE="${T}/merge-declared.txt" python3 "${MERGE_RUNS}"; }
entry_out="$(merge_entry)"
printf '%s\n' "${entry_out}" > "${MERGE_STEPS}"
merge_has() { local out; out="$(AGENT_TIER="$2" AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${AGENT}" "${MERGE_STEPS}")"; if grep -qE -- "$3" <<< "${out}"; then ok; else bad "$1 (want: $3)" "${out}"; fi; }
merge_lacks() { local out; out="$(AGENT_TIER="$2" AREA_GUARD_HOOK="${HOOK}" python3 "${ROUTE}" --root "${AGENT}" "${MERGE_STEPS}")"; if grep -qE -- "$3" <<< "${out}"; then bad "$1 (must not match: $3)" "${out}"; else ok; fi; }
if grep -qE '^merge_runs\(acme/cust\): RED abcdef0 \(PRs #3,#4\) \[tier tiers/P1\]$' <<< "${entry_out}"; then ok; else bad 'a red last run is a RED line with the commit, the PRs and the tier' "${entry_out}"; fi
if grep -qE '^merge_runs\(acme/unk\): UNKNOWN 2222222 \(the machine stayed over its load line for 7200s\) \[tier tiers/P1/tiers/S1\]$' <<< "${entry_out}"; then ok; else bad 'a latest merge that could not be run is an UNKNOWN line with its reason' "${entry_out}"; fi
if grep -qE '^merge_runs\(acme/legacy\): RED 9999999 \(PRs #2\) \[tier normal\]$' <<< "${entry_out}"; then ok; else bad 'a record with no tier column is normal own' "${entry_out}"; fi
if grep -E 'tool-a|acme/skip|acme/fixed' <<< "${entry_out}" | grep -vqE ': last full run '; then bad 'a tool repo, a skipped gate and a fixed red give no problem line' "${entry_out}"; else ok; fi
if grep -q 'tool-a' <<< "${entry_out}"; then bad 'a tool repo gives no line of any kind' "${entry_out}"; else ok; fi
if grep -qE '^merge_runs\(acme/cust\): last full run red abcdef0 [0-9]+d ago, 1 merge\(s\) since \[tier tiers/P1/tiers/S1\]$' <<< "${entry_out}"; then ok; else bad 'the age line counts the merges after the last full run, owned by the tier of the last merge' "${entry_out}"; fi
if grep -qE '^merge_runs\(acme/newrepo\): last full run none, 2 merge\(s\) recorded \[tier tiers/P1\]$' <<< "${entry_out}"; then ok; else bad 'a repo with no full run says none and counts every merge, with no days' "${entry_out}"; fi
if grep -qE '^merge_runs\(acme/legacy\): last full run red 9999999 [0-9]+d ago, 0 merge\(s\) since \[tier normal\]$' <<< "${entry_out}"; then ok; else bad 'a run with no merge row is dated by its own start and has 0 merges since' "${entry_out}"; fi
if grep -q '^merge_runs: ok' <<< "${entry_out}"; then bad 'no ok line while a repo has a problem' "${entry_out}"; else ok; fi
merge_has 'the tier that struck the merge sees its RED line as it is' tiers/P1 '^merge_runs\(acme/cust\): RED abcdef0 \(PRs #3,#4\) \[tier tiers/P1\]$'
merge_lacks 'a tier that struck no merge of that repo is not shown its RED line' tiers/P1/tiers/S1 '^merge_runs\(acme/cust\): RED'
merge_has 'a tier is shown the line of its own merge that could not be run' tiers/P1/tiers/S1 '^merge_runs\(acme/unk\): UNKNOWN 2222222'
merge_has 'the tier above sees the others as counts of their owner' tiers/P1 '^others: merge_runs 3 \(owner tiers/P1/tiers/S1\)$'
merge_has 'the tier of the last merge sees the age line' tiers/P1/tiers/S1 '^merge_runs\(acme/cust\): last full run red'
merge_lacks 'a tier is not shown the age line of a repo whose last merge was another tier' tiers/P1 '^merge_runs\(acme/cust\): last full run'
merge_has 'a tier is shown the age line of a repo with no full run' tiers/P1 '^merge_runs\(acme/newrepo\): last full run none'
merge_has 'normal sees the record with no tier as its own' normal '^merge_runs\(acme/legacy\): RED'
merge_lacks 'normal is not shown the line of a tier' normal '^merge_runs\(acme/(cust|unk|newrepo)\)'
merge_has 'normal counts the tier rows as others' normal '^others: merge_runs 3 \(owner tiers/P1\)$'
merge_lacks 'the tier of a tool owner is shown no line of a repo it did not merge' "${CLIENT_TIER}" '^merge_runs\('
# 問題が 1 つも無ければ ok の 1 行だけ。 数えるのは道具の repo ではない repo
grep -vE 'Org/tool-a|acme/(cust|unk|legacy)' "${RECORDS}/merge-runs.jsonl" > "${RECORDS}/merge-runs.clean" && mv "${RECORDS}/merge-runs.clean" "${RECORDS}/merge-runs.jsonl"
: > "${RECORDS}/pr-land.jsonl"
entry_out="$(merge_entry)"
if [ "$(head -n 1 <<< "${entry_out}")" = 'merge_runs: ok (2 repo(s))' ]; then ok; else bad 'with no problem there is one ok line counting the repos' "${entry_out}"; fi
if [ "$(grep -c '^merge_runs(.*): last full run ' <<< "${entry_out}")" -eq 2 ]; then ok; else bad 'the age lines follow the ok line, one per repo' "${entry_out}"; fi
printf '%s\n' "${entry_out}" > "${MERGE_STEPS}"
merge_has 'the ok line is shown to every tab' tiers/P1/tiers/S1 '^merge_runs: ok \(2 repo\(s\)\)$'
: > "${RECORDS}/merge-runs.jsonl"
if [ -z "$(merge_entry)" ]; then ok; else bad 'no record gives no line' "$(merge_entry)"; fi
# 経った日数は、 区切りの時刻と今の差を日で切り捨てる (= 今を渡して確かめる)
age_days="$(python3 - "${TOOLING}/startup" <<'PY'
import sys
from datetime import datetime, timezone
sys.path.insert(0, sys.argv[1])
from merge_runs import age_line
now = datetime(2026, 12, 19, 5, 0, tzinfo=timezone.utc)
lands = [{"ts": "2026-12-10T04:00:00Z", "merge_commit": "aaaaaaa1", "tier": "t"}, {"ts": "2026-12-15T01:00:00Z", "merge_commit": "bbbbbbb2", "tier": "t"}]
print(age_line("o/r", lands, [{"result": "green", "commit": "aaaaaaa1", "ts": "2026-12-10T04:30:00Z", "seconds": 60}], now))
print(age_line("o/r", lands, [{"result": "unknown", "commit": "aaaaaaa1", "ts": "2026-12-10T04:30:00Z", "seconds": 60}], now))
PY
)"
if [ "${age_days}" = $'merge_runs(o/r): last full run green aaaaaaa 9d ago, 1 merge(s) since [tier t]\nmerge_runs(o/r): last full run none, 2 merge(s) recorded [tier t]' ]; then ok; else bad 'the age line counts whole days from the merge of the last judged run, and an unknown run is not a full run' "${age_days}"; fi

# 手の出力の file は、 入口が全部を振り分けか末尾の表示に渡す (= 手を足して渡し忘れると、 その行が画面に出ない)
if grep -q '"${STEP_FILES\[@\]}"' "${CLOSE_SH}" && grep -q '"${STEP_FILES\[@\]}"' "${START}" && grep -q '"${FIRST_FILES\[@\]}"' "${START}" \
    && grep -q 'cat "${STEP_FILES\[@\]}"' "${RESIDENT_SH}"; then ok; else bad 'every entry hands the output files of all its steps on' "$(grep -n 'STEP_FILES\|FIRST_FILES' "${START}" "${CLOSE_SH}" "${RESIDENT_SH}")"; fi

printf 'startup-owners: %d passed, %d failed\n' "${pass}" "${fail}"
[ "${fail}" -eq 0 ]
