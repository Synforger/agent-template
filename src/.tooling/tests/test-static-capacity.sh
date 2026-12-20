#!/usr/bin/env bash
# check-static-capacity.sh の fixture test (= わざと溢れる形で赤が出ることを実証する)。
#
# 一時 repo で走らせる:
#   1. skill の一覧だけが溢れる   → exit 1、 skill の行と長い順の内訳が出る
#   2. 常時 load だけが溢れる     → exit 1、 skill 側の処理で落ちない (= 空配列の展開)
#   3. どちらも収まる             → exit 0
#   4. 2 段目より下の常時 load と skill の一覧が溢れる → exit 1、 階層の path そのままの名前が出る
#   5. commit の検査 (`--commit`): git に載る階層が溢れたら exit 1、 git に載らない階層だけが溢れたら
#      exit 0 で `WARN <階層>:` を出す (= 他のタブの commit を止めない)。 引数なし (= 起動の検査) は載らない階層でも exit 1
#   6. docs-check の容量の段が、 溢れた階層ごとに FAIL を 1 行出す (= git に載らない階層も)
#   7. capacity-candidates.py: under an overflow, each section with its size and its rule's hits, largest first
#   8. skill-listing.py: a tier's skills with their listed fields, and the listing's size in bytes
#   9. 見本の木 (= tests/helpers/sample_tree.py) で、 根の直下の段は 20 KB、 その下の段は
#      10 KB の上限になり、 階層の path そのままの名前で赤になる。 git が無視する段は commit の検査で WARN にとどまり、
#      締めの検査で自分の階層なら止まる
#
# macOS 標準の /bin/bash (= 3.2) と PATH の bash の両方で回す (= 3.2 だけが空配列の展開で落ちる)。
#
# 走らせ方: bash .tooling/tests/test-static-capacity.sh
set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
start=$(date +%s)
fails=0
# 溢れさせる大きさは、 script の上限から決める (= 上限を変えても試験はそのまま効く)
limit() { sed -n "s/^$1=\([0-9]*\)$/\1/p" "$SRC/startup/check-static-capacity.sh"; }
SKILLS_OVER=$(( $(limit SKILLS_PARENT_LIMIT) + 1000 ))
PARENT_OVER=$(( $(limit PARENT_LIMIT) + 1000 ))
SUB_OVER=$(( $(limit SUBPROJECT_LIMIT) + 1000 ))

make_repo() {
    local d
    d=$(mktemp -d)
    git -C "$d" init -q
    mkdir -p "$d/.tooling/lib" "$d/.tooling/startup" "$d/profile" "$d/rules"
    cp "$SRC/startup/check-static-capacity.sh" "$SRC/startup/capacity-candidates.py" "$d/.tooling/startup/"
    cp "$SRC/lib/skill-listing.py" "$SRC/lib/tier_paths.py" "$SRC/lib/load_list.py" "$d/.tooling/lib/"
    printf 'x\n' > "$d/CLAUDE.md"
    printf 'x\n' > "$d/profile/profile.md"
    printf 'x\n' > "$d/rules/always.md"
    echo "$d"
}

# docs-check を走らせる repo (= .tooling を丸ごと写す。 docs-check は repo の root を script の位置から決める)
make_docs_repo() {
    local d
    d=$(make_repo)
    cp -R "$SRC/docs-check" "$SRC/rules" "$SRC/session-end" "$d/.tooling/"
    cp "$SRC/lib/"* "$d/.tooling/lib/" 2>/dev/null
    echo "$d"
}

# 見本の木 (= git の repo) に、 容量の検査の道具を写す
make_sample_repo() {
    local d
    d=$(mktemp -d)
    # 機械の全体の git の設定 (= hook と名前) は読まない。 見本の木の commit は試験の中だけの物
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 python3 "$SRC/tests/helpers/sample_tree.py" "$d" --git
    mkdir -p "$d/.tooling/lib" "$d/.tooling/startup" "$d/profile"
    cp "$SRC/startup/check-static-capacity.sh" "$SRC/startup/capacity-candidates.py" "$d/.tooling/startup/"
    cp "$SRC/lib/skill-listing.py" "$SRC/lib/tier_paths.py" "$SRC/lib/load_list.py" "$d/.tooling/lib/"
    printf 'x\n' > "$d/profile/profile.md"
    echo "$d"
}

fill() { # $1=file $2=バイト数
    head -c "$2" /dev/zero | tr '\0' 'a' > "$1"
}

add_skill() { # $1=repo $2=名前 $3=description のバイト数
    mkdir -p "$1/.claude/skills/$2"
    printf -- '---\ntitle: t\ndescription: %s\nwhen_to_use: w\n---\n' "$(head -c "$3" /dev/zero | tr '\0' 'a')" \
        > "$1/.claude/skills/$2/SKILL.md"
}

expect() { # $1=名前 $2=期待 exit $3=出力に含むべき語 (空なら見ない) $4=repo $5=script に渡す引数 (省略可)
    local out code
    out=$(cd "$4" && "$SH" .tooling/startup/check-static-capacity.sh ${5:-} 2>&1)
    code=$?
    if [ "$code" -ne "$2" ] || { [ -n "$3" ] && ! grep -q -- "$3" <<<"$out"; } || grep -q 'unbound variable' <<<"$out"; then
        echo "FAIL [$SH] $1 (exit=$code)"; sed 's/^/    /' <<<"$out"; fails=$((fails + 1))
    else
        echo "ok   [$SH] $1"
    fi
    rm -rf "$4"
}

# git に載らない階層 (= 無視される folder) を作り、 常時 load を溢れさせる
make_ignored_tier() { # $1=repo $2=階層名
    printf 'tiers/%s/\n' "$2" > "$1/.gitignore"
    mkdir -p "$1/tiers/$2/rules"
    : > "$1/tiers/$2/_README.md"
    head -c "$(( $(limit PROJECT_LIMIT) + 1000 ))" /dev/zero | tr '\0' 'a' > "$1/tiers/$2/rules/always.md"
}

# docs-check の容量の段だけを見る (= 他の段の FAIL は repo の作りが粗いので数えない)
expect_docs_check() { # $1=名前 $2=出力に含むべき行 (空なら FAIL 行が 0 件であること) $3=repo
    local out cap
    out=$(cd "$3" && "$SH" .tooling/docs-check/docs-check.sh 2>&1 | sed $'s/\033\\[[0-9;]*m//g')
    cap=$(sed -n '/capacity of every tier/,$p' <<<"$out" | grep '^  FAIL: ' || true)
    if { [ -n "$2" ] && ! grep -q -- "$2" <<<"$cap"; } || { [ -z "$2" ] && [ -n "$cap" ]; }; then
        echo "FAIL [$SH] $1"; sed 's/^/    /' <<<"$out" | tail -20; fails=$((fails + 1))
    else
        echo "ok   [$SH] $1"
    fi
    rm -rf "$3"
}

# 型の repo の形 (= git の根の 1 つ下の folder が agent の根) で、 git の根から呼んでも agent の根を数える
expect_nested() { # $1=名前 $2=git の根 (= agent の根は その下の src。 親と階層 p の両方を溢れさせておく)
    local out code
    out=$(cd "$2" && "$SH" src/.tooling/startup/check-static-capacity.sh 2>&1)
    code=$?
    if [ "$code" -ne 1 ] || ! grep -q -- "  - agent parent: " <<<"$out" || ! grep -q -- "  - tiers/p: " <<<"$out" \
        || grep -q "can't open file" <<<"$out"; then
        echo "FAIL [$SH] $1 (exit=$code)"; sed 's/^/    /' <<<"$out"; fails=$((fails + 1))
    else
        echo "ok   [$SH] $1"
    fi
    rm -rf "$2"
}

for SH in /bin/bash bash; do
    o=$(mktemp -d); r=$(make_repo); rm -rf "$r/.git"; mv "$r" "$o/src"; git -C "$o" init -q
    head -c "$PARENT_OVER" /dev/zero | tr '\0' 'a' > "$o/src/rules/always.md"
    mkdir -p "$o/src/tiers/p/rules"
    : > "$o/src/tiers/p/_README.md"
    head -c "$(( $(limit PROJECT_LIMIT) + 1000 ))" /dev/zero | tr '\0' 'a' > "$o/src/tiers/p/rules/always.md"
    expect_nested "agent の根が git の根の下でも、 script の在処の根の親と階層を数える" "$o"

    r=$(make_repo); add_skill "$r" big "$SKILLS_OVER"; add_skill "$r" small 10
    expect "skill の一覧だけが溢れる" 1 "agent parent skills listing" "$r"

    r=$(make_repo); head -c "$PARENT_OVER" /dev/zero | tr '\0' 'a' > "$r/rules/always.md"
    expect "常時 load だけが溢れる" 1 "agent parent: " "$r"

    r=$(make_repo); add_skill "$r" small 10
    expect "どちらも収まる" 0 "OK" "$r"

    # 紹介の file は根の load.txt の profile の行。 1 本ずつは収まり、 2 本を足すと溢れる
    r=$(make_repo); mkdir -p "$r/who"; printf 'profile who/a.md\nprofile who/b c.md\n' > "$r/load.txt"
    fill "$r/who/a.md" "$(( $(limit PARENT_LIMIT) / 2 + 500 ))"; fill "$r/who/b c.md" "$(( $(limit PARENT_LIMIT) / 2 + 500 ))"
    expect "profile の行の file は 2 本とも親の容量に数える" 1 "agent parent: $(( $(limit PARENT_LIMIT) + 1004 )) B" "$r"

    r=$(make_repo); printf 'profile who.md\n' > "$r/load.txt"; fill "$r/profile/profile.md" "$PARENT_OVER"; fill "$r/who.md" 10
    expect "profile の行が在れば、 profile/profile.md は数えない" 0 "OK" "$r"

    r=$(make_repo); rm "$r/profile/profile.md"
    expect "紹介の file が 1 本も無くても通る" 0 "OK" "$r"

    r=$(make_repo); printf '\377\376\n' > "$r/load.txt"
    expect "一覧が引けない時は、 数えずに赤で、 docs-check が拾う行を出す" 1 "^  - agent parent: 紹介の file の一覧が引けない" "$r"

    T3=tiers/p/tiers/s/tiers/t
    r=$(make_repo); mkdir -p "$r/$T3/rules"
    head -c "$SUB_OVER" /dev/zero | tr '\0' 'a' > "$r/$T3/rules/always.md"
    expect "3 段目の常時 load が溢れる" 1 "^  - $T3: " "$r"

    r=$(make_repo); mkdir -p "$r/$T3/.claude/skills/"
    add_skill "$r/$T3" big "$(( $(limit SKILLS_SUBPROJECT_LIMIT) + 1000 ))"
    expect "3 段目の skill の一覧が溢れる" 1 "$T3 skills listing" "$r"

    r=$(make_repo); mkdir -p "$r/tiers/p/rules"
    head -c "$(( $(limit PROJECT_LIMIT) + 1000 ))" /dev/zero | tr '\0' 'a' > "$r/tiers/p/rules/always.md"
    expect "commit の検査: git に載る階層が溢れたら止まる" 1 "tiers/p: " "$r" --commit

    r=$(make_repo); make_ignored_tier "$r" p
    expect "commit の検査: git に載らない階層だけが溢れたら通り、 WARN を出す" 0 "WARN tiers/p: .* B > .* B (その階層のタブが直す)" "$r" --commit

    r=$(make_repo); make_ignored_tier "$r" p; add_skill "$r/tiers/p" big "$(( $(limit SKILLS_PROJECT_LIMIT) + 1000 ))"
    expect "commit の検査: git に載らない階層の skill の一覧が溢れても通る" 0 "WARN tiers/p skills listing" "$r" --commit

    r=$(make_repo); make_ignored_tier "$r" p; head -c "$PARENT_OVER" /dev/zero | tr '\0' 'a' > "$r/rules/always.md"
    expect "commit の検査: 載らない階層が溢れていても、 載る親が溢れたら止まる" 1 "agent parent: " "$r" --commit

    r=$(make_repo); make_ignored_tier "$r" p
    expect "締めの検査 (--tier): 自分の階層の溢れは、 git に載らなくても止まる" 1 "tiers/p: " "$r" "--commit --tier tiers/p"

    r=$(make_repo); make_ignored_tier "$r" p
    expect "締めの検査 (--tier): ほかの階層の溢れでは止まらず、 WARN を出す" 0 "WARN tiers/p: " "$r" "--commit --tier tiers/q"

    r=$(make_repo); make_ignored_tier "$r" p
    expect "起動の検査 (引数なし): git に載らない階層の溢れも今までどおり赤" 1 "tiers/p: " "$r"

    r=$(make_docs_repo); make_ignored_tier "$r" p
    expect_docs_check "docs-check: git に載らない階層の溢れを FAIL で名指す" "FAIL: tiers/p: .* B > .* B" "$r"

    r=$(make_docs_repo)
    expect_docs_check "docs-check: 収まっていれば容量の FAIL は出ない" "" "$r"

    r=$(make_docs_repo); printf '\377\376\n' > "$r/load.txt"
    expect_docs_check "docs-check: 紹介の file の一覧が引けない時は FAIL" "FAIL: agent parent: " "$r"

    W=tiers/acme/tiers/inhouse/tiers/widget
    r=$(make_sample_repo); fill "$r/tiers/acme/rules/always.md" "$(( $(limit PROJECT_LIMIT) + 1000 ))"
    expect "見本の木: 根の直下の段の溢れは、 階層の path そのままの名前で赤" 1 "^  - tiers/acme: " "$r"

    r=$(make_sample_repo); fill "$r/tiers/acme/rules/always.md" "$SUB_OVER"
    expect "見本の木: 根の直下の段は、 下の段の上限を超えても収まる" 0 "OK" "$r"

    r=$(make_sample_repo); fill "$r/tiers/acme/tiers/inhouse/rules/always.md" "$SUB_OVER"
    expect "見本の木: 2 段目は下の段の上限" 1 "^  - tiers/acme/tiers/inhouse: " "$r"

    r=$(make_sample_repo); add_skill "$r/$W" big "$(( $(limit SKILLS_SUBPROJECT_LIMIT) + 1000 ))"
    expect "見本の木: 3 段目の skill の一覧の溢れも、 path そのままの名前" 1 "^  - $W skills listing: " "$r"

    r=$(make_sample_repo); fill "$r/tiers/vault/tiers/lab/rules/always.md" "$(( $(limit PROJECT_LIMIT) + 1000 ))"
    expect "見本の木: git が無視する段は、 commit の検査で WARN にとどまる" 0 "^WARN tiers/vault/tiers/lab: " "$r" --commit

    r=$(make_sample_repo); fill "$r/tiers/vault/tiers/lab/rules/always.md" "$(( $(limit PROJECT_LIMIT) + 1000 ))"
    expect "見本の木: 締めの検査は、 git が無視する段でも自分の階層の溢れで止まる" 1 "^  - tiers/vault/tiers/lab: " "$r" \
        "--commit --tier tiers/vault/tiers/lab"
done

# the candidates under an overflow: every section of the file over its limit, largest first, with its size in bytes and
# how often its rule fired and was broken (read from the registry and the journals' hit records)
verify() { # $1=name $2...=command that must succeed
    local name="$1"; shift
    if "$@"; then echo "ok   $name"; else echo "FAIL $name"; sed 's/^/    /' <<<"$out"; fails=$((fails + 1)); fi
}
in_order() { [ "$(grep -n -- "$1" <<<"$out" | head -1 | cut -d: -f1)" -lt "$(grep -n -- "$2" <<<"$out" | head -1 | cut -d: -f1)" ]; }
printed() { grep -qF -- "$1" <<<"$out"; }

r=$(make_repo); mkdir -p "$r/.tooling/rules" "$r/journal/2026-01-01"
cp "$SRC/rules/rule-hits-summary.py" "$r/.tooling/rules/"
{ printf '# rules\n\n### small\n\nshort\n\n### big\n\n'; head -c "$PARENT_OVER" /dev/zero | tr '\0' 'a'; printf '\n'; } \
    > "$r/rules/always.md"
printf '{"id": "R-000%s", "file": "rules/always.md", "heading": "%s", "path": "%s", "retired": false}\n' \
    1 small small 2 big big > "$r/rules/registry.jsonl"
printf '{"fired": ["R-0001"]}\n{"fired": ["R-0001"], "violated": [{"id": "R-0001", "by": "self"}]}\n' \
    > "$r/journal/2026-01-01/session-01-rule-hits.jsonl"
out=$(cd "$r" && bash .tooling/startup/check-static-capacity.sh 2>/dev/null)
small_bytes=$(printf '### small\n\nshort\n\n' | wc -c | tr -d ' ')
big_bytes=$(sed -n '/^### big$/,$p' "$r/rules/always.md" | wc -c | tr -d ' ')
verify "candidates: the large section with its size and no hits" \
    printed "$(printf '%5s B  発火  0  違反  0  rules/always.md :: big' "$big_bytes")"
verify "candidates: the small section with its size, hits and breaks" \
    printed "$(printf '%5s B  発火  2  違反  1  rules/always.md :: small' "$small_bytes")"
verify "candidates: largest first" in_order ':: big' ':: small'
rm -rf "$r"

# the skill listing of one tier: each skill's name, path, description and when to use it, and the listing's size in bytes
r=$(make_repo); mkdir -p "$r/tiers/p/.claude/skills/alpha" "$r/tiers/p/.claude/skills/beta"
printf -- '---\ndescription: first line\n  second line\nwhen_to_use: 使う時\n---\nbody\n' \
    > "$r/tiers/p/.claude/skills/alpha/SKILL.md"
printf -- '---\ndescription: only a description\n---\n' > "$r/tiers/p/.claude/skills/beta/SKILL.md"
out=$(cd "$r" && python3 .tooling/lib/skill-listing.py --list tiers/p/)
verify "listing: the tier and its number of skills" printed "skills: tiers/p (2 本"
verify "listing: name, path, folded description and when to use it" \
    printed '- alpha (`tiers/p/.claude/skills/alpha/SKILL.md`): first line second line - 使う時'
verify "listing: a skill without when_to_use" \
    printed '- beta (`tiers/p/.claude/skills/beta/SKILL.md`): only a description'
out=$(cd "$r" && python3 .tooling/lib/skill-listing.py tiers/p/.claude/skills/alpha/SKILL.md)
alpha_bytes=$(printf '%s' 'first line second line使う時' | wc -c | tr -d ' ')
verify "listing: the size is the bytes of the two listed fields" \
    printed "$(printf '%s\t%s' "$alpha_bytes" tiers/p/.claude/skills/alpha/SKILL.md)"
rm -rf "$r"

# 共有の file (= load.txt の `shared` の行) は、 在る時に親の合計へ数える
for SH in /bin/bash bash; do
    r=$(make_repo)
    printf 'shared rules/base.md\n' > "$r/load.txt"
    fill "$r/rules/base.md" "$PARENT_OVER"
    expect "a shared file counts in the parent total" 1 "  - agent parent: " "$r"
    r=$(make_repo)
    printf 'shared rules/base.md\n' > "$r/load.txt"
    printf '!rules/base.md  # not yet\n' > "$r/.synced-paths.txt"
    expect "a shared file the agent does not have counts nothing" 0 "static_capacity: OK" "$r"
done

echo "elapsed: $(( $(date +%s) - start ))s"
[ "$fails" -eq 0 ]
