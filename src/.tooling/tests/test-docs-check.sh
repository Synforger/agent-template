#!/bin/bash
# Tests docs-check/docs-check.sh and the checks it calls (journal-integrity, check-rule-references, check-rule-hits,
# check-vision-shape, check-positive-form, check-equals-asides, check-bare-files, check-unit-body) with lib/tier_paths.py and
# lib/skill_files.py (an md split out of a skill next to its SKILL.md holds rules too). A throwaway agent with three
# levels of tiers is green first; then one breakage per check is put into it, most of them at the deepest level, and
# each has to be named while the whole run exits 1. Last, the shared sample tree (tests/helpers/sample_tree.py: some of
# its tiers ignored by git) gets one breakage per check, and each is named.
#
#   bash .tooling/tests/test-docs-check.sh   (called by the template's `task ci`)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
has() { grep -qF -- "$1" "${T}/out"; }
has_line() { grep -F -- "$1" "${T}/out" | grep -qF -- "$2"; }
lacks() { ! grep -qF -- "$1" "${T}/out"; }

export GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "${GIT_CONFIG_GLOBAL}"

R="${T}/agent"
P="tiers/p"
S="${P}/tiers/s"
D="${S}/tiers/d"

doc() { # <path> <body lines...>
    local path="${R}/$1"
    shift
    mkdir -p "$(dirname "${path}")"
    { printf -- '---\ntitle: sample\ndescription: sample\n---\n\n'; printf '%s\n' "$@"; } > "${path}"
}
vision() { doc "$1" '# now' '' '## 今どこ' '' 'one paragraph' '' '## 到達点' '' 'one paragraph'; }
journal() { # <path> <session> <date> [mode]
    mkdir -p "$(dirname "${R}/$1")"
    { printf -- '---\ntitle: j\ndescription: j\nsession: %s\ndate: %s\n' "$2" "$3"
      [ -n "${4:-}" ] && printf 'mode: %s\n' "$4"
      printf -- '---\n'; } > "${R}/$1"
}

# --- the throwaway agent -------------------------------------------------------------------------
mkdir -p "${R}"
cp -R "${SRC}" "${R}/.tooling"
# the declarations and local excludes of the tree under test do not describe this agent: it declares its own
rm -rf "${R}/.tooling/tests"
rm -f "${R}/.tooling/layout.base.txt" "${R}/.tooling/contracts.base.txt" "${R}/.tooling/docs-check/local-excludes.txt"
# an agent's own start-up steps sit one folder further down (startup/local.d), and are tools too
(cd "${R}/.tooling" && { find . -maxdepth 2 \( -name '*.sh' -o -name '*.py' \) ! -path './[_.]*/*'
                         find . -path './*/local.d/*' \( -name '*.sh' -o -name '*.py' \); } \
    | sed 's#^\./##; s#$# | - a stand-in tool | stand-in#') > "${R}/.tooling/contracts.txt"
cat > "${R}/.tooling/layout.txt" <<'TXT'
. : .tooling/** tiers/ rules/** ?journal/** vision.md ?.claude/**
tiers : */
tiers/* : _README.md rules/** journal/** plans/** vision.md ?.claude/** tiers/
tiers/**/tiers : */
tiers/**/tiers/* : _README.md rules/** journal/** plans/** vision.md ?.claude/** ?tiers/
TXT
doc rules/always.md '# rules'
vision vision.md
for tier in "${P}" "${S}" "${D}"; do
    doc "${tier}/_README.md" '# tier'
    doc "${tier}/rules/always.md" '# rules'
    vision "${tier}/vision.md"
    mkdir -p "${R}/${tier}/journal" "${R}/${tier}/plans"
done
# tables of units that pass: one with the columns 体・終わり・待つ and correct waits (also a total row), one with the
# columns bold and with a trailing (…), one in _archive without them, one inside a code block without them
doc "${P}/plans/units.md" '# plan' '' '| 単位 | 中身 | 体 | 終わり | 待つ |' '|---|---|---|---|---|' \
    '| U1 | x | 子 (Sonnet・1) | 要る | — |' '| U2 | y | 子 (Sonnet・1) | 後から載る | U1 (中身: 選んだ試験の出力の形) |' \
    '| U3 | z | 頭 (決め) | 要る | U1 (中身: 型・置き場) |' \
    '| U4 | w | 子 (Sonnet・1) | 後から載る | U2 (中身: 出力・形)・U3 (中身：置き場) |' '| 計 | | | | |' '' \
    '| **作業単位** | `体` (model・同時の数) | **終わり** (条件) | `待つ` |' '|:--|:--:|--|--|' \
    '| U2 | 頭 (決め) | 要る (理由) | — |'
doc "${P}/plans/_archive/old.md" '# plan' '' '| 作業単位 | 中身 |' '|---|---|' '| U1 | x |'
doc "${P}/plans/example.md" '# plan' '' '```' '| 単位 | 中身 |' '|---|---|' '```'
git -C "${R}" init -q
git -C "${R}" add -A > /dev/null 2>&1
# a worktree another tab cut inside the agent: its `.git` is a file, and what it holds would fail here (a doc without
# frontmatter, a journal whose number and mode are wrong) but is not this agent's
W=".claude/_wt/w"
mkdir -p "${R}/${W}/rules"
printf 'gitdir: /elsewhere/.git/worktrees/w\n' > "${R}/${W}/.git"
printf '# no frontmatter\n' > "${R}/${W}/rules/stray.md"
journal "${W}/journal/2026-01-02/session-07.md" 8 2026-01-09 p

docs_check() {
    (cd "${R}" && bash .tooling/docs-check/docs-check.sh 2>&1) | sed $'s/\033\\[[0-9;]*m//g' > "${T}/out"
    return "${PIPESTATUS[0]}"
}

docs_check
check "a sound agent exits 0" [ $? -eq 0 ]
check "a sound agent has no FAIL" grep -qxF "FAIL: 0" "${T}/out"
check "no line names a failure" lacks "  FAIL: "
check "a doc inside a nested worktree is not named" lacks "${W}/rules/stray.md"
check "a journal inside a nested worktree is not named" lacks "${W}/journal/"
for step in $(seq 1 20); do
    check "step ${step} of 20 runs" has "[${step}/20]"
done

# --- one breakage alone turns the run red --------------------------------------------------------
vision "${D}/vision.md"
rm -rf "${R:?}/${D}/plans"
docs_check
check "one FAIL alone exits 1" [ $? -eq 1 ]
check "one FAIL is counted" grep -qxF "FAIL: 1" "${T}/out"
check "a missing folder of the third level is named" has "${D}/: hierarchy interface missing dir → plans"
mkdir -p "${R}/${D}/plans"

# --- one breakage per check ----------------------------------------------------------------------
rm "${R}/${D}/vision.md"
# the layout declaration: a stray file at the root fails, a stray file deep in a tier warns
printf 'x\n' > "${R}/stray.txt"
printf 'x\n' > "${R}/${D}/stray.txt"
# journal integrity
journal "${P}/journal/2026-01-02/session-03.md" 4 2026-01-09 normal
journal journal/2026-01-02/session-01.md 1 2026-01-02 p
journal "${S}/journal/2026-01-02/session-01.md" 1 2026-01-02
# rule references (the second one exists; the third lies under a folder git ignores, which only one checkout has)
git init -q "${R}" && printf '_scratch/\n' >> "${R}/.git/info/exclude"
doc "${D}/rules/always.md" '# rules' '' '- read `rules/no-such-file.md` and `rules/always.md` and `tiers/p/_scratch/ses_x/sim/`'
# rule hits: recording starts with session-02, so session-01 is old and session-03 is a gap
journal "${D}/journal/2026-01-02/session-02.md" 2 2026-01-02
journal "${D}/journal/2026-01-02/session-03.md" 3 2026-01-02
journal "${D}/journal/2026-01-01/session-01.md" 1 2026-01-01
echo '{"fired":[]}' > "${R}/${D}/journal/2026-01-02/session-02-rule-hits.jsonl"
# the close writes the operator's routes from 2026-01-04 on (in another tier), and from then no record is owed
journal journal/2026-01-04/session-01.md 1 2026-01-04
echo '1 done' > "${R}/journal/2026-01-04/session-01-operator-routes.txt"
journal "${D}/journal/2026-01-05/session-01.md" 1 2026-01-05
# bare files: 9 loose notes in the plans of the deepest tier are over the limit of 8, 8 in the second tier are not
# (a file starting with _ and a file inside a folder are not counted)
for n in 1 2 3 4 5 6 7 8 9; do doc "${D}/plans/note-${n}.md" '# note'; done
for n in 1 2 3 4 5 6 7 8; do doc "${S}/plans/note-${n}.md" '# note'; done
doc "${S}/plans/_held-back.md" '# note'
doc "${S}/plans/theme/inside.md" '# note'
# unit tables without the body column: plain in a folder of the deepest tier, and with a bold header in the second
doc "${D}/plans/theme/units.md" '# plan' '' '| 作業単位 | 中身 |' '|---|---|' '| U1 | x |'
doc "${S}/plans/theme/bold.md" '| **単位** | 中身 |' '|:--|--|' '| U1 | x |'
# unit tables that break the rule of the columns 終わり・待つ: no columns (deepest tier), a value that is neither of the
# two (second tier), and a unit that is needed waiting for one that can land later (deepest tier)
doc "${D}/plans/theme/no-end.md" '# plan' '' '| 単位 | 中身 | 体 |' '|---|---|---|' '| U1 | x | 子 (Sonnet・1) |'
doc "${S}/plans/theme/bad-end.md" '# plan' '' '| 単位 | 体 | 終わり | 待つ |' '|---|---|---|---|' \
    '| U1 | 子 (Sonnet・1) | 要る | — |' '| U2 | 子 (Sonnet・1) | たぶん | U1 (中身: x) |'
doc "${D}/plans/theme/waits.md" '# plan' '' '| 単位 | 体 | 終わり | 待つ |' '|---|---|---|---|' \
    '| 4 画面 | 子 (Sonnet・1) | 後から載る | — |' '| 5 同期 | 子 (Sonnet・1) | 要る | — |' \
    '| 7 配備 | 頭 (確かめ) | 要る | 4 (中身: 画面の出力)・5 (中身: 同期の出力) |'
# a 待つ entry with no reason is named whole (the line of its row), one with a reason or — is not, a reason may hold ・
doc "${D}/plans/theme/bare-wait.md" '# plan' '' '| 単位 | 体 | 終わり | 待つ |' '|---|---|---|---|' \
    '| U1 | 子 (Sonnet・1) | 要る | — |' '| U2 | 子 (Sonnet・1) | 要る | U1 |' \
    '| U3 | 子 (Sonnet・1) | 要る | U1 (中身: 型・置き場)・U2 |' '| U4 | 子 (Sonnet・1) | 要る | U1 (理由なし) |' \
    '| U5 | 子 (Sonnet・1) | 要る | U1 (中身:) |' '| U6 | 子 (Sonnet・1) | 要る | U1 (中身: 型・置き場) |'
# vision shape
doc "${P}/vision.md" '## 今どこ' '' 'one' '' '## 到達点' '' 'one' '' 'two'
doc "${S}/vision.md" '## 到達点' '' 'one'
# the statement of a rule, and an aside in rule text (the one in the code block does not count)
doc "${S}/.claude/skills/negative/SKILL.md" '# skill' '' '### 勝手に消さない'
doc "${D}/.claude/skills/aside/SKILL.md" '# skill' '' '```' '(= in a code block)' '```' '' '- 消す前に確かめる (= 実物を開く)'
# an md split out of a skill next to its SKILL.md holds rules too; an md in a folder with no SKILL.md does not
doc "${S}/.claude/skills/negative/second.md" '# later' '' '### 黙って直さない'
doc "${S}/.claude/skills/notes/draft.md" '# notes' '' '### 勝手に書かない' '' '- 書く前に読む (= 実物を開く)'
doc "${D}/.claude/skills/aside/second.md" '# later' '' '- 直す前に読む (= 実物を開く)'
doc .claude/skills/walk/SKILL.md '# walk'
doc .claude/skills/walk/second.md '# later' '' '- 階層を順次走査して探す'

docs_check
check "breakages exit 1" [ $? -eq 1 ]
check "FAIL is counted" grep -qE '^FAIL: [1-9][0-9]*$' "${T}/out"
check "a missing file of the third level is named" has "${D}/: hierarchy interface missing file → vision.md"
check "an undeclared file at the root fails" has "FAIL: layout: undeclared stray.txt"
check "an undeclared file deep in a tier warns" has "WARN: layout: undeclared ${D}/stray.txt"
check "a journal whose number differs from its name is named" \
    has "${P}/journal/2026-01-02/session-03.md: filename NN (3) does not match frontmatter session (4)"
check "a journal whose date differs from its folder is named" \
    has "date folder (2026-01-02) does not match frontmatter date (2026-01-09)"
check "mode normal inside a tier is named" has "tier journal carries mode: normal"
check "another mode at the root is named" has "normal-tier journal carries mode: p"
check "a matching journal is not named" lacks "${S}/journal/2026-01-02/session-01.md: "
check "a reference to a missing file is named, at the third level" \
    has "rule reference: ${D}/rules/always.md → rules/no-such-file.md"
check "a reference to an existing file is not named" lacks "rules/always.md → rules/always.md"
check "a reference to a path git ignores is not named" lacks "tiers/p/_scratch/ses_x/sim/"
check "a session without its hits record is named, at the third level" \
    has "rule-hits missing: ${D}/journal/2026-01-02/session-03.md"
check "a session after the close began writing routes is not named" \
    lacks "rule-hits missing: ${D}/journal/2026-01-05/session-01.md"
check "a session with its record is not named" lacks "rule-hits missing: ${D}/journal/2026-01-02/session-02.md"
check "a session older than the first record is not named" \
    lacks "rule-hits missing: ${D}/journal/2026-01-01/session-01.md"
check "too many paragraphs in vision are named" \
    has_line "${P}/vision.md" "vision shape: ## 到達点 has 2 paragraphs > 1"
check "a missing vision section is named" has_line "${S}/vision.md" "missing required section → ## 今どこ"
check "a plans folder over the limit is named, at the third level" \
    has "${D}/plans/: bare files: 9 *.md directly under it (limit 8)"
check "a plans folder at the limit is not named" lacks "${S}/plans/: bare files"
check "a folder with no loose notes is not named" lacks "${P}/plans/: bare files"
check "a unit table without the body column is named with its line, at the third level" \
    has "${D}/plans/theme/units.md:8: unit table without a 体 column"
check "a bold unit header without the body column is named" has "${S}/plans/theme/bold.md:6: unit table without a 体 column"
check "unit tables with the body column, in _archive or in a code block are not named" lacks "${P}/plans/"
check "a unit table without the 終わり and 待つ columns is named with its header line" \
    has "${D}/plans/theme/no-end.md:8: unit table without a 終わり or 待つ column (missing: 終わり, 待つ)"
check "a 終わり value that is neither 要る nor 後から載る is named with its row line" \
    has "${S}/plans/theme/bad-end.md:11: unit U2: 終わり is \`たぶん\`, not 要る or 後から載る"
check "a unit that is needed waiting for one that lands later is named with its row line" \
    has "${D}/plans/theme/waits.md:12: unit 7 (終わり 要る) waits for 4 (終わり 後から載る)"
check "a needed unit that waits for no late unit is not named" lacks "waits.md:11"
check "a wait without its reason is named with its row line" \
    has "${D}/plans/theme/bare-wait.md:11: unit U2: 待つ names U1 without the reason; write \`U1 (中身:"
check "only the entry without a reason is named when another has one (a reason may hold ・)" \
    has "${D}/plans/theme/bare-wait.md:12: unit U3: 待つ names U2 without the reason"
check "a parenthesis that is not 中身: and a 中身: with no text are named" \
    has "${D}/plans/theme/bare-wait.md:13: unit U4: 待つ names U1 without the reason" \
    && has "${D}/plans/theme/bare-wait.md:14: unit U5: 待つ names U1 without the reason"
check "a wait with its reason, and — as the wait, are not named" lacks "bare-wait.md:10" \
    && lacks "bare-wait.md:15" && lacks "waits.md:12: unit 7: 待つ"
check "a negative rule statement is named with its line" has "${S}/.claude/skills/negative/SKILL.md:8: 主文が否定形"
check "an aside in rule text is named with its line only" \
    has_line "${D}/.claude/skills/aside/SKILL.md" "言い足しが 1 行 (行 12)"
check "a negative statement in an md split out of a skill is named" \
    has "${S}/.claude/skills/negative/second.md:8: 主文が否定形"
check "an aside in an md split out of a skill is named" has_line "${D}/.claude/skills/aside/second.md" "言い足しが 1 行 (行 8)"
check "an md in a folder with no SKILL.md is not a rule file" lacks ".claude/skills/notes/draft.md"
check "a dynamic search left in an md split out of a skill is named" \
    has "dynamic-search residue: .claude/skills/walk/second.md"

# --- the sample tree --------------------------------------------------------------------------------
# its docs carry no frontmatter, so the run is red anyway: only the lines of the checks below are read
O="${T}/tiers-agent"
# folder consistency: a tracked folder right under tiers/ with no _README.md (put in before the one commit)
mkdir -p "${O}/tiers/empty"
printf 'x\n' > "${O}/tiers/empty/notes.txt"
python3 "${SRC}/tests/helpers/sample_tree.py" "${O}" --git
cp -R "${SRC}" "${O}/.tooling"
rm -rf "${O}/.tooling/tests"
rm -f "${O}/.tooling/docs-check/local-excludes.txt"
# the hierarchy interface: a missing file at a tier, a missing folder in a tier git ignores
rm "${O}/tiers/acme/vision.md"
rm -rf "${O}/tiers/vault/tiers/lab/plans"
# journal integrity: mode normal at a tier and in a tier below it
for tier in tiers/acme tiers/acme/tiers/inhouse; do
    mkdir -p "${O}/${tier}/journal/2026-01-02"
    printf -- '---\nsession: 1\ndate: 2026-01-02\nmode: normal\n---\n' > "${O}/${tier}/journal/2026-01-02/session-01.md"
done
# rule references: a path under tiers/ that is gone, and one that is there
printf '# acme rules\n\n- read `tiers/acme/no-such.md` and `tiers/acme/_README.md`\n' > "${O}/tiers/acme/rules/always.md"
# a dynamic search over the tiers left in a skill
printf -- '---\nname: root-skill\n---\n\n- ls tiers/acme を見て探す\n' > "${O}/.claude/skills/root-skill/SKILL.md"
(cd "${O}" && bash .tooling/docs-check/docs-check.sh 2>&1) | sed $'s/\033\\[[0-9;]*m//g' > "${T}/out"
check "sample tree: a missing file of a tier is named" has "tiers/acme/: hierarchy interface missing file → vision.md"
check "sample tree: a missing folder in a tier git ignores is named" \
    has "tiers/vault/tiers/lab/: hierarchy interface missing dir → plans"
for tier in tiers/acme tiers/acme/tiers/inhouse; do
    check "sample tree: mode normal in the journal of ${tier} is named" \
        has "${tier}/journal/2026-01-02/session-01.md: tier journal carries mode: normal"
done
check "sample tree: a reference to a missing path under tiers/ is named" \
    has "rule reference: tiers/acme/rules/always.md → tiers/acme/no-such.md"
check "sample tree: a reference to an existing path under tiers/ is not named" lacks "→ tiers/acme/_README.md"
check "sample tree: a folder under tiers/ with no _README.md warns" has "folder consistency: tiers/empty/ has no _README.md"
check "sample tree: the templates are not named by folder consistency" lacks "folder consistency: tiers/_template-tier/"
check "sample tree: a dynamic search over the tiers is named" \
    has "dynamic-search residue: .claude/skills/root-skill/SKILL.md"
# vision shape: every vision.md of the sample tree lacks the sections, and only the templates are left out
check "sample tree: the vision of a tier below a tier is checked" \
    has_line "tiers/acme/tiers/inhouse/vision.md" "missing required section → ## 今どこ"
check "sample tree: the vision of the template is not checked" lacks "tiers/_template-tier/vision.md"

# --- the rules every agent shares (rules/base.md) -------------------------------------------------
H="${T}/shared"
mkdir -p "${H}/.tooling" "${H}/rules"
cp -R "${SRC}/docs-check" "${SRC}/lib" "${H}/.tooling/"
printf 'shared rules/base.md\n' > "${H}/load.txt"
printf '# shared\n\n## § git\n\n### 勝手に消さない\n\n- 消す前に確かめる (= 実物を開く)\n' > "${H}/rules/base.md"
printf '# own\n\n- read `rules/base.md § git` and `rules/base.md § 無い節` and `rules/base.md`\n' > "${H}/rules/always.md"
references() { (cd "${H}" && python3 .tooling/docs-check/check-rule-references.py) > "${T}/out" 2>&1; }
references
check "a heading of rules/base.md named but not there is named" has "rules/base.md § 無い節"
check "a heading of rules/base.md that is there is not named" lacks "rules/base.md § git"
(cd "${H}" && python3 .tooling/docs-check/check-positive-form.py) > "${T}/out" 2>&1
check "a negative statement in rules/base.md is named" has "rules/base.md"
(cd "${H}" && python3 .tooling/docs-check/check-equals-asides.py) > "${T}/out" 2>&1
check "an aside in rules/base.md is named" has "rules/base.md"
mv "${H}/rules/base.md" "${T}/base.md"
references
check "a path to a shared file that is missing is named" has_line "rules/always.md" "rules/base.md"
printf '!rules/base.md  # until this agent moves\n' > "${H}/.synced-paths.txt"
references
check "a path to a shared file the agent keeps out is not named" lacks "rules/base.md"

[ "${fail}" -eq 0 ] || sed 's/^/    /' "${T}/out"
echo "test-docs-check: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
