#!/usr/bin/env bash
# Agent docs 鮮度チェッカー (= agent-template 由来、 派生エージェント repo で使用)
# 走らせ方: <agent-repo-root>/.tooling/docs-check/docs-check.sh
# 用途: 派生エージェント repo 配下の .md を機械検査 (frontmatter / capacity / 索引 / dead link / placeholder / 動的検索 / プロジェクト整合 / synced-paths)
# docs sweep を repo 全体に適用する。 セッション終了 Step 2 で必須実行
set -uo pipefail

# script 位置から repo root を決定 (= 派生 repo で動く前提、 エージェント 固有 path を持たない)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$ROOT" || { echo "repo root not found: $ROOT"; exit 2; }

PASS=0
FAIL=0
WARN=0
# 自分がどれだけ待たせたかを最後に名乗る (= 遅くなったことに気づけるのは数字が出ている時だけ。
# 閾値で止めはしない ― 仕方ないのか壊れているのかは、数字を見てから中身を読んで決める)
_T0="${EPOCHREALTIME:-$(date +%s)}"

red()    { printf "\033[31m%s\033[0m\n" "$*"; }
yellow() { printf "\033[33m%s\033[0m\n" "$*"; }
green()  { printf "\033[32m%s\033[0m\n" "$*"; }

fail() { red   "  FAIL: $*"; FAIL=$((FAIL+1)); }
warn() { yellow "  WARN: $*"; WARN=$((WARN+1)); }
pass() { PASS=$((PASS+1)); }

# 走査系 5 step (= frontmatter / capacity / 索引整合 / dead link / placeholder) は
# 同じ .md を何度も開き直し、 対象列挙のために ツリーを何周もしていた。 走査も読み込みも
# 1 回で足りるので docs-scan.py に集約し、 ここでは結果を受け取るだけにする。
#
# 検査対象 = 全 .md から以下を除いたもの:
#   CLAUDE.md (= 根本 config、 frontmatter なし設計) / journal (= 履歴、 遡及修正しない)
#   _template (= 雛形) / drafts (= 作業中ドラフト) / _scratch (= 残す前提の無い一時 file)
# 派生固有除外: .tooling/docs-check/local-excludes.txt (= 1 行 1 path pattern、 base に混入させない)
SCAN_OUT=$(mktemp)
trap 'rm -f "$SCAN_OUT"' EXIT
python3 .tooling/docs-check/docs-scan.py --local-excludes "$ROOT/.tooling/docs-check/local-excludes.txt" > "$SCAN_OUT"

# scan 結果のうち指定 step の行だけを元の loop 順で出す
emit_step() {
  local want="$1" s lvl msg
  while IFS=$'\t' read -r s lvl msg; do
    [ "$s" = "$want" ] || continue
    case "$lvl" in
      fail) fail "$msg" ;;
      warn) warn "$msg" ;;
      pass) PASS=$((PASS + msg)) ;;
    esac
  done < "$SCAN_OUT"
}

# ===== 1. frontmatter 検査 =====
echo "[1/20] frontmatter check..."
# title / description は全 .md 必須 (= journal も含む)
emit_step 1

# ===== 2. capacity チェック (= frontmatter capacity 宣言に一元化) =====
echo "[2/20] capacity check..."
# CLAUDE.md 自身は frontmatter なし設計なので 17KB をハードコード、 他全 file は
# frontmatter `capacity:` の自己宣言 (= 真値分散ゼロ)。 profile の分冊は目安 (= WARN)、
# 常時 load 層はハード FAIL。 skill の本文は呼んだ時にだけ読むので数えない
# (= 一覧は check-static-capacity.sh が階層ごとに数える)。 階層合計は startup-status.sh が担当。
emit_step 2

# ===== 3. _README.md 索引整合 (= フォルダ内 .md を全部言及) =====
echo "[3/20] index consistency check..."
# 明示的な索引セクションがある _README のみチェック対象
# (policy 系 _README は同フォルダ内ファイルを列挙しないのが正常)
emit_step 3

# ===== 4. dead link 検出 (= 相対参照の実在性) =====
echo "[4/20] dead link check..."
# 過去記録は対象外 (= link は当時の状態、 遡及修正しない)。 path 慣習 (= archive /
# history 配下) と frontmatter 宣言 (= status: snapshot) の 2 経路。
# 判定は「$dir/$ref → $ref → repo 内同名 file」 の 3 段で、 最後の段は file 名引用を
# dead 扱いしないための false positive 対策。
emit_step 4

# ===== 重複検出は detect-duplicates.py に集約 (= section 単位 LCS、 project / subproject まで拡張済) =====
# 旧 step 5 (= CLAUDE.md ↔ rules/always の 15 字連続日本語 fragment 検出) は廃止
# 理由 = detect-duplicates.py が全 rule file を section 単位で網羅検出、 機能重複のため
# (= 2026-06-30 docs-check スリム化、 step 5 削除で 9→8 step)

# ===== 5. placeholder 残し検査 (= 雛形 cp 後の埋め忘れ防止) =====
echo "[5/20] leftover placeholder check..."
# 真値 = projects/_template-project/ 配下の全 .md から自動抽出 (= 構造ベース、 exact 一致 list を hard-code しない)
# 検出対象 = 雛形に登場する文字列のうち、 path 例示 false positive を構造的に分離:
#   - 二重中括弧 {{...}} = 全部 (= path 例示で {{...}} は普通使われない、 強 signal)
#   - 山括弧 <...> = 日本語文字 含むもののみ (= `<rule タイトル>` 等)。 短い英語識別子
#     (= `<project>` `<sub>` 等) は path 例示で多用されるため除外
# fenced code block 内は例示用 placeholder の慣習なので除外する
emit_step 5

# ===== 6. 動的検索パターン検出 (= ls + head 動線残骸の機械検出) =====
echo "[6/20] dynamic-search-pattern check..."
# エージェント 親 rule (= CLAUDE / always / skill / 運用 _README) に「動的検索 / ls + head」 残骸がないか
# 過去事故 = 「ls projects/ + 各 _README head」 で全プロジェクト走査 → mapping 集約で潰した (2026-06-29)
# 今後同じ動線が エージェント 親 rule に紛れ込まないよう機械検出
# 除外: CLAUDE.md / projects/_README.md (= 判定動線説明の真値 file、 ls projects/ 言及は設計の中核説明として必要)
# 対象外: `ls projects/<P>/...` の placeholder 形 (= 確定済 1 プロジェクト配下の列挙、
# 事故動線は「全プロジェクト走査」 なので placeholder 経由は構造的に別物)
# skill の md (= SKILL.md と、 同じ folder に割った続きの file) は、 台帳と同じ線で .tooling/lib/skill_files.py が出す
DYN_TARGETS="rules/always.md $(python3 .tooling/lib/skill_files.py | tr '\n' ' ').claude/skills/_README.md rules/_README.md profile/_README.md .tooling/_README.md"
for pat in 'ls\s+(projects|orgs|rules)/[^_<]' 'head\s+[^|]+_README' '各.*_README\.md.*(冒頭の|head する|を順次)' '順次走査' '動的検索方式'; do
  hits=$(grep -rlnE "$pat" $DYN_TARGETS 2>/dev/null | grep -v '/journal/' | grep -v '/_archive/' || true)
  if [ -n "$hits" ]; then
    while IFS= read -r hit; do
      [ -n "$hit" ] && warn "dynamic-search residue: $hit (pattern '$pat', consider consolidating into a mapping)"
    done <<< "$hits"
  fi
done
pass

# ===== 7. プロジェクト folder 整合 (= folder 名 = 判定キーワード方式、 _README 不在 folder の検出) =====
# 見るのは判定キーワードになる段 (= 根の project・org・org の中の project)。 その下の subproject は step 10 が見る
echo "[7/20] project folder consistency check..."
# folder 名 = 判定キーワード方式に移行済 (= mapping 表廃止)、 本 step は「_README.md ある folder は判定対象」 「無い folder は死蔵 or 未成立」 を識別
# tracked file 一覧は 1 度だけ取る。 パイプの後段に grep -q を置くと、 早期終了が
# 前段を SIGPIPE で殺し pipefail が非ゼロを返すので、 判定が常に false になる
# (= 索引を引く側の条件が丸ごと死ぬ)。 here-string で受けてパイプを挟まない。
TRACKED_FILES=$(git ls-tree -r HEAD --name-only 2>/dev/null || true)
for d in projects/*/ orgs/*/ orgs/*/projects/*/; do
  [ -d "$d" ] || continue  # 当たる folder が無い時の glob の綴りそのもの
  case "$d" in _*|*/_*) continue ;; esac  # _template-project / _template-org / _archive 等 (= 途中の段も) は除外
  if [ ! -f "$d/_README.md" ]; then
    # tracked file 0 (= gitignore 切離済 e.g. 会社プロジェクト残骸) は除外
    if grep -q "^$d" <<< "$TRACKED_FILES"; then
      warn "folder consistency: $d has no _README.md (not a project yet — add _README or move to _archive)"
    fi
  fi
done
pass

echo "[8/20] synced-paths consistency check..."
# agent-template 由来の派生 repo であれば .synced-paths.txt が root にある。 派生の file は例外 (= `!<path>  # 理由`
# と、 派生だけが足す path) を書く。 BASE_REPO_PATH 環境変数があれば base の列挙も合わせた集合 (= sync が写す集合) で、
# 無ければ派生の列挙だけで、 path が repo に実在することと base ↔ 派生 diff を見る。 理由の無い `!` 行も名指す
SP_FILE="$ROOT/.synced-paths.txt"
if [ -f "$SP_FILE" ]; then
  missing=0
  drift=0
  unexplained=0
  sp_listed=""
  sp_excluded=""
  while IFS= read -r raw || [ -n "$raw" ]; do
    line="${raw%%#*}"
    line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [ -z "$line" ] && continue
    case "$line" in
      "!"*)
        sp_excluded="$sp_excluded${line#!}"$'\n'
        reason=""
        case "$raw" in *"#"*) reason="$(printf '%s' "${raw#*#}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')" ;; esac
        if [ -z "$reason" ]; then
          warn "synced-paths: $line has no reason (write it as '$line  # <reason>')"
          unexplained=$((unexplained+1))
        fi
        ;;
      *) sp_listed="$sp_listed$line"$'\n' ;;
    esac
  done < "$SP_FILE"
  if [ -n "${BASE_REPO_PATH:-}" ] && [ -f "$BASE_REPO_PATH/.synced-paths.txt" ]; then
    while IFS= read -r raw || [ -n "$raw" ]; do
      line="${raw%%#*}"
      line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
      case "$line" in ""|"!"*) continue ;; esac
      sp_listed="$sp_listed$line"$'\n'
    done < "$BASE_REPO_PATH/.synced-paths.txt"
  fi
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    printf '%s' "$sp_excluded" | grep -xF -- "$line" > /dev/null && continue
    target="$ROOT/$line"
    if [ ! -e "$target" ]; then
      warn "synced-paths: $line missing (possibly deleted after a sync)"
      missing=$((missing+1))
      continue
    fi
    if [ -n "${BASE_REPO_PATH:-}" ]; then
      base_target="$BASE_REPO_PATH/src/$line"
      if [ -e "$base_target" ]; then
        if ! diff -rq "$target" "$base_target" > /dev/null 2>&1; then
          warn "synced-paths: $line differs from base (consider sync or promote)"
          drift=$((drift+1))
        fi
      fi
    fi
  done < <(printf '%s' "$sp_listed" | awk '!seen[$0]++')
  if [ "$missing" -eq 0 ] && [ "$drift" -eq 0 ] && [ "$unexplained" -eq 0 ]; then
    pass
  fi
else
  # .synced-paths.txt が無い = agent-template 本体 or 派生でない repo、 skip
  pass
fi


# ===== [9/20] journal 整合 =====
# 検査軸: filename session-NN ↔ frontmatter session / 日付フォルダ ↔ frontmatter date /
#         normal 階層に mode≠normal (= 階層自己完結違反) / project 階層に mode=normal
echo "[9/20] journal integrity check..."
j_fail=0
while IFS= read -r v; do
  [ -z "$v" ] && continue
  fail "$v"
  j_fail=$((j_fail+1))
done < <(python3 .tooling/docs-check/journal-integrity.py 2>/dev/null)
[ "$j_fail" -eq 0 ] && pass

# ===== 10. 階層インターフェース =====
# project / subproject の必須 file / dir 検査 (= 真値 = projects/_README.md § 階層インターフェース)
# _ prefix folder (= 雛形 / system) は除外。 gitignore 済み project も同一契約 (= 存在するものは検査)
echo "[10/20] hierarchy interface check..."
h_fail=0
# サブプロが何段続いても数える (= 階層の列挙は tier_paths.py が 1 か所で持つ。 `_` 始まりの雛形は数えない)
while IFS= read -r h_tier; do
  p="${h_tier}/"
  [ -d "$p" ] || continue
  for req in _README.md rules/always.md; do
    [ -f "${p}${req}" ] || { fail "$p: hierarchy interface missing file → $req"; h_fail=1; }
  done
  for req in journal plans; do
    [ -d "${p}${req}" ] || { fail "$p: hierarchy interface missing dir → $req"; h_fail=1; }
  done
  # gitignored な階層の skill はハーネスが探さないので、 起動時に一覧を出す行が要る (= `.claude/skills/_README.md`)
  h_skills=$(python3 .tooling/lib/skill_files.py "$p")
  if [ -n "$h_skills" ] && git check-ignore -q "$p" 2>/dev/null \
     && ! grep -q 'skill-listing.py --list' "${p}_README.md" 2>/dev/null; then
    fail "$p: gitignored tier has skills but _README.md does not list them at startup (skill-listing.py --list)"; h_fail=1
  fi
  # vision.md は起動で読む現在地 (= 全階層に揃ったので欠落は FAIL。 新しい階層は雛形の cp で入る)
  [ -f "${p}vision.md" ] || { fail "$p: hierarchy interface missing file → vision.md"; h_fail=1; }
done < <(python3 .tooling/lib/tier_paths.py)
[ "$h_fail" -eq 0 ] && pass

# ===== 11. ルール台帳の整合 =====
# rules/registry.jsonl が全 rule section を網羅しているか (= 発火記録の宛先が切れていないか)。
# 見出しの改名 / section の増減で紐付けが切れるので、 本体を触った session 内で検出する。
echo "[11/20] rule registry check..."
if [ ! -f .tooling/rules/build-rule-registry.py ]; then
  # 台帳 script が無い環境で黙って pass すると、 検査していないのに緑が出る
  warn "rule registry: .tooling/rules/build-rule-registry.py not found (step skipped, not verified)"
  reg_out="in sync"
else
  reg_out=$(python3 .tooling/rules/build-rule-registry.py --check 2>/dev/null)
fi
if [ -n "$reg_out" ] && ! printf '%s' "$reg_out" | grep -q "in sync"; then
  while IFS= read -r rl; do
    [ -n "$rl" ] && warn "$rl"
  done <<< "$reg_out"
else
  pass
fi

# ===== 12. ルール参照先の実在 =====
# ルールが指す repo 内 file が消えた / 改名された時に、 書いた場所で落とす
# (= 陳腐化した記述は「在る」 と思って探す時間を奪う。 真値 = rules/always.md § meta ③)
# work repo の path / 裸の file 名 / placeholder はこの repo から実在を測れないので対象外
echo "[12/20] rule reference check..."
r_fail=0
while IFS=$'\t' read -r rfile rref; do
  [ -z "$rfile" ] && continue
  fail "rule reference: $rfile → $rref (not found — fix the path or drop the line)"
  r_fail=$((r_fail+1))
done < <(python3 .tooling/docs-check/check-rule-references.py 2>/dev/null)
[ "$r_fail" -eq 0 ] && pass

# ===== 13. 発火記録の書き漏らし =====
# 発火実績は「どのルールを捨てるか」 の唯一の根拠なので、 書かれない session があると
# 根拠が欠け、 容量が詰まった時に「古いものから捨てる」 へ戻る。
# その階層が記録を書き始めた日以降で、 締めが発話の行き先を書き始めた日より前だけを見る (= 記録はそこから締めの義務でない)
echo "[13/20] rule-hits coverage check..."
m_warn=0
while IFS= read -r mj; do
  [ -z "$mj" ] && continue
  warn "rule-hits missing: $mj (no session-NN-rule-hits.jsonl beside it)"
  m_warn=$((m_warn+1))
done < <(python3 .tooling/docs-check/check-rule-hits.py 2>/dev/null)
[ "$m_warn" -eq 0 ] && pass

# ===== 14. vision の形 =====
# vision は「長期の状態」 を 1 枚で持つ file だが、 実作業が毎日走る階層ほど
# 「その日わかったこと」 が段落として積まれ、 journal の要約に化ける。
# 文章側には既に「段落を増やさず既にある行を書き換える」 と書いてあり、
# 守られなかったので機械で赤くする (= 節名と上限の根拠は script の docstring)。
echo "[14/20] vision shape check..."
v_fail=0
while IFS=$'\t' read -r vfile vmsg; do
  [ -z "$vfile" ] && continue
  fail "$vfile: $vmsg"
  v_fail=$((v_fail+1))
done < <(python3 .tooling/docs-check/check-vision-shape.py 2>/dev/null)
[ "$v_fail" -eq 0 ] && pass

# ===== 15. ルール主文の肯定形 =====
# 否定形の指示は「やってはいけないこと」 を先に思い浮かべさせてから打ち消させるので、
# 肯定形より守られにくい。 書式の規約は `.claude/skills/rule-registry/SKILL.md § 表現形式` が持ち、
# 守られたかは見出しと太字の短文を読んで機械が数える (= 補足節と Why 行は対象外)。
echo "[15/20] rule statement positive form..."
p_fail=0
while IFS=$'\t' read -r pfile pmsg; do
  [ -z "$pfile" ] && continue
  fail "$pfile: $pmsg"
  p_fail=$((p_fail+1))
done < <(python3 .tooling/docs-check/check-positive-form.py 2>/dev/null)
[ "$p_fail" -eq 0 ] && pass

# ===== 16. 置き場の宣言と約束の表 =====
# 物とテストは、 足す側の判断に任せると増える一方になる (= 足す理由は毎回在り、 足さない理由と置いてよい
# 場所はどこにも書かれていない)。 どの folder に何を置いてよいかと、 道具の約束 ↔ それを試すテストを
# 宣言に持ち (= 型が配る 2 枚と、 派生だけの 2 枚)、 実物を両方向で突き合わせる (= 書式と出る行の真値は script の冒頭)。
# 宣言を持たない repo では回さない (= 緑にも数えない)。 projects/ と orgs/ の中の食い違いは、 その階層の repo で
# 直す物なので警告にとどめる
echo "[16/20] declared layout and contracts..."
if [ ! -f .tooling/layout.base.txt ] && [ ! -f .tooling/contracts.base.txt ] && [ ! -f .tooling/layout.txt ] && [ ! -f .tooling/contracts.txt ]; then
  echo "  (not run: this repo declares none of .tooling/layout.base.txt, contracts.base.txt, layout.txt, contracts.txt)"
else
  d_bad=0
  while IFS= read -r dl; do
    case "$dl" in
      ""|"layout: "*" problems"|"contracts: "*" problems") continue ;;
      "no test: "*) continue ;;   # a row without a test that says why: listed by the check, not a problem
      "layout: undeclared projects/"*|"layout: no line for projects/"*|"layout: undeclared orgs/"*|"layout: no line for orgs/"*) warn "$dl"; d_bad=1 ;;
      *) fail "$dl"; d_bad=1 ;;
    esac
  done < <(python3 .tooling/docs-check/check-declarations.py 2>/dev/null)
  [ "$d_bad" -eq 0 ] && pass
fi

# ===== 17. 決まりの文の (= …) の言い足し =====
# 言い換え・例・理由・出典を (= …) の括弧に詰めると、どれを言っているかを読む側が毎回見分けることになり、
# 決まりの文を読んで書く文書にもこの形が写る。書式の規約は `.claude/skills/rule-registry/SKILL.md § 表現形式`
# が持ち、残っているかは常時読み込みと skill の本体を読んで機械が数える (code block と `code` の中は対象外)。
echo "[17/20] equals asides in rule text..."
e_fail=0
while IFS=$'\t' read -r efile emsg; do
  [ -z "$efile" ] && continue
  fail "$efile: $emsg"
  e_fail=$((e_fail+1))
done < <(python3 .tooling/docs-check/check-equals-asides.py 2>/dev/null)
[ "$e_fail" -eq 0 ] && pass

# ===== 18. 全階層の容量 =====
# commit の検査 (check-static-capacity.sh --commit) は、 git に載らない階層の超過を WARN にして通す
# (= その階層を直せるのはその階層のタブだけで、 止めると壊していない別のタブの commit が全部止まる)。
# 通した超過が見えなくならないよう、 ここでは載る・載らないを分けずに全階層を測り、 溢れた階層ごとに FAIL を 1 行出す。
echo "[18/20] capacity of every tier..."
if [ ! -f .tooling/startup/check-static-capacity.sh ]; then
  # 検査 script が無い環境で黙って pass すると、 検査していないのに緑が出る
  warn "tier capacity: .tooling/startup/check-static-capacity.sh not found (step skipped, not verified)"
else
  c_fail=0
  while IFS= read -r cline; do
    [ -z "$cline" ] && continue
    fail "$cline"
    c_fail=$((c_fail+1))
  done < <(bash .tooling/startup/check-static-capacity.sh 2>/dev/null | sed -n 's/^  - //p')
  [ "$c_fail" -eq 0 ] && pass
fi

# ===== 19. plans/・research/ の直下に並ぶ裸の file =====
# 同じテーマの file が直下に兄弟として並ぶと、 どれが同じテーマか読めず、 操作者が見に行く気にならない。
# 置き場の宣言 (step 16) は直下の *.md を何本でも許すので、 本数はここで数える (= 上限と数え方は script の docstring)。
echo "[19/20] bare files under plans/ and research/..."
b_fail=0
while IFS=$'\t' read -r bfile bmsg; do
  [ -z "$bfile" ] && continue
  fail "$bfile: $bmsg"
  b_fail=$((b_fail+1))
done < <(python3 .tooling/docs-check/check-bare-files.py 2>/dev/null)
[ "$b_fail" -eq 0 ] && pass

# ===== 20. 作業単位の表の体の欄 =====
# 体の書いていない単位は子の物と読むので、 単位の表に体の欄が無いと、 頭が持つ単位とその理由が読めない
# (= 欄の値の真値は `.claude/skills/implementation-plan/SKILL.md`)。 見出しの読み方と数える file は script の docstring。
echo "[20/20] body column of unit tables under plans/..."
u_fail=0
while IFS=$'\t' read -r ufile umsg; do
  [ -z "$ufile" ] && continue
  fail "$ufile: $umsg"
  u_fail=$((u_fail+1))
done < <(python3 .tooling/docs-check/check-unit-body.py 2>/dev/null)
[ "$u_fail" -eq 0 ] && pass

# ===== サマリ =====
echo ""
echo "===== docs-check results ====="
green "PASS: $PASS"
[ "$WARN" -gt 0 ] && yellow "WARN: $WARN" || echo "WARN: 0"
[ "$FAIL" -gt 0 ] && red "FAIL: $FAIL" || green "FAIL: 0"
awk -v a="$_T0" -v b="${EPOCHREALTIME:-$(date +%s)}" 'BEGIN{printf "elapsed: %.1fs\n", b-a}'

if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
