---
title: orgs フォルダ
description: org (= project の上の 1 段) の運用。判定・標準構造・階層インターフェース・新しい org の立て方
updated: "2026-12-07"
capacity: 6KB
---

# orgs/

エージェントが持つ **org** の置き場。org は組織の共通の決まり・境界・誰が何を読むかを持つ段で、その下に project を持つ。1 org = 1 フォルダで自己完結する。

org を持たないエージェントは、この folder に雛形だけを置いたまま、根の `projects/` だけで動く。根の `projects/` は名前の無い org として、`orgs/<O>/projects/` と同じ形で読まれる。project と subproject の運用は `projects/_README.md` が真値で、ここには org の段で違う所だけを書く。

## 階層の文法

```
projects/<P>[/subprojects/<S>...]                    根の project (= org を持たない形)
orgs/<O>[/projects/<P>[/subprojects/<S>...]]         org と、その中の project と subproject
```

- org の直下に `subprojects/` は置かない。org の下はいつも `projects/` から始まる
- 文法の真値は `.tooling/lib/tier_paths.py` で、検査と道具はそこから階層を列挙する
- ルール ID の頭の字は org が `O`、org の中の project も根の project と同じ `P`、subproject は段の数で `S`・`S2`…

## org 判定

起動の言葉の照らし方は `projects/_README.md § プロジェクト判定` と同じで、org の段だけ次が違う:

1. 根の `projects/` と `orgs/` の folder 名を同じに照らす (`_` と `.` で始まる名前は除く)
2. org に当たったら、発話の残りで、その org の project と、各 project の 1 段目の subproject を**両方**照らし、**subproject の当たりを先に採る**。project の名前を言わなくても subproject に届く
3. subproject に当たらず project にだけ当たった時は project で止まり、どちらにも当たらなければ org で止まる
4. 当たった subproject から下は、`projects/_README.md` と同じ手順で何段でも下る

階層の値 `AGENT_TIER` は、採用した一番下の段の path (= `orgs/<O>` / `orgs/<O>/projects/<P>` / その下に `/subprojects/<S>` を続けた形)。

## 標準構造

project の標準構造 (`projects/_README.md § 標準構造`) から `subprojects/` を `projects/` に替えた形:

```
orgs/<org>/
├── _README.md      ← 射程・repo・起動時の追加読み・エージェントの役割
├── vision.md       ← 現在地
├── .claude/skills/ ← org の全員が使う手順 (任意。下の project と subproject の session も読む)
├── rules/
│   └── always.md   ← org の共通の決まり (下の段の session も鎖で読む)
├── plans/
├── journal/        ← org の段に座るタブの journal
├── pages/          ← 任意
└── projects/       ← org の中の project (根の projects/ と同じ形)
```

## 階層インターフェース

org の段も `projects/_README.md § 階層インターフェース` の必須の file と folder と frontmatter をそのまま持つ (欠けは docs-check step 10 が FAIL で出す)。違うのは 2 点だけ:

- 任意の folder に `subprojects/` は無く、代わりに `projects/` を持つ
- 容量の上限は project と同じ (`.tooling/startup/check-static-capacity.sh`)

## 新しい org の追加

```bash
cp -R orgs/_template-org/ orgs/<新名>/
```

で org の段の 5 点が立つ。org の雛形が持つのは org の段の物だけで、その中の project は根の project の雛形から立てる:

```bash
cp -R projects/_template-project/ orgs/<org>/projects/<新名>/
```

subproject も同じく `projects/_template-project/subprojects/_template-subproject/` を写す。org が自分の repo を持つ時の決め事 (ほかの境界の file を読まない session で立てる・`guard.scope` を書かない) は `projects/_README.md` と同じ。

## 階層の起動の確かめ

起動のたびに確かめる物は `<階層>/.tooling/startup/local.d/*.sh` に置く (= org・project・subproject の階層の全部)。 起動の検査が起動した階層の鎖の各段の分を流し、 行はそのまま出て、 失敗は `tier_check:` の 1 行になる。

## ライフサイクル

- 終わった project は `orgs/<org>/projects/_archive/` へ、終わった org は folder ごと org の folder の並ぶ所の `_archive/` へ移す (削除はしない。`_` で始まるので階層に数えない)
