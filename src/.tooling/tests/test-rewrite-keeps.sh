#!/bin/bash
# Tests docs-check/check-rewrite-keeps.py against a committed rule file three levels deep: a change of wording passes;
# a change of any code span, quote, date, URL or speaker is printed and exits 1; and a heading whose words alone
# changed is carried into the registry of that tier with --update-registry, also when the body changed with it,
# as long as the headings keep their number and levels.
#
#   bash .tooling/tests/test-rewrite-keeps.sh   (called by the template's `task ci`)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; echo "${out:-}"; fi
}
has() { grep -qF -- "$1" <<< "${out}"; }

export GIT_CONFIG_GLOBAL="${T}/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "${GIT_CONFIG_GLOBAL}"

R="${T}/agent"
DEEP="projects/p/subprojects/s"
FILE="${DEEP}/rules/always.md"
mkdir -p "${R}/.tooling/docs-check" "${R}/.tooling/lib" "${R}/${DEEP}/rules" "${R}/rules"
cp "${SRC}/docs-check/check-rewrite-keeps.py" "${R}/.tooling/docs-check/"
cp "${SRC}/lib/tier_paths.py" "${R}/.tooling/lib/"

write() { # <heading> <first words> <command> <quote> <date> <url> <speaker>
    printf '# rules\n\n## top\n\n### %s\n\n- %s `%s` 「%s」 %s %s [%s]\n' "$@" > "${R}/${FILE}"
}
original() { write "basics" "Commit with" "git commit" "small steps" "2026-01-02" "https://example.com/a" "operator"; }
original
registry_row() { # <id> <file>
    printf '{"id": "%s", "file": "%s", "heading": "basics", "path": "top > basics", "retired": false}\n' "$1" "$2"
}
registry_row S-0001 "${FILE}" > "${R}/${DEEP}/rules/registry.jsonl"
registry_row R-0001 "rules/always.md" > "${R}/rules/registry.jsonl"
git -C "${R}" init -q
git -C "${R}" add -A
git -C "${R}" -c user.name=t -c user.email=t@example.invalid commit -q -m first

run() {
    out="$(cd "${R}" && python3 .tooling/docs-check/check-rewrite-keeps.py "$@" "${FILE}" 2>&1)"
    code=$?
}

write "basics" "Please commit using" "git commit" "small steps" "2026-01-02" "https://example.com/a" "operator"
run
check "a change of wording exits 0" [ "${code}" -eq 0 ]
check "a change of wording is reported as the same" has "same: ${FILE}"

differs() { # <kind> <write arguments...>
    local kind="$1"
    shift
    write "basics" "Commit with" "$@"
    run
    check "a changed ${kind} exits 1" [ "${code}" -eq 1 ]
    check "the lost ${kind} is printed" has "lost ${kind} x1"
    check "the added ${kind} is printed" has "added ${kind} x1"
}
differs code "git commit -a" "small steps" "2026-01-02" "https://example.com/a" "operator"
differs quote "git commit" "big steps" "2026-01-02" "https://example.com/a" "operator"
differs date "git commit" "small steps" "2026-01-03" "https://example.com/a" "operator"
differs url "git commit" "small steps" "2026-01-02" "https://example.com/b" "operator"
differs speaker "git commit" "small steps" "2026-01-02" "https://example.com/a" "reader"

write "the basics" "Commit with" "git commit" "small steps" "2026-01-02" "https://example.com/a" "operator"
run --update-registry
check "a heading whose words alone changed exits 0" [ "${code}" -eq 0 ]
check "the renamed heading is printed" has "heading ### basics -> the basics"
out="$(cat "${R}/${DEEP}/rules/registry.jsonl")"
check "the tier's registry row takes the new heading and keeps its id" \
    has '{"id": "S-0001", "file": "'"${FILE}"'", "heading": "the basics", "path": "top > the basics", "retired": false}'
out="$(cat "${R}/rules/registry.jsonl")"
check "the root registry is left alone" has '"heading": "basics"'

# the words of the heading and the body both change: the body still differs, the id still follows the heading
# (the registry row is put back to the committed heading, which the run compares against)
registry_row S-0001 "${FILE}" > "${R}/${DEEP}/rules/registry.jsonl"
write "commit rules" "Commit with" "git commit -a" "small steps" "2026-01-02" "https://example.com/a" "operator"
run --update-registry
check "a heading rewritten with its body exits 1" [ "${code}" -eq 1 ]
check "the body's change is still printed" has "lost code x1"
out="$(cat "${R}/${DEEP}/rules/registry.jsonl")"
check "the registry row follows a heading rewritten with its body" \
    has '{"id": "S-0001", "file": "'"${FILE}"'", "heading": "commit rules", "path": "top > commit rules", "retired": false}'

# a heading added: the headings no longer pair by position, so the registry is left alone
printf '# rules\n\n## top\n\n### other\n\n### more\n' > "${R}/${FILE}"
before="$(cat "${R}/${DEEP}/rules/registry.jsonl")"
run --update-registry
check "a changed number of headings is a difference" has "heading structure changed"
check "a changed number of headings leaves the registry alone" [ "$(cat "${R}/${DEEP}/rules/registry.jsonl")" = "${before}" ]

echo "test-rewrite-keeps: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
