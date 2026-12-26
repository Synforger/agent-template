---
title: tiers フォルダ
description: 段 (= 起動できる階層) の運用 (= 判定 / 標準構造 / 階層インターフェース / 新しい段の立て方)
updated: "2026-12-26"
capacity: 9KB
---

# tiers/

エージェントが管理する**段**の置き場。段はタブが起動できる 1 単位で、1 段 = 1 フォルダで自己完結する。どの段も同じ形で種類は無く、下の段は段の中の `tiers/` に何段でも並ぶ。

## 段の判定 (= folder 名 = 判定キーワード、 真値 = ls 結果)

最初の発話に**含まれる** folder 名を採用する (= 全角半角・大小文字を畳む、 複数なら長い名前)。 マッチなし = `normal`。 起動 script が判定を渡す派生はそれを受け取る (= 渡し方は `rules/base.md § 開始時`)。

真値は folder の並びだけで、段の表は持たない。 folder 作るだけで自動編入、 削除で自動退役する。

照合の順 (= `_` / `.` prefix の folder は除く):

1. **段の名前を木の全体から探す** (= どの深さの段も)。 発話に在る名前がどれも木に 1 つだけで、 その段が上下に 1 本に並ぶなら、 一番下の段を採る。 上の段や間の段の名前は言わなくてよいので、 段を間に差し込んでも起動の言葉は変わらない
2. 決まらない時 (= 同じ名前の段が 2 つ以上・別の枝の名前が混ざる) は**上の段から順に当てる**: 根の直下の名前を照らし、 hit したら **発話の残り (= hit した folder 名以降の文字列)** でその下の段を照らす (= hit する限り何段でも)
3. どれも当たらなければ `normal`

採った段の上の段も全部効く (= 起動の読み込みが根から順に読む。 段の log.md を読むのは一番下の段だけ)。

階層の値 `AGENT_TIER` は、 採用した一番下の段の path (= `tiers/<A>` / `tiers/<A>/tiers/<B>` / …)。

段は folder の名前のほかに、 段の folder の直下の `names.txt` (= 1 行 1 つ、 `#` の行と空行は読まない) に呼び名を持てる。 呼び名は folder の名前と同じに当たり、 git に載せない段の呼び名は禁じる語にも入る (= 細部は `lib/claude-launch.py` の `names_of` と `lib/local_tier_names.py` の `tier_aliases`)。

起動の後に、 発話が今の段の下の段の folder 名に部分一致したら、 1 行で告知して `python3 .tooling/startup/tier_load.py --tier <tier>` を打ち、 出力を読む。 同 session 内で複数の段を出入りしてよい。

folder 名規約:

- 日本語名 OK、 英語名 OK、 PC 別自由
- 雛形 / system folder は `_` prefix で除外 (= `_template-tier` / `_archive`)
- folder 名 = user が発話で使う識別子、 自然に発話に出る単語にする。 木の中で同じ名前を 2 つ作らなければ、 その名前だけで起動できる

## 標準構造

```
tiers/<name>/
├── _README.md      ← 射程・repo・エージェントの役割・**この段のチームが使う資料の在処** (= 表・手引き・共有の folder の link。 下の段も起動で読むので、 ここ 1 か所に書く)
├── vision.md       ← 現在地 (= 長期の状態 1 枚、 起動時必読。 やること・タスクは書かない)
├── .claude/skills/ ← この階層でだけ効く手順 (= 任意、 運用 = 親の `.claude/skills/_README.md`)
├── rules/
│   └── always.md   ← この段の起動時必読 (= 1 file)
├── load.txt        ← この段と下の段だけが起動で足して読む物 (= 任意)
├── plans/          ← 計画書 (= 完了は `_archive/` へ)
├── research/       ← この段固有の調査
├── pages/          ← 説明のページとタブのメモ (= 任意、 運用 = 親の `pages/_README.md`)
├── log.md          ← 段の経緯 (= session ごとに末尾へ 1 件)
├── work/           ← Deck の行ごとの作業と経緯 (= 運用 = 親の `work/_README.md`)
├── journal/        ← 機械の出力 (= 発話の抜き出し・触跡の索引)
└── tiers/          ← 下の段 (= 任意。 同じ形で、 log.md・journal も独立。 何段でも続く)
```

## 階層インターフェース (= 必須セット、 機械検査 = docs-check step 10)

段 (= 何段目でも同じ) が必ず持つ最小セット (= 雛形 cp で自動充足、 テンプレの形を暗黙仕様にしない):

- **必須 file**: `_README.md` / `rules/always.md` (= 固有 rule が無い間も空雛形を置く)
- **起動時必読**: `vision.md` (= 長期の状態 1 枚、 上限 4KB)。 欠落は docs-check step 10 が FAIL で出す
- **必須 dir**: `journal/` / `plans/`
- **任意**: `load.txt` / `log.md` / `work/` / `research/` / `pages/` / `tiers/` / `.tooling/` / `.claude/skills/` / `_scratch/` / `names.txt` (= 使う階層のみ。 `_scratch/` は残さない出力で、 検査の対象外)
- **frontmatter 必須キー** (= `_README.md` + rules 層): `title` / `description` / `updated` / `capacity` (= 検査は docs-check step 1-2)

常時読み込み (= `_README.md` + `rules/always.md`) の合計の上限は、 根の直下の段が 20KB、 その下の段が 10KB (真値 = `.tooling/startup/check-static-capacity.sh`)。

## 新しい段の追加

```bash
cp -R tiers/_template-tier/ tiers/<name>/
```

で標準構造が一括で立つ。 `_README.md` の各 section を埋めれば即起動対象。

下の段も同じ雛形から立てる。 段の間に段を差し込む時は、 folder を 1 つ作り、 下の段をその `tiers/` へ移すだけ:

```bash
mkdir -p tiers/<A>/tiers && cp -R tiers/_template-tier/ tiers/<A>/tiers/<B>/
```

番人の境界を自分で持つ段 (親の repo から外して自前の repo を持つ段) を立てる時は、 先に 2 つを決める:

- **立てる session は、 ほかの境界の file を 1 本も読まない**。 番人は、 ほかの境界を読んだ session からの、 その段への書きを止める。 上の段の file も、 同じ形の別の段の前例も、 ほかの境界に数える。 親の repo の `.gitignore` の 1 行のように親の側へ書く物は、 別の session で先に済ませる
- **自前の repo に `guard.scope` は書かない**。 エージェントの folder の中の repo は、 書かなくても番人が `corpus` で読むので (番人の README § Scope)、 `git init` の後はそのまま commit できる。 書こうとすると、 命令の形と打つ場所によっては番人の切り替えと数えられて止まり、 操作者の「はい」が要る

## `_README.md` の必須セクション (= 全部の段で統一)

順番固定:
1. このフォルダは何か (= 射程 / 含む・含まない)
2. `## repo` (= この階層に紐づく repo の path。 無ければ「無し」)
3. エージェント の役割 / 挙動ルール
4. 関連 link

起動で何を読むかは根と段の `load.txt` が決め (= 書き方は根の `load.txt` の頭)、 判定キーワードは folder 名そのもの。 どちらも `_README.md` には書かない (= 真値分散)。

## 汎用フォルダとの使い分け

- **段に固有** → その段の `{research,plans,work}/`・`log.md`
- **横断・汎用** → `<agent-repo-root>/{research,plans}/` (直下プール)、 `normal` の `log.md`・`work/` は `<agent-repo-root>/` 直下
- **repo に残す計画書・設計ドキュメント** → 対象 repo の `docs/` 配下

## 階層の起動の確かめ

起動のたびに確かめる物は `<階層>/.tooling/startup/local.d/*.sh` に置く。 起動の検査が起動した階層の鎖の各段の分を流し、 行はそのまま出て、 失敗は `tier_check:` の 1 行になる。

## ライフサイクル

- 作業前に該当の段の `_README.md` を読む (= 起動時は folder 名の部分一致で自動判定)
- 設計判断・進捗はその場で該当ファイルに反映、 セッション終了時も最新化
- 完了は各ファイルの `status` で管理。 終わった段は folder ごと、 並んでいる `tiers/` の `_archive/` へ移す (= 削除はしない)

## エージェント の挙動ルール

- 親が直に持つ repo の物は、 親の `research/<repo>/` と skill `<repo>` に置く (= 段を切るのは、 起動を分ける理由が在る時だけ)
- 仕様の本体は repo 側 docs、 エージェント 側は段の運用文書だけ (= 混ざったら即移設)
