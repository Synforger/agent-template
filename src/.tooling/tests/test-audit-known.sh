#!/bin/bash
# .tooling/startup/audit-known.sh (= 判定は audit_findings.py) の test。 作り物の監査の記録と番人の身代わりで、
# 新しい漏れがその repo の境界を読めるタブにだけ出る事、係のタブ (印の file を置いた階層) が読む境界はほかのタブに
# 出ない事、境界の外の repo は normal のタブだけに出る事、番人に訊けない時は全部が出る事、終わりの行の無い記録を
# clean と読まない事、境界の無い記録を判定しない事、回の後に受け入れた repo を新しい漏れから外す事、
# 番人の流し直しの記録が clean と言う repo を新しい漏れから外す事 (= 名指す回・終わりの行・新旧を守る事)、
# clean / STALE / NO RUN を確かめる。
#
#   bash .tooling/tests/test-audit-known.sh
set -uo pipefail

KNOWN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/startup/audit-known.sh"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

AUDIT_DIR="${T}/audit"
export AUDIT_LOG_DIR="${AUDIT_DIR}"
KNOWN_DIR="${T}/known"
export AUDIT_KNOWN_DIR="${KNOWN_DIR}"
mkdir -p "${AUDIT_DIR}" "${KNOWN_DIR}"

# 番人の身代わり: `reach` に FAKE_REACH (空白区切り) の名前を 1 行ずつ返す。FAKE_REACH_RC で失敗させる。
# GUARD_WORK_FOLDER に .fake-reach が在れば、その folder の階層のタブとしてその中身を返す (.fake-fail が在れば失敗)
HOOK="${T}/area-guard.py"
cat > "${HOOK}" <<'PY'
import os, sys
from pathlib import Path
if sys.argv[1:] != ["reach"]:
    sys.exit(2)
folder = Path(os.environ.get("GUARD_WORK_FOLDER", "/nonexistent"))
if (folder / ".fake-fail").exists():
    sys.exit(2)
if (folder / ".fake-reach").exists():
    print((folder / ".fake-reach").read_text())
    sys.exit(0)
for name in os.environ.get("FAKE_REACH", "").split():
    print(name)
sys.exit(int(os.environ.get("FAKE_REACH_RC", "0")))
PY
# 作り物のエージェントの folder (手元のエージェントの印を読まない)。TIER と CHILD でタブの階層と子かを決める
AGENT="${T}/agent"
mkdir -p "${AGENT}"
TIER=normal
CHILD=

ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); printf 'FAIL: %s\n  got: %s\n' "$1" "${2//$'\n'/ | }"; }

# status <reach> : 起動の行。 reach が "none" なら番人が居ない
status() {
    if [ "$1" = none ]; then AREA_GUARD_HOOK="${T}/no-guard.py" AGENT_ROOT="${AGENT}" AGENT_TIER="${TIER}" AGENT_CHILD="${CHILD}" bash "${KNOWN}" status
    else AREA_GUARD_HOOK="${HOOK}" FAKE_REACH="$1" AGENT_ROOT="${AGENT}" AGENT_TIER="${TIER}" AGENT_CHILD="${CHILD}" GUARD_WORK_FOLDER="${T}/tab" bash "${KNOWN}" status; fi
}
# <説明> <reach> <期待する行の正規表現> / expect_not は出てはいけない行
expect() { local out; out="$(status "$2")"; if grep -qE -- "$3" <<< "${out}"; then ok; else bad "$1 (want: $3)" "${out}"; fi; }
expect_not() { local out; out="$(status "$2")"; if grep -qE -- "$3" <<< "${out}"; then bad "$1 (must not match: $3)" "${out}"; else ok; fi; }
expect_rc() { if [ "$2" -eq "$3" ]; then ok; else bad "$1 (want rc $3)" "rc=$2"; fi; }

# --- 作り物の記録を組む (= 本物の記録と同じ区切り) ---
clean_block() { # <repo> <境界>
    printf '\n--- %s (full, area %s) ---\n\n=== source 1/11: tracked files (= anon-scan.sh) ===\nok:   tracked files: clean\n--- %s: clean ---\n' "$1" "$2" "$1"
}
area_block() { # <repo> <境界> <fail 行>...
    local repo="$1" area="$2"; shift 2
    printf '\n--- %s (full, known findings accepted, area %s) ---\n' "${repo}" "${area}"
    printf '%s\n' "$@"
    printf 'fail: deep audit: 1 leak(s) in total\n--- %s: FINDINGS ---\n' "${repo}"
}
# mklog <日付> <done の数> <塊を書く関数を呼ぶ command...> : weekly-audit-<日付>.log
mklog() {
    local day="$1" count="$2"; shift 2
    { printf '=== weekly anon audit: %s (00:00:01) ===\n' "${day}"; "$@"; printf '\n=== done: %s repo(s) with findings ===\n' "${count}"; } > "${AUDIT_DIR}/weekly-audit-${day}.log"
}
# age_log <日付> <何日前> : 記録の更新時刻を決める (= 呼ぶ順に 1 分ずつ新しくし、 同じ日でも新旧が決まる)
seq=0
# stamp <何日前> <何分後> : touch -t の時刻 (= BSD の date の -v、 無ければ GNU の date の -d)
stamp() { date -v-"$1"d -v+"$2"M +%Y%m%d%H%M 2>/dev/null || date -d "$1 days ago $2 minutes" +%Y%m%d%H%M; }
age_log() { seq=$((seq + 1)); touch -t "$(stamp "$2" "${seq}")" "${AUDIT_DIR}/weekly-audit-$1.log"; }

body_areas() {
    clean_block /work/area-a/repo-clean client-x
    area_block /work/area-a/repo-x client-x 'fail: commit messages: 1 hit(s) = wordone'
    area_block /work/area-b/repo-y client-y 'fail: GitHub PR/Issue text: 2 hit(s) = wordtwo' 'fail: GitHub runs: UNREACHABLE (= counted as a finding, never clean)'
    area_block /work/own/repo-public - 'fail: git history blob: 1 hit(s) = wordthree'
}

# 1. 新しい漏れは、 その repo の境界を読めるタブにだけ出る
mklog 2026-03-08 3 body_areas
age_log 2026-03-08 1
expect 'a tab that reads no area gets the repos outside every area' '' '^weekly_audit: NEW in 1 repo\(s\).*2 other repo\(s\) with findings that other tabs read out'
expect 'the repo outside every area is named' '' 'new: /work/own/repo-public -> git history blob: wordthree$'
expect_not 'a tab that reads no area is not told an area repo' '' 'repo-x|repo-y'
expect 'a tab of one area gets its repo' client-x 'new: /work/area-a/repo-x -> commit messages: wordone$'
expect_not 'a tab of one area is not told the other areas' client-x 'repo-y|repo-public'
expect 'a tab that reads two areas gets both' 'client-x client-y' '^weekly_audit: NEW in 2 repo\(s\)'
expect 'every place of a repo is named' client-y 'new: /work/area-b/repo-y -> GitHub PR/Issue text: wordtwo; GitHub runs: \*$'
expect 'a tab whose areas have nothing is told it is for other tabs' client-z '^weekly_audit: nothing for this tab \(3 repo\(s\)'
expect_not 'a clean repo is never named' '' 'repo-clean'

# 2. 番人に訊けない時は全部を出す
expect 'with no guard every repo is shown' none '^weekly_audit: NEW in 3 repo\(s\).*areas unknown'
out="$(AREA_GUARD_HOOK="${HOOK}" FAKE_REACH_RC=2 AGENT_ROOT="${AGENT}" bash "${KNOWN}" status)"
grep -qE '^weekly_audit: NEW in 3 repo\(s\).*areas unknown' <<< "${out}" && ok || bad 'a guard without reach shows every repo' "${out}"

# 2b. 係のタブが読む境界は、ほかのタブに出さない。境界の外の repo は normal だけ。子は係にならない
READER="${AGENT}/tiers/co/tiers/hub"
mkdir -p "${READER}" "${AGENT}/tiers/co/tiers/sdk" "${AGENT}/tiers/AP"
for tier in tiers/co tiers/co/tiers/hub tiers/co/tiers/sdk tiers/AP; do
    echo '# tier' > "${AGENT}/${tier}/_README.md"
done
touch "${READER}/.weekly-audit-reader"
printf 'client-x\n' > "${READER}/.fake-reach"
TIER=tiers/co/tiers/hub
expect 'the reader tab reads out its area' client-x 'new: /work/area-a/repo-x -> commit messages: wordone$'
TIER=tiers/co/tiers/sdk
expect 'another tab still gets an area the reader does not read' 'client-x client-y' '^weekly_audit: NEW in 1 repo\(s\)'
expect 'another tab is told the area the reader does not read' 'client-x client-y' 'new: /work/area-b/repo-y'
expect_not 'another tab is not told the area the reader reads' 'client-x client-y' 'repo-x'
expect 'a tab of only the reader area is told it is for other tabs' client-x '^weekly_audit: nothing for this tab \(3 repo\(s\)'
TIER=tiers/AP
expect 'a tier tab that reads no area leaves the outside repos to normal' '' '^weekly_audit: nothing for this tab'
expect_not 'a tier tab that reads no area is not told the outside repo' '' 'repo-public'
TIER=normal
expect 'normal still reads out the outside repos' '' 'new: /work/own/repo-public'
TIER=tiers/co/tiers/hub
CHILD=1
expect 'a child of the reader tab reads nothing out' client-x '^weekly_audit: nothing for this tab'
CHILD=
TIER=tiers/co/tiers/sdk
touch "${READER}/.fake-fail"
expect 'when the reader cannot be asked, its area is shown to every tab of it' client-x 'new: /work/area-a/repo-x'
rm -f "${READER}/.fake-fail" "${READER}/.weekly-audit-reader"
# 係のタブがサブプロの下の 3 段目に居ても、 同じに読み上げて、 ほかのタブには出さない
DEEPER="${READER}/tiers/deeper"
mkdir -p "${DEEPER}"
echo '# tier' > "${DEEPER}/_README.md"
touch "${DEEPER}/.weekly-audit-reader"
printf 'client-x\n' > "${DEEPER}/.fake-reach"
TIER=tiers/co/tiers/hub/tiers/deeper
expect 'a reader tab at a third level reads out its area' client-x 'new: /work/area-a/repo-x -> commit messages: wordone$'
TIER=tiers/co/tiers/sdk
expect_not 'another tab is not told the area a third-level reader reads' 'client-x client-y' 'repo-x'
rm -f "${DEEPER}/.weekly-audit-reader"
TIER=normal

# 3. 読み解けない記録は黙らせない
body_unparsed() { printf '\n--- /work/area-a/repo-x (full, area client-x) ---\nsomething the reader has never seen\n--- /work/area-a/repo-x: FINDINGS ---\n'; }
mklog 2026-03-15 1 body_unparsed
age_log 2026-03-15 1
expect 'a findings block without a readable line is named as unknown' client-x 'new: /work/area-a/repo-x -> \?: \*$'
body_miscount() { area_block /work/area-a/repo-x client-x 'fail: commit messages: 1 hit(s) = wordone'; }
mklog 2026-03-22 2 body_miscount
age_log 2026-03-22 1
expect 'a repo count that does not match is shown as not parsed' client-z '^weekly_audit: NEW in 2 repo\(s\).*log not parsed'

# 4. 終わりの行の無い記録 (= 走っている最中・途中で止まった) は clean と読まず、 一つ前の終わった記録で判定する
rm -f "${AUDIT_DIR}"/weekly-audit-*.log
mklog 2026-04-05 3 body_areas
age_log 2026-04-05 3
{ printf '=== weekly anon audit: 2026-04-08 (00:00:01) ===\n'; clean_block /work/area-a/repo-clean client-x; } > "${AUDIT_DIR}/weekly-audit-2026-04-08.log"
age_log 2026-04-08 0
expect 'a log without its end line is named' '' '^weekly_audit: INCOMPLETE \(weekly-audit-2026-04-08.log has no end line'
expect_not 'a log without its end line is not read as clean' '' 'clean'
expect 'the last finished log still decides' client-x '^weekly_audit: NEW in 1 repo\(s\) \(weekly-audit-2026-04-05.log'
rm -f "${AUDIT_DIR}/weekly-audit-2026-04-05.log"
expect 'with no finished log it is NO RUN' '' '^weekly_audit: NO RUN \(no finished log'

# 5. 見出しに境界の無い記録 (= 古い番人が書いた) は判定せず、 番人の配備を言う
body_old() { printf '\n--- /work/area-a/repo-x (full) ---\nfail: commit messages: 1 hit(s) = wordone\n--- /work/area-a/repo-x: FINDINGS ---\n'; }
rm -f "${AUDIT_DIR}"/weekly-audit-*.log
mklog 2026-04-12 1 body_old
age_log 2026-04-12 1
expect 'a log without areas is not judged' client-x '^weekly_audit: OLD LOG \(weekly-audit-2026-04-12.log.*guard-update.sh'
expect_not 'a log without areas names no finding' '' 'new:|repo-x'

# 6. clean / STALE / NO RUN
body_clean() { clean_block /work/area-a/repo-clean client-x; }
rm -f "${AUDIT_DIR}"/weekly-audit-*.log
mklog 2026-05-03 0 body_clean
age_log 2026-05-03 1
expect 'clean' '' '^weekly_audit: clean \(weekly-audit-2026-05-03.log, [0-9]+d ago\)'
expect 'clean reaches an area tab too' client-x '^weekly_audit: clean'
age_log 2026-05-03 10
expect 'older than 7 days is STALE' client-x '^weekly_audit: STALE \(last run [0-9]+d ago'
rm -f "${AUDIT_DIR}"/weekly-audit-*.log
expect 'no log is NO RUN' '' '^weekly_audit: NO RUN \(no log'

# 6b. 回の後に受け入れた repo は、 次の回まで FINDINGS に残っても新しい漏れから外し、 最初に言う物にしない
# known <file> <repo> <受け入れた時刻> : 番人の `weekly-audit.sh --accept` が書く形の受け入れの記録
known() { printf '# findings accepted as known by anon-audit-deep.sh (%s)\nsince %s\ntip 0000000\n' "$2" "$3" > "${KNOWN_DIR}/$1.known"; }
rm -f "${AUDIT_DIR}"/weekly-audit-*.log
mklog 2026-05-10 3 body_areas
age_log 2026-05-10 1
known repo-public /work/own/repo-public 2099-01-01T00:00:00Z
expect 'a repo accepted after the run is not said first' '' '^weekly_audit: accepted after the run in 1 repo\(s\).*nothing to say first'
expect 'the accepted repo is named with its time' '' '^  accepted: /work/own/repo-public \(since 2099-01-01T00:00:00Z\)$'
expect_not 'the accepted repo is not new' '' 'NEW in|new: /work/own/repo-public'
known repo-x /work/area-a/repo-x 2099-01-01T00:00:00Z
expect 'a tab with one new and one accepted repo says only the new one first' 'client-x client-y' '^weekly_audit: NEW in 1 repo\(s\)'
expect 'the new one is still named' 'client-x client-y' 'new: /work/area-b/repo-y'
expect 'the accepted one follows' 'client-x client-y' '^  accepted: /work/area-a/repo-x'
known repo-x /work/area-a/repo-x 2000-01-01T00:00:00Z
expect 'a repo accepted before the run is still new' client-x 'new: /work/area-a/repo-x'
printf 'not a known file\n' > "${KNOWN_DIR}/broken.known"
expect 'an unreadable known file accepts nothing' client-x 'new: /work/area-a/repo-x'
rm -f "${KNOWN_DIR}"/*.known

# 6c. 番人の流し直し (`recheck-*.log`) が clean と言う repo は、 新しい漏れから外して `rechecked:` の行に出す
# mkrecheck <file の時刻> <名指す週次の記録> <1 行目の時刻> <done の数 | none> <行>... : 流し直しの記録 (= 本物と同じ書式)
mkrecheck() {
    local file="$1" named="$2" at="$3" count="$4"; shift 4
    { printf 'recheck of %s at %s\n' "${named}" "${at}"; [ "$#" -eq 0 ] || printf '%s\n' "$@"
      [ "${count}" = none ] || printf '=== done: %s repo(s) with findings ===\n' "${count}"; } > "${AUDIT_DIR}/recheck-${file}.log"
}
public_clean='--- /work/own/repo-public (full, area -) ---
ok:   tracked files: clean
--- /work/own/repo-public: clean ---'
public_findings='--- /work/own/repo-public (full, area -) ---
fail: git history blob: 1 hit(s) = wordthree
--- /work/own/repo-public: FINDINGS ---'
rm -f "${AUDIT_DIR}"/weekly-audit-*.log "${AUDIT_DIR}"/recheck-*.log
mklog 2026-05-10 3 body_areas
age_log 2026-05-10 1
mkrecheck 2026-05-11T01-00-00Z weekly-audit-2026-05-10.log 2026-05-11T01:00:00Z 0 "${public_clean}"
expect 'a clean recheck takes the repo off the new ones' '' '^weekly_audit: rechecked clean after the run in 1 repo\(s\).*nothing to say first'
expect 'the rechecked repo is named with the time of the recheck' '' '^  rechecked: /work/own/repo-public \(at 2026-05-11T01:00:00Z\)$'
expect_not 'the rechecked repo is not new' '' 'NEW in|new: /work/own/repo-public'
expect 'a tab with one rechecked and one new repo says only the new one first' 'client-x client-y' '^weekly_audit: NEW in 2 repo\(s\)'
mkrecheck 2026-05-11T01-00-00Z weekly-audit-2026-05-10.log 2026-05-11T01:00:00Z 1 "${public_findings}"
expect 'a recheck that still finds is not a clean recheck' '' 'new: /work/own/repo-public -> git history blob: wordthree$'
expect_not 'a recheck that still finds names no rechecked repo' '' 'rechecked'
mkrecheck 2026-05-11T01-00-00Z weekly-audit-2026-05-10.log 2026-05-11T01:00:00Z 0 'left out: /work/own/repo-public (not audited now)'
expect 'a repo the recheck left out stays new' '' 'new: /work/own/repo-public'
# 回より古い記録を名指す流し直しは効かない (= 新しい回が出たら古い流し直しは外れる)
mklog 2026-05-03 3 body_areas
age_log 2026-05-03 8
mkrecheck 2026-05-04T01-00-00Z weekly-audit-2026-05-03.log 2026-05-04T01:00:00Z 0 "${public_clean}"
expect 'a recheck of an older run does not count' '' 'new: /work/own/repo-public'
expect_not 'a recheck of an older run names no rechecked repo' '' 'rechecked'
rm -f "${AUDIT_DIR}/weekly-audit-2026-05-03.log"
# 終わりの行の無い流し直し (= 走っている最中か止まった物) は効かない
mkrecheck 2026-05-11T01-00-00Z weekly-audit-2026-05-10.log 2026-05-11T01:00:00Z none "${public_clean}"
expect 'a recheck without its end line does not count' '' 'new: /work/own/repo-public'
expect_not 'a recheck without its end line names no rechecked repo' '' 'rechecked'
printf 'recheck of weekly-audit-2026-05-10.log at yesterday\n%s\n=== done: 0 repo(s) with findings ===\n' "${public_clean}" > "${AUDIT_DIR}/recheck-2026-05-11T01-00-00Z.log"
expect 'a recheck whose time cannot be read does not count' '' 'new: /work/own/repo-public'
# 同じ repo の流し直しが 2 本なら 1 行目の時刻が新しい方が効く (= file の名前や作った順ではない)
rm -f "${AUDIT_DIR}"/recheck-*.log
mkrecheck first-by-name weekly-audit-2026-05-10.log 2026-05-11T01:00:00Z 1 "${public_findings}"
mkrecheck last-by-name weekly-audit-2026-05-10.log 2026-05-12T01:00:00Z 0 "${public_clean}"
expect 'the newer recheck wins when it is clean' '' '^  rechecked: /work/own/repo-public \(at 2026-05-12T01:00:00Z\)$'
mkrecheck last-by-name weekly-audit-2026-05-10.log 2026-05-10T23:00:00Z 0 "${public_clean}"
expect 'the newer recheck wins when it still finds' '' 'new: /work/own/repo-public'
expect_not 'the older clean recheck is overridden' '' 'rechecked'
# 受け入れと流し直しの両方に当たる repo は受け入れの行に出す (= 操作者の決めが先)
rm -f "${AUDIT_DIR}"/recheck-*.log
mkrecheck 2026-05-11T01-00-00Z weekly-audit-2026-05-10.log 2026-05-11T01:00:00Z 0 "${public_clean}"
known repo-public /work/own/repo-public 2099-01-01T00:00:00Z
expect 'a repo both accepted and rechecked is told as accepted' '' '^weekly_audit: accepted after the run in 1 repo\(s\)'
expect 'the accepted line names the repo' '' '^  accepted: /work/own/repo-public \(since 2099-01-01T00:00:00Z\)$'
expect_not 'the accepted repo is not also told as rechecked' '' 'rechecked:'
rm -f "${KNOWN_DIR}"/*.known "${AUDIT_DIR}"/recheck-*.log

# 7. 使い方の誤りは 2 で止まる (= 台帳の口は退役した)
bash "${KNOWN}" adopt "${T}/x.log" > /dev/null 2>&1; expect_rc 'the retired adopt is an unknown command' $? 2
bash "${KNOWN}" > /dev/null 2>&1; expect_rc 'no command fails' $? 2

# 8. 起動の検査はこの script の status を呼ぶ
START="$(cd "$(dirname "${KNOWN}")" && pwd)/startup-status.sh"
if grep -q 'audit-known.sh status' "${START}"; then ok; else bad 'startup-status.sh calls audit-known.sh status' "$(grep -n 'weekly_audit' "${START}" | head -3)"; fi

printf 'audit-known: %d passed, %d failed\n' "${pass}" "${fail}"
[ "${fail}" -eq 0 ]
