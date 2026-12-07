#!/bin/bash
# The test of .tooling/local-ci/machine_wide_deps.py (step D of synced-paths-check.sh). Builds a made-up template
# tree with marked and unmarked files and checks that an unmarked file leaning on a marked path is named, and that a
# marked file leaning on a marked one, an unmarked file leaning on an unmarked one, a comment, a docstring and a line
# that tests for the file first are not.
#
#   bash .tooling/local-ci/test-machine-wide-deps.sh   (called by `task ci`)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

check() { # <what> <command...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
named() { grep -qxF "  FAIL: $1" "${T}/out"; }
not_named() { ! grep -qF "  FAIL: $1:" "${T}/out"; }

R="${T}/repo"
S="${R}/src/.tooling"
mkdir -p "${R}/.tooling/local-ci" "${S}/lib" "${S}/hooks" "${S}/startup" "${S}/tests" "${S}/kit/inner" "${R}/src/.githooks"
cp "${HERE}/machine_wide_deps.py" "${R}/.tooling/local-ci/"

cat > "${R}/.synced-paths.txt" <<'EOF'
# a comment line names .tooling/lib/marked_lib.py and is not an entry
.tooling/lib/marked_lib.py   # @machine-wide the hook reads it
.tooling/hooks/marked_hook.py   # @machine-wide the account's settings call it
.tooling/kit/   # @machine-wide a marked folder
.tooling/lib/plain_lib.py
.tooling/lib/by_import.py
.tooling/lib/by_import_list.py
.tooling/lib/by_import_module.py
.tooling/lib/quiet.py
.tooling/startup/by_path.sh
.tooling/startup/by_folder.sh
.tooling/startup/by_heredoc.sh
.tooling/startup/quiet.sh
.tooling/tests/test-marked.sh   # @machine-wide the hook's test
.githooks/pre-commit
!.tooling/lib/kept_out.py   # the derivation owns it
EOF

# marked files leaning on marked files: not named
printf 'VALUE = 1\n' > "${S}/lib/marked_lib.py"
printf 'from marked_lib import VALUE\n' > "${S}/hooks/marked_hook.py"
printf 'python3 "$(dirname "$0")/../hooks/marked_hook.py"\n' > "${S}/tests/test-marked.sh"
printf 'import marked_lib\n' > "${S}/kit/inner/tool.py"
# unmarked files leaning on unmarked files: not named
printf 'PLAIN = 1\n' > "${S}/lib/plain_lib.py"
printf 'from marked_lib import x\n' > "${S}/lib/kept_out.py"
# unmarked files leaning on marked paths: named
printf '"""Reads a value."""\nfrom plain_lib import PLAIN\nfrom marked_lib import VALUE\n' > "${S}/lib/by_import.py"
printf 'import os, marked_lib as m\n' > "${S}/lib/by_import_list.py"
printf 'import importlib\nhook = importlib.import_module("marked_hook")\n' > "${S}/lib/by_import_module.py"
printf '#!/bin/bash\nset -u\npython3 "${ROOT}/.tooling/hooks/marked_hook.py" --x\n' > "${S}/startup/by_path.sh"
printf 'ls "${ROOT}/.tooling/kit/"\n' > "${S}/startup/by_folder.sh"
printf 'python3 - <<PY\nfrom marked_hook import main\nPY\n' > "${S}/startup/by_heredoc.sh"
printf '#!/bin/sh\nexec python3 .tooling/hooks/marked_hook.py\n' > "${R}/src/.githooks/pre-commit"
# unmarked files that only mention a marked path, or test for it first: not named
cat > "${S}/lib/quiet.py" <<'EOF'
"""The hook `hooks/marked_hook.py` writes what this reads; `marked_lib.py` holds the value."""
import os

# marked_lib.py is not imported here


def run() -> None:
    """Calls marked_hook.py only when it is there."""
    if os.path.isfile(os.path.join("hooks", "marked_hook.py")):
        pass
EOF
cat > "${S}/startup/quiet.sh" <<'EOF'
# the hook .tooling/hooks/marked_hook.py writes the record
echo "#$#" # .tooling/lib/marked_lib.py
f="${ROOT}/.tooling/hooks/marked_hook.py"; [ -f "$f" ] || exit 0; exec python3 "$f"
[ -e "${ROOT}/.tooling/lib/marked_lib.py" ] && echo there
EOF

python3 "${R}/.tooling/local-ci/machine_wide_deps.py" > "${T}/out" 2>&1
status=$?
check "an unmarked file leaning on a marked path turns it red" [ "${status}" -eq 1 ]
check "from <marked> import is named with its line" named ".tooling/lib/by_import.py:3 uses .tooling/lib/marked_lib.py"
check "import <list> holding a marked module is named" named ".tooling/lib/by_import_list.py:1 uses .tooling/lib/marked_lib.py"
check "import_module(\"<marked>\") is named" named ".tooling/lib/by_import_module.py:2 uses .tooling/hooks/marked_hook.py"
check "a marked path written in a shell file is named" named ".tooling/startup/by_path.sh:3 uses .tooling/hooks/marked_hook.py"
check "a marked folder written in a shell file is named" named ".tooling/startup/by_folder.sh:1 uses .tooling/kit/"
check "an import in a here-document is named" named ".tooling/startup/by_heredoc.sh:2 uses .tooling/hooks/marked_hook.py"
check "a script without a suffix is read by its first line" named ".githooks/pre-commit:2 uses .tooling/hooks/marked_hook.py"
check "the unmarked file importing an unmarked one is named only for the marked import" not_named ".tooling/lib/by_import.py:2"
check "a marked file leaning on a marked file is not named" not_named ".tooling/hooks/marked_hook.py"
check "a marked test naming a marked hook is not named" not_named ".tooling/tests/test-marked.sh"
check "a file in a marked folder is not named" not_named ".tooling/kit/inner/tool.py"
check "a path kept out with ! is not read" not_named ".tooling/lib/kept_out.py"
check "a Python docstring, comment and line testing for the file first are not named" not_named ".tooling/lib/quiet.py"
check "a shell comment, a trailing comment and a line testing for the file first are not named" not_named ".tooling/startup/quiet.sh"
check "every finding is listed (7 lines in all)" [ "$(grep -c 'FAIL:' "${T}/out")" -eq 7 ]

# the same tree without the unmarked files that lean on marked paths is green
rm "${S}/lib/by_import.py" "${S}/lib/by_import_list.py" "${S}/lib/by_import_module.py" "${S}/startup/by_path.sh" \
    "${S}/startup/by_folder.sh" "${S}/startup/by_heredoc.sh" "${R}/src/.githooks/pre-commit"
python3 "${R}/.tooling/local-ci/machine_wide_deps.py" > "${T}/out" 2>&1
check "a tree where only marked files lean on marked paths is green" [ $? -eq 0 ]
check "a green tree prints nothing" [ ! -s "${T}/out" ]

echo "test-machine-wide-deps: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
