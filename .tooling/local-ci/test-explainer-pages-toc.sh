#!/bin/bash
# 横の目次の部品を根から直に読む形の test。 作り物のエージェントの根 (= 根・プロジェクト・サブプロジェクトの階層と、
# タブ・枝 (2 段まで) のページ) を組み、 install_toc.py が根の部品への正しい相対の 1 行を入れ、 2 回流しても増えず、
# 階層の写しを指す古い行を直し、 写しを作らない事と、 check-tab-links.py が誤った path と階層に残った写しを名指して
# 正しい形を 0 件にする事を確かめる。 階層の一覧 pages/_toc.json は、 数える相手と題の名前と、 ページの増減・題の直しの後に
# --tier-only の書き直しで中身が一致する事と、 型の .gitignore の雛形がどの深さの一覧も外す事を確かめる。
# 部品は、 タブのトップを自分の置き場でなく
# ページの URL から決める事 (6 場面) と、 一覧から「階層 → タブ → folder → ページ」の木を組む事を、
# node で DOM に触らない関数だけを取り出して確かめる (node が無い時は skip と名乗る)。
#
#   bash .tooling/local-ci/test-explainer-pages-toc.sh   (= `task ci` が呼ぶ)
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../src" && pwd)"
SKILL_SCRIPTS="${SRC}/.claude/skills/explainer-pages/scripts"
COMPONENT="${SRC}/pages/_common/toc-sidebar.js"
# script は resolve した path を出すので、 macOS の /var → /private/var の link を作業の folder から外しておく
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T}"' EXIT
pass=0
fail=0

AGENT="${T}/agent"
INSTALL="${AGENT}/.claude/skills/explainer-pages/scripts/install_toc.py"
CHECK="${AGENT}/.claude/skills/explainer-pages/scripts/check-tab-links.py"

check() { # <説明> <期待> <実際>
    if [ "$3" = "$2" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL: $1"
        echo "  want: $2"
        echo "  got:  $3"
    fi
}

# ページ 1 本を書く: <path> <本文のリンク>
page() {
    mkdir -p "$(dirname "$1")"
    printf '<html><body>\n<main><h1>t</h1>%s</main>\n</body></html>\n' "${2:-}" > "$1"
}
# トップページの頭の元 (= 決まった形の top.json。 この試験が見るのは path と link だけ): <タブの folder>
head_of() {
    mkdir -p "$1"
    printf '%s\n' '{"updated": "2026-01-02", "what": "w", "main": "m", "flow_title": "f", "flow": [{"name": "a"}, {"name": "b"}, {"name": "c"}], "done": ["d"], "open": [], "next": ["n"]}' > "$1/top.json"
}
# 題の在るページ 1 本を書く: <path> <題>
titled() {
    mkdir -p "$(dirname "$1")"
    printf '<html><head><title>%s</title></head><body>\n<main></main>\n</body></html>\n' "$2" > "$1"
}
# 一覧の中の値を引く: <_toc.json> <python の式 (d が一覧)>
listed() { python3 -I -c 'import json, sys; d = json.load(open(sys.argv[1], encoding="utf-8")); print(eval(sys.argv[2]))' "$1" "$2" 2>&1; }
# ページが部品を読む行の path (= 1 行も無ければ空)
loaded() { sed -n 's/.*<script src="\([^"]*toc-sidebar.js\)".*/\1/p' "$1"; }

# 作り物の根: 根・プロジェクト P・P の下のサブプロジェクト S。 タブは階層ごとに 1 つ、 P のタブは枝を 2 段まで持つ
mkdir -p "${AGENT}/.claude/skills/explainer-pages/scripts" "${AGENT}/pages/_common"
cp "${SKILL_SCRIPTS}/install_toc.py" "${SKILL_SCRIPTS}/check-tab-links.py" "${SKILL_SCRIPTS}/toc_list.py" "${SKILL_SCRIPTS}/toc_order.py" \
    "${SKILL_SCRIPTS}/tab_top.py" \
    "${AGENT}/.claude/skills/explainer-pages/scripts/"
mkdir -p "${AGENT}/.tooling/startup" "${AGENT}/.tooling/lib"
cp "${SRC}/.tooling/startup/pages_orphans.py" "${AGENT}/.tooling/startup/"
# pages_orphans.py は client の tabs を lib/client_tabs.py で引く
cp "${SRC}/.tooling/lib/client_tabs.py" "${AGENT}/.tooling/lib/"
cp "${COMPONENT}" "${AGENT}/pages/_common/toc-sidebar.js"
for tier in "" tiers/P/ tiers/P/tiers/S/; do
    mkdir -p "${AGENT}/${tier}"
    echo "# v" > "${AGENT}/${tier}vision.md"
done
ROOT_PAGES="${AGENT}/pages"
P_PAGES="${AGENT}/tiers/P/pages"
S_PAGES="${AGENT}/tiers/P/tiers/S/pages"
page "${ROOT_PAGES}/index.html"
page "${ROOT_PAGES}/ses_root/index.html" '<a href="x.html">x</a>'
page "${ROOT_PAGES}/ses_root/x.html"
page "${P_PAGES}/index.html"
page "${P_PAGES}/ses_tab/index.html" '<a href="model/a.html">a</a><a href="model/deep/c.html">c</a>'
page "${P_PAGES}/ses_tab/model/a.html"
page "${P_PAGES}/ses_tab/model/deep/c.html"
page "${S_PAGES}/ses_sub/index.html" '<a href="branch/b.html">b</a>'
page "${S_PAGES}/ses_sub/branch/b.html"
head_of "${ROOT_PAGES}/ses_root"
head_of "${P_PAGES}/ses_tab"
head_of "${S_PAGES}/ses_sub"
# 組み立ての元 (= src/ の下と、 名前に template を含む物) は触らない
page "${P_PAGES}/ses_tab/src/build.html"
page "${P_PAGES}/ses_tab/model/chart-template.html"

# --- install_toc.py: 入れる ---
out="$(python3 -I "${INSTALL}" "${ROOT_PAGES}" "${AGENT}/tiers" 2>&1)"
check "install: 部品を読む行が無かった 9 本に入れる" "9" "$(printf '%s\n' "${out}" | grep -c '^added: ')"
check "install: 組み立ての元 2 本は skipped" "2" "$(printf '%s\n' "${out}" | grep -c '^skipped: ')"
check "install: 出力はページ 1 本に 1 行" "11" "$(printf '%s\n' "${out}" | grep -vc '^toc: ')"
check "install: 3 つの階層の一覧を書く" "3" "$(printf '%s\n' "${out}" | grep -c '^toc: .*/pages/_toc.json$')"
check "install: 根のタブのページ" "../_common/toc-sidebar.js" "$(loaded "${ROOT_PAGES}/ses_root/x.html")"
check "install: プロジェクトの階層のトップ" "../../../pages/_common/toc-sidebar.js" "$(loaded "${P_PAGES}/index.html")"
check "install: プロジェクトのタブのトップ" "../../../../pages/_common/toc-sidebar.js" "$(loaded "${P_PAGES}/ses_tab/index.html")"
check "install: プロジェクトのタブの枝 (1 段)" "../../../../../pages/_common/toc-sidebar.js" "$(loaded "${P_PAGES}/ses_tab/model/a.html")"
check "install: プロジェクトのタブの枝 (2 段)" "../../../../../../pages/_common/toc-sidebar.js" "$(loaded "${P_PAGES}/ses_tab/model/deep/c.html")"
check "install: サブプロジェクトのタブの枝" "../../../../../../../pages/_common/toc-sidebar.js" "$(loaded "${S_PAGES}/ses_sub/branch/b.html")"
check "install: 組み立ての元には入れない" "" "$(loaded "${P_PAGES}/ses_tab/src/build.html")$(loaded "${P_PAGES}/ses_tab/model/chart-template.html")"
check "install: 階層に部品の写しを作らない" "0" "$(find "${AGENT}/tiers" -name 'toc-sidebar.js' | wc -l | tr -d ' ')"

# --- install_toc.py: 2 回流しても増えない ---
before="$(find "${AGENT}/pages" "${AGENT}/tiers" -name '*.html' -exec cksum {} + | sort)"
out="$(python3 -I "${INSTALL}" "${ROOT_PAGES}" "${AGENT}/tiers" 2>&1)"
check "install: 2 回目は全部 ok (組み立ての元の 2 本は skipped)" "9 2" "$(printf '%s\n' "${out}" | grep -c '^ok: ') $(printf '%s\n' "${out}" | grep -c '^skipped: ')"
check "install: 2 回目はページを書き換えない" "${before}" "$(find "${AGENT}/pages" "${AGENT}/tiers" -name '*.html' -exec cksum {} + | sort)"
check "install: 中身が同じなら一覧を書き直さない" "0" "$(printf '%s\n' "${out}" | grep -c '^toc: ')"
check "install: 部品を読む行は 1 本に 1 行" "1" "$(grep -c 'toc-sidebar.js' "${P_PAGES}/ses_tab/model/a.html")"

# --- install_toc.py: 階層の写しを指す古い行を直す ---
sed -i.bak 's#src="[^"]*"#src="../_common/toc-sidebar.js"#' "${P_PAGES}/ses_tab/model/a.html" && rm -f "${P_PAGES}/ses_tab/model/a.html.bak"
out="$(python3 -I "${INSTALL}" "${P_PAGES}/ses_tab/model/a.html" 2>&1)"
check "install: 古い行は fixed と出す" "fixed: ${P_PAGES}/ses_tab/model/a.html" "${out}"
check "install: 古い行を根の部品への path に直す" "../../../../../pages/_common/toc-sidebar.js" "$(loaded "${P_PAGES}/ses_tab/model/a.html")"

# --- check-tab-links.py: 正しい形は 0 件 ---
for tab in "${ROOT_PAGES}/ses_root" "${P_PAGES}/ses_tab" "${S_PAGES}/ses_sub"; do
    out="$(python3 -I "${CHECK}" "${tab}" 2>&1)"
    check "check: 正しい形は 0 件 (${tab#"${AGENT}/"})" "0 ok: ${tab} のトップページから全部辿れる" "$? ${out}"
done

# --- check-tab-links.py: 階層の pages/ そのものはタブの folder でないと断る (= 雛形のままのタブを抜けに数えない) ---
out="$(python3 -I "${CHECK}" "${P_PAGES}" 2>&1)"
check "check: 階層の pages/ を渡すと 2 で終わる" "2" "$?"
check "check: 階層の pages/ を渡すと、 タブの folder と pages_orphans を名指す" \
    "タブの folder ではなく階層の pages/: ${P_PAGES}。タブの folder (${P_PAGES}/<タブの id>) を 1 つずつ渡す。階層のトップから辿れるかは、起動の検査の pages_orphans の行で見る" \
    "${out}"

# --- check-tab-links.py: 誤った path と、 階層に残った写しを名指す ---
sed -i.bak 's#src="[^"]*"#src="../_common/toc-sidebar.js"#' "${P_PAGES}/ses_tab/model/deep/c.html" && rm -f "${P_PAGES}/ses_tab/model/deep/c.html.bak"
mkdir -p "${P_PAGES}/_common"
cp "${COMPONENT}" "${P_PAGES}/_common/toc-sidebar.js"
out="$(python3 -I "${CHECK}" "${P_PAGES}/ses_tab" 2>&1)"
code=$?
check "check: 誤った path と写しの残りがあれば 1 で終わる" "1" "${code}"
check "check: 誤った path のページと、 その path と正しい path を名指す" \
    "横の目次を読む path が違う: model/deep/c.html は ../_common/toc-sidebar.js、正しくは ../../../../../../pages/_common/toc-sidebar.js (install_toc.py で直す)" \
    "$(printf '%s\n' "${out}" | grep '横の目次を読む path が違う')"
check "check: 階層に残った写しを名指して消すよう言う" \
    "階層に横の目次の部品の写しが残っている: ${P_PAGES}/_common/toc-sidebar.js (消す。ページは根の部品を直に読む)" \
    "$(printf '%s\n' "${out}" | grep '写しが残っている')"
check "check: 名指すのはその 2 件だけ" "2" "$(printf '%s\n' "${out}" | grep -c .)"

# 直して写しを消せば、 また 0 件
python3 -I "${INSTALL}" "${P_PAGES}/ses_tab" > /dev/null 2>&1
rm -r "${P_PAGES}/_common"
out="$(python3 -I "${CHECK}" "${P_PAGES}/ses_tab" 2>&1)"
check "check: 直して写しを消すと 0 件に戻る" "0 ok: ${P_PAGES}/ses_tab のトップページから全部辿れる" "$? ${out}"

# --- _archive/ の下: 在る行は直し、 無い行は足さない。 check は写しを指す行を名指す ---
page "${P_PAGES}/ses_tab/_archive/old.html"
printf '<html><body><script src="../../_common/toc-sidebar.js" defer></script>\n</body></html>\n' > "${P_PAGES}/ses_tab/_archive/kept.html"
out="$(python3 -I "${CHECK}" "${P_PAGES}/ses_tab" 2>&1)"
check "check: _archive/ の下で写しを指すページを名指す" \
    "\`_archive/\` のページが横の目次を違う path で読む: _archive/kept.html は ../../_common/toc-sidebar.js、正しくは ../../../../../pages/_common/toc-sidebar.js (install_toc.py で直す。写しを消す前に)" \
    "$(printf '%s\n' "${out}" | grep '_archive')"
# 組み立ての元 (`src/` の下の雛形) は、 書き出し先から見た path を持つので、 _archive/ の下でも数えない
mkdir -p "${P_PAGES}/ses_tab/_archive/x/src"
printf '<html><body><script src="../../../../../pages/_common/toc-sidebar.js" defer></script>\n</body></html>\n' > "${P_PAGES}/ses_tab/_archive/x/src/template.html"
check "check: _archive/ の下の組み立ての元は名指さない" "" "$(python3 -I "${CHECK}" "${P_PAGES}/ses_tab" 2>&1 | grep 'template.html')"
python3 -I "${INSTALL}" "${P_PAGES}/ses_tab" > /dev/null 2>&1
check "install: _archive/ の下の在る行を根の部品へ直す" "../../../../../pages/_common/toc-sidebar.js" "$(loaded "${P_PAGES}/ses_tab/_archive/kept.html")"
check "install: _archive/ の下の行の無いページには足さない" "" "$(loaded "${P_PAGES}/ses_tab/_archive/old.html")"
out="$(python3 -I "${CHECK}" "${P_PAGES}/ses_tab" 2>&1)"
check "check: _archive/ を直すと 0 件に戻る" "0 ok: ${P_PAGES}/ses_tab のトップページから全部辿れる" "$? ${out}"

# --- 雛形: 埋め字 {{pages_root}} を client と同じ値 (= ページの folder から根の pages への相対) で埋めると、 どの深さでも正しい ---
mkdir -p "${ROOT_PAGES}/_template-tab"
cp "${SRC}/pages/_template-tab/index.html" "${ROOT_PAGES}/_template-tab/index.html"
page "${S_PAGES}/index.html"
filled() { # <階層の pages> <pages_root の値>
    head_of "$1/ses_new"
    sed -e "s#{{pages_root}}#$2#g" -e "s#{{title}}#t#g" -e "s#{{tier}}#x#g" "${SRC}/pages/_template-tab/index.html" > "$1/ses_new/index.html"
    python3 -I "${CHECK}" "$1/ses_new" 2>&1
    echo "exit $?"
}
check "雛形: 根のタブは最初から正しい path" "exit 0" "$(filled "${ROOT_PAGES}" ".." | tail -1)"
check "雛形: プロジェクトのタブは最初から正しい path" "exit 0" "$(filled "${P_PAGES}" "../../../../pages" | tail -1)"
check "雛形: サブプロジェクトのタブは最初から正しい path" "exit 0" "$(filled "${S_PAGES}" "../../../../../../pages" | tail -1)"
# install_toc.py を pages/ ごと流しても、 雛形の埋め字を根の path に書き戻さない
python3 -I "${INSTALL}" "${ROOT_PAGES}" > /dev/null 2>&1
check "install: 雛形の埋め字に触らない" "{{pages_root}}/_common/toc-sidebar.js" "$(loaded "${ROOT_PAGES}/_template-tab/index.html")"

# --- git の作業木: 自分の repo を持つ階層の中に切った作業木 (<階層>/_wt/<名前>/) のページは、merge の後の場所から数える ---
OWN="${AGENT}/tiers/OWN"
mkdir -p "${OWN}"
echo "# v" > "${OWN}/vision.md"
# 機械の全体の git の設定 (= hook) を読まないよう、 作り物の HOME で打つ
mkdir -p "${T}/home"
tgit() { HOME="${T}/home" git -c user.name=t -c user.email=t@example.invalid -C "${OWN}" "$@"; }
tgit init -q && tgit add vision.md && tgit commit -q -m init && tgit worktree add -q "${OWN}/_wt/child" -b child
WT_TAB="${OWN}/_wt/child/pages/ses_child"
page "${WT_TAB}/index.html" '<a href="model/a.html" data-added="2026-01-02">a</a>'
page "${WT_TAB}/model/a.html"
head_of "${WT_TAB}"
python3 -I "${INSTALL}" "${WT_TAB}" > /dev/null 2>&1
check "install: 作業木のタブのトップは merge の後の場所から数える" "../../../../pages/_common/toc-sidebar.js" "$(loaded "${WT_TAB}/index.html")"
check "install: 作業木のタブの枝も merge の後の場所から数える" "../../../../../pages/_common/toc-sidebar.js" "$(loaded "${WT_TAB}/model/a.html")"
out="$(python3 -I "${CHECK}" "${WT_TAB}" 2>&1)"
check "check: 作業木の中の正しい形は 0 件" "0 ok: ${WT_TAB} のトップページから全部辿れる" "$? ${out}"
# merge した後の本物の位置へ写しても、 そのまま正しい
mkdir -p "${OWN}/pages" && cp -R "${WT_TAB}" "${OWN}/pages/ses_child"
out="$(python3 -I "${CHECK}" "${OWN}/pages/ses_child" 2>&1)"
check "check: 作業木で入れた path は merge の後の位置でも 0 件" "0 ok: ${OWN}/pages/ses_child のトップページから全部辿れる" "$? ${out}"

# --- 階層の一覧 pages/_toc.json: 数える相手と、題の名前 ---
L="${AGENT}/tiers/LIST"
mkdir -p "${L}"
echo "# v" > "${L}/vision.md"
LP="${L}/pages"
TOC="${LP}/_toc.json"
titled "${LP}/index.html" "見本の階層"
# a folder is a step of the tree only under an h3 of the tab's top page
mkdir -p "${LP}/ses_one"
printf '<html><head><title>一つ目のタブ</title></head><body><main><section data-toc-pages><h3>model</h3><a href="model/a.html">a</a><a href="model/deep/b.html">b</a></section></main></body></html>\n' > "${LP}/ses_one/index.html"
titled "${LP}/ses_one/model/a.html" "部品 &amp; 重み"
titled "${LP}/ses_one/model/deep/b.html" "深い枝のページ"
page "${LP}/ses_one/no title.html"
titled "${LP}/ses_two/only.html" "トップの無いタブのページ"
titled "${LP}/ses_one/src/build.html" "組み立ての元"
titled "${LP}/ses_one/data/raw.html" "元のデータ"
titled "${LP}/ses_one/_archive/old.html" "退避"
titled "${LP}/ses_one/chart-template.html" "雛形"
titled "${LP}/_template-tab/index.html" "タブの雛形"
mkdir -p "${LP}/ses_memo" && echo "# memo" > "${LP}/ses_memo/memo.md"
python3 -I "${INSTALL}" --tier-only "${L}" > /dev/null 2>&1
check "一覧: --tier-only はページに触らない" "" "$(loaded "${LP}/ses_one/model/a.html")"
check "一覧: 階層のトップの題" "見本の階層" "$(listed "${TOC}" 'd["title"]')"
check "一覧: html を持つタブの folder だけ (メモだけの folder と雛形は載せない)" "['ses_one', 'ses_two']" \
    "$(listed "${TOC}" '[t["folder"] for t in d["tabs"]]')"
check "一覧: タブの題はトップの題、 トップが無ければ folder 名" "[('一つ目のタブ', 'ses_one/index.html'), ('ses_two', None)]" \
    "$(listed "${TOC}" '[(t["title"], t["top"]) for t in d["tabs"]]')"
check "一覧: ページは pages/ からの path と題 (無ければ file 名)。 src/・data/・_archive/・雛形は外す" \
    "[('ses_one/model/a.html', '部品 & 重み'), ('ses_one/model/deep/b.html', '深い枝のページ'), ('ses_one/no title.html', 'no title.html')]" \
    "$(listed "${TOC}" '[(p["path"], p["title"]) for p in d["tabs"][0]["pages"]]')"
cp "${TOC}" "${T}/toc-sample.json"

# --- 一覧の書き直し: ページの増減と題の直しの後は、 --tier-only で今の中身に一致する ---
rewrite() { python3 -I "${INSTALL}" --tier-only "${L}" 2>&1; }
first_tab() { listed "${TOC}" '[p["title"] for p in d["tabs"][0]["pages"]]'; }
check "書き直し: 中身が同じなら書かず、 何も出さない" "" "$(rewrite)"
titled "${LP}/ses_one/model/new.html" "足したページ"
check "書き直し: 食い違えば書いた path を出す" "toc: ${TOC}" "$(rewrite)"
check "書き直し: 足したページが載る" "['部品 & 重み', '深い枝のページ', '足したページ', 'no title.html']" "$(first_tab)"
titled "${LP}/ses_one/model/new.html" "題を直した"
rewrite > /dev/null
check "書き直し: 直した題になる" "['部品 & 重み', '深い枝のページ', '題を直した', 'no title.html']" "$(first_tab)"
rm "${LP}/ses_one/model/new.html" "${LP}/ses_two/only.html"
rewrite > /dev/null
check "書き直し: 消したページと、 ページの無くなったタブは落ちる" "['ses_one'] 3" \
    "$(listed "${TOC}" '" ".join([str([t["folder"] for t in d["tabs"]]), str(len(d["tabs"][0]["pages"]))])')"
echo '<<<<<<< broken' > "${TOC}"
rewrite > /dev/null
check "書き直し: 読めない一覧は作り直す" "見本の階層" "$(listed "${TOC}" 'd["title"]')"
rm "${TOC}"
rewrite > /dev/null
check "書き直し: 無ければ作る" "見本の階層" "$(listed "${TOC}" 'd["title"]')"
find "${AGENT}" -name _toc.json -delete
python3 -I "${INSTALL}" --all-tiers > /dev/null 2>&1
check "一覧: --all-tiers は pages/ を持つ全部の階層に書く" "$(find "${AGENT}" -name _toc.json | wc -l | tr -d ' ')" \
    "$(find "${AGENT}" -type d -name pages -not -path '*/_*' -not -path '*/pages/*' | wc -l | tr -d ' ')"
python3 -I "${INSTALL}" --tier-only "${AGENT}/tiers/NONE" > /dev/null 2>&1
check "一覧: pages/ の無い folder は 1 で断る" "1" "$?"

# --- 階層の一覧: タブの中のページは、 トップの data-toc-pages のリンクの順に並ぶ (file 名の順ではない) ---
# 入口 + 1〜7 章の 8 ページを、 file 名と違う読む順でリンクする。 リンクの外の物は並びに入れない:
# data-toc-pages の外のリンク (ch6)・別の folder へのリンク・外の URL・.html でないリンク・同じページの 2 回目のリンク
O="${AGENT}/tiers/ORDER"
mkdir -p "${O}"
echo "# v" > "${O}/vision.md"
OP="${O}/pages"
OTOC="${OP}/_toc.json"
for n in 1 2 3 4 5 6 7; do titled "${OP}/ses_book/ch${n}.html" "第 ${n} 章"; done
titled "${OP}/ses_book/appendix.html" "付録 (リンクに無い)"
titled "${OP}/ses_book/model/m.html" "枝のページ"
titled "${OP}/ses_other/o.html" "別のタブ"
printf '<html><head><title>本</title></head><body>\n<nav><a href="ch6.html">ナビの 6</a></nav>\n<main><div data-toc-pages>\n<ul><li><a href="ch3.html">3</a></li><li><a href="ch1.html#x">1</a></li>\n<li><a href="model/m.html">m</a></li><li><a href="https://example.invalid/z.html">外</a></li><li><a href="../ses_other/o.html">別</a></li>\n<li><a href="ch7.html">7</a></li><li><a href="ch2.html">2</a></li><li><a href="data.csv">csv</a></li><li><a href="ch5.html">5</a></li><li><a href="ch3.html">3 again</a></li><li><a href="ch4.html">4</a></li></ul>\n</div></main>\n</body></html>\n' > "${OP}/ses_book/index.html"
python3 -I "${INSTALL}" --tier-only "${O}" > /dev/null 2>&1
check "一覧の順: ページはトップのリンクの順。 リンクに無い物 (ch6・付録) は後ろに path の順で、 消えない" \
    "['ses_book/ch3.html', 'ses_book/ch1.html', 'ses_book/model/m.html', 'ses_book/ch7.html', 'ses_book/ch2.html', 'ses_book/ch5.html', 'ses_book/ch4.html', 'ses_book/appendix.html', 'ses_book/ch6.html']" \
    "$(listed "${OTOC}" '[p["path"] for t in d["tabs"] if t["folder"] == "ses_book" for p in t["pages"]]')"
check "一覧の順: トップに data-toc-pages が無いタブは path の順のまま" "['ses_other/o.html']" \
    "$(listed "${OTOC}" '[p["path"] for t in d["tabs"] if t["folder"] == "ses_other" for p in t["pages"]]')"
# リンクの順を直せば、 一覧は書き直される
sed -i.bak 's#<a href="ch3.html">3</a>#<a href="ch3.html">3</a><a href="appendix.html">付</a>#' "${OP}/ses_book/index.html" && rm -f "${OP}/ses_book/index.html.bak"
check "一覧の順: トップのリンクを直すと一覧が書き直される" "toc: ${OTOC}" "$(python3 -I "${INSTALL}" --tier-only "${O}" 2>&1)"
check "一覧の順: リンクに足したページが前へ出る" "['ses_book/ch3.html', 'ses_book/appendix.html', 'ses_book/ch1.html']" \
    "$(listed "${OTOC}" '[p["path"] for t in d["tabs"] if t["folder"] == "ses_book" for p in t["pages"]][:3]')"

# --- 型の .gitignore の雛形: 一覧はどの深さでも git に載せない ---
mkdir -p "${T}/ignore" "${T}/home"
cp "${SRC}/.gitignore.template" "${T}/ignore/.gitignore"
HOME="${T}/home" git -C "${T}/ignore" init -q
ignored() { HOME="${T}/home" git -C "${T}/ignore" check-ignore --no-index "$@" | tr '\n' ' '; }
check "gitignore: 根と下の階層の一覧を外し、 ページは外さない" \
    "pages/_toc.json tiers/P/pages/_toc.json tiers/P/tiers/S/pages/_toc.json " \
    "$(ignored pages/_toc.json tiers/P/pages/_toc.json tiers/P/tiers/S/pages/_toc.json pages/ses_a/index.html)"

# --- 部品: 一覧から「階層 → タブ → folder → ページ」の木を組む ---
if command -v node > /dev/null 2>&1; then
    out="$(node - "${COMPONENT}" "${T}/toc-sample.json" <<'JS'
const fs = require("fs");
const source = fs.readFileSync(process.argv[2], "utf8");
const list = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));
// 部品の中から、 DOM に触らない定数と関数だけを取り出して動かす
const names = ["readableName", "comparable", "isSamePage", "isUnder", "folderOf", "folderItems", "listedUrl", "tierBranch", "plainName", "holds", "branchTrail", "pageCount"];
const parts = [/var INDEX_PAGE = [^;]+;/, /var FOLDER_FOLD_MIN = [^;]+;/, /var NAME_TAIL = [^;]+;/]
  .concat(names.map((name) => new RegExp(`  function ${name}\\([\\s\\S]*?\\n  }\\n`)))
  .map((pattern) => {
    const found = source.match(pattern);
    if (!found) { console.log(`FAIL 部品の中に ${pattern} が見つからない`); process.exit(0); }
    return found[0];
  });
const tool = new Function(parts.join("\n") + `\nreturn {${names.join(",")}};`)();
const pages = "https://host.example/agent/pages/";
const tier = tool.tierBranch(list, pages);
const draw = (items, depth) => items.flatMap((item) => item.page
  ? [`${"  ".repeat(depth)}${item.page.title}`]
  : [`${"  ".repeat(depth)}[${item.branch.caption}] ${tool.pageCount(item.branch)}`].concat(draw(item.branch.items, depth + 1)));
console.log(draw([{ branch: tier }], 0).join("\n"));
// ブラウザの location は空白を %20 にする。 日本語や記号の書き方が違っても同じページに当てる
const here = pages + "ses_one/model/deep/b.html";
console.log("trail " + tool.branchTrail([{ branch: tier }], here).map((branch) => branch.caption).join(" › "));
console.log("same " + tool.isSamePage(pages + "ses_one/no%20title.html", pages + "ses_one/no title.html"));
JS
)"
    check "部品: 木の段と名前 (1 本だけの folder は段にしない)" "[見本の階層] 5
  [一つ目のタブ] 3
    [model] 2
      部品 & 重み
      深い枝のページ
    no title.html
  [ses_two] 1
    トップの無いタブのページ
trail 見本の階層 › 一つ目のタブ › model
same true" "${out}"
else
    echo "SKIP: node が無いので、 部品の木の試験を飛ばす"
fi

# --- 部品: タブのトップをページ自身の URL から決める (= 部品の置き場に依らない) ---
if command -v node > /dev/null 2>&1; then
    out="$(node - "${COMPONENT}" <<'JS'
const fs = require("fs");
const source = fs.readFileSync(process.argv[2], "utf8");
// 部品の中から、 INDEX_PAGE・PAGES_FOLDER・pageUrl・topPage だけを取り出して動かす (= 部品は DOM が無いと全体を動かせない)
const pick = (pattern, name) => {
  const found = source.match(pattern);
  if (!found) { console.log(`FAIL 部品の中に ${name} が見つからない`); process.exit(0); }
  return found[0];
};
const parts = [
  pick(/var INDEX_PAGE = [^;]+;/, "INDEX_PAGE"),
  pick(/var PAGES_FOLDER = [^;]+;/, "PAGES_FOLDER"),
  pick(/  function pageUrl\([\s\S]*?\n  }\n/, "pageUrl"),
  pick(/  function topPage\([\s\S]*?\n  }\n/, "topPage"),
].join("\n");
const topPage = new Function(parts + "\nreturn topPage;")();
const host = "https://host.example/agent";
const cases = [
  ["根のタブ直下", "/pages/ses_a/x.html", "/pages/ses_a/index.html", true],
  ["根のタブの枝の中", "/pages/ses_a/model/deep/x.html", "/pages/ses_a/index.html", true],
  ["別の階層のタブの枝の中", "/tiers/AP/pages/ses_a/model/x.html", "/tiers/AP/pages/ses_a/index.html", true],
  ["サブプロジェクトの階層のタブの枝の中", "/tiers/AP/tiers/S/pages/ses_a/b/x.html", "/tiers/AP/tiers/S/pages/ses_a/index.html", true],
  ["/pages/ の無いページ", "/tiers/AP/research/explainer/x.html", "/tiers/AP/research/explainer/index.html", false],
  ["階層の pages/ 直下のページ", "/tiers/AP/pages/index.html", "/tiers/AP/pages/index.html", false],
];
for (const [name, path, wantPath, wantIsTab] of cases) {
  const got = topPage(host + path);
  const ok = got.url === host + wantPath && got.isTab === wantIsTab;
  console.log(ok ? `ok ${name}` : `FAIL ${name}: want ${wantPath} ${wantIsTab}, got ${got.url.slice(host.length)} ${got.isTab}`);
}
JS
)"
    check "部品: topPage の 6 場面" "6 0" "$(printf '%s\n' "${out}" | grep -c '^ok ') $(printf '%s\n' "${out}" | grep -c '^FAIL')"
    printf '%s\n' "${out}" | grep '^FAIL'
else
    echo "SKIP: node が無いので、 部品の topPage() の試験を飛ばす"
fi

echo "explainer-pages-toc: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
