---
title: .tooling/ — 自動化スクリプト群
description: LLM 不使用、 token ゼロの自動化機構一覧
updated: 2026-10-09
---

# .tooling/ — 自動化スクリプト群

全 script は LLM 不使用、 token 自動消費ゼロ。 git log + regex + grep で機械抽出。

## folder (= 役割ごと)

script は役割の folder に置く (= folder 名を見れば、 そこに在る物がいつ・誰に呼ばれるかが読める)。 派生が足した script も同じ分け方で置き、 どの folder にも当たらない役割なら folder を足す。

| folder | 入る物 |
|---|---|
| 直下 | 起動の入口と、 宣言の 4 枚 (= 置き場 `layout.base.txt` / `layout.txt`、 道具の約束とテスト `contracts.base.txt` / `contracts.txt`。 `.base` が付く 2 枚は型が配り、 付かない 2 枚は派生が自分の物だけを書く。 入口は各機械の shell の alias が握る path なので動かさない) |
| `hooks/` | Claude Code の hook と statusLine が呼ぶ script (= 口座の設定が 1 本の写しを呼ぶ機械全体の hook は、 型の `.synced-paths.txt` の行に `# @machine-wide` の印が付く。 その写しを持たない派生は、 自分の `.synced-paths.txt` に `!@machine-wide  # <理由>` を 1 行書く) |
| `startup/` | 起動の検査 (= 手の本体 `steps.sh` と、 出る場所で割った入口 3 本: 起動の hook が読む `startup-status.sh`・器の更新が機械で 1 本だけ流す `resident-checks.sh`・締めるタブが流す `close-checks.sh`。 検出・容量・起動の固定・語の配布を束ねる) とその設定 file |
| `session-end/` | 終了時の手順が呼ぶ script |
| `docs-check/` | 文書の検査の入口、 step ごとの検査本体、 派生固有の除外 |
| `rules/` | ルール台帳の生成と発火実績の集計 |
| `commit/` | git hook が呼ぶ script と、 その導入 |
| `distribute/` | 基盤との同期、 設定の配布、 番人の更新 |
| `work/` | 作業中に手で呼ぶ道具 |
| `lib/` | 複数の役割から呼ばれる部品 |
| `tests/` | 上の script の test |

## script 一覧

真値は `.claude/skills/automation-machinery/SKILL.md § 機構と発火` 参照 (= 役割 / 発火経路 / 出力 の詳細表)。 script 追加 / 廃止時はそちらを更新 (= 本 file に重複させない)。

## エージェントの責務

いつ何に反応するか (= 起動時 / 終了時 / commit 時) は `.claude/skills/automation-machinery/SKILL.md § 反応規律` と `rules/base.md § 開始時`・skill `session-end` の終了手順が真値 (= 本 file に重複させない)。

## `_output/` (= 自動生成出力)

終了時 Step 2 の出力先。 session 毎に丸ごと再生成される派生物なので **gitignore 済 (= 追跡しない)**。 各 PC ローカルで再生成、 複数 PC 同期の固定名衝突を避ける目的。 フォルダだけ `.gitkeep` で保持。 ここに置くのは機械の出力だけ。 残す前提の無い手作業の file (= 下書き / 調べ用の script / 一時の写し / 作業前の控え) は、 repo の根の `_scratch/` に日付か用件の folder を切って置く (= 階層の `_scratch/` と同じ名前と役割、 gitignore 済)。

## docs-check.sh の検査ステップ (= 20/20)

1. **frontmatter チェック** — 全 .md に `---` 区切り + title 必須、 description 推奨 (= `journal/` / `drafts/` / `_scratch/` / `_template*` と、 経緯の記録の `log.md` (= 隣に `journal/` が在る段と根の `log.md`、 `work/<行>/log.md`。 日付で足していく記録) は対象外、 `_archive/` は description を求めない。 残す前提の無い file に体裁を求めない)
2. **capacity チェック** — CLAUDE.md 容量表 + 各 file の frontmatter `capacity:` 宣言に対する突き合わせ (= `_archive/` は読み込まれないので対象外。 同じ突き合わせを git pre-commit も回す)
3. **索引整合チェック** — `_README.md` に「索引 / ファイル / エントリ」 section があれば同フォルダ .md を全部言及してるか
4. **dead link チェック** — `` `*.md` `` 形式の相対参照が実在するか (= archive / 雛形 / 外部リポ参照 / `external-paths: true` 宣言 file は skip。 階層が `## repo` で宣言した work repo の file 名も在り扱い)
5. **placeholder 残し** — `tiers/_template-tier/` 配下の雛形から `{{...}}` と `<日本語 含む 文>` を**動的抽出**して禁止 list 化、 active file 内ヒットを FAIL (= 雛形 cp 後の埋め忘れ防止)
6. **動的検索パターン残骸** — `ls + head` 動線等の旧式参照パターン検出
7. **段の folder 整合** — 根の直下の段の folder に `_README.md` 不在 = 段の未成立検出
8. **synced-paths 整合** — sync が写す path の実在をチェック (= 派生 repo の場合。 `BASE_REPO_PATH` 環境変数指定時は base の列挙も合わせた集合で見て、 base ↔ 派生 diff も検出。 無ければ派生の列挙だけ)。 理由の無い `!` 行も名指す
9. **journal 整合** — `docs-check/journal-integrity.py` で全 journal の file 名 / frontmatter / 階層を単一パス検査
10. **階層インターフェース** — 段の必須 file (`_README.md` / `rules/always.md` / `vision.md`) + 必須 dir (`journal/` / `plans/`) の実在検査 (= 真値 = `tiers/_README.md § 階層インターフェース`)
11. **ルール台帳整合** — `build-rule-registry.py --check` で `rules/registry.jsonl` が全 rule section を網羅しているか (= 見出し改名 / section 増減で発火記録の宛先が切れるのを検出)
12. **ルール参照整合** — `docs-check/check-rule-references.py` で全階層の rule file が指す repo 内 path の実在検査 (= 外部 repo の path / 裸の file 名 / placeholder は測れないので対象外)
13. **発火記録の網羅** — `docs-check/check-rule-hits.py` で session の .md と隣の `-rule-hits.jsonl` を突合 (= 記録を書き漏らした session を検出、 その階層が記録を始めた日から、 締めが発話の行き先を書き始めた日の前までが対象)
14. **vision の形** — `docs-check/check-vision-shape.py` で全階層の `vision.md` の必須節欠落と段落数超過を検査 (= 上限は実測由来で script の docstring が根拠)
15. **主文の肯定形** — `docs-check/check-positive-form.py` で常時 load と skill の主文が「何をするか」 で書かれているかを検査 (= 書式の真値 = `.claude/skills/rule-registry/SKILL.md § 表現形式`)
16. **置き場の宣言と約束の表** — `docs-check/check-declarations.py` で、 置き場 (= どの folder の直下に何を置いてよいか。 階層の入れ子の形もここ。 `.tooling/layout.base.txt` + `layout.txt`) と約束の表 (= 道具の約束 1 行 ↔ それを試すテスト 1 本。 `.tooling/contracts.base.txt` + `contracts.txt`) を、 型の 2 枚と派生の 2 枚を足して実物と両方向で突き合わせる。 宣言に無い file と folder、 表に載っていない道具とテスト、 当たる実物の無い宣言、 型と派生の二重の宣言が FAIL (= `tiers/` の中の食い違いは WARN)。 約束の表のテストの欄は、 テストか `- <機械で試せない理由>` で、 理由の無い `-` は FAIL (= 理由の在る行は、 検査を直に打つと数と一緒に毎回出る)。 宣言から来た行は、 どの file の何行目かを末尾に出す。 派生は型の行を `!<folder> : <名前>  # <理由>` (置き場) と `!<対象>  # <理由>` (約束) で外せる。 約束の対象の頭の `?` は、 機械全体の hook のように持たない派生もある道具の行で、 対象もテストも無い派生では見ない。 4 枚とも持たない repo では回さない
17. **決まりの文の言い足し** — `docs-check/check-equals-asides.py` で常時 load と skill の本体に `(= …)` の言い足しが残っていないかを検査 (= 書式の真値 = `.claude/skills/rule-registry/SKILL.md § 表現形式`。 書き直した file の中身が前と同じかは `docs-check/check-rewrite-keeps.py` で確かめる)
18. **全階層の容量** — `startup/check-static-capacity.sh` で全階層を測り、 溢れた階層ごとに FAIL を 1 行出す
19. **直下に並ぶ裸の file** — `docs-check/check-bare-files.py` で、 根と全階層の `plans/`・`research/` の直下の `*.md` が 8 本を超えた folder を FAIL にする (= `_` で始まる file と folder の中の file は数えない。 置き場の宣言 (16) は直下の `*.md` を何本でも許すので、 本数はここで数える。 上限は script の `BARE_FILES_MAX`)
20. **作業単位の表の体・終わり・待つの欄** — `docs-check/check-unit-body.py` で、 根と全階層の `plans/` の下の md の表のうち、 見出しの行に `単位` か `作業単位` の欄を持ち `体`・`終わり`・`待つ` のどれかを持たない表を見出しの行の file:line で、 `終わり` の値が `要る` と `後から載る` のどちらでもない行と、 `待つ` の項目に `(中身: <理由>)` の無い行 (`—` は通る) と、 `要る` の単位が `後から載る` の単位を待つ行をその行の file:line で FAIL にする (= `_` と `.` で始まる folder と code block の中は読まない。 欄の値の真値は `.claude/skills/implementation-plan/SKILL.md`)

## 新 script を追加する時

手順の真値は `.claude/skills/automation-machinery/SKILL.md § 新 script 追加手順` (= 本 file に重複させない)。
