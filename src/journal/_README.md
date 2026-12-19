---
title: journal/ の運用 (= 全階層共通の真値)
description: 機械の出力の置き場。 発話の抜き出し・触跡の索引・発火記録の file 名 / 追記のみの原則 / _archive の基準。 経緯は log.md が持つ
updated: 2026-12-20
capacity: 3KB
---

# journal/ の運用

> **全階層共通の真値**。 どの段の `<階層>/journal/` も同じ運用で、 **下の階層に本 file の写しは置かない**。 フォルダの意味 = 本 file の `description` と § 何を入れる / 入れない。

## 何を入れる / 入れない

- **入れる**: session が出す **機械の出力** (発話の抜き出しの jsonl・触跡の索引・発火記録など)。 触れた階層ごとに、 その階層の `journal/` へ
- **入れない**: 経緯 (= 何が起きたか・決め・次の 1 手)。 段の経緯は `<段>/log.md`、 Deck の行の経緯は `<段>/work/<行の id>-<短い名>/log.md` が持つ (運用 = `work/_README.md`)。 計画 / 調査そのもの = それぞれ `plans/` `research/`

## file 名

日付 folder `YYYY-MM-DD/` (= 締めた日) の下に、 NN は階層ごとに独立で、 採番は終了時 Step 0 の出力をそのまま使う。

| file | 中身 |
|---|---|
| `session-NN-operator-words.jsonl` | 機械が抜いた操作者の発話の全部 (= 段の `log.md` の `### 言われた事` が番号で重なる) |
| `session-NN-operator-routes.txt` | 締めが書く、 発話ごとの行き先の印 (= `check-rule-hits.py` が読む) |
| `session-NN-auto-index.jsonl` | 機械が作る触跡 (= PC ローカル、 `git` に載せる階層と載せない階層がある) |
| `session-NN-rule-hits.jsonl` | ルールが効いた時に書く発火記録 (= 締めの義務ではない。 書式 = `.claude/skills/rule-registry/SKILL.md`) |

宣言が許す名前は `.tooling/layout.base.txt` の `journal/*` の行が持つ (= 派生の道具が足す記録もここに並ぶ)。 `session-NN.md` (= 旧い経緯の journal) は新しく書かない。 残っている物は読めるまま置く。

## 追記のみ

**既に書いた記録は上書きしない**。 訂正が要るなら次の session の `log.md` の 1 件に書く (= 過去の記録はその時点で何が見えていたかの一次資料)。

例外は 1 つ: **客先の中身が境界の外に書かれていた時は、過去の記録でも書き換える** (= 客先に固有の段落をその案件の階層へ移し、元の場所には 1 行の参照を残す。何をどこへ移したかは、書き換えた session の `log.md` の 1 件に書く)。

## _archive

日付フォルダが増えて一覧が読めなくなったら、 古い分を `_archive/` へ日付ごと移す (= 中身は消さない)。 機械検査 (= `docs-check` step 9) は `_archive/` も file 名と frontmatter を見る。
