#!/bin/bash
# .tooling/lib/client_tabs.py の試験。 OS の folder に見立てた作り物の folder の `tabs` だけなら None、 ~/.local/bin に見立てた folder に
# `tabs` が在ればそれ (= PATH の前後を問わない)、 実行できない `tabs` は飛ばし、 差し替えの環境変数が絶対 path と名前で効き、
# 命令として打つと path を 1 行出して無ければ何も出さずに終了コード 1、 本物の OS の folder の定数 (/usr/bin・/bin) だけの PATH では何も出ない事を確かめる。
#
#   bash .tooling/tests/test-client-tabs.sh
set -uo pipefail

LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib"
PYTHON="$(command -v python3)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

OS_DIR="${T}/usr-bin"
LOCAL_DIR="${T}/local-bin"
OTHER_DIR="${T}/other-bin"
mkdir -p "${OS_DIR}" "${LOCAL_DIR}" "${OTHER_DIR}"
for dir in "${OS_DIR}" "${LOCAL_DIR}"; do
    printf '#!/bin/bash\nexit 0\n' > "${dir}/tabs"
    chmod +x "${dir}/tabs"
done

expect() { # <名前> <出た物> <期待>
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s\n  got: %s\n  want: %s\n' "$1" "$2" "$3"; fi
}

# 関数を直に呼ぶ: <PATH の値> <OS の folder>... (= 差し替えの環境変数は REPLACING_ENV が在れば渡す)
find_tabs() {
    "${PYTHON}" -c 'import os, sys
sys.path.insert(0, sys.argv[1])
from client_tabs import client_tabs
print(client_tabs(os.environ.get("REPLACING_ENV") or None, search_path=sys.argv[2], os_folders=sys.argv[3:]))' "${LIB}" "$@"
}

expect "OS の folder の tabs だけなら None" "$(find_tabs "${OS_DIR}" "${OS_DIR}")" "None"
expect "PATH に何も無ければ None" "$(find_tabs "${OTHER_DIR}" "${OS_DIR}")" "None"
expect "OS の folder の後ろの client の tabs を選ぶ" "$(find_tabs "${OS_DIR}:${LOCAL_DIR}" "${OS_DIR}")" "${LOCAL_DIR}/tabs"
expect "client の tabs が前でも同じ" "$(find_tabs "${LOCAL_DIR}:${OS_DIR}" "${OS_DIR}")" "${LOCAL_DIR}/tabs"
expect "tabs の無い folder は飛ばす" "$(find_tabs "${OTHER_DIR}:${LOCAL_DIR}" "${OS_DIR}")" "${LOCAL_DIR}/tabs"
expect "空の欄は飛ばす" "$(find_tabs ":${LOCAL_DIR}" "${OS_DIR}")" "${LOCAL_DIR}/tabs"

ln -s "${OS_DIR}" "${T}/bin-link"
expect "OS の folder への symlink も OS の folder" "$(find_tabs "${T}/bin-link" "${OS_DIR}")" "None"

chmod -x "${LOCAL_DIR}/tabs"
expect "実行できない tabs は選ばない" "$(find_tabs "${LOCAL_DIR}" "${OS_DIR}")" "None"
chmod +x "${LOCAL_DIR}/tabs"

# 差し替えの環境変数
expect "絶対 path の差し替えは OS の folder の外か内かを問わずそのまま使う" "$(REPLACING_ENV=FAKE_TABS FAKE_TABS="${OS_DIR}/tabs" find_tabs "${OTHER_DIR}" "${OS_DIR}")" "${OS_DIR}/tabs"
expect "名前の差し替えは PATH から引く" "$(REPLACING_ENV=FAKE_TABS FAKE_TABS=tabs PATH="${LOCAL_DIR}:${PATH}" find_tabs "${OTHER_DIR}" "${OS_DIR}")" "${LOCAL_DIR}/tabs"
expect "差し替えが指す物が無ければ None" "$(REPLACING_ENV=FAKE_TABS FAKE_TABS="${T}/no-such-tabs" find_tabs "${LOCAL_DIR}" "${OS_DIR}")" "None"
expect "差し替えの変数が空なら PATH を見る" "$(REPLACING_ENV=FAKE_TABS FAKE_TABS= find_tabs "${LOCAL_DIR}" "${OS_DIR}")" "${LOCAL_DIR}/tabs"

# 命令として: path を 1 行出す / 無ければ何も出さずに終了コード 1。 OS の folder は本物の定数 (/usr/bin など)
out="$(PATH="${LOCAL_DIR}:/usr/bin:/bin" "${PYTHON}" "${LIB}/client_tabs.py")"
expect "命令は client の tabs の path を 1 行出す" "${out}" "${LOCAL_DIR}/tabs"
out="$(PATH="/usr/bin:/bin:/usr/sbin:/sbin" "${PYTHON}" "${LIB}/client_tabs.py")"
code=$?
expect "OS の folder だけの PATH では何も出さない" "${out}" ""
expect "OS の folder だけの PATH では終了コード 1" "${code}" "1"
out="$(PATH="${OTHER_DIR}" "${PYTHON}" "${LIB}/client_tabs.py")"
code=$?
expect "tabs が無い PATH でも何も出さずに終了コード 1" "${out}:${code}" ":1"

echo "client-tabs: pass=${pass} fail=${fail}"
[ "${fail}" -eq 0 ]
