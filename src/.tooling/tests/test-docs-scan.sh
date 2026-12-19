#!/bin/bash
# .tooling/docs-check/docs-scan.py の test。 作り物の木を --root で渡し、 道具の cache の folder (印の file CACHEDIR.TAG を
# 持つ folder) の下の .md は frontmatter の検査に掛けず、 同じ形の印の無い folder の .md は今までどおり掛ける事を確かめる。
# 入れ子の checkout (= `.git` が file の folder) の下の .md も掛けず、 根自身が worktree (= 根の `.git` が file) でも根は掛ける。
# 見本の木 (= tests/helpers/sample_tree.py) で、 雛形の埋め残しの真値を tiers/ の雛形から取り、
# 段に残った綴りを名指し、 雛形の中は名指さない事も確かめる。
#
#   bash .tooling/tests/test-docs-scan.sh
set -uo pipefail

SCAN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/docs-check/docs-scan.py"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# 作り物の木: frontmatter の無い README.md を、 cache の印を持つ folder と持たない folder に 1 本ずつ置く
mkdir -p "${T}/tool/.pytest_cache" "${T}/tool/notes"
printf 'Signature: 8a477f597d28d172789f06886806bc55\n' > "${T}/tool/.pytest_cache/CACHEDIR.TAG"
printf '# cache\n' > "${T}/tool/.pytest_cache/README.md"
printf '# notes\n' > "${T}/tool/notes/README.md"

python3 "${SCAN}" --root "${T}" > "${T}/out" 2>&1
check "cache の印を持つ folder の .md は検査しない" bash -c "! grep -qF '.pytest_cache/README.md' '${T}/out'"
check "印の無い folder の .md は今までどおり検査する" grep -qF "notes/README.md: no frontmatter" "${T}/out"

# 親の skill は owner を持つ (= 全階層のタブが読むので直すタブを名乗る)。 階層の中の skill は置き場が持ち主を決めるので見ない
S="${T}/skills"
mkdir -p "${S}/.claude/skills/no-owner" "${S}/.claude/skills/owned" "${S}/tiers/P/.claude/skills/tier-local"
printf -- '---\ntitle: a\ndescription: a\n---\n' > "${S}/.claude/skills/no-owner/SKILL.md"
printf -- '---\ntitle: b\ndescription: b\nowner: normal\n---\n' > "${S}/.claude/skills/owned/SKILL.md"
printf -- '---\ntitle: c\ndescription: c\n---\n' > "${S}/tiers/P/.claude/skills/tier-local/SKILL.md"
mkdir -p "${S}/.claude/skills/empty-owner"
printf -- '---\ntitle: d\ndescription: d\nowner:\n---\n' > "${S}/.claude/skills/empty-owner/SKILL.md"
python3 "${SCAN}" --root "${S}" > "${T}/skills.out" 2>&1
check "owner の無い親の skill は赤" grep -qF "no-owner/SKILL.md: frontmatter owner missing" "${T}/skills.out"
check "owner の在る親の skill は赤にしない" bash -c "! grep -qF 'owned/SKILL.md: frontmatter owner' '${T}/skills.out'"
check "値の無い owner: は赤" grep -qF "empty-owner/SKILL.md: frontmatter owner missing" "${T}/skills.out"
check "階層の中の skill は owner を見ない" bash -c "! grep -qF 'tier-local/SKILL.md: frontmatter owner' '${T}/skills.out'"

# 入れ子の checkout: `.git` が file の folder (= 別のタブが切った worktree) は、置き場が何であれ歩かない。
# 同じ形で `.git` の無い folder と、 根の `.git` が file の根 (= worktree の中で検査を流す時) は、 今までどおり掛ける
N="${T}/nested"
mkdir -p "${N}/_wt/local-terms" "${N}/_wt/plain" "${N}/.claude/worktrees/w" "${N}/other/deep/wt" "${N}/real"
for folder in _wt/local-terms .claude/worktrees/w other/deep/wt; do
    printf 'gitdir: /elsewhere/.git/worktrees/x\n' > "${N}/${folder}/.git"
    printf '# inner\n' > "${N}/${folder}/README.md"
done
printf '# plain\n' > "${N}/_wt/plain/README.md"
printf '# real\n' > "${N}/real/README.md"
printf 'gitdir: /elsewhere/.git/worktrees/root\n' > "${N}/.git"
python3 "${SCAN}" --root "${N}" > "${T}/nested.out" 2>&1
check "入れ子の checkout (置き場 _wt) の .md は検査しない" bash -c "! grep -qF '_wt/local-terms/' '${T}/nested.out'"
check "入れ子の checkout (置き場 .claude/worktrees) の .md は検査しない" bash -c "! grep -qF '.claude/worktrees/' '${T}/nested.out'"
check "入れ子の checkout (深い置き場) の .md は検査しない" bash -c "! grep -qF 'other/deep/wt/' '${T}/nested.out'"
check ".git の無い同じ形の folder の .md は検査する" grep -qF "_wt/plain/README.md: no frontmatter" "${T}/nested.out"
check "根の .git が file でも根の下の .md は検査する" grep -qF "real/README.md: no frontmatter" "${T}/nested.out"

# 経緯の記録の log.md: 日付で足していく記録で頭書きを持たないので、 頭書きの検査に掛けない。 当たるのは 2 つの形だけ:
# 隣に journal/ が在る log.md (= 段と根) と work/<folder>/log.md (= タスク)。 隣に journal/ の無い log.md は今までどおり掛ける
L="${T}/logs"
mkdir -p "${L}/journal" "${L}/work/241-run" "${L}/tiers/A/journal" "${L}/tiers/A/work/9-fix" "${L}/work/49-daily/50-wait" "${L}/notes" "${L}/work/loose"
for file in log.md work/241-run/log.md work/49-daily/50-wait/log.md tiers/A/log.md tiers/A/work/9-fix/log.md notes/log.md; do
    printf '## 2026-12-20 10:00\n' > "${L}/${file}"
done
printf '# readme\n' > "${L}/work/loose/README.md"
python3 "${SCAN}" --root "${L}" > "${T}/logs.out" 2>&1
check "根の log.md (隣に journal/) は検査しない" bash -c "! grep -qE '[[:space:]]\\./log\\.md: no frontmatter' '${T}/logs.out'"
check "work/<folder>/log.md は検査しない" bash -c "! grep -qF 'work/241-run/log.md' '${T}/logs.out'"
check "PJ の置き場の下のタスクの work/<PJ>/<タスク>/log.md は検査しない" bash -c "! grep -qF 'work/49-daily/50-wait/log.md' '${T}/logs.out'"
check "段の log.md (隣に journal/) は検査しない" bash -c "! grep -qF 'tiers/A/log.md' '${T}/logs.out'"
check "段の work/<folder>/log.md は検査しない" bash -c "! grep -qF 'tiers/A/work/9-fix/log.md' '${T}/logs.out'"
check "隣に journal/ の無い notes/log.md は今までどおり検査する" grep -qF "notes/log.md: no frontmatter" "${T}/logs.out"
check "work/ の下でも log.md でない .md は検査する" grep -qF "work/loose/README.md: no frontmatter" "${T}/logs.out"

# 雛形の埋め残し: 真値は tiers/ の雛形
O="${T}/tiers-agent"
python3 "$(dirname "${SCAN}")/../tests/helpers/sample_tree.py" "${O}"
printf '# {{段の名前}} の現在地\n' > "${O}/tiers/_template-tier/vision.md"
printf '# {{段の名前}} の現在地\n' > "${O}/tiers/acme/vision.md"
python3 "${SCAN}" --root "${O}" > "${T}/tiers.out" 2>&1
check "段の雛形の綴りが tiers/ の段に残れば名指す" grep -qF "tiers/acme/vision.md: leftover placeholder" "${T}/tiers.out"
check "雛形の中の綴りは名指さない" bash -c "! grep -qE '_template-tier/vision.md: leftover' '${T}/tiers.out'"

echo "test-docs-scan: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
