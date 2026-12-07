---
title: plans/ の運用 (= 全階層共通の真値)
description: どう進めるかの置き場。 何を入れるか / 命名 / 書き方 / _archive の基準
updated: 2026-12-07
capacity: 4KB
---

# plans/ の運用

> **全階層共通の真値**。 `projects/<P>/plans/` も `subprojects/<S>/plans/` も同じ運用で、 **下の階層に本 file の写しは置かない**。 フォルダの意味 = 本 file の `description` と § 何を入れる / 入れない、 毎 session 効く判断 (= 残すか片付けるか / 新規作成の可否) = `rules/always.md § git`。

## 何を入れる / 入れない

- **入れる**: やること と どう進めるか (= 計画 / 段取り / 設計 / 採用方針 / 単発の作業)。 やることは file の中の見出しで持つ
- **入れない**: 技術知識の蓄積 → `research/`、 作業の場面で読む手順書 → `.claude/skills/`、 secret / credential / 個人のセットアップ手順 → エージェント配下に置かない
- 直下プール (= repo 直下の `plans/`) は**どのプロジェクトにも属さない**もの。 プロジェクトのものは `projects/<P>/plans/`

## 命名と書き方

- file 名 = `kebab-case-name.md` (= 内容を 3-5 語で)。 複数 file になる計画は `<plan-name>/` サブフォルダ + 配下に `_README.md`
- `_template.md` をコピーする。 frontmatter = `title` / `description` / `status` / `created` / `updated`
- status = `not-started` / `in-progress` / `completed` / `superseded` のいずれか。 進行中は `updated` を都度更新
- 大きな計画の刻み方 (= 段の表と持ち場の表) は、 実装計画の skill (= `implementation-plan`) が真値
- **上には今の最新の形 (= 木や表) だけを置き、 決めた事の記録は下に新しい順で置く** (= ユーザに見せるメモも同じ。 決めた事が上に積もると、 今の形が読めなくなる)

## まとめる / 分ける

- **重複や被りが出たらまとめる** (= 同じことを 2 本が書き始めたら 1 本に寄せ、 片方は `_archive/` へ。 真値が 2 か所に割れると、 次に読む方が古い側を読む)
- **1 つの目標に対して file が分かれる時は、 フォルダに入れてまとめる** (= `<goal-name>/` を作って配下に置く。 直下に兄弟として並べると、 どれが同じ目標のものか読めなくなる)

## 先の事 (今はやらない仕事)

票は今動いている頼みだけを持つ。着手が先の仕事は票に置かず、操作者の画面にも出さない。
  - Why: 着手が 1〜2 か月先の仕事を待ちの票で持ち、見回りの催促で操作者の画面に出た (2026-12-07 [操作者]「今はやることではない。こういうの票に挙げるな」)

- **置き場**: その仕事の計画の file に `status: not-started` と `start: YYYY-MM-DD` (着手の日。外の出来事を待つ物は、起きたかを見直す日)。計画を持たない 1 行の物は階層の `plans/later.md` (frontmatter は `title`・`description`・`updated`) に `- 日付 | 何を | 何のため | 何を待つか`。票は計画の path を書いて閉じる。5 日を超える待ちの票も移す
- **操作者の止め・保留** (日付なし): `_archive/` へ理由 1 行つきで。起こすのは操作者の声だけ
- **数える・起こす**: `start` が先の計画は `plans_stale:` に数えず、日が来たら `plans_due:` に出る。その階層のタブが着手する。持ち主が起きていなければ AP が 1 通で起こす (normal はほかのプロジェクトの行を AP へ渡す。境界の中はまとめの階層)

## _archive

終了時の棚卸しで、 **次の session でエージェントが手を動かせないものを `_archive/` へ移す** (= 判断軸 = `rules/always.md § git`)。 work repo の `docs/` へ反映し終えた計画書もここへ。 archive は削除ではなく履歴の置き場で、 中身は消さない。
