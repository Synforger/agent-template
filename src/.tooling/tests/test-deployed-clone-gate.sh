#!/bin/bash
# test-deployed-clone-gate.sh - hooks/deployed_clone_gate.py が、 配備の clone (= 一覧の 2 列目) の中で打つ git の書く命令だけを打つ前に止め、
# 読むだけの git・本線の checkout を変えない git・clone の外 (`<clone>.worktrees/` の兄弟を含む)・一覧が無い時・壊れた入力は通すか。
# 作業の folder は payload の cwd・先行する `cd`・`git -C` の 3 つの道で決まり、 `--git-dir`・`--work-tree` も clone を指せば止める。
# 一覧の file は作り物 (`DEPLOYED_CLONES_FILE`)、 clone は作り物の git の folder で、 実機の一覧と clone は読まない。 hook の登録は本物の templates/claude-parent.json を読む。
#
#   bash .tooling/tests/test-deployed-clone-gate.sh
set -u
TOOLING="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${TOOLING}/hooks/deployed_clone_gate.py"
PROFILE="${TOOLING}/../templates/claude-parent.json"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0; fail=0
check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}

# 作り物の clone 4 つ (= 絶対 path・`~`・`$AGENT_PLATFORM_ROOT`・symlink 越し) と、 兄弟の worktree、 clone の外の folder
export HOME="${T}/home"
export AGENT_PLATFORM_ROOT="${T}/platform"
CLONE="${T}/clone"
HOME_CLONE="${HOME}/agent-platform/tools/home-clone"
ROOT_CLONE="${AGENT_PLATFORM_ROOT}/tools/root-clone"
LINK_CLONE="${T}/link-clone"
mkdir -p "${CLONE}/src/deep" "${HOME_CLONE}" "${ROOT_CLONE}" "${CLONE}.worktrees/a/src" "${T}/outside" "${T}/real-link-clone"
for folder in "${CLONE}" "${HOME_CLONE}" "${ROOT_CLONE}" "${T}/real-link-clone"; do git init -q "${folder}"; done
ln -s "${T}/real-link-clone" "${LINK_CLONE}"
LIST="${T}/deployed-clones.txt"
cat > "${LIST}" <<EOF
# 作り物の一覧
plain       ${CLONE}  develop
home        ~/agent-platform/tools/home-clone  develop  tiers/x
root        \$AGENT_PLATFORM_ROOT/tools/root-clone  develop
braced      \${AGENT_PLATFORM_ROOT}/tools/root-clone  develop
linked      ${LINK_CLONE}  develop
short-line-with-no-clone-column
EOF
export DEPLOYED_CLONES_FILE="${LIST}"

# hook を 1 回呼ぶ: <命令> [cwd] [道具] [event]
hook() {
    jq -cn --arg c "$1" --arg cwd "${2:-${T}/outside}" --arg tool "${3:-Bash}" --arg e "${4:-PreToolUse}" \
        '{hook_event_name: $e, session_id: "s-1", tool_name: $tool, cwd: $cwd, tool_input: {command: $c}}' \
        | python3 "${HOOK}"
}
stopped() { grep -qF '"permissionDecision": "deny"'; }
silent() { [ -z "$(cat)" ]; }
stops() { stopped < <(hook "$1" "${2:-${T}/outside}"); }
passes() { silent < <(hook "$1" "${2:-${T}/outside}"); }
says() { hook "$1" "${2:-${T}/outside}" | jq -r '.hookSpecificOutput.permissionDecisionReason' | grep -qF "$3"; }

# --- 止まる例: cwd が clone の根か下 -----------------------------------------------------------------------------------
stop_count=0
while IFS= read -r command; do
    stop_count=$((stop_count + 1))
    check "止める (cwd = clone): ${command}" stops "${command}" "${CLONE}"
done <<'EOF'
git pull --ff-only
git pull
git pull origin develop
git merge origin/develop
git checkout develop
git checkout -- file.txt
git switch -c topic
git reset --hard origin/develop
git rebase origin/develop
git cherry-pick abc1234
git revert HEAD
git restore file.txt
git commit -m "x"
git commit --amend
git stash
git stash pop
git stash push -m x
git am patch.mbox
git apply patch.diff
git clean -fd
git push origin develop
git add file.txt
git rm file.txt
git mv a b
git tag v1
git submodule update
git gc
git up
git remote add other https://example.invalid/x.git
git remote remove origin
git remote update
git config user.name someone
git config --unset user.name
git config --add x.y z
git branch topic
git branch -m old new
git branch -D topic -m old
git worktree move a b
git worktree lock a
git reflog expire --all
git reflog delete HEAD@{1}
git -c core.pager=cat pull
git --no-pager pull
git -c a=b -c c=d pull --ff-only
git fetch origin && git pull --ff-only
git status; git merge x
git status | head -3 && git reset --hard
echo ok || git pull
sudo git pull
env FOO=1 git pull
FOO=1 git pull
command git pull
/usr/bin/git pull
bash -c 'git pull --ff-only'
sh -c "echo a; git merge x"
eval "git reset --hard"
echo $(git pull)
echo `git checkout x`
(git pull)
if git pull; then echo ok; fi
for i in 1 2; do git pull; done
git pull # a comment
EOF

# --- 止まる例: cwd は clone の外で、 先行する cd か git -C が clone を指す ------------------------------------------------
cd_stop() { # <命令>
    stop_count=$((stop_count + 1))
    check "止める (cd / -C): $1" stops "$1" "${T}/outside"
}
cd_stop "cd ${CLONE} && git pull --ff-only"
cd_stop "cd ${CLONE}; git pull --ff-only"
cd_stop "cd \"${CLONE}\" && git pull"
cd_stop "cd ${CLONE}/src && git pull"
cd_stop "cd ${CLONE}/src/deep && cd .. && git pull"
cd_stop "cd ${T} && cd clone && git pull"
cd_stop "cd ${T} && git -C clone pull"
cd_stop "cd ${CLONE}.worktrees/a && cd ${CLONE} && git pull"
cd_stop "cd ${CLONE}.worktrees/a && cd ../../clone && git pull"
cd_stop "pushd ${CLONE} && git pull"
cd_stop "cd ${CLONE} && git fetch && git pull"
cd_stop "cd ${CLONE} && bash -c 'git pull'"
cd_stop "cd ${CLONE} && echo \$(git pull)"
cd_stop "git -C ${CLONE} pull --ff-only"
cd_stop "git -C ${CLONE} merge x"
cd_stop "git -C ${CLONE} checkout develop"
cd_stop "git -C ${CLONE} commit -m x"
cd_stop "git -C ${CLONE}/src pull"
cd_stop "git -C ${CLONE}/src/deep -C .. pull"
cd_stop "git -C ${T} -C clone pull"
cd_stop "git -c a=b -C ${CLONE} pull"
cd_stop "git -C \"${CLONE}\" reset --hard"
cd_stop "git -C ${CLONE} log && git -C ${CLONE} pull"
cd_stop "git -C ${CLONE}.worktrees/a log && git -C ${CLONE} pull"
cd_stop "sudo git -C ${CLONE} pull"
cd_stop "git --git-dir=${CLONE}/.git pull"
cd_stop "git --git-dir ${CLONE}/.git pull"
cd_stop "git --work-tree=${CLONE} pull"
cd_stop "git --work-tree ${CLONE} checkout x"
cd_stop "git --git-dir=${CLONE}/.git --work-tree=${CLONE} reset --hard"
cd_stop "GIT_DIR=${CLONE}/.git git pull"
cd_stop "GIT_WORK_TREE=${CLONE} git pull"
cd_stop "cd ${T} && git --git-dir=clone/.git pull"
cd_stop "git -C ${HOME_CLONE} pull"
cd_stop "git -C ~/agent-platform/tools/home-clone pull"
cd_stop "cd ~/agent-platform/tools/home-clone && git pull --ff-only"
cd_stop "git -C ${ROOT_CLONE} pull"
cd_stop "git -C \$AGENT_PLATFORM_ROOT/tools/root-clone pull"
cd_stop "git -C \"\${AGENT_PLATFORM_ROOT}/tools/root-clone\" pull"
cd_stop "cd \$AGENT_PLATFORM_ROOT/tools/root-clone && git pull"
cd_stop "git -C ${LINK_CLONE} pull"
cd_stop "git -C ${T}/real-link-clone pull"
cd_stop "cd ${T}/real-link-clone/ && git pull"
check "止める (cwd が兄弟でも -C が clone を指す)" stops "git -C ${CLONE} pull" "${CLONE}.worktrees/a"
check "止める (cwd が兄弟でも cd が clone に戻る)" stops "cd ${CLONE} && git pull" "${CLONE}.worktrees/a"
check "止める (cwd が clone の下の深い所)" stops "git pull" "${CLONE}/src/deep"
check "止める (cwd が symlink 越しの clone)" stops "git pull" "${LINK_CLONE}"
check "止める (cwd が ~ の clone)" stops "git pull" "${HOME_CLONE}"
check "止める (cwd が \$AGENT_PLATFORM_ROOT の clone)" stops "git pull" "${ROOT_CLONE}"

# --- 通る例: clone の中でも読む形と、 本線の checkout を変えない形 ---------------------------------------------------------
pass_count=0
passing() { # <説明> <命令> [cwd]
    pass_count=$((pass_count + 1))
    check "通す: $1" passes "$2" "${3:-${CLONE}}"
}
while IFS= read -r command; do
    pass_count=$((pass_count + 1))
    check "通す (cwd = clone): ${command}" passes "${command}" "${CLONE}"
done <<'EOF'
git show HEAD
git show HEAD:README.md
git fetch
git fetch origin develop
git fetch --prune origin
git log
git log --oneline -5 origin/develop
git diff
git diff HEAD~1 -- file.txt
git status
git status --short
git rev-parse HEAD
git rev-parse --abbrev-ref HEAD
git ls-files
git ls-tree HEAD
git cat-file -p HEAD
git grep -n foo
git blame file.txt
git describe --tags
git merge-base HEAD origin/develop
git rev-list --count HEAD..origin/develop
git for-each-ref refs/heads
git shortlog -sn
git ls-remote origin
git show-ref
git help pull
git version
git --version
git
git reflog
git reflog show HEAD
git reflog -n 5
git reflog HEAD
git remote
git remote -v
git remote show origin
git remote get-url origin
git config --get remote.origin.url
git config --get-all remote.origin.fetch
git config --get-regexp 'remote\..*'
git config --list
git config -l
git config get user.name
git config list
git config user.name
git config --local --get user.name
git branch
git branch -a
git branch -r
git branch -vv
git branch --list
git branch --list 'feature/*'
git branch --show-current
git branch --contains HEAD
git branch -r --contains abc1234
git branch --merged origin/develop
git branch -a --sort=-committerdate
git branch -d fix/merged
git branch -D fix/merged
git branch --delete --force fix/a fix/b
git worktree add ../clone.worktrees/topic -b topic origin/develop
git worktree list
git worktree prune
git worktree remove ../clone.worktrees/topic
git stash list
git -C . status
git -c core.pager=cat log
git --no-pager log -3
git fetch origin && git log HEAD..origin/develop
git status && git diff && git show HEAD
git show HEAD | head -5
git log | grep -c fix
sudo git status
bash -c 'git log -1'
echo $(git rev-parse HEAD)
for i in 1 2; do git show HEAD; done
git --git-dir=.git log
GIT_DIR=.git git show HEAD
EOF
cd_pass() { # <説明> <命令> [cwd]
    pass_count=$((pass_count + 1))
    check "通す (cd / -C): $1" passes "$1" "${T}/outside"
}
cd_pass "cd ${CLONE} && git show HEAD"
cd_pass "cd ${CLONE} && git fetch && git log"
cd_pass "git -C ${CLONE} show HEAD"
cd_pass "git -C ${CLONE} fetch origin develop"
cd_pass "git -C ${CLONE} log --oneline -3"
cd_pass "git -C ${CLONE} worktree add ${CLONE}.worktrees/topic -b topic origin/develop"
cd_pass "git -C ${CLONE} status && git -C ${CLONE} diff"
cd_pass "git --git-dir=${CLONE}/.git log"
cd_pass "git --git-dir=${CLONE}/.git --work-tree=${CLONE} status"
cd_pass "git -C ${HOME_CLONE} status"
cd_pass "git -C ~/agent-platform/tools/home-clone fetch"
cd_pass "git -C \$AGENT_PLATFORM_ROOT/tools/root-clone log"
cd_pass "git -C ${LINK_CLONE} show HEAD"

# --- 通る例: clone の外 (兄弟の worktree・ほかの folder) --------------------------------------------------------------------
passing "cwd が兄弟の worktree の中で git pull" "git pull" "${CLONE}.worktrees/a"
passing "cwd が兄弟の worktree の下で git checkout" "git checkout topic" "${CLONE}.worktrees/a/src"
passing "cwd が兄弟の worktree の中で git commit" "git commit -m x" "${CLONE}.worktrees/a"
passing "cwd が兄弟の worktree の中で git reset --hard" "git reset --hard origin/develop" "${CLONE}.worktrees/a"
passing "cd で兄弟の worktree に入る" "cd ${CLONE}.worktrees/a && git pull" "${T}/outside"
passing "cd で兄弟の worktree の下に入る" "cd ${CLONE}.worktrees/a/src && git merge x" "${T}/outside"
passing "git -C で兄弟の worktree を指す" "git -C ${CLONE}.worktrees/a pull --ff-only" "${T}/outside"
passing "git -C で兄弟の worktree を指す (cwd は clone)" "git -C ${CLONE}.worktrees/a checkout x" "${CLONE}"
passing "cd で兄弟へ出てから clone でない所を指す" "cd ${CLONE}.worktrees/a && git commit -m x" "${CLONE}"
passing "clone から外へ cd してから書く" "cd .. && git pull" "${CLONE}"
passing "clone から外へ cd してから書く (絶対 path)" "cd ${T}/outside && git pull" "${CLONE}"
passing "clone から外へ cd してから書く (cd のあと git -C で外)" "cd ${CLONE} && git -C ${T}/outside pull" "${T}/outside"
passing "名前が前方一致するだけの兄弟 (clone-other)" "git -C ${CLONE}-other pull" "${T}/outside"
passing "cwd が clone の外の folder で git pull" "git pull" "${T}/outside"
passing "cwd が clone の外の folder で git commit" "git commit -m x" "${T}/outside"
passing "cwd が clone の親の folder" "git pull" "${T}"
passing "git の語を引数に持つだけの命令" "echo git pull" "${CLONE}"
passing "引用符の中の git pull" "grep 'git pull' file.txt" "${CLONE}"
passing "引用符の中の git pull (二重)" "echo \"git reset --hard\"" "${CLONE}"
passing "commit message の中の git pull の語" "echo run git pull" "${CLONE}"
passing "heredoc の本文の git pull" "$(printf "cat <<'TEXT'\ngit pull\nTEXT")" "${CLONE}"
passing "注釈の中の git pull" "ls # git pull" "${CLONE}"
passing "git でない命令" "ls -la" "${CLONE}"
passing "空の命令" "" "${CLONE}"
passing "解けない変数の path (= 読めないので通す)" "cd \$UNKNOWN_FOLDER && git pull" "${T}/outside"
passing "解けない変数の git -C (= 読めないので通す)" "git -C \$UNKNOWN_FOLDER pull" "${T}/outside"
passing "引用符が閉じない命令は落とさずに通す" "echo 'git pull" "${CLONE}"

# --- 一覧が使えない時は何も止めない ---------------------------------------------------------------------------------------
no_list() { # <説明> <一覧の file>
    pass_count=$((pass_count + 1))
    check "通す: $1" silent < <(DEPLOYED_CLONES_FILE="$2" hook "git pull" "${CLONE}")
}
: > "${T}/empty.txt"
printf '# コメントだけ\n\nname-only\n' > "${T}/comments.txt"
mkdir -p "${T}/a-folder.txt"
no_list "一覧の file が無い" "${T}/no-such-list.txt"
no_list "一覧が空" "${T}/empty.txt"
no_list "一覧がコメントと 1 列の行だけ" "${T}/comments.txt"
no_list "一覧が file でなく folder" "${T}/a-folder.txt"
printf 'other  %s/outside  develop\n' "${T}" > "${T}/other.txt"
no_list "一覧にこの clone が無い" "${T}/other.txt"
pass_count=$((pass_count + 1)); check "通す: 一覧の file が既定の場所に無い (= 環境変数が空)" silent < <(DEPLOYED_CLONES_FILE= hook "git pull" "${T}/outside")
printf '\xff\xfe\x00broken\n' > "${T}/binary.txt"
no_list "一覧が文字として読めない" "${T}/binary.txt"

# --- 道具・event が違う / 壊れた入力 -------------------------------------------------------------------------------------
pass_count=$((pass_count + 1)); check "通す: Bash でない道具" silent < <(hook "git pull" "${CLONE}" Monitor)
pass_count=$((pass_count + 1)); check "通す: PreToolUse でない event" silent < <(hook "git pull" "${CLONE}" Bash PostToolUse)
pass_count=$((pass_count + 1)); check "通す: 壊れた JSON" silent < <(echo '{broken' | python3 "${HOOK}")
pass_count=$((pass_count + 1)); check "通す: 命令が無い入力" silent < <(echo '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{}}' | python3 "${HOOK}")
pass_count=$((pass_count + 1)); check "通す: tool_input が無い入力" silent < <(echo '{"hook_event_name":"PreToolUse","tool_name":"Bash"}' | python3 "${HOOK}")
pass_count=$((pass_count + 1)); check "通す: 空の入力" silent < <(printf '' | python3 "${HOOK}")
check "cwd が無い入力でも落とさない (= hook を打った folder から読む)" test "$(echo '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"git status"}}' | python3 "${HOOK}")" = ""

# --- 止めた時の文: 何を・なぜ・代わりの手 (a)(b) を 4 行で言う ----------------------------------------------------------------
check "文は 4 行" test "$(hook 'git pull --ff-only' "${CLONE}" | jq -r '.hookSpecificOutput.permissionDecisionReason' | wc -l | tr -d ' ')" -eq 4
check "文に止めた形" says 'git pull --ff-only' "${CLONE}" '`git pull`'
check "文に当たった clone" says 'git pull' "${CLONE}" "${CLONE}"
check "文に本番が動く code だと言う理由" says 'git pull' "${CLONE}" '本番が動く code'
check "文に build と再起動が無いまま変わる事" says 'git pull' "${CLONE}" 'build と再起動の無いまま'
check "文の代わり (a) は兄弟の worktree" says 'git pull' "${CLONE}" "(a) 直すのは \`${CLONE}.worktrees/\` に切った worktree"
check "文の代わり (b) は platform update" says 'git pull' "${CLONE}" '(b) 本番へ今すぐ載せる時は `$AGENT_PLATFORM_ROOT/manifest/bin/platform update`'
check "別名の副命令も形をそのまま言う" says 'git up' "${CLONE}" '`git up`'
check "~ で宣言した clone は解いた path を言う" says 'git -C ~/agent-platform/tools/home-clone reset --hard' "${T}/outside" "${HOME_CLONE}.worktrees/"
check "止める時の出力は 1 つの JSON で hookEventName が PreToolUse" python3 -c '
import json, sys
out = json.loads(sys.stdin.read())["hookSpecificOutput"]
sys.exit(0 if out["hookEventName"] == "PreToolUse" and out["permissionDecision"] == "deny" else 1)
' < <(hook "git pull" "${CLONE}")

# --- 掛かる時間: 判定は数秒以内 ----------------------------------------------------------------------------------------------
started=$(date +%s)
hook "git pull" "${CLONE}" >/dev/null
check "止める判定は 5 秒以内 (= $(( $(date +%s) - started )) 秒)" test $(( $(date +%s) - started )) -lt 5

# --- 配線: 本物の claude-parent.json の PreToolUse (Bash) だけに 1 本ある ---------------------------------------------------------
check "PreToolUse の Bash から hook を 1 本だけ呼び、 ほかの event には無い" python3 - "${PROFILE}" <<'PY'
import json, re, sys
hooks = json.load(open(sys.argv[1]))["settings"]["hooks"]
found = [entry for entry in hooks.get("PreToolUse", []) for hook in entry["hooks"] if "deployed_clone_gate.py" in hook["command"]]
if len(found) != 1 or not re.fullmatch(found[0].get("matcher", ""), "Bash") or re.fullmatch(found[0]["matcher"], "Monitor"):
    sys.exit(1)
for event, entries in hooks.items():
    if event != "PreToolUse" and any("deployed_clone_gate.py" in hook["command"] for entry in entries for hook in entry["hooks"]):
        sys.exit(1)
PY

echo "deployed-clone-gate: ${pass} passed, ${fail} failed (止まる例 ${stop_count}・通る例 ${pass_count})"
[ "${fail}" -eq 0 ]
