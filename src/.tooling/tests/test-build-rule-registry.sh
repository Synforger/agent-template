#!/bin/bash
# .tooling/rules/build-rule-registry.py の test。 作り物の階層 (= 親 / project / subproject) で、
# ID の頭の文字が階層の深さで決まること (= 親 R- / project P- / 1 段目の subproject S- / 2 段目 S2- / 3 段目 S3-)、 文字を分ける前に
# R- で振られた階層の番号が、 番号はそのままで文字だけ直ること、 直した時刻が台帳の隣に 1 度だけ
# 書かれること、 検査だけの時は何も書かずに食い違いを報告すること、 まだ commit の無い節の生まれが
# file の生まれにならないこと、 別の file へ移った節が ID と生まれを引き継ぎ、 組が決まらない時は
# 引き継がずに名指すこと、 SKILL.md と同じ folder の md へ移った節も ID を引き継ぎ、 SKILL.md の無い folder の
# md は拾わないことを確かめる。 最後に見本の木 (= tests/helpers/sample_tree.py) で、
# ID の字が段の深さで P-・S-・S2-・S3- になり、 雛形は台帳を持たず、 深さの変わった台帳は番号のまま字が直ることを確かめる。
# FAIL 1 行ずつ。
#
#   bash .tooling/tests/test-build-rule-registry.sh
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

# script は自分の置き場から階層の根を決めるので、 作り物の階層の中へ写して走らせる
PROJ="${T}/tiers/demo"
SUB="${PROJ}/tiers/sub"
LEAF="${SUB}/tiers/leaf"
TWIG="${LEAF}/tiers/twig"
mkdir -p "${T}/.tooling/rules" "${T}/.tooling/lib" "${T}/rules" "${PROJ}/rules" "${SUB}/rules" "${LEAF}/rules" "${TWIG}/rules"
for tier in "${PROJ}" "${SUB}" "${LEAF}" "${TWIG}"; do
    printf '# tier\n' > "${tier}/_README.md"
done
cp "${HERE}/rules/build-rule-registry.py" "${T}/.tooling/rules/"
cp "${HERE}/lib/guard-may-write.py" "${HERE}/lib/md_fences.py" "${HERE}/lib/skill_files.py" "${HERE}/lib/tier_paths.py" \
    "${T}/.tooling/lib/"
RUN="${T}/.tooling/rules/build-rule-registry.py"

printf '# rules\n\n## 基本\n\n- 親の決まり\n' > "${T}/rules/always.md"
printf '# demo\n\n## 基本\n\n- demo の決まり\n\n## 検証\n\n- demo の検証\n' > "${PROJ}/rules/always.md"
printf '# sub\n\n## 基本\n\n- sub の決まり\n' > "${SUB}/rules/always.md"
# 4 本の backtick の block は、 中の ``` の行では閉じない (= 中の見出しは節でなく、 閉じた後の見出しは節)
printf '\n````markdown\n```\n## block の中の見出し\n```\n````\n\n## block の後の節\n\n- 後の決まり\n' >> "${SUB}/rules/always.md"
# project の階層は、 文字を分ける前に R- で振られた台帳を持つ (= 2 番は退役した節)
printf '%s\n' \
    '{"id": "R-0001", "file": "tiers/demo/rules/always.md", "heading": "基本", "path": "基本", "level": 2, "retired": false}' \
    '{"id": "R-0002", "file": "tiers/demo/rules/always.md", "heading": "昔の節", "path": "昔の節", "level": 2, "retired": true}' \
    > "${PROJ}/rules/registry.jsonl"
printf '%s\n' '{"by_id_since": "2026-01-02", "why": "test"}' > "${PROJ}/rules/hits-since.json"
# subproject の下に続く階層 (= 2 段目・3 段目)。 2 段目は、 1 段目の文字 S- で振られた台帳を持つ
printf '# leaf\n\n## 基本\n\n- leaf の決まり\n' > "${LEAF}/rules/always.md"
printf '# twig\n\n## 基本\n\n- twig の決まり\n' > "${TWIG}/rules/always.md"
printf '%s\n' '{"id": "S-0001", "file": "tiers/demo/tiers/sub/tiers/leaf/rules/always.md", "heading": "基本", "path": "基本", "level": 2, "retired": false}' \
    > "${LEAF}/rules/registry.jsonl"

# <説明> <file> <期待する正規表現> : file のどこかの行が一致すれば緑
holds() {
    if grep -qE -- "$3" "$2" 2>/dev/null; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        printf 'FAIL: %s\n  want: %s\n  got:  %s\n' "$1" "$3" "$(tr '\n' '|' < "$2" 2>/dev/null)"
    fi
}
# <説明> <真になるはずの条件 (= 終了 code)>
ok() {
    if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi
}

before="$(cat "${PROJ}/rules/registry.jsonl")"
out="$(python3 "${RUN}" --check 2>&1)"; rc=$?
ok "検査だけの時は、 別の階層の文字を持つ台帳を食い違いとして返す (= exit 1)" "$([ "${rc}" -eq 1 ]; echo $?)"
ok "検査だけの時は、 何個の ID がどの文字であるべきかを言う" \
    "$(grep -qE "2 ids carry another tier's letter \(want P-\)" <<< "${out}"; echo $?)"
ok "検査だけの時は台帳を書き換えない" "$([ "$(cat "${PROJ}/rules/registry.jsonl")" = "${before}" ]; echo $?)"
ok "検査だけの時は、 直した時刻を書かない" "$(! grep -q lettered_since "${PROJ}/rules/hits-since.json"; echo $?)"

python3 "${RUN}" > /dev/null 2>&1
holds "親の ID は R-" "${T}/rules/registry.jsonl" '"id": "R-0001", "file": "rules/always.md", "heading": "基本"'
holds "project の ID は、 番号はそのままで文字だけ P- に直る" "${PROJ}/rules/registry.jsonl" \
    '"id": "P-0001", "file": "tiers/demo/rules/always.md", "heading": "基本"'
holds "退役した行の ID も同じに直る (= 昔の記録の宛先が残る)" "${PROJ}/rules/registry.jsonl" \
    '"id": "P-0002", .*"heading": "昔の節", .*"retired": true'
holds "直した階層に足した節は、 続きの番号をその階層の文字で受け取る" "${PROJ}/rules/registry.jsonl" \
    '"id": "P-0003", .*"heading": "検証"'
ok "project の台帳に R- の行が残らない" "$(! grep -q '"id": "R-' "${PROJ}/rules/registry.jsonl"; echo $?)"
holds "subproject の ID は S-" "${SUB}/rules/registry.jsonl" '"id": "S-0001", .*"heading": "基本"'
holds "文字を直した階層は、 直した時刻を台帳の隣に持つ" "${PROJ}/rules/hits-since.json" \
    '"lettered_since": "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}[+-][0-9]{2}:[0-9]{2}"'
holds "既に在った宣言は残る" "${PROJ}/rules/hits-since.json" '"by_id_since": "2026-01-02"'
ok "4 本の backtick の block の中の見出しは、 節として載らない" "$(! grep -q 'block の中の見出し' "${SUB}/rules/registry.jsonl"; echo $?)"
holds "4 本の backtick の block が閉じた後の見出しは、 節として載る" "${SUB}/rules/registry.jsonl" '"id": "S-0002", .*"heading": "block の後の節"'
holds "2 段目の subproject の ID は、 番号はそのままで S2- に直る" "${LEAF}/rules/registry.jsonl" '"id": "S2-0001", .*"heading": "基本"'
ok "2 段目の台帳に S- の行が残らない" "$(! grep -q '"id": "S-' "${LEAF}/rules/registry.jsonl"; echo $?)"
holds "3 段目の subproject の ID は S3-" "${TWIG}/rules/registry.jsonl" '"id": "S3-0001", .*"heading": "基本"'
ok "最初から正しい文字で振った階層は、 直した時刻を持たない" "$([ ! -e "${SUB}/rules/hits-since.json" ]; echo $?)"

stamp="$(cat "${PROJ}/rules/hits-since.json")"
printf '\n## 後から足した節\n\n- 追記\n' >> "${PROJ}/rules/always.md"
python3 "${RUN}" > /dev/null 2>&1
ok "2 回目に回しても、 直した時刻は書き換わらない" "$([ "$(cat "${PROJ}/rules/hits-since.json")" = "${stamp}" ]; echo $?)"
out="$(python3 "${RUN}" --check 2>&1)"; rc=$?
ok "直した後の検査は緑" "$([ "${rc}" -eq 0 ] && grep -q 'in sync' <<< "${out}"; echo $?)"

# 節と台帳を同じ commit に入れる形: 台帳を作る時点の履歴に、 その節はまだ無い
B="${T}/born"
mkdir -p "${B}/.tooling/rules" "${B}/rules"
cp -R "${T}/.tooling/lib" "${B}/.tooling/lib"
cp "${RUN}" "${B}/.tooling/rules/"
bgit() {
    GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1 \
        git -C "${B}" -c user.name=test -c user.email=test@example.invalid "$@"
}
: > "${T}/gitconfig"
bgit init -q
printf '# rules\n\n## 昔からの節\n\n- 決まり\n' > "${B}/rules/always.md"
bgit add rules/always.md
GIT_AUTHOR_DATE="2026-01-02T12:00:00+00:00" GIT_COMMITTER_DATE="2026-01-02T12:00:00+00:00" bgit commit -q -m "first"
printf '\n## 今日の節\n\n- 追記\n' >> "${B}/rules/always.md"
python3 "${B}/.tooling/rules/build-rule-registry.py" > /dev/null 2>&1
holds "履歴に在る節は、 それが入った commit が生まれ" "${B}/rules/registry.jsonl" \
    '"heading": "昔からの節".*"born_date": "2026-01-02", "born_subject": "first"'
holds "まだ commit の無い節は、 今日の日付で commit は空" "${B}/rules/registry.jsonl" \
    "\"heading\": \"今日の節\".*\"born_commit\": \"\", \"born_date\": \"$(date +%Y-%m-%d)\""
bgit add rules/always.md rules/registry.jsonl
bgit commit -q -m "section and registry"
out="$(python3 "${B}/.tooling/rules/build-rule-registry.py" --check 2>&1)"; rc=$?
ok "空の commit は検査を赤にしない" "$([ "${rc}" -eq 0 ]; echo $?)"
python3 "${B}/.tooling/rules/build-rule-registry.py" > /dev/null 2>&1
holds "次に組み直した時に、 節が入った commit で埋まる" "${B}/rules/registry.jsonl" \
    "\"heading\": \"今日の節\".*\"born_commit\": \"$(bgit rev-parse --short HEAD)\".*\"born_subject\": \"section and registry\""

# 見出しと同じ語が昔の本文に在っても、 生まれにしない。 生まれの空いた行は次の組み直しが埋める
printf '\n- 子を立てる時の決まり (= a.b の式)\n' >> "${B}/rules/always.md"
bgit add rules/always.md
bgit commit -q -m "words in the body"
printf '\n## 立てる\n\n- 追記\n\n### 式 (a.b) [x]\n\n- 追記\n' >> "${B}/rules/always.md"
python3 "${B}/.tooling/rules/build-rule-registry.py" > /dev/null 2>&1
holds "昔の本文の語は、 節の生まれにならない" "${B}/rules/registry.jsonl" '"heading": "立てる".*"born_commit": ""'
bgit add rules/always.md rules/registry.jsonl
bgit commit -q -m "two sections"
python3 "${B}/.tooling/rules/build-rule-registry.py" > /dev/null 2>&1
holds "記号を含む見出しも、 見出しの行が入った commit で埋まる" "${B}/rules/registry.jsonl" '"heading": "式 \(a\.b\) \[x\]".*"born_subject": "two sections"'
sed -i.bak -E 's/("heading": "昔からの節".*"born_commit": ")[^"]*(", "born_date": ")[^"]*(", "born_subject": ")[^"]*"/\1\2\3"/' "${B}/rules/registry.jsonl"
python3 "${B}/.tooling/rules/build-rule-registry.py" > /dev/null 2>&1
holds "3 欄とも空の行も、 履歴に在れば埋まる" "${B}/rules/registry.jsonl" '"heading": "昔からの節".*"born_date": "2026-01-02", "born_subject": "first"'

# 生まれの空いた行が、 次の組み直しより先に別の file へ移る形 (= 元の file は消える)
mkdir -p "${B}/.claude/skills/old" "${B}/.claude/skills/new"
printf '# old\n\n## 運ぶ節\n\n- 決まり\n' > "${B}/.claude/skills/old/SKILL.md"
python3 "${B}/.tooling/rules/build-rule-registry.py" > /dev/null 2>&1
bgit add .claude/skills/old/SKILL.md rules/registry.jsonl
bgit commit -q -m "born in old"
mv "${B}/.claude/skills/old/SKILL.md" "${B}/.claude/skills/new/SKILL.md"
bgit add .claude/skills/old/SKILL.md .claude/skills/new/SKILL.md
bgit commit -q -m "moved to new"
python3 "${B}/.tooling/rules/build-rule-registry.py" > /dev/null 2>&1
holds "生まれの空いた行が移った時は、 移る前の file に節が入った commit が生まれ" "${B}/rules/registry.jsonl" \
    '"file": ".claude/skills/new/SKILL.md", "heading": "運ぶ節".*"born_subject": "born in old"'

# 別の file へ移った節
M="${T}/moved"
mkdir -p "${M}/.tooling/rules" "${M}/rules" "${M}/.claude/skills/a" "${M}/.claude/skills/b" "${M}/.claude/skills/c"
cp -R "${T}/.tooling/lib" "${M}/.tooling/lib"
cp "${RUN}" "${M}/.tooling/rules/"
LEDGER="${M}/rules/registry.jsonl"
skill() {  # <skill の名前> <本文の printf の書式>
    # shellcheck disable=SC2059
    printf "# $1\n$2" > "${M}/.claude/skills/$1/SKILL.md"
}
build() { python3 "${M}/.tooling/rules/build-rule-registry.py" "$@" 2>&1; }
# <説明> <出力に在るはずの正規表現>
says() {
    printf '%s\n' "${out}" > "${T}/out"
    holds "$1" "${T}/out" "$2"
}

skill a '\n## 残る節\n\n## 子の決まり\n'
build > /dev/null
sed -i.bak -E '/"heading": "子の決まり"/s/"born_commit": "", "born_date": "[^"]*", "born_subject": ""/"born_commit": "abc1234", "born_date": "2026-01-02", "born_subject": "first"/' "${LEDGER}"
skill a '\n## 残る節\n'
skill b '\n## 手順\n\n### 子の決まり\n'
before="$(cat "${LEDGER}")"
out="$(build --check)"; rc=$?
ok "移った節が在る台帳の検査は赤 (= exit 1)" "$([ "${rc}" -eq 1 ]; echo $?)"
says "検査だけの時は、 移った節を ID と移った先つきで言う" \
    'section moved \(id R-0002\) → \.claude/skills/a/SKILL\.md :: 子の決まり \(now in \.claude/skills/b/SKILL\.md\)'
ok "検査だけの時は、 移った節を引き継ぐ前の台帳のまま残す" "$([ "$(cat "${LEDGER}")" = "${before}" ]; echo $?)"
out="$(build)"
says "別の file へ移った節は、 引き継いだと言う" \
    '^移った節を引き継いだ: R-0002 \.claude/skills/a/SKILL\.md → \.claude/skills/b/SKILL\.md$'
says "引き継いだ節は、 足した数にも退役の数にも入らない" '\(1 added, 0 retired\)'
holds "別の file へ移った節は ID と生まれのままで、 file・path・level が移った先になる" "${LEDGER}" \
    '"id": "R-0002", "file": "\.claude/skills/b/SKILL\.md", "heading": "子の決まり", "path": "手順 > 子の決まり", "level": 3, "retired": false, "born_commit": "abc1234", "born_date": "2026-01-02", "born_subject": "first"'
ok "引き継いだ後の台帳に、 その見出しの行は 1 つだけ" "$([ "$(grep -c '"heading": "子の決まり"' "${LEDGER}")" -eq 1 ]; echo $?)"
holds "引き継いだ節は番号を使わず、 一緒に足した節が次の番号を受け取る" "${LEDGER}" '"id": "R-0003", .*"heading": "手順"'

# 移った先が 2 か所
skill b '\n## 手順\n\n## 子の決まり\n'
skill c '\n## 子の決まり\n'
rm "${M}/.claude/skills/b/SKILL.md"
skill a '\n## 残る節\n\n## 子の決まり\n'
out="$(build)"
says "同じ見出しが 2 か所に在る時は、 引き継げなかったと名指す" '^移った節を引き継げなかった: 子の決まり$'
holds "同じ見出しが 2 か所に在る時は、 元の行を退役させる" "${LEDGER}" '"id": "R-0002", .*"retired": true'
ok "同じ見出しが 2 か所に在る時は、 2 か所とも新しい番号を受け取る" \
    "$([ "$(grep -c '"heading": "子の決まり".*"retired": false' "${LEDGER}")" -eq 2 ]; echo $?)"

# 消えた側が 2 つ
skill a '\n## 残る節\n\n## 注意\n'
skill c '\n## 注意\n'
build > /dev/null
skill a '\n## 残る節\n'
rm "${M}/.claude/skills/c/SKILL.md"
mkdir -p "${M}/.claude/skills/b"
skill b '\n## 注意\n'
out="$(build)"
says "消えた側が 2 つ在る時は、 引き継げなかったと名指す" '^移った節を引き継げなかった: 注意$'
says "消えた側が 2 つ在る時は、 2 つとも退役して 1 つ足す" '\(1 added, 2 retired\)'

# 消えた側と足す側が 1 つずつでも、 動かない file に同じ見出しが在る
skill a '\n## 残る節\n\n## 関連\n'
build > /dev/null
rm "${M}/.claude/skills/b/SKILL.md"
skill b '\n## 関連\n'
skill c '\n## 関連\n'
build > /dev/null
rm "${M}/.claude/skills/c/SKILL.md"
mkdir -p "${M}/.claude/skills/d"
skill d '\n## 関連\n'
out="$(build)"
says "動かない file にも同じ見出しが在る時は、 引き継げなかったと名指す" '^移った節を引き継げなかった: 関連$'
says "動かない file にも同じ見出しが在る時は、 退役と採番をする" '\(1 added, 1 retired\)'

# 見出しも変わった
skill a '\n## 残る節\n\n## 旧い名\n'
build > /dev/null
skill a '\n## 残る節\n'
skill d '\n## 関連\n\n## 新しい名\n'
out="$(build)"
says "見出しも変わった節は、 退役と採番をする" '\(1 added, 1 retired\)'
ok "見出しも変わった節は、 移った節として何も言わない" "$(! grep -q '移った節' <<< "${out}"; echo $?)"

# SKILL.md を場面ごとに割り、 同じ folder の続きの md へ移した節。 SKILL.md の無い folder の md は skill でない
skill a '\n## 残る節\n\n## 割って移す節\n'
build > /dev/null
split_id="$(sed -nE 's/.*"id": "([^"]+)", "file": "\.claude\/skills\/a\/SKILL\.md", "heading": "割って移す節".*/\1/p' "${LEDGER}")"
skill a '\n## 残る節\n'
printf '# a の続き\n\n## 割って移す節\n' > "${M}/.claude/skills/a/rest.md"
mkdir -p "${M}/.claude/skills/notes"
printf '# 下書き\n\n## skill でない folder の節\n' > "${M}/.claude/skills/notes/draft.md"
out="$(build)"
says "SKILL.md と同じ folder の md へ移った節は、 引き継いだと言う" \
    "^移った節を引き継いだ: ${split_id} \.claude/skills/a/SKILL\.md → \.claude/skills/a/rest\.md$"
holds "SKILL.md と同じ folder の md へ移った節は、 同じ ID で移った先の file になる" "${LEDGER}" \
    "\"id\": \"${split_id}\", \"file\": \"\.claude/skills/a/rest\.md\", \"heading\": \"割って移す節\", .*\"retired\": false"
ok "SKILL.md の無い folder の md は、 台帳に載らない" "$(! grep -q 'skill でない folder の節' "${LEDGER}"; echo $?)"

# 番人が書かせない階層 (= 訊く口を、 断る作り物に差し替える)
printf 'import sys\nsys.exit(1)\n' > "${M}/.tooling/lib/guard-may-write.py"
skill d '\n## 関連\n'
skill a '\n## 残る節\n\n## 新しい名\n'
before="$(cat "${LEDGER}")"
out="$(build)"; rc=$?
ok "書けない階層の台帳は、 節が移っていても書き換えず exit 1" \
    "$([ "${rc}" -eq 1 ] && [ "$(cat "${LEDGER}")" = "${before}" ]; echo $?)"
ok "書けない階層の節は、 引き継いだと言わない" "$(! grep -q '移った節' <<< "${out}"; echo $?)"

# --- 共通の決まりの file へ移った節 -------------------------------------------------------------
H="${T}/shared"
mkdir -p "${H}/.tooling/rules" "${H}/.tooling/lib" "${H}/rules"
cp "${HERE}/rules/build-rule-registry.py" "${H}/.tooling/rules/"
cp "${HERE}/lib/md_fences.py" "${HERE}/lib/skill_files.py" "${HERE}/lib/tier_paths.py" "${H}/.tooling/lib/"
printf 'import sys\nsys.exit(0)\n' > "${H}/.tooling/lib/guard-may-write.py"
printf '# own\n\n## 共通になる節\n\n- 決まり\n\n## 残る節\n\n- 決まり\n' > "${H}/rules/always.md"
(cd "${H}" && python3 .tooling/rules/build-rule-registry.py > /dev/null 2>&1)
printf '# shared\n\n## 共通になる節\n\n- 決まり\n' > "${H}/rules/base.md"
printf '# own\n\n## 残る節\n\n- 決まり\n' > "${H}/rules/always.md"
(cd "${H}" && python3 .tooling/rules/build-rule-registry.py > /dev/null 2>&1)
holds "rules/base.md へ移った節は ID を引き継ぐ" "${H}/rules/registry.jsonl" \
    '"id": "R-0001", "file": "rules/base.md", "heading": "共通になる節", .*"retired": false'
ok "移った節に新しい ID を振らない" "$([ "$(grep -c . "${H}/rules/registry.jsonl")" -eq 2 ]; echo $?)"

# --- 見本の木 ------------------------------------------------------------------------------------
O="${T}/tiers-agent"
python3 "${HERE}/tests/helpers/sample_tree.py" "${O}"
mkdir -p "${O}/.tooling/rules" "${O}/.tooling/lib"
cp "${HERE}/rules/build-rule-registry.py" "${O}/.tooling/rules/"
cp "${HERE}/lib/md_fences.py" "${HERE}/lib/skill_files.py" "${HERE}/lib/tier_paths.py" "${O}/.tooling/lib/"
# 番人に訊く口は、 書かせる作り物にする (= この木は番人の領域の外の試験の木)
printf 'import sys\nsys.exit(0)\n' > "${O}/.tooling/lib/guard-may-write.py"
A="tiers/acme"
W="${A}/tiers/inhouse/tiers/widget"
for tier in "${A}" "${A}/tiers/inhouse" "${W}" "${W}/tiers/gear" tiers/vault tiers/vault/tiers/lab \
            tiers/_template-tier; do
    printf '# rules\n\n## 基本\n\n- 決まり\n' > "${O}/${tier}/rules/always.md"
done
printf -- '---\nname: acme-skill\n---\n\n## 使い方\n\n- 手順\n' > "${O}/${A}/.claude/skills/acme-skill/SKILL.md"
# 段が浅くなって、 字だけが合わなくなった台帳 (= S- で振られた番号)
printf '%s\n' '{"id": "S-0007", "file": "tiers/vault/rules/always.md", "heading": "基本", "path": "基本", "level": 2, "retired": false}' \
    > "${O}/tiers/vault/rules/registry.jsonl"
(cd "${O}" && python3 .tooling/rules/build-rule-registry.py > /dev/null 2>&1)
holds "見本の木: 1 段目の ID は P-" "${O}/${A}/rules/registry.jsonl" '"id": "P-0001", "file": "tiers/acme/rules/always.md"'
holds "見本の木: 段の skill の節もその段の台帳に載る" "${O}/${A}/rules/registry.jsonl" \
    '"id": "P-000[12]", "file": "tiers/acme/.claude/skills/acme-skill/SKILL.md", "heading": "使い方"'
holds "見本の木: 2 段目の ID は S-" "${O}/${A}/tiers/inhouse/rules/registry.jsonl" '"id": "S-0001", .*"heading": "基本"'
holds "見本の木: 3 段目の ID は S2-" "${O}/${W}/rules/registry.jsonl" '"id": "S2-0001", .*"heading": "基本"'
holds "見本の木: 4 段目の ID は S3-" "${O}/${W}/tiers/gear/rules/registry.jsonl" '"id": "S3-0001", .*"heading": "基本"'
holds "見本の木: git が無視する段の下の ID も深さで決まる" "${O}/tiers/vault/tiers/lab/rules/registry.jsonl" '"id": "S-0001"'
holds "見本の木: 深さの変わった台帳は、 番号のまま字が直る" "${O}/tiers/vault/rules/registry.jsonl" '"id": "P-0007", .*"heading": "基本"'
holds "見本の木: 字を直した段は、 直した時刻を持つ" "${O}/tiers/vault/rules/hits-since.json" '"lettered_since": '
ok "見本の木: 雛形は台帳を持たない" "$([ ! -e "${O}/tiers/_template-tier/rules/registry.jsonl" ]; echo $?)"
out="$(cd "${O}" && python3 .tooling/rules/build-rule-registry.py --check 2>&1)"; rc=$?
ok "見本の木: 組み直した後の検査は食い違いを出さない" "$([ "${rc}" -eq 0 ]; echo $?)"

echo "build-rule-registry: ${pass} ok, ${fail} FAIL"
[ "${fail}" -eq 0 ]
