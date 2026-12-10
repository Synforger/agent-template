---
title: projects フォルダ
description: 自己完結プロジェクト群の運用 (= 判定 / 標準構造 / 階層インターフェース / 使い分け)
updated: "2026-12-10"
capacity: 8KB
---

# projects/

エージェント が管理する**プロジェクト群**。 1 プロジェクト = 1 フォルダで自己完結。 org (= project の上の段) の中の project も同じ形で、 org の段で違う所だけを `orgs/_README.md` が持つ。

## プロジェクト判定 (= folder 名 = 判定キーワード、 真値 = ls 結果)

最初の発話に**含まれる** folder 名を採用する (= 全角半角・大小文字を畳む、 複数なら長い名前)。 マッチなし = `normal`。 起動 script が判定を渡す派生はそれを受け取る (= 渡し方は `CLAUDE.md § 開始時`)。

**folder 名 = 判定キーワード** = 真値 1 箇所 (= ls 結果のみ)、 mapping 表 / 判定キーワード section は存在しない。 folder 作るだけで自動編入、 削除で自動退役、 改訂忘れが構造的に不可能。

照合順 (= 順序付き、 親 → サブの順。 サブプロの下にさらにサブプロが続く時は、 その段も同じ手順で何段でも):

1. `projects/` の親プロ folder 名 (= `_` / `.` prefix 除外) を発話と**部分一致**で照合
2. 親プロ hit したら **発話の残り (= hit した folder 名以降の文字列)** で `ls projects/<親プロ>/subprojects/` の folder 名と照合
   - サブプロ hit → その残りで、 さらに下の `subprojects/` を同じ手順で照合する (= hit する限り続ける)
   - 照合が止まった段までを全部採用する (= 起動の読み込みが根から順に読む。 journal を読むのは一番下の段だけ)
3. 親プロも miss なら `normal`

階層の値 `AGENT_TIER` は、 採用した一番下の段の path (= `projects/<親プロ>` / `projects/<親プロ>/subprojects/<サブプロ>` / その下に `/subprojects/<サブプロ>` を続けた形)。

folder 名規約 (= 親プロ / サブプロ共通):

- 日本語名 OK、 英語名 OK、 PC 別自由
- 雛形 / system folder は `_` prefix で除外 (= `_template-project` / `_template-subproject` / `_archive` 等)
- folder 名 = user が発話で使う識別子、 自然に発話に出る単語にする (= 親プロと組み合わせて自然な日本語になるサブプロ名が理想、 「<親プロ>の <サブプロ>」 がそのまま判定キーワードになる形)

会社プロジェクト + サブプロ等は当該 PC で folder 作るだけで自動編入 (= 親 rule は folder 名に依存しない、 会社情報を エージェント配下に書き残さない設計と整合)。

## 標準構造

```
projects/<project>/
├── _README.md      ← 射程・repo・エージェントの役割
├── vision.md       ← 現在地 (= 長期の状態 1 枚、 起動時必読。 やること・タスクは書かない)
├── .claude/skills/ ← この階層でだけ効く手順 (= 任意、 運用 = 親の `.claude/skills/_README.md`)
├── rules/
│   └── always.md   ← プロジェクト起動時必読 (= 1 file)
├── load.txt        ← この段と下の段だけが起動で足して読む物 (= 任意)
├── plans/          ← 計画書 (= 完了は `_archive/` へ)
├── research/       ← このプロジェクト固有の調査
├── pages/          ← 説明のページとタブのメモ (= 任意、 運用 = 親の `pages/_README.md`)
├── journal/        ← セッションログ (YYYY-MM-DD/session-NN.md)
└── subprojects/    ← サブプロジェクト (= 同構造の子、 journal も独立。 その下にも同じ形で何段でも続く)
```

## 階層インターフェース (= 必須セット、 機械検査 = docs-check step 10)

project / subproject (= 何段目でも同じ) が必ず持つ最小セット (= 雛形 cp で自動充足、 テンプレの形を暗黙仕様にしない):

- **必須 file**: `_README.md` / `rules/always.md` (= 固有 rule が無い間も空雛形を置く)
- **起動時必読**: `vision.md` (= 長期の状態 1 枚、 上限 4KB)。 未作成の階層は docs-check step 10 が WARN で出すので、 次にその階層で起動した session の終了時に作る
- **必須 dir**: `journal/` / `plans/`
- **任意**: `load.txt` / `research/` / `pages/` / `subprojects/` / `tooling/` / `.claude/skills/` / `_scratch/` (= 使う階層のみ。 `_scratch/` は残す前提の無い出力で、 検査の対象外)
- **frontmatter 必須キー** (= `_README.md` + rules 層): `title` / `description` / `updated` / `capacity` (= 検査は docs-check step 1-2)

欠落は docs-check step 10 が FAIL で検出。

## 新規プロジェクトの追加

```bash
cp -R projects/_template-project/ projects/<新名>/
```

で標準構造が一括で立つ。 `_README.md` の各 section を埋めれば即起動対象。

サブプロジェクトは `projects/_template-project/subprojects/_template-subproject/` を `projects/<P>/subprojects/<S>/` へ `cp -R` して立てる。 その下にさらに段を足す時も、 同じ雛形を `projects/<P>/subprojects/<S>/subprojects/<S2>/` へ写す (= 段ごとの雛形は無い)。

番人の境界を自分で持つ階層 (親の repo から外して自前の repo を持つ階層) を立てる時は、 先に 2 つを決める:

- **立てる session は、 ほかの境界の file を 1 本も読まない**。 番人は、 ほかの境界を読んだ session からの、 その階層への書きを止める。 親の階層の file も、 同じ形の別の階層の前例も、 ほかの境界に数える。 親の repo の `.gitignore` の 1 行のように親の側へ書く物は、 別の session で先に済ませる
- **自前の repo に `guard.scope` は書かない**。 エージェントの folder の中の repo は、 書かなくても番人が `corpus` で読むので (番人の README § Scope)、 `git init` の後はそのまま commit できる。 書こうとすると、 命令の形と打つ場所によっては番人の切り替えと数えられて止まり、 操作者の「はい」が要る

## `<project>/_README.md` の必須セクション (= 全プロジェクト統一)

順番固定:
1. このフォルダは何か (= 射程 / 含む・含まない)
2. `## repo` (= この階層に紐づく repo の path。 無ければ「無し」)
3. エージェント の役割 / 挙動ルール
4. 関連 link

起動で何を読むかは根と段の `load.txt` が決め (= 書き方は根の `load.txt` の頭)、 判定キーワードは folder 名そのもの。 どちらも `_README.md` には書かない (= 真値分散)。

## 汎用フォルダとの使い分け

- **プロジェクト固有** → `projects/<project>/{research,plans,journal}/`
- **横断・汎用** → `<agent-repo-root>/{research,plans}/` (直下プール)、 `normal` の journal は `<agent-repo-root>/journal/` 直下
- **repo に残す計画書・設計ドキュメント** → 対象 repo の `docs/` 配下

## 階層の起動の確かめ

起動のたびに確かめる物は `<階層>/.tooling/startup/local.d/*.sh` に置く。 起動の検査が起動した階層の鎖の各段の分を流し、 行はそのまま出て、 失敗は `tier_check:` の 1 行になる。

## ライフサイクル

- 作業前に該当プロジェクトの `_README.md` を読む (= 起動時は folder 名の部分一致で自動判定)
- 設計判断・進捗はその場で該当ファイルに反映、 セッション終了時も最新化
- 完了は各ファイルの `status` で管理。 終わったプロジェクトは folder ごと `projects/_archive/` へ移す (= 削除はしない)

## エージェント の挙動ルール

- 親が直に持つ repo の物は、 親の `research/<repo>/` と skill `<repo>` に置く (= project を切るのは、 起動を分ける理由が在る時だけ)
- 仕様の本体は repo 側 docs、 エージェント 側はプロジェクト運用文書だけ (= 混ざったら即移設)
