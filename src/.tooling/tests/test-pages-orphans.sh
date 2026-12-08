#!/bin/bash
# .tooling/startup/pages_orphans.py の test。 作り物の agent の根と `tabs` の身代わりを置き、 起動した階層の pages/ の
# 残り物が、 生きているタブ・別の機械のタブ・`_` 始まりを数えずに、 中身ありと雛形だけに分かれて出る事と、
# git に載っていない folder にだけ経過日数 (= 中の一番新しい file の時刻から) が付く事と、
# 生きているが別の階層のタブの folder を数える事と、 階層のトップが、 説明のページを持つこの階層のタブを指していない時と
# 先の無いリンクを持つ時に数える事 (= 階層の伏せてあるタブは数えない) と、
# タブの一覧が読めない時に UNKNOWN になる事と、 git に載っていて一度もこの機械で見ていない id の folder を
# 残り物に数えず「別の機械のタブか不明」に出す事と、 ページの名前の崩れ (題が無い・同じ題・辿れない) を数える事を確かめる。
#
#   bash .tooling/tests/test-pages-orphans.sh
set -uo pipefail
# pre-commit から流れる時に git が渡す変数が残ると、 下の作り物の repo ではなく本物の repo を指す
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE

CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/startup/pages_orphans.py"
PYTHON="$(command -v python3)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

ROOT="${T}/agent"
# 見た id の状態は作り物の器の根へ書かせる (本物の状態に触らない)
export AGENT_PLATFORM_ROOT="${T}/platform"
BIN="${T}/bin"
mkdir -p "${BIN}"
ln -s "$(command -v git)" "${BIN}/git"

# 身代わりの tabs を置く: <tabs list の出力> <終了コード>
fake_tabs() {
    printf '#!/bin/bash\n[ "$1" = list ] || exit 9\nprintf %%s %q\nexit %s\n' "$1" "$2" > "${BIN}/tabs"
    chmod +x "${BIN}/tabs"
}
# PATH は身代わりの folder だけにする (macOS の /usr/bin には、端末の tab 位置を決める別の tabs が在る)。 git だけは身代わりの folder に繋ぐ
run() { PATH="${BIN}" "${PYTHON}" "${CHECK}" --root "${ROOT}" "$@"; }

check() {
    local name="$1" got="$2" want="$3"
    if [ "${got}" = "${want}" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL ${name}"
        echo "  want: ${want}"
        echo "  got:  ${got}"
    fi
}

# 日数を数える試験の物差し: 中の file の時刻を <日数> 日と半日前にする (半日は、 流している間に経つ秒を丸めに食わせないため)
age_folder() {
    "${PYTHON}" - "$1" "$2" <<'PY'
import os, sys, time
folder, days = sys.argv[1], float(sys.argv[2])
when = time.time() - (days + 0.5) * 86400
for root, _dirs, names in os.walk(folder):
    for name in names:
        os.utime(os.path.join(root, name), (when, when))
PY
}

# 題を持つページを 1 本書く: <file> <題> [本文]
write_page() { printf '<title>%s</title>\n%s\n' "$2" "${3:-}" > "$1"; }

# 階層の pages/ を作る: <pages の folder>。 ses_withdata の中身は 5 日前の物にする
make_pages() {
    local pages="$1"
    mkdir -p "${pages}/_template-tab" "${pages}/_common" "${pages}/_archive/ses_old"
    write_page "${pages}/index.html" top
    for id in ses_live ses_home ses_withpage ses_withdata ses_bare; do
        mkdir -p "${pages}/${id}"
        write_page "${pages}/${id}/index.html" "${id}"
        echo memo > "${pages}/${id}/memo.md"
    done
    mkdir -p "${pages}/ses_withpage/model" "${pages}/ses_withdata/data"
    write_page "${pages}/ses_withpage/model/depth.html" depth
    write_page "${pages}/ses_withpage/index.html" ses_withpage '<a href="./model/depth.html">depth</a>'
    echo 1 > "${pages}/ses_withdata/data/values.csv"
    age_folder "${pages}/ses_withdata" 5
}

make_pages "${ROOT}/pages"
make_pages "${ROOT}/projects/見本/subprojects/親/pages"
# 根の pages/ のうち ses_bare だけを git に載せる (= 載っている folder には日数を付けない)
git -C "${ROOT}" init -q
git -C "${ROOT}" add -- pages/ses_bare
# git の外の根 (= git が読めない時は全部を載っていない物として数える)
make_pages "${T}/nogit/pages"
LIST=$'ses_live  normal  口座=personal  busy  境界=なし  main  (= このタブ)\nhome:ses_home  別の機械  main'

fake_tabs "${LIST}" 0
NEVER_SEEN="pages_orphans: 2 (中身あり 2: ses_withdata(5日) ses_withpage(0日) / 雛形だけ 0: - / 別の機械のタブか不明 1: ses_bare)"
check "git に載っていて一度も見ていない id は、数から外して不明に出す" "$(run --tier normal)" "${NEVER_SEEN}"
fake_tabs "${LIST}"$'\nhome:ses_bare  別の機械  bare' 0
run --tier normal > /dev/null
fake_tabs "${LIST}" 0
check "別の機械の行で見た id は、この機械で見た物に数えない" "$(run --tier normal)" "${NEVER_SEEN}"
printf 'ses_live\nses_home\nses_withpage\nses_withdata\n' > "${T}/only-unknown.txt"
check "不明だけなら 0 と出す" "$(run --tier normal --live-ids "${T}/only-unknown.txt")" \
    "pages_orphans: 0 (別の機械のタブか不明 1: ses_bare)"
fake_tabs "${LIST}"$'\nses_bare  normal  口座=personal  idle  境界=なし  bare' 0
run --tier normal > /dev/null
fake_tabs "${LIST}" 0
# ここから下の ses_bare は、この機械で見た後に居なくなったタブ
check "normal の pages/ を、生きているタブ・別の機械のタブ・_ 始まりを外して分け、git に載る物には日数を付けない" \
    "$(run --tier normal)" \
    "pages_orphans: 3 (中身あり 2: ses_withdata(5日) ses_withpage(0日) / 雛形だけ 1: ses_bare)"
check "AGENT_TIER の階層の pages/ を見る (git に何も載っていないので日数が付き、normal のタブの folder は別の階層のタブに出る)" \
    "$(AGENT_TIER=projects/見本/subprojects/親 run)" \
    "pages_orphans: 4 (中身あり 2: ses_withdata(5日) ses_withpage(0日) / 雛形だけ 1: ses_bare(0日) / 別の階層のタブ 1: ses_live→normal)"
check "git の外の根は、全部に日数が付く" \
    "$("${PYTHON}" "${CHECK}" --root "${T}/nogit" --tier normal --live-ids <(printf 'ses_live\nses_home\n'))" \
    "pages_orphans: 3 (中身あり 2: ses_withdata(5日) ses_withpage(0日) / 雛形だけ 1: ses_bare(0日))"
check "pages/ の無い階層は 0" "$(run --tier projects/見本)" "pages_orphans: 0 (この階層に pages/ が無い)"

LIVE="${T}/live.txt"
printf 'ses_live\nses_home\nses_withpage\nses_withdata\nses_bare\n' > "${LIVE}"
check "全部が生きているタブなら 0" "$(run --tier normal --live-ids "${LIVE}")" "pages_orphans: 0"

# 階層の目: ses_withpage はこの階層のタブで説明のページを持つ / ses_withdata は下の階層へ移ったタブ /
# ses_bare は境界の外のタブ (階層が伏せてある)
TIERED=$'ses_live  normal  口座=personal  busy  境界=なし  main\nses_withpage  normal  口座=personal  idle  境界=なし  page\nses_withdata  projects/見本  口座=personal  idle  境界=なし  moved\nses_bare  別の境界  口座=work  idle  境界=1  (別の境界のタブ)\nhome:ses_home  別の機械  main'
fake_tabs "${TIERED}" 0
check "移ったタブは別の階層のタブに、説明のページを持つのにトップが指さないタブは辿れないに出る (境界の外のタブは数えない)" \
    "$(run --tier normal)" \
    "pages_orphans: 2 (中身あり 0: - / 雛形だけ 0: - / 別の階層のタブ 1: ses_withdata→projects/見本 / 階層のトップから辿れない 1: ses_withpage)"
printf '<title>top</title>\n<a href="./ses_withpage/index.html">page</a> <a href="../projects/見本/pages/index.html">下</a> <a href="https://example.com">外</a> <a href="#top">頭</a>\n' > "${ROOT}/pages/index.html"
mkdir -p "${ROOT}/projects/見本/pages" && echo top > "${ROOT}/projects/見本/pages/index.html"
check "トップが指していれば辿れないに出ない (外と # のリンクは見ない)" \
    "$(run --tier normal)" \
    "pages_orphans: 1 (中身あり 0: - / 雛形だけ 0: - / 別の階層のタブ 1: ses_withdata→projects/見本)"
printf '<title>top</title>\n<a href="./ses_withpage/index.html">page</a> <a href="./ses_gone/index.html">古い</a>\n' > "${ROOT}/pages/index.html"
check "トップのリンクの先が無ければ出る" \
    "$(run --tier normal)" \
    "pages_orphans: 2 (中身あり 0: - / 雛形だけ 0: - / 別の階層のタブ 1: ses_withdata→projects/見本 / 階層のトップの無いリンク先 1: ./ses_gone/index.html)"
printf '<title>top</title>\n<!-- 例: <tr><td><a href="./<タブの id>/index.html">タブ</a></td></tr> -->\n<a href="./ses_withpage/index.html">page</a>\n' > "${ROOT}/pages/index.html"
check "トップの HTML のコメントの中の例のリンクは数えない" \
    "$(run --tier normal)" \
    "pages_orphans: 1 (中身あり 0: - / 雛形だけ 0: - / 別の階層のタブ 1: ses_withdata→projects/見本)"
fake_tabs "${TIERED//projects\/見本/orgs/acme/projects/inhouse}" 0
check "org の下の階層を名乗るタブも、階層の分かるタブとして別の階層のタブに出る" \
    "$(run --tier normal)" \
    "pages_orphans: 1 (中身あり 0: - / 雛形だけ 0: - / 別の階層のタブ 1: ses_withdata→orgs/acme/projects/inhouse)"
fake_tabs "${TIERED}" 0
printf 'ses_live normal\nses_home\nses_withpage normal\nses_withdata normal\nses_bare normal\n' > "${LIVE}"
write_page "${ROOT}/pages/index.html" top
check "--live-ids の 2 つ目の欄の階層も読み、html を持たないタブ (data だけ) は辿れないに数えない" \
    "$(run --tier normal --live-ids "${LIVE}")" \
    "pages_orphans: 1 (中身あり 0: - / 雛形だけ 0: - / 階層のトップから辿れない 1: ses_withpage)"
# 名前の崩れ: 崩れの無い根から、1 つずつ崩して戻す
FLAWS="${T}/flaws"
make_pages "${FLAWS}/pages"
P="${FLAWS}/pages"
printf 'ses_live\nses_home\nses_withpage\nses_withdata\nses_bare\n' > "${LIVE}"
flaws() { "${PYTHON}" "${CHECK}" --root "${FLAWS}" --tier normal --live-ids "${LIVE}"; }
EMPTY="中身あり 0: - / 雛形だけ 0: -"

# 数えない物と、 辿れる道の見本: 退避・図の元・組み立ての元、 2 段のリンク、 folder へのリンク、 メモからのリンク
mkdir -p "${P}/ses_withpage/_archive" "${P}/ses_withpage/src" "${P}/ses_live/memo-only" "${P}/ses_live/dir"
echo old > "${P}/ses_withpage/_archive/old.html"
echo source > "${P}/ses_withpage/src/part.html"
echo source > "${P}/ses_withpage/model/page.template.html"
write_page "${P}/ses_withpage/model/depth.html" depth "<a href='deeper.html?a=1#b'>next</a>"
write_page "${P}/ses_withpage/model/deeper.html" deeper
write_page "${P}/ses_live/memo-only/a.html" memo-a
write_page "${P}/ses_live/memo-only/b.html" memo-b
write_page "${P}/ses_live/dir/index.html" in-dir
printf '[a](memo-only/a.html)\n`%s`\n[dir](dir/)\n' "${P}/ses_live/memo-only/b.html" > "${P}/ses_live/memo.md"
check "崩れの無いページは行を変えない" "$(flaws)" "pages_orphans: 0"

printf '<svg><title>図の題</title></svg>\n' > "${P}/ses_withpage/model/deeper.html"
check "題の無いページを数える (図の中の title は題でない)" "$(flaws)" \
    "pages_orphans: 1 (${EMPTY} / 題の無いページ 1: ses_withpage/model/deeper.html)"
write_page "${P}/ses_withpage/model/deeper.html" depth
check "同じ題のページを組と本数で数える" "$(flaws)" \
    "pages_orphans: 2 (${EMPTY} / 同じ題のページ 1組2本: ses_withpage/model/deeper.html ses_withpage/model/depth.html)"
write_page "${P}/ses_withpage/model/deeper.html" deeper
write_page "${P}/ses_withpage/model/lost.html" lost
check "どこからも辿れないページを数える" "$(flaws)" \
    "pages_orphans: 1 (${EMPTY} / 辿れないページ 1: ses_withpage/model/lost.html)"
for n in 1 2 3; do write_page "${P}/ses_withpage/model/lost${n}.html" "lost${n}"; done
check "path は先頭の 3 本まで" "$(flaws)" \
    "pages_orphans: 4 (${EMPTY} / 辿れないページ 4: ses_withpage/model/lost.html ses_withpage/model/lost1.html ses_withpage/model/lost2.html)"

fake_tabs "" 1
check "tabs list が失敗したら UNKNOWN" "$(run --tier normal)" "pages_orphans: UNKNOWN (tabs list が読めない (PWA のタブの外))"
rm -f "${BIN}/tabs"
check "tabs が無ければ UNKNOWN" "$(run --tier normal)" "pages_orphans: UNKNOWN (tabs が無い)"

echo "test-pages-orphans: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
