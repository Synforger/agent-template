#!/bin/bash
# .tooling/lib/claude-launch.py の test。 作り物の HOME とエージェントの folder (= 入口と本体の写しを置く) で、 発話から決まる階層・口座と、
# claude (= 身代わり) に渡る引数と環境変数を確かめる。
#
#   bash .tooling/tests/test-claude-launch.sh
set -uo pipefail

TOOLING="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
T="$(cd -P "${T}" && pwd)"
pass=0
fail=0
# 本体は作り物のエージェントの folder に写して呼ぶ (= 根は起動の file の置き場で決まる)。 入口 (= agent ごとに旗を
# 足してよい shell) は最後に 1 件だけ、 渡した引数が claude まで届く事を見る
LAUNCH="${T}/agent/.tooling/lib/claude-launch.py"
ENTRY="${T}/agent/.tooling/claude-launch.sh"

check() { # <説明> <コマンド...>
    local what="$1"
    shift
    if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: ${what}"; fi
}
has() { grep -qxF -- "$2" "$1"; }
lacks() { ! grep -qxF -- "$2" "$1"; }
lacks_text() { ! grep -qF -- "$2" "$1"; }

# `projects/` と `subprojects/` の下の folder は `_README.md` が在って段になる。 試験は folder を作るだけなので、 起動の前に置く
add_readmes() {
    [ -n "${AS_BUILT:-}" ] && return 0
    find "${T}/agent" -type d \( -name projects -o -name subprojects \) -not -path '*/.git/*' 2> /dev/null |
        while IFS= read -r holder; do
            for tier in "${holder}"/*/; do
                [ -d "${tier}" ] && : > "${tier}_README.md"
            done
        done
}

setup() {
    rm -rf "${T}/home" "${T}/agent" "${T}/out"
    mkdir -p "${T}/home/.claude" "${T}/agent/projects/_template-project" "${T}/agent/projects/Client" \
        "${T}/agent/projects/ClientApp/subprojects/viewer" "${T}/agent/projects/家計/subprojects/_x" "${T}/out"
    printf '{"fastMode": true, "theme": "dark"}\n' > "${T}/home/.claude/settings.json"
    mkdir -p "${T}/agent/.tooling/lib"
    cp "${TOOLING}/claude-launch.sh" "${T}/agent/.tooling/"
    cp "${TOOLING}/lib/claude-launch.py" "${TOOLING}/lib/tier_paths.py" "${T}/agent/.tooling/lib/"
    # claude の身代わり: 引数を 1 行ずつ、 環境変数を別 file に記録する。
    cat > "${T}/claude" <<'SH'
#!/bin/sh
printf '%s\n' "$@" > "${OUT}/args"
printf 'AGENT_ROOT=%s\n' "${AGENT_ROOT-unset}" > "${OUT}/root"
printf 'AGENT_TIER=%s\nCLAUDE_CONFIG_DIR=%s\nGUARD_WORK_FOLDER=%s\nPWA_NOTE=%s\nAGENT_CHILD=%s\n' "${AGENT_TIER-unset}" \
    "${CLAUDE_CONFIG_DIR-unset}" "${GUARD_WORK_FOLDER-unset}" "${PWA_NOTE-unset}" "${AGENT_CHILD-unset}" > "${OUT}/env"
printf 'VIRTUAL_ENV=%s\nUV_PROJECT_ENVIRONMENT=%s\nPATH=%s\n' "${VIRTUAL_ENV-unset}" "${UV_PROJECT_ENVIRONMENT-unset}" "${PATH}" >> "${OUT}/env"
printf 'ANTHROPIC_API_KEY=%s\nANTHROPIC_AUTH_TOKEN=%s\n' "${ANTHROPIC_API_KEY-unset}" "${ANTHROPIC_AUTH_TOKEN-unset}" >> "${OUT}/env"
printf 'CHILD_PROFILE_ENV=%s\nPARENT_PROFILE_ENV=%s\n' "${CHILD_PROFILE_ENV-unset}" "${PARENT_PROFILE_ENV-unset}" >> "${OUT}/env"
SH
    chmod +x "${T}/claude"
    add_readmes
}

launch() { # 引数は launcher へ。 標準入力は端末の 1 行の代わり
    add_readmes
    env -u CLAUDE_CONFIG_DIR -u PWA_SID -u AGENT_TIER -u GUARD_WORK_FOLDER -u AGENT_CHILD HOME="${T}/home" AGENT_ROOT="${T}/elsewhere" \
        AGENT_CLAUDE_BIN="${T}/claude" OUT="${T}/out" python3 "${LAUNCH}" "$@" 2> "${T}/out/stderr"
}

# --- 呼び手の道具の Python の環境は渡さない ---------------------------------------------

setup
printf 'Client の件で' > "${T}/msg"
VIRTUAL_ENV="${T}/tool-env" UV_PROJECT_ENVIRONMENT="${T}/tool-env" PATH="${T}/tool-env/bin:${PATH}" \
    launch --first-message-file "${T}/msg"
check "呼び手の VIRTUAL_ENV を渡さない" has "${T}/out/env" "VIRTUAL_ENV=unset"
check "呼び手の UV_PROJECT_ENVIRONMENT を渡さない" has "${T}/out/env" "UV_PROJECT_ENVIRONMENT=unset"
check "PATH から呼び手の環境の bin を外す" bash -c "! grep -q '${T}/tool-env/bin' '${T}/out/env'"

# --- API の鍵は渡さない (= タブはサブスクで動く) ------------------------------------------

setup
printf 'Client の件で' > "${T}/msg"
ANTHROPIC_API_KEY="sk-ant-fixture" ANTHROPIC_AUTH_TOKEN="fixture-token" launch --first-message-file "${T}/msg"
check "ANTHROPIC_API_KEY を渡さない" has "${T}/out/env" "ANTHROPIC_API_KEY=unset"
check "ANTHROPIC_AUTH_TOKEN を渡さない" has "${T}/out/env" "ANTHROPIC_AUTH_TOKEN=unset"

# --- 最初の発話から階層 ---------------------------------------------------------------

setup
printf 'Client の件で\n2 行目も渡る\n' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "プロジェクト名で階層が決まる" has "${T}/out/env" "AGENT_TIER=projects/Client"
check "既定の口座では CLAUDE_CONFIG_DIR を書かない" has "${T}/out/env" "CLAUDE_CONFIG_DIR=unset"
check "受け継いだ AGENT_ROOT ではなく、 起動の file の置き場を根にする" has "${T}/out/env" "GUARD_WORK_FOLDER=${T}/agent/projects/Client"
check "決めたエージェントの folder を AGENT_ROOT で session に渡す" has "${T}/out/root" "AGENT_ROOT=${T}/agent"
check "model と effort を固定する" has "${T}/out/args" "opus"
check "発話は複数行のまま最後の引数" [ "$(tail -2 "${T}/out/args")" = "$(printf 'Client の件で\n2 行目も渡る')" ]
check "発話の file は読んだら消す" [ ! -e "${T}/msg" ]

setup
printf 'clientapp の viewer を見て' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "長い名前を採り、 大文字小文字を問わない" has "${T}/out/env" "AGENT_TIER=projects/ClientApp/subprojects/viewer"
check "番人へ階層の folder を渡す" has "${T}/out/env" "GUARD_WORK_FOLDER=${T}/agent/projects/ClientApp/subprojects/viewer"

setup
mkdir -p "${T}/agent/projects/ClientApp/.claude/skills" "${T}/agent/projects/ClientApp/subprojects/viewer/.claude/skills"
printf 'clientapp の viewer を見て' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "skill を持つ親プロの folder を追加の作業 folder に渡す" has "${T}/out/args" "${T}/agent/projects/ClientApp"
check "skill を持つサブプロの folder も渡す" has "${T}/out/args" "${T}/agent/projects/ClientApp/subprojects/viewer"
check "--add-dir は --model より前 (= 後ろの発話を folder として吸わない)" \
    [ "$(grep -nxF -- --add-dir "${T}/out/args" | tail -1 | cut -d: -f1)" -lt "$(grep -nxF -- --model "${T}/out/args" | cut -d: -f1)" ]

setup
printf 'Client の件で' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "skill を持たない階層には --add-dir を付けない" lacks "${T}/out/args" "--add-dir"
# --- 自前の git の repo の階層を渡す時は、 口座の状態の file でその repo の根を信頼済みにする ---------------
setup
mkdir -p "${T}/agent/projects/Client/.claude/skills"
git -C "${T}/agent/projects/Client" init -q
printf '{"projects": {"/elsewhere": {"hasTrustDialogAccepted": true}}, "theme": "dark"}\n' > "${T}/home/.claude.json"
printf 'Client の件で' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "自前の repo の階層の根を信頼済みにする" python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d['projects'][sys.argv[2]]['hasTrustDialogAccepted'] is True" "${T}/home/.claude.json" "${T}/agent/projects/Client"
check "状態の file のほかの物は残す" python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d['theme']=='dark' and d['projects']['/elsewhere']['hasTrustDialogAccepted']" "${T}/home/.claude.json"
mkdir -p "${T}/home/.claude-work" && printf '{"projects": {}}\n' > "${T}/home/.claude-work/.claude.json"
printf 'Client の件で' > "${T}/msg"
env -u PWA_SID -u AGENT_TIER -u GUARD_WORK_FOLDER -u AGENT_CHILD CLAUDE_CONFIG_DIR="${T}/home/.claude-work" HOME="${T}/home" \
    AGENT_ROOT="${T}/elsewhere" AGENT_CLAUDE_BIN="${T}/claude" OUT="${T}/out" python3 "${LAUNCH}" --first-message-file "${T}/msg" 2> "${T}/out/stderr"
check "口座の folder の状態の file にも書く" python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d['projects'][sys.argv[2]]['hasTrustDialogAccepted'] is True" "${T}/home/.claude-work/.claude.json" "${T}/agent/projects/Client"

# --- 信頼を書くのは自作の repo だけ (= エージェントの根・remote の無い repo・origin が自分の owner の repo) ------
CLIENT="${T}/agent/projects/Client"
trusted() { python3 -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(not d['projects'].get(sys.argv[2], {}).get('hasTrustDialogAccepted'))" "${T}/home/.claude.json" "$1"; }
not_trusted() { ! trusted "$1"; }
said_untrusted() { grep -qF "$1 は自作の repo と確かめられないので" "${T}/out/stderr"; }
quiet_untrusted() { ! said_untrusted "$1"; }
relaunch() { # 起動の pull は ssh を呼ばせずに失敗させる (= 作り物の origin のために網へ出ない)
    printf 'Client の件で' > "${T}/msg"
    GIT_SSH_COMMAND=false launch --first-message-file "${T}/msg"
}
owned_setup() { # <階層の repo の remote の名前 (= 空なら足さない)> <URL>
    setup
    mkdir -p "${CLIENT}/.claude/skills"
    git -C "${T}/agent" init -q
    git -C "${T}/agent" remote add origin git@github.com:Me/agent.git
    git -C "${CLIENT}" init -q
    if [ -n "$1" ]; then git -C "${CLIENT}" remote add "$1" "$2"; fi
    printf '{"projects": {}}\n' > "${T}/home/.claude.json"
}

owned_setup "" ""
relaunch
check "remote の無い repo は信頼済みにする" trusted "${CLIENT}"
for url in git@github.com:me/lib.git git@github-work:Me/lib https://github.com/me/lib.git \
    ssh://git@github.com/me/lib; do
    owned_setup origin "${url}"
    relaunch
    check "自分の owner の repo は信頼済みにする: ${url}" trusted "${CLIENT}"
done
for url in git@github.com:other/lib.git git@github-me:other/lib https://github.com/other/me.git \
    https://example.invalid/me/lib git@example.invalid:me/lib "${T}/me/lib"; do
    owned_setup origin "${url}"
    relaunch
    check "他人の repo は信頼を書かない: ${url}" not_trusted "${CLIENT}"
    check "他人の repo は 1 行で言う: ${url}" said_untrusted "${CLIENT}"
    check "他人の repo があっても起動は続ける: ${url}" has "${T}/out/env" "AGENT_TIER=projects/Client"
done

# 番人の設定の owner の並びは、 git の設定へ書かずに、 起動の script の git の読みを身代わりにして確かめる
# (= 調べる repo の側の読みは「other は自分の物」と答える身代わりで、 それを数えないことも同じ所で見る)
listed_owners() { # <調べる repo の origin の URL> <根の側の設定の値 (= 行ごとに 1 つ。 空なら未設定)>。 判定を own か other で出す (= 落ちた時は何も出ない)
    python3 - "${LAUNCH}" "${T}/agent" "$1" "$2" <<'PY'
import importlib.util
import sys

sys.dont_write_bytecode = True
script, agent, url, listed = sys.argv[1:]
spec = importlib.util.spec_from_file_location("launch", script)
launch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(launch)
launch.AGENT = launch.Path(agent)


def fake_git_lines(folder, *args):
    at_root = str(folder) == agent
    if args == ("remote",):
        return ["origin"]
    if args == ("remote", "get-url", "origin"):
        return ["git@github.com:me/agent.git" if at_root else url]
    if args[:2] == ("config", "--get-all"):
        return (listed.splitlines() or None) if at_root else ["other"]
    raise AssertionError(args)


launch.git_lines = fake_git_lines
print("own" if launch.is_own_repo(agent + "/projects/Client") else "other")
PY
}
judged() { [ "$(listed_owners "$2" "$3")" = "$1" ]; } # <own か other> <URL> <設定の値>
setup
check "設定の並びの owner (SSH、 comma 区切り) は自作と見る" judged own git@github.com:team-a/lib "team-a, Team-B"
check "設定の並びの owner (HTTPS、 大文字小文字を問わない) は自作と見る" judged own https://github.com/team-b/lib "team-a, Team-B"
check "設定を何行も持つ時は全部の行を読む" judged own git@github-work:team-d/lib "$(printf 'team-c\nteam-d')"
check "並びに無い owner は自作と見ない" judged other https://github.com/stranger/lib "team-a"
check "調べる repo の側の設定は数えない" judged other https://github.com/other/lib ""

owned_setup upstream git@github.com:me/lib.git
relaunch
check "remote が在って origin の無い repo は書かない" not_trusted "${CLIENT}"

owned_setup origin https://github.com/other/lib
python3 -c "import json,sys; json.dump({'projects': {sys.argv[2]: {'hasTrustDialogAccepted': True}}}, open(sys.argv[1], 'w'))" "${T}/home/.claude.json" "${CLIENT}"
relaunch
check "操作者が窓で信頼した repo は黙る" quiet_untrusted "${CLIENT}"

owned_setup origin https://github.com/me/lib
git -C "${T}/agent" remote remove origin
relaunch
check "根に origin が無ければ、 同じ owner の名でも書かない" not_trusted "${CLIENT}"

owned_setup "" ""
rm -rf "${CLIENT}/.git"
git -C "${T}/agent" remote set-url origin git@github.com:other/agent.git
relaunch
check "エージェントの根と同じ repo の階層は、 根を信頼済みにする" trusted "${T}/agent"


setup
mkdir -p "${T}/agent/projects/AP/subprojects/番人"
printf 'AP・番人' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "英字だけの名前は、 前後が英字でない所で当たる" has "${T}/out/env" "AGENT_TIER=projects/AP/subprojects/番人"

setup
mkdir -p "${T}/agent/projects/AP/subprojects/番人"
printf 'API と app の話' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "英字だけの名前は、 長い英字の単語の中では当たらない" has "${T}/out/env" "AGENT_TIER=normal"

setup
printf 'viewer は後で。 ClientApp の話' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "木に 1 つだけの名前が上下に並べば、 言う順に関わらず一番下の段" has "${T}/out/env" "AGENT_TIER=projects/ClientApp/subprojects/viewer"

setup
mkdir -p "${T}/agent/projects/Client/subprojects/viewer"
printf 'viewer は後で。 ClientApp の話' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "同じ名前の段が 2 つ在れば、 下の段は上の段の名前より後ろだけで探す" has "${T}/out/env" "AGENT_TIER=projects/ClientApp"

setup
printf '家計の _x と _template-project' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "_ 始まりはサブプロにならない" has "${T}/out/env" "AGENT_TIER=projects/家計"

setup
mkdir -p "${T}/agent/projects/ミカン/subprojects/はたけ"
printf 'みかんの ハタケ を見て' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "ひらがなとカタカナを問わない (= 親プロもサブプロも)" has "${T}/out/env" "AGENT_TIER=projects/ミカン/subprojects/はたけ"

setup
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "名前が無ければ normal" has "${T}/out/env" "AGENT_TIER=normal"
check "normal はエージェントの直下を番人へ渡す" has "${T}/out/env" "GUARD_WORK_FOLDER=${T}/agent"

setup
echo "Client について" | launch
check "端末の 1 行でも受け取る" has "${T}/out/env" "AGENT_TIER=projects/Client"
check "端末の 1 行が発話になる" [ "$(tail -1 "${T}/out/args")" = "Client について" ]

setup
launch < /dev/null
check "空の発話は normal で、 発話を渡さない" [ "$(tail -1 "${T}/out/args")" = "high" ]

setup
mkdir -p "${T}/home/.claude-work"
printf 'Client' > "${T}/msg"
env -u PWA_SID CLAUDE_CONFIG_DIR="${T}/home/.claude-work" HOME="${T}/home" AGENT_ROOT="${T}/elsewhere" \
    AGENT_CLAUDE_BIN="${T}/claude" OUT="${T}/out" python3 "${LAUNCH}" --first-message-file "${T}/msg" 2> /dev/null
check "CLAUDE_CONFIG_DIR の口座のまま起動する (= PWA のアカウント)" has "${T}/out/env" "CLAUDE_CONFIG_DIR=${T}/home/.claude-work"

# --- タブのメモ (= PWA の 📋) は階層の folder に置く ------------------------------------------

note_launch() { # <PWA_NOTE> 引数は launcher へ
    local handed="$1"
    shift
    add_readmes
    env -u CLAUDE_CONFIG_DIR -u AGENT_TIER -u GUARD_WORK_FOLDER PWA_SID=ses_x PWA_NOTE="${handed}" \
        HOME="${T}/home" AGENT_ROOT="${T}/elsewhere" AGENT_CLAUDE_BIN="${T}/claude" OUT="${T}/out" \
        python3 "${LAUNCH}" "$@" 2> /dev/null
}

setup
ROOT_NOTE="${T}/agent/pages/ses_x/memo.md"
TIER_NOTE="${T}/agent/projects/Client/pages/ses_x/memo.md"
mkdir -p "${T}/agent/pages/ses_x"
printf 'Client' > "${T}/msg"
printf '子のメモ\n' > "${ROOT_NOTE}"
note_launch "${ROOT_NOTE}" --first-message-file "${T}/msg"
check "渡された置き場のメモを階層の pages へ連れて行く" [ "$(cat "${TIER_NOTE}")" = "子のメモ" ]
check "連れて行った後、 渡された置き場は残さない" [ ! -e "${ROOT_NOTE}" ]
check "階層の置き場は普通の file" bash -c "[ -f '${TIER_NOTE}' ] && [ ! -L '${TIER_NOTE}' ]"
check "エージェントには階層の置き場を渡す" has "${T}/out/env" "PWA_NOTE=${TIER_NOTE}"

setup
printf 'Client' > "${T}/msg"
note_launch "${T}/agent/pages/ses_x/memo.md" --first-message-file "${T}/msg"
check "渡された置き場に file が無ければ、 階層の側に空の file を置く" bash -c "[ -f '${TIER_NOTE}' ] && [ ! -s '${TIER_NOTE}' ]"

setup
mkdir -p "${T}/agent/pages/ses_x" "$(dirname "${TIER_NOTE}")"
printf '新しい方\n' > "${ROOT_NOTE}"
printf '階層のメモ\n' > "${TIER_NOTE}"
printf 'Client' > "${T}/msg"
note_launch "${ROOT_NOTE}" --first-message-file "${T}/msg"
check "階層の側に既にメモが在れば上書きしない" [ "$(cat "${TIER_NOTE}")" = "階層のメモ" ]

setup
printf 'normal' > "${T}/msg"
note_launch "${ROOT_NOTE}" --first-message-file "${T}/msg"
check "normal は渡された置き場がそのまま正しい" has "${T}/out/env" "PWA_NOTE=${ROOT_NOTE}"
check "normal の置き場に file を置く" [ -f "${ROOT_NOTE}" ]

# 渡された置き場が起動した階層より内側 (= client が覚えた階層と、 発話から決まった階層が食い違った) なら、
# 内側の物を外の階層へ運ばない
setup
mkdir -p "$(dirname "${TIER_NOTE}")"
printf '階層のメモ\n' > "${TIER_NOTE}"
printf 'normal' > "${T}/msg"
note_launch "${TIER_NOTE}" --first-message-file "${T}/msg"
check "内側の階層のメモは外の階層へ移さない" [ "$(cat "${TIER_NOTE}")" = "階層のメモ" ]
check "食い違った時は起動した階層の側に file を作らない" [ ! -e "${ROOT_NOTE}" ]
check "食い違った時は渡された置き場をそのまま渡す" has "${T}/out/env" "PWA_NOTE=${TIER_NOTE}"

setup
mkdir -p "${T}/home/.claude/projects/-agent"
printf '%s\n' '{"type":"user","message":{"content":"Client"}}' > "${T}/home/.claude/projects/-agent/note-1.jsonl"
note_launch "${ROOT_NOTE}" --resume note-1
check "再開でも最初の発話の階層の置き場を渡す" has "${T}/out/env" "PWA_NOTE=${TIER_NOTE}"

# --- 自動の入れ替えで起動し直された時 -----------------------------------------------------

# 封筒の 1 行目は "client" を含む (= 作り物のエージェントには Client という階層が在る)
RELAYED='Message from another session, relayed by the client (the operator did not type this):'
ROLLED='Automatic session rollover, sent by the client (the operator did not type this):'

setup
printf '%s\n<session-rollover phase="start">\ntier=projects/ClientApp/subprojects/viewer\nmode=continue\n</session-rollover>' "${ROLLED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "引き継いだ階層で起動する" has "${T}/out/env" "AGENT_TIER=projects/ClientApp/subprojects/viewer"
check "封筒ごと最初の発話として渡る" [ "$(tail -1 "${T}/out/args")" = "</session-rollover>" ]

setup
printf '%s\n<session-rollover phase="start">\ntier=normal\nmode=wait\n</session-rollover>' "${ROLLED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "引き継いだ階層が normal なら、 発話に階層の名前が在っても normal" has "${T}/out/env" "AGENT_TIER=normal"

setup
printf '%s\n<session-rollover phase="start">\ntier=projects/Nowhere\nmode=wait\n</session-rollover>' "${ROLLED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "引き継いだ階層が無ければ発話から決め直す" has "${T}/out/env" "AGENT_TIER=projects/Client"
check "決め直したことを 1 行で言う" grep -q "引き継いだ階層が見つかりません" "${T}/out/stderr"

setup
printf '%s\n<session-rollover phase="start">\ntier=projects/_template-project\n</session-rollover>' "${ROLLED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "_ 始まりの folder は引き継ぐ階層にならない" lacks "${T}/out/env" "AGENT_TIER=projects/_template-project"

# --- client が階層ごとに立てたタブ -----------------------------------------------------

# 封筒の 1 行目は "client" を含む (= 発話の名前で当てると Client の階層を採る)
OPENED='Tab opened by the client for its tier (the operator did not type this):'

setup
printf '%s\n<tab-open>\ntier=normal\n</tab-open>' "${OPENED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "立てたタブの階層が normal なら、 1 行目に階層の名前が在っても normal" has "${T}/out/env" "AGENT_TIER=normal"

# AP は Client より短い名前 (= 発話の名前で当てると、 1 行目の client で長い Client を採って外れる)
setup
mkdir -p "${T}/agent/projects/AP/subprojects/番人"
printf '%s\n<tab-open>\ntier=projects/AP\n</tab-open>' "${OPENED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "立てたタブはプロジェクトの階層で起動する" has "${T}/out/env" "AGENT_TIER=projects/AP"

setup
mkdir -p "${T}/agent/projects/AP/subprojects/番人"
printf '%s\n<tab-open>\ntier=projects/AP/subprojects/番人\n</tab-open>' "${OPENED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "立てたタブはサブプロジェクトの階層で起動する" has "${T}/out/env" "AGENT_TIER=projects/AP/subprojects/番人"
check "立てたタブの封筒は最初の発話として渡る" [ "$(tail -1 "${T}/out/args")" = "</tab-open>" ]

setup
printf '%s\n<tab-open>\ntier=projects/Nowhere\n</tab-open>' "${OPENED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "立てたタブの階層の folder が無ければ発話から決め直す" has "${T}/out/env" "AGENT_TIER=projects/Client"
check "立てたタブの決め直しを 1 行で言う" grep -q "引き継いだ階層が見つかりません" "${T}/out/stderr"

# --- サブプロジェクトの下にさらに続く階層 (= 3 段目・4 段目。 深さを決め打ちしない) --------------------

DEEP3="projects/見本/subprojects/親/subprojects/子"
DEEP4="${DEEP3}/subprojects/孫"
deep_setup() {
    setup
    mkdir -p "${T}/agent/${DEEP4}" "${T}/agent/projects/見本/subprojects/親/subprojects/_x"
}

deep_setup
printf '見本の親の子を見て' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "3 段目まで発話の名前で決まる" has "${T}/out/env" "AGENT_TIER=${DEEP3}"
check "番人へ 3 段目の folder を渡す" has "${T}/out/env" "GUARD_WORK_FOLDER=${T}/agent/${DEEP3}"

deep_setup
printf '見本の親の子の孫の件' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "4 段目も同じ手順で決まる" has "${T}/out/env" "AGENT_TIER=${DEEP4}"

deep_setup
mkdir -p "${T}/agent/projects/Client/subprojects/子"
printf '子は後で。 見本の親の話' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "同じ名前の段が在る時、 各段は一つ上の段の名前より後ろだけで探す" has "${T}/out/env" "AGENT_TIER=projects/見本/subprojects/親"

deep_setup
printf '見本の親の _x の話' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "3 段目でも _ 始まりは階層にならない" has "${T}/out/env" "AGENT_TIER=projects/見本/subprojects/親"

deep_setup
mkdir -p "${T}/agent/projects/見本/.claude/skills" "${T}/agent/${DEEP3}/.claude/skills" "${T}/agent/${DEEP4}/.claude/skills"
printf '見本の親の子の孫の件' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "skill を持つ段の folder を、 親プロから一番下まで渡す (見本)" has "${T}/out/args" "${T}/agent/projects/見本"
check "skill を持つ段の folder を渡す (3 段目)" has "${T}/out/args" "${T}/agent/${DEEP3}"
check "skill を持つ段の folder を渡す (4 段目)" has "${T}/out/args" "${T}/agent/${DEEP4}"
check "skill を持たない段 (親) の folder は渡さない" lacks "${T}/out/args" "${T}/agent/projects/見本/subprojects/親"

deep_setup
printf '%s\n<session-rollover phase="start">\ntier=%s\nmode=continue\n</session-rollover>' "${ROLLED}" "${DEEP3}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "入れ替えで引き継ぐ階層は 3 段目でもそのまま採る" has "${T}/out/env" "AGENT_TIER=${DEEP3}"

deep_setup
printf '%s\n<tab-open>\ntier=%s\n</tab-open>' "${OPENED}" "${DEEP3}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "client が立てたタブは 3 段目の階層で起動する" has "${T}/out/env" "AGENT_TIER=${DEEP3}"

deep_setup
printf '%s\n<agent-message from="parent" session="ses_p">\n<child-start>\ntier=%s\n</child-start>\n\nやって\n</agent-message>' "${RELAYED}" "${DEEP3}" > "${T}/msg"
launch --child --first-message-file "${T}/msg"
check "子のタブは 3 段目の階層で起動する" has "${T}/out/env" "AGENT_TIER=${DEEP3}"

deep_setup
printf '%s\n<tab-open>\ntier=projects/見本/subprojects/親/subprojects/無い\n</tab-open>' "${OPENED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "3 段目の folder が無ければ、 その階層では起動しない" lacks "${T}/out/env" "AGENT_TIER=projects/見本/subprojects/親/subprojects/無い"
check "3 段目の決め直しを 1 行で言う" grep -q "引き継いだ階層が見つかりません" "${T}/out/stderr"

deep_setup
mkdir -p "${T}/home/.claude/projects/-agent" "${T}/agent/${DEEP3}/.claude/skills"
printf '%s\n' '{"type":"user","message":{"content":"見本の親の子の話"}}' > "${T}/home/.claude/projects/-agent/deep-1.jsonl"
launch --resume deep-1
check "再開でも最初の発話の 3 段目の階層を渡す" has "${T}/out/env" "AGENT_TIER=${DEEP3}"
check "再開でも 3 段目の skill の folder を渡す" has "${T}/out/args" "${T}/agent/${DEEP3}"

# --- tiers/ の木 -------------------------------------------------------------------------
# 見本の木は tests/helpers/sample_tree.py (= 段は全部 tiers/ の下、 4 段の深さと skill)。

W="tiers/acme/tiers/inhouse/tiers/widget"
tiers_setup() { # [sample_tree.py の引数...]
    setup
    rm -rf "${T}/agent/projects"
    python3 "${TOOLING}/tests/helpers/sample_tree.py" "${T}/agent" "$@"
}
said_picks() { # <発話> <決まる階層> <説明>
    printf '%s' "$1" > "${T}/msg"
    launch --first-message-file "${T}/msg"
    check "$3" has "${T}/out/env" "AGENT_TIER=$2"
}

tiers_setup
said_picks 'acme の話をしよう' tiers/acme "根の直下の段の名前で決まる"
check "番人へ段の folder を渡す" has "${T}/out/env" "GUARD_WORK_FOLDER=${T}/agent/tiers/acme"
tiers_setup
said_picks 'acme の inhouse の widget の gear' "${W}/tiers/gear" "上の名前から全部言えば一番下の段"
tiers_setup
said_picks 'widget を直す' "${W}" "上の段の名前を言わなくても、 木に 1 つだけの名前で届く"
tiers_setup
said_picks 'acme の gear' "${W}/tiers/gear" "間の段の名前を飛ばしても届く"
tiers_setup
said_picks 'acme の contract と widget の件' tiers/acme/tiers/contract "別の枝の名前が混ざれば、 上の段から順に当てる"
tiers_setup
said_picks 'widget と solo の件' tiers/solo "別の枝の名前が混ざれば、 根の直下の名前を言った段"
tiers_setup
said_picks 'vault の lab' tiers/vault/tiers/lab "git に載らない段にも決まる"

# 間に段を差し込んでも、 下の段の名前だけで起動できる
tiers_setup
mkdir -p "${T}/agent/tiers/acme/tiers/inserted/tiers"
: > "${T}/agent/tiers/acme/tiers/inserted/_README.md"
mv "${T}/agent/tiers/acme/tiers/inhouse" "${T}/agent/tiers/acme/tiers/inserted/tiers/"
said_picks 'widget を直す' tiers/acme/tiers/inserted/tiers/inhouse/tiers/widget "段を差し込んだ後も、 下の段の名前だけで当たる"
said_picks 'acme の inhouse' tiers/acme/tiers/inserted/tiers/inhouse "段を差し込んだ後も、 上の段と下の段の名前で当たる"

# 同じ名前が 2 つ
tiers_setup
mkdir -p "${T}/agent/tiers/solo/tiers/widget"
said_picks 'widget を直す' normal "同じ名前の段が 2 つで上の名前が無ければ、 上から当てるので決まらない"
said_picks 'solo の widget' tiers/solo/tiers/widget "同じ名前の段が 2 つでも、 上の段の名前から順に言えば当たる (solo の下)"
said_picks 'acme の inhouse の widget' "${W}" "同じ名前の段が 2 つでも、 上の段の名前から順に言えば当たる (acme の下)"

tiers_setup
said_picks 'widget を直す' "${W}" "skill を見る前に段が決まる"
check "一番上の段の skill の folder を渡す" has "${T}/out/args" "${T}/agent/tiers/acme"
check "間の段の skill の folder を渡す" has "${T}/out/args" "${T}/agent/tiers/acme/tiers/inhouse"
check "決まった段の skill の folder を渡す" has "${T}/out/args" "${T}/agent/${W}"
check "根の skill は根で始まる session が読むので渡さない" lacks "${T}/out/args" "${T}/agent"

tiers_setup
printf '%s\n<tab-open>\ntier=tiers/acme/tiers/inhouse\n</tab-open>' "${OPENED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "client が立てたタブは tiers/ の下の階層で起動する" has "${T}/out/env" "AGENT_TIER=tiers/acme/tiers/inhouse"

tiers_setup
mkdir -p "${T}/agent/tiers/acme/subprojects/x"
printf '%s\n<tab-open>\ntier=orgs/acme\n</tab-open>' "${OPENED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "文法に無い階層は採らない" lacks "${T}/out/env" "AGENT_TIER=orgs/acme"
check "文法に無い階層の決め直しを 1 行で言う" grep -q "引き継いだ階層が見つかりません" "${T}/out/stderr"

# 古い形と新しい形が両方在り、 移した後の中身の無い folder が残る木
AS_BUILT=1
tiers_setup --form both
said_picks 'acme の話' tiers/acme "残った folder ではなく、 移した先の段に決まる"
said_picks 'solo の part' projects/solo/subprojects/part "古い形の段も同じ手順で決まる"
printf '%s\n<tab-open>\ntier=projects/acme\n</tab-open>' "${OPENED}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "残った folder (_README.md が無い) を運ぶ封筒は採らない" lacks "${T}/out/env" "AGENT_TIER=projects/acme"
check "残った folder の決め直しを 1 行で言う" grep -q "引き継いだ階層が見つかりません" "${T}/out/stderr"
AS_BUILT=

# --- client が段を検める口 --------------------------------------------------------------
# client の `tabs new` (子のタブを立てる) と `tabs rollover` (入れ替え) は、 起動の script を file の path から読んで
# `tier_folder(段)` を呼び、 None なら断る。 同じ呼び方で、 新しい形と古い形の段が通ることを見る
checked_folder() { # <階層> : `tier_folder` の答え (エージェントの folder からの path。 断る時は none)
    python3 - "${LAUNCH}" "$1" <<'PY'
import importlib.util
import sys

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("claude_launch", sys.argv[1])
launch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(launch)
folder = launch.tier_folder(sys.argv[2])
print("none" if folder is None else folder.relative_to(launch.AGENT).as_posix())
PY
}
accepts() { [ "$(checked_folder "$1")" = "$1" ]; }
refuses() { [ "$(checked_folder "$1")" = "none" ]; }

AS_BUILT=1
tiers_setup --form both
check "子のタブと入れ替えの検め: tiers/ の 2 段目を通す" accepts tiers/acme/tiers/inhouse
check "子のタブと入れ替えの検め: tiers/ の 4 段目を通す" accepts "${W}/tiers/gear"
check "子のタブと入れ替えの検め: 古い形の段も今どおり通す" accepts projects/solo/subprojects/part
check "子のタブと入れ替えの検め: 残った folder (_README.md が無い) は断る" refuses projects/acme
check "子のタブと入れ替えの検め: 無い段は断る" refuses tiers/acme/tiers/nowhere
printf '%s\n<child-start>\ntier=%s\n</child-start>\n\n仕事' "${RELAYED}" "${W}" > "${T}/msg"
launch --child --first-message-file "${T}/msg"
check "子のタブは tiers/ の下の段で起動する" has "${T}/out/env" "AGENT_TIER=${W}"
printf '%s\n<session-rollover phase="start">\ntier=%s\nmode=continue\n</session-rollover>' "${ROLLED}" "${W}" > "${T}/msg"
launch --first-message-file "${T}/msg"
check "入れ替えは tiers/ の下の段をそのまま引き継ぐ" has "${T}/out/env" "AGENT_TIER=${W}"
AS_BUILT=

# --- fastMode の固定 ---------------------------------------------------------------

setup
printf 'Client' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "口座の fastMode を戻す" [ "$(jq .fastMode "${T}/home/.claude/settings.json")" = "false" ]
check "口座の他の設定は残す" [ "$(jq -r .theme "${T}/home/.claude/settings.json")" = "dark" ]

# --- 再開 ----------------------------------------------------------------------

setup
mkdir -p "${T}/home/.claude/projects/-agent"
touch "${T}/home/.claude/projects/-agent/def-456.jsonl"
launch --resume def-456 --fork-session
check "再開の引数と残りを claude へ渡す" [ "$(tail -3 "${T}/out/args" | paste -sd' ' -)" = "--resume def-456 --fork-session" ]
check "最初の発話が読めない再開は normal" has "${T}/out/env" "AGENT_TIER=normal"
check "既定の口座の記録は CLAUDE_CONFIG_DIR を書かずに開く" has "${T}/out/env" "CLAUDE_CONFIG_DIR=unset"

setup
mkdir -p "${T}/home/.claude-work/projects/-agent"
touch "${T}/home/.claude-work/projects/-agent/abc-123.jsonl"
launch --resume abc-123
check "記録が在る口座で開く" has "${T}/out/env" "CLAUDE_CONFIG_DIR=${T}/home/.claude-work"

setup
mkdir -p "${T}/home/.claude-work/projects/-agent" "${T}/agent/projects/ClientApp/.claude/skills" \
    "${T}/agent/projects/ClientApp/subprojects/viewer/.claude/skills"
{
    printf '%s\n' '{"type":"user","isMeta":true,"message":{"content":"Client の話ではない meta"}}'
    printf '%s\n' '{"type":"user","message":{"content":[{"type":"text","text":"clientapp の viewer を見て"}]}}'
    printf '%s\n' '{"type":"user","message":{"content":"Client"}}'
} > "${T}/home/.claude-work/projects/-agent/sk-1.jsonl"
launch --resume sk-1
check "再開でも最初の発話の階層の skill の folder を渡す" has "${T}/out/args" "${T}/agent/projects/ClientApp/subprojects/viewer"
check "再開でも親プロの skill の folder を渡す" has "${T}/out/args" "${T}/agent/projects/ClientApp"
check "再開でも最初の発話の階層を渡す (= 番人の folder と同じ階層)" has "${T}/out/env" "AGENT_TIER=projects/ClientApp/subprojects/viewer"

setup
mkdir -p "${T}/home/.claude/projects/-agent" "${T}/agent/projects/ClientApp/.claude/skills"
printf '%s\n' '{"type":"user","message":{"content":"Automatic session rollover, sent by the client (the operator did not type this):\n<session-rollover phase=\"start\">\ntier=projects/ClientApp\nmode=continue\n</session-rollover>"}}' \
    > "${T}/home/.claude/projects/-agent/rolled-1.jsonl"
launch --resume rolled-1
check "入れ替えで始まった会話の再開は、 封筒の階層の skill の folder を渡す" has "${T}/out/args" "${T}/agent/projects/ClientApp"

setup
launch --resume nowhere
check "記録がどこにも無ければ、 起動の口座のまま claude に任せる" [ "$(tail -2 "${T}/out/args" | paste -sd' ' -)" = "--resume nowhere" ]

setup
launch --resume
check "--resume に値が無ければ拒む" [ $? -ne 0 ]

# --- 起動の前のエージェントの pull ----------------------------------------------------------

# tgit — 作り物の HOME で git を走らせる (= この機械の git 設定と、 そこに登録された番人の hook を読まない。
# launch も同じ HOME で走るので、 起動 script の pull も同じ条件になる)
tgit() { HOME="${T}/home" git -c user.name=t -c user.email=t@example.invalid "$@"; }

# pull_setup — 作り物のエージェントを git repo にし、 origin に 1 commit 先行させる。
pull_setup() {
    setup
    rm -rf "${T}/origin.git" "${T}/other"
    tgit init -q --bare "${T}/origin.git"
    tgit -C "${T}/agent" init -q
    tgit -C "${T}/agent" commit -q --allow-empty -m first
    tgit -C "${T}/agent" remote add origin "${T}/origin.git"
    tgit -C "${T}/agent" push -q -u origin HEAD:master
    tgit clone -q "${T}/origin.git" "${T}/other"
    tgit -C "${T}/other" commit -q --allow-empty -m "from the other machine"
    tgit -C "${T}/other" push -q origin HEAD:master
}

pull_setup
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "新しい起動はエージェントを pull する" [ "$(tgit -C "${T}/agent" log -1 --format=%s)" = "from the other machine" ]

pull_setup
mkdir -p "${T}/home/.claude/projects/-agent"
touch "${T}/home/.claude/projects/-agent/pull-1.jsonl"
launch --resume pull-1
check "再開もエージェントを pull する" [ "$(tgit -C "${T}/agent" log -1 --format=%s)" = "from the other machine" ]

# 網が返らない (= ssh が github.com から返らない) 時は、 上限で pull を諦めて起動を続ける
pull_setup
printf '#!/bin/sh\nsleep 30\n' > "${T}/hang-ssh"
chmod +x "${T}/hang-ssh"
tgit -C "${T}/agent" remote set-url origin "ssh://hang.invalid/agent.git"
before="$(tgit -C "${T}/agent" rev-parse HEAD)"
printf 'おはよう' > "${T}/msg"
started=$(date +%s)
GIT_SSH_COMMAND="${T}/hang-ssh" AGENT_PULL_TIMEOUT=1 launch --first-message-file "${T}/msg"
check "返らない pull は上限で諦める" [ $(( $(date +%s) - started )) -lt 10 ]
check "諦めても claude を起動する" [ -s "${T}/out/args" ]
check "諦めた事を起動の画面に 1 行出す" grep -q '諦めます' "${T}/out/stderr"
check "諦めた pull は作業の木を動かさない" [ "$(tgit -C "${T}/agent" rev-parse HEAD)" = "${before}" ]
# 型を [h] で書くのは、 確かめる側の命令行に同じ文字列が載って pgrep が自分の親を拾わないため (= Linux の bash で起きる)
no_hang_ssh() { ! pgrep -f "${T}/[h]ang-ssh" > /dev/null; }
check "諦めた pull の ssh を残さない" no_hang_ssh

pull_setup
printf 'x' > "${T}/msg"
launch --child --first-message-file "${T}/msg"
check "子のタブはエージェントを pull しない (= 親が同じ clone で作業している)" [ "$(tgit -C "${T}/agent" log -1 --format=%s)" = "first" ]

setup
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "エージェントが pull できなくても起動は続く" [ -e "${T}/out/args" ]
check "pull が止まったら 1 行で言う" grep -q "agent の pull が止まりました" "${T}/out/stderr"

# 退避した手元の変更の戻しが衝突しても、 git の rebase は 0 で終わる
pull_setup
printf '[user]\n\tname = t\n\temail = t@example.invalid\n' > "${T}/home/.gitconfig"
tgit -C "${T}/agent" pull -q --rebase
tgit -C "${T}/other" pull -q --rebase 2>/dev/null
printf 'base\n' > "${T}/other/shared.txt"
tgit -C "${T}/other" add shared.txt
tgit -C "${T}/other" commit -q -m base
tgit -C "${T}/other" push -q origin HEAD:master
tgit -C "${T}/agent" pull -q --rebase
printf 'theirs\n' > "${T}/other/shared.txt"
tgit -C "${T}/other" commit -q -m theirs -- shared.txt
tgit -C "${T}/other" push -q origin HEAD:master
printf 'mine\n' > "${T}/agent/shared.txt"
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "pull の戻しが衝突したら、 file の名前を言う" grep -q "衝突の印.*shared.txt" "${T}/out/stderr"

# --- 子のタブ ----------------------------------------------------------------------

setup
printf '%s\n<agent-message from="parent" session="ses_p">\n<child-start>\ntier=normal\n</child-start>\n\nClient の資料を直して\n</agent-message>' "${RELAYED}" > "${T}/msg"
launch --child --first-message-file "${T}/msg"
check "子のタブは <child-start> の階層で起動する (= 本文の名前では決めない)" has "${T}/out/env" "AGENT_TIER=normal"
check "子のタブは AGENT_CHILD=1 を session に渡す" has "${T}/out/env" "AGENT_CHILD=1"
check "--child は claude へ渡らない" lacks "${T}/out/args" "--child"
check "子の最初の発話は封筒ごと渡る" [ "$(tail -1 "${T}/out/args")" = "</agent-message>" ]
check "子のタブは CHILD_MODEL (= sonnet) で起動する" [ "$(grep -A1 -xF -- --model "${T}/out/args" | tail -1)" = "sonnet" ]

setup
printf '%s\n<session-rollover phase="start">\ntier=projects/Client\nmode=continue\n</session-rollover>' "${ROLLED}" > "${T}/msg"
launch --child --first-message-file "${T}/msg"
check "入れ替えで起動し直した子も子のまま、 封筒の階層で起動する" \
    bash -c "grep -qxF 'AGENT_CHILD=1' '${T}/out/env' && grep -qxF 'AGENT_TIER=projects/Client' '${T}/out/env'"

setup
printf 'おはよう' > "${T}/msg"
env -u CLAUDE_CONFIG_DIR -u PWA_SID -u AGENT_TIER -u GUARD_WORK_FOLDER AGENT_CHILD=1 HOME="${T}/home" AGENT_ROOT="${T}/elsewhere" \
    AGENT_CLAUDE_BIN="${T}/claude" OUT="${T}/out" python3 "${LAUNCH}" --first-message-file "${T}/msg" 2> "${T}/out/stderr"
check "--child の無い起動は、 受け継いだ子の印を session に渡さない" has "${T}/out/env" "AGENT_CHILD=unset"
check "子でない normal の起動は TIER_MODELS の model (= fable。 子の sonnet にならない)" [ "$(grep -A1 -xF -- --model "${T}/out/args" | tail -1)" = "fable" ]

# エージェントの templates/claude-tiers.json が階層の model を上書きする (= 壊れた file は型の既定に戻って 1 行言う)
mkdir -p "${T}/agent/templates"
printf '{"models": {"normal": "opus"}}' > "${T}/agent/templates/claude-tiers.json"
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "エージェントの claude-tiers.json が normal の model を上書きする" [ "$(grep -A1 -xF -- --model "${T}/out/args" | tail -1)" = "opus" ]
printf '{"models": {"normal": "opus[1m]"}}' > "${T}/agent/templates/claude-tiers.json"
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "alias 1 語でない上書きは使わず、 型の既定で起動して 1 行言う" \
    bash -c "[ \"\$(grep -A1 -xF -- --model '${T}/out/args' | tail -1)\" = fable ] && grep -q 'claude-tiers.json の models' '${T}/out/stderr'"
rm -f "${T}/agent/templates/claude-tiers.json"

# --- 子のタブの起動の設定 (= templates/claude-child.json) ----------------------------------

after() { grep -A1 -xF -- "$1" "${T}/out/args" | tail -1; }
child_msg() { # <child-start の塊に足す行>
    printf '%s\n<agent-message from="parent" session="ses_p">\n<child-start>\ntier=normal\n%s</child-start>\n\nやって\n</agent-message>' \
        "${RELAYED}" "$1" > "${T}/msg"
}
profile() {
    mkdir -p "${T}/agent/templates"
    cat > "${T}/agent/templates/claude-child.json" <<'JSON'
{"model": "sonnet", "effort": "high", "models": ["sonnet", "haiku"], "efforts": ["medium", "high"],
 "env": {"CHILD_PROFILE_ENV": "1"}, "settings": {"skillOverrides": {"pdf": "off"}},
 "disallowed_tools": ["Agent", "Workflow"]}
JSON
}

setup
profile
child_msg $'model=haiku\neffort=medium\n'
launch --child --first-message-file "${T}/msg"
check "親が選んだ model を、 設定が許せば採る" [ "$(after --model)" = "haiku" ]
check "親が選んだ effort を、 設定が許せば採る" [ "$(after --effort)" = "medium" ]
check "設定の env を子に渡す" has "${T}/out/env" "CHILD_PROFILE_ENV=1"
check "設定の settings を --settings で渡す" [ "$(after --settings)" = '{"skillOverrides": {"pdf": "off"}}' ]
check "外す道具を --disallowedTools で渡す" [ "$(after --disallowedTools)" = "Agent,Workflow" ]
check "--disallowedTools は --model より前 (= 後ろの発話を道具の名前として吸わない)" \
    [ "$(grep -nxF -- --disallowedTools "${T}/out/args" | cut -d: -f1)" -lt "$(grep -nxF -- --model "${T}/out/args" | cut -d: -f1)" ]
check "子の最初の発話は封筒ごと渡る (= 設定があっても)" [ "$(tail -1 "${T}/out/args")" = "</agent-message>" ]

setup
profile
child_msg $'model=gpt\neffort=max\n'
launch --child --first-message-file "${T}/msg"
check "許されない model は既定で起動する" [ "$(after --model)" = "sonnet" ]
check "許されない effort は既定で起動する" [ "$(after --effort)" = "high" ]
check "許されない値は 1 行で言う" grep -q "model=gpt は" "${T}/out/stderr"
check "許されない値の知らせは子の最初の発話にも載る" bash -c "tail -1 '${T}/out/args' | grep -q '^\[起動の知らせ\] .*model=gpt は'"

setup
profile
printf '%s\n<session-rollover phase="start">\ntier=normal\nmode=continue\nmodel=haiku\neffort=medium\n</session-rollover>' "${ROLLED}" > "${T}/msg"
launch --child --first-message-file "${T}/msg"
check "入れ替えで起き直した子は、 封筒の model を読む" [ "$(after --model)" = "haiku" ]
check "入れ替えで起き直した子は、 封筒の effort を読む" [ "$(after --effort)" = "medium" ]

setup
mkdir -p "${T}/agent/templates"
cat > "${T}/agent/templates/claude-child.json" <<'JSON'
{"model": "sonnet", "models": "sonnet", "disallowed_tools": "Agent", "colour": "red",
 "env": {"AGENT_TIER": "x", "GUARD_WORK_FOLDER": "/", "ANTHROPIC_API_KEY": "k", "CHILD_PROFILE_ENV": "1"}}
JSON
child_msg $'model=son\n'
launch --child --first-message-file "${T}/msg"
check "形の違う models は使わない (= 部分一致で son を採らない)" [ "$(after --model)" = "sonnet" ]
check "形の違う disallowed_tools は使わない" lacks "${T}/out/args" "--disallowedTools"
check "知らない鍵は 1 行で言う" grep -q "知らない鍵 colour" "${T}/out/stderr"
check "env で階層を上書きしない" has "${T}/out/env" "AGENT_TIER=normal"
check "env で番人の folder を上書きしない" lacks "${T}/out/env" "GUARD_WORK_FOLDER=/"
check "env で API の鍵を足さない" has "${T}/out/env" "ANTHROPIC_API_KEY=unset"
check "決まった頭でない env は渡す" has "${T}/out/env" "CHILD_PROFILE_ENV=1"

REAL_PROFILE="${TOOLING}/../templates/claude-child.json"
if [ -f "${REAL_PROFILE}" ]; then
    check "エージェントの子の設定は、 鍵も形も全部使える (= 知らせが出ない)" python3 - "${LAUNCH}" "${REAL_PROFILE}" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("launch", sys.argv[1]); m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
profile = json.load(open(sys.argv[2])); notes = []
kept = m.checked_profile(profile, notes)
sys.exit(1 if notes or kept.get("model") not in kept.get("models", []) or kept.get("effort") not in kept.get("efforts", []) else 0)
PY
fi

setup
profile
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "子でない起動は子の設定を読まない" bash -c "! grep -qxF -- --disallowedTools '${T}/out/args' && grep -qxF 'CHILD_PROFILE_ENV=unset' '${T}/out/env'"

setup
mkdir -p "${T}/agent/templates"
printf '{' > "${T}/agent/templates/claude-child.json"
child_msg ''
launch --child --first-message-file "${T}/msg"
check "読めない設定は既定で起動し、 1 行で言う" bash -c "[ \"\$(grep -A1 -xF -- --model '${T}/out/args' | tail -1)\" = sonnet ] && grep -q 'を読めません' '${T}/out/stderr'"

# --- 全部のタブの起動の設定 (= templates/claude-parent.json) -------------------------------

parent_profile() {
    mkdir -p "${T}/agent/templates"
    cat > "${T}/agent/templates/claude-parent.json" <<'JSON'
{"env": {"PARENT_PROFILE_ENV": "1", "CHILD_PROFILE_ENV": "parent"},
 "settings": {"theme": "parent", "verbose": true},
 "disallowed_tools": ["Agent", "Artifact"]}
JSON
}
said() { grep -qF -- "$1" "${T}/out/stderr"; }
last_arg_is() { [ "$(tail -1 "${T}/out/args")" = "$1" ]; }
nothing_removed() { has "${T}/out/args" "おはよう" && lacks "${T}/out/args" "--disallowedTools"; }

setup
parent_profile
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "子でない起動は親の表の道具を外す" [ "$(after --disallowedTools)" = "Agent,Artifact" ]
check "子でない起動は親の表の settings を渡す" [ "$(after --settings)" = '{"theme": "parent", "verbose": true}' ]
check "子でない起動は親の表の env を渡す" has "${T}/out/env" "PARENT_PROFILE_ENV=1"
check "親の表の --disallowedTools は --model より前" \
    [ "$(grep -nxF -- --disallowedTools "${T}/out/args" | cut -d: -f1)" -lt "$(grep -nxF -- --model "${T}/out/args" | cut -d: -f1)" ]
check "親の表があっても、 発話はそのまま最後の引数" last_arg_is "おはよう"
check "親の表が使えれば、 表のことは何も言わない" lacks_text "${T}/out/stderr" "claude-parent.json"

setup
parent_profile
profile
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "子の表が在っても、 子でない起動は親の表の道具だけを外す" [ "$(after --disallowedTools)" = "Agent,Artifact" ]
check "子の表が在っても、 子でない起動の env は親の値" has "${T}/out/env" "CHILD_PROFILE_ENV=parent"

setup
parent_profile
mkdir -p "${T}/home/.claude/projects/-agent"
printf '{"type": "user", "message": {"content": "おはよう"}}\n' > "${T}/home/.claude/projects/-agent/parent-1.jsonl"
launch --resume parent-1 < /dev/null
check "再開した会話も親の表の道具を外す" [ "$(after --disallowedTools)" = "Agent,Artifact" ]

setup
parent_profile
cat > "${T}/agent/templates/claude-child.json" <<'JSON'
{"env": {"CHILD_PROFILE_ENV": "child"}, "settings": {"theme": "child"},
 "disallowed_tools": ["Workflow", "Agent", "ScheduleWakeup"]}
JSON
child_msg ''
launch --child --first-message-file "${T}/msg"
check "子は親の表と子の表の和集合を、 並びを保って重複なく外す" \
    [ "$(after --disallowedTools)" = "Agent,Artifact,Workflow,ScheduleWakeup" ]
check "子の env は同じ名前を子の値にする" has "${T}/out/env" "CHILD_PROFILE_ENV=child"
check "子は親の表だけに在る env も持つ" has "${T}/out/env" "PARENT_PROFILE_ENV=1"
check "子の settings は同じ鍵を子の値にし、 親だけの鍵を残す" [ "$(after --settings)" = '{"theme": "child", "verbose": true}' ]

setup
parent_profile
child_msg ''
launch --child --first-message-file "${T}/msg"
check "子の表が無くても、 子は親の表の道具を外す" [ "$(after --disallowedTools)" = "Agent,Artifact" ]

setup
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "親の表が無ければ道具を外さずに起動する" nothing_removed
check "親の表が無いことを 1 行で言う" said "claude-parent.json が無いので"

setup
profile
child_msg ''
launch --child --first-message-file "${T}/msg"
check "親の表が無くても、 子は子の表で起動する" [ "$(after --disallowedTools)" = "Agent,Workflow" ]
check "親の表が無いことは子の起動でも 1 行で言う" said "claude-parent.json が無いので"
check "親の表が無い知らせは、 子の最初の発話に足さない" last_arg_is "</agent-message>"

for broken in '{' '["Agent"]'; do
    setup
    mkdir -p "${T}/agent/templates"
    printf '%s' "${broken}" > "${T}/agent/templates/claude-parent.json"
    printf 'おはよう' > "${T}/msg"
    launch --first-message-file "${T}/msg"
    check "壊れた親の表 (${broken}) では道具を外さずに起動する" nothing_removed
    check "壊れた親の表 (${broken}) は 1 行で言う" said "claude-parent.json を読めません"
done

setup
profile
printf '{' > "${T}/agent/templates/claude-parent.json"
child_msg ''
launch --child --first-message-file "${T}/msg"
check "壊れた親の表でも、 子は子の表で起動する" [ "$(after --disallowedTools)" = "Agent,Workflow" ]

setup
mkdir -p "${T}/agent/templates"
cat > "${T}/agent/templates/claude-parent.json" <<'JSON'
{"model": "haiku", "efforts": ["low"], "disallowed_tools": ["Agent"],
 "env": {"AGENT_TIER": "x", "PARENT_PROFILE_ENV": "1"}}
JSON
printf 'おはよう' > "${T}/msg"
launch --first-message-file "${T}/msg"
check "親の表の model は使わない" [ "$(after --model)" = "fable" ]
check "親の表の知らない鍵は file の名前を添えて言う" said "claude-parent.json の知らない鍵 model を使いません"
check "親の表では efforts も知らない鍵" said "claude-parent.json の知らない鍵 efforts を使いません"
check "知らない鍵が在っても、 知っている鍵は使う" [ "$(after --disallowedTools)" = "Agent" ]
check "親の表の env でも階層を上書きしない" has "${T}/out/env" "AGENT_TIER=normal"
check "親の表の書けない env は file の名前を添えて言う" said "claude-parent.json の env の AGENT_TIER は書けないので"
check "子でない起動の知らせは、 発話に足さない" last_arg_is "おはよう"
child_msg ''
launch --child --first-message-file "${T}/msg"
check "親の表の知らない鍵は、 子の最初の発話にも載る" \
    bash -c "tail -1 '${T}/out/args' | grep -q '^\[起動の知らせ\] .*claude-parent.json の知らない鍵 model'"

REAL_PARENT_PROFILE="${TOOLING}/../templates/claude-parent.json"
if [ -f "${REAL_PARENT_PROFILE}" ]; then
    check "エージェントの親の設定は、 鍵も形も全部使える (= 知らせが出ない)" python3 - "${LAUNCH}" "${REAL_PARENT_PROFILE}" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("launch", sys.argv[1]); m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
profile = json.load(open(sys.argv[2])); args, env, notes = m.parent_launch(profile)
sys.exit(1 if notes or "--disallowedTools" not in args else 0)
PY
fi

# --- 入口 ------------------------------------------------------------------------

setup
mkdir -p "${T}/home/.claude/projects/-agent"
touch "${T}/home/.claude/projects/-agent/entry-1.jsonl"
env -u CLAUDE_CONFIG_DIR -u PWA_SID -u AGENT_TIER -u GUARD_WORK_FOLDER -u AGENT_CHILD HOME="${T}/home" \
    AGENT_CLAUDE_BIN="${T}/claude" OUT="${T}/out" bash "${ENTRY}" --resume entry-1 --fork-session < /dev/null 2> /dev/null
check "入口は渡した引数を本体へ渡し、 claude まで届く" \
    bash -c "grep -qxF -- --resume '${T}/out/args' && grep -qxF entry-1 '${T}/out/args' && grep -qxF -- --fork-session '${T}/out/args'"

echo "claude-launch: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
