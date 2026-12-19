---
title: 段の plans・journal・research を行の work 置き場へ移す手順 (skill session-end の続き)
description: 段の plans/・journal/・research/ を work/<行の id>-<短い名>/ へ移す時の仕分け・行ごとの手・段の完了の条件・戻し方と、移しが済むまでの起動の読み方
updated: "2026-12-20"
owner: template
---

# 段の plans・journal・research を行の work 置き場へ移す手順

skill `session-end` の続き。締めと起動が `log.md` を使う形になった後に、**段が持つ古い file を行の置き場へ移す時**に読む。移しそのものは、段の持ち主のタブが自分の段で行う (この file は手順だけを持ち、移さない)。

## 移した後の形 (真値は Deck の行の `work_path`)

- 行の置き場は `<段>/work/<行の id>-<短い名>/` で、`tabs deck work <番号> [--name <短い名>]` が作る。中は `log.md` (経緯)・`plan.md` (その行の計画)・`research/` (調べ)・`outputs/` (成果物)。置き場を持てるのはプロジェクトとタスクだけで、依頼 (level `subtask`) は親のタスクの置き場へ書く
- 段に残るのは、段の全体に渡る計画 (`<段>/plans/`)・`pages/`・`rules/`・`.claude/skills/`・`_scratch/`・`tiers/`・`vision.md`・`_README.md`・`load.txt` と、段の `log.md`
- `journal/` は新しく書かない。経緯は触ったタスクの `log.md` と段の `log.md` に書く (skill `session-end` Step 2)

## 移す前に 1 回 (段ごと)

1. **仕分け表を作る**: 段の `plans/*.md`・`research/**`・`journal/**` を 1 本ずつ、行き先を 1 つ決める
   - 行き先は `work/<行の id>-<短い名>/plan.md` (計画)・`work/<…>/research/<名>` (調べ)・`残す` (段の全体に渡る計画)・`_archive` (終わった物。理由 1 行)
   - 行を決める手がかりは、file の頭書きと本文に書いてある行の番号 (`<帳面>#<番号>`)、`tabs deck list --assignee <段> --state all` の題と置き場の語。1 つの行に決まらない file は `残す` にする (割らない)
   - **journal の md は 1 本ごとそのまま段の `_archive/journal/` へ移す** (日付と NN の名前を変えない。機械の出力の `<段>/journal/` の folder は残す)。1 件の journal は複数のタスクに跨がり、`tabs deck log` は時刻を書く時刻に付けるので、過去の日付の経緯を行へ作れない
2. **行の置き場を先に作る**: 仕分け表に出た行のうち置き場の無い物に `tabs deck work <番号> --name <短い名>` を打つ (題が日本語の行は `--name` が要る)。返りの `work_path` が移し先
3. 仕分け表を段の持ち主が見て、別のタブの file が混ざっていないかを確かめる。移すだけで消す物は無いので、判断の線の箱 1 で進めてよい

## 1 つの行の移し (行ごとに 1 commit)

1. `git mv <段>/plans/<file>.md <work_path>plan.md` (複数あれば `plan.md` と、`plan-<名>.md`)。調べは `git mv <段>/research/<path> <work_path>research/<path>`。名前と中身は変えない (置き場の変更と中身の変更を同じ commit に混ぜない)
2. 移した file を指す参照を全部直す: `git grep -n '<旧い path>'` を、エージェントの根から打ち、他の file の `plans/…`・`research/…` への link、Deck の行の欄 (`tabs deck set <番号> --description` など)、`load.txt` の行を新しい path にする。参照が 0 件になるまで繰り返す
3. 頭書きの `status:` と `start:` は、`plans_stale` が `plans/` の下の file だけを見ているので、移すと見張りが外れる。移した計画に期限や着手の日が要る時は Deck の行の `due` に移す (着手の日は行だけが持つ)
4. `git commit -m "docs(<段>): move <file> under its Deck row's work folder"` (path を名指す)

## 段の移しの完了の条件 (全部が数で言えること)

- 段の `plans/` に残る file が、段の全体に渡る計画だけである (仕分け表の `残す` と数が合う)
- 段の `research/` が空か無く、`journal/` に journal の md が 1 本も無い (全部 `_archive/journal/` にある。機械の出力の file は `journal/` に残ってよい)
- 移した file の旧い path を指す参照が 0 件 (`git grep` と docs の検査が緑)
- 移した先が、行の `work_path` の folder の中である (`tabs deck show <番号>` の `work_path` と一致)
- 起動の検査 (`tier-load` の出力) に、移した行の `log.md` の最後と段の `log.md` の最後が出る

## 移しが済むまでの起動の読み方

起動の読み込み (`tier_load.py`) は、段の `log.md` の最後と進行中のタスクの `log.md` の最後を読み、同じ起動で journal の索引と最後の 1 本も読む。journal の読みを外すのは、全部の段の `journal/` が `_archive/journal/` へ移った後の別の変更で行う (外す条件: 全段で上の完了の条件が済んでいる)。それまで `journal/` を新しく書く段は無いので、読みは古い journal の最後の 1 本を出すだけで足りる。

`tabs rollover` の検査は、この会話が書いた段の `log.md` の今日の 1 件 (`- 回:` と `- 次の 1 手:` を持つ。commit 済み) か、journal の `## 今の状態と次の 1 手` を引き継ぎと数える。段の `log.md` と見分ける目印は、**隣に `journal/` の folder が在ること**。`journal/` を `_archive/journal/` へ移した後も、締めが機械の出力 (発話の抜き出しと触跡) を `<段>/journal/` に書くので folder は残る。残らない段 (一度も締めていない段) は、`mkdir <段>/journal` を 1 回打ってから締める。

## 戻し方

- 行の移しは 1 行 1 commit なので、`git revert <commit>` で戻す (置き場の folder と `work_path` は残してよい。空の置き場は害にならない)
- 段の移し全体を戻す時は、`_archive/journal/` を `journal/` へ `git mv` で戻し、`plans/` と `research/` は行の commit を新しい順に戻す
