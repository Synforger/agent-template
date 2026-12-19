---
title: work/ の運用 (= 全階層共通の真値)
description: Deck の行 1 本の作業の置き場。 名前 / 中身 (log.md) / 誰が commit するか / _archive の基準
updated: 2026-12-20
capacity: 3KB
---

# work/ の運用

> **全階層共通の真値**。 どの段の `<階層>/work/` も同じ運用で、 **下の階層に本 file の写しは置かない**。 フォルダの意味 = 本 file の `description` と § 何を入れる / 入れない。

## 何を入れる / 入れない

- **入れる**: Deck の行 (タスク・依頼) 1 本ごとの作業の置き場。 `<段>/work/<行の名前>/` を 1 行に 1 つ持ち、 その行の経緯 (`log.md`) と成果物を置く。 根の `work/` は根 (normal) の行の分
- **入れない**: 段の全体に渡る計画 → `plans/`、 技術知識の蓄積 → `research/`、 session の機械の出力 → `journal/`。 目標・サブタスクは folder を持たない (依頼の経緯は親のタスクの `log.md` に入る)

## 名前

- `<行の id>-<英小文字と数字を - でつないだ短い名>` (例: `241-run-1219`)
- 作るのは `tabs deck work <番号> [--name …]` と `tabs deck log <番号> …` (行に folder が無ければ作る)。 手で作らない

## 中身: log.md

- 行の経緯を、 日時・起きた事・決め・次の 1 手の 1 件ずつ **末尾に足していく**。 前の件は直さない (その時点で何が見えていたかの一次資料)
- 足すのは締めと、 行が済んだ時。 書くのは `tabs deck log` (済は `tabs deck done` が 1 件足す)
- `log.md` は日付で足していく記録で、 頭書き (frontmatter) を持たず、 docs-check の頭書きの検査の対象外。 段の `<段>/log.md` (session 全体の引き継ぎ) も同じ扱いで、 隣に `journal/` が在る `log.md` が当たる

## 誰が commit するか

その段の持ち主のタブが、 締めで `work/` の folder を名指して commit する。 別の階層の `work/` は、 その階層の持ち主が commit する。

## _archive

**済の行の folder も動かさない**。 行の `work_path` がその path を指し続けるため、 `_archive/` へ移すと行から経緯が読めなくなる。 folder が増えて困る時は、 先に行の `work_path` の側の扱いを決める。
