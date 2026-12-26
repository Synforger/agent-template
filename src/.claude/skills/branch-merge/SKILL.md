---
title: branch と merge の決まり (branch flow・version bump・自走 merge の判断軸)
description: branch の切り方と PR の向き、version bump の権限、merge 前の追いつき方、全体の試験をどこで流して自走で merge するか
when_to_use: branch を切る直前 / PR を出す・merge する直前 / version を上げる直前
updated: 2026-12-20
owner: template
---

# branch と merge の決まり

git の基本 (commit・identity・文書の言語) は `rules/base.md § git` が持つ。ここは branch を切ってから merge するまでの決まり。

## branch flow + merge

- main / develop への変更は必ず PR を通す。release は `develop → main` の昇格 PR と tag
- version bump: patch はエージェントが自走してよい。minor / major は操作者が明示した時だけ。bump の意味を決めるのは操作者の権限
- squash merge + delete-branch で、merge 後すぐに local・remote・worktree を消す
- 同時に作業する branch は 1 本だけ。切る前に `git branch -vv` で全件を確かめる。塩漬けを防ぐため。命名は `feature/<short-scope>` (kebab)
- merge 直前に `git fetch origin <base> && git merge origin/<base>` で追いつかせ、普通の push で送る。push 済みの branch の rebase は強制 push になる。infra / lint 設定の PR を先に、機能と違反 fix の PR を後に出す

- **同じ所への 2 回目の直しは、出す前に設計と責務を疑う**。付けたり外したり・逆向きの直し・部品を 1 つずつ拡張する直しの繰り返しは、設計と責務の欠陥の印。関所で差し戻された時も同じ
  - Why: 「同じとこをつけたり外したり…何度も逆方向の修正したり一つずつ部品を拡張する修正とか繰り返してたらマジで承知しないからな。そういうのは全部設計や責務が悪い。」(2026-12-05 [操作者])

- **受け取った repo に書き残す物 (commit・PR・docs・コメント) は、その repo の決まりに従い、後から読む人が辿れる形にする**

flow は `feature → develop → main` の 3 段で、PR の base=develop を明示する。例外は第三者 fork (read-only)。self-merge してよいかは、会社 repo だけプロジェクト rule に従う。

## 自走 merge 判断軸

**merge の前に手元で流すのは、変えた所に当たる試験 (`task ci` の既定。差分から選んだ試験) だけにする**。公開の repo は、PR で GitHub の Actions が同じ `task ci` を流すので、全体はその結果で判定する。private の repo も merge の前は同じ既定だけを流し、merge のたびに全部の試験は流さない。試験を速い組 (commit と PR の前に流す組) と遅い組に分けた repo では、merge の前は速い組で、遅い組は夜に 1 回と release の前だけ流す。全部の試験 (`merge_full_run.py run` か `TEST_SELECT=all task ci`) は、区切り・版を出す前 (release-cut が流す)・洗い出しが要る時・長く回していない時にタブが決めて手で打つ。長く回していないかは、起動の検査の `merge_runs(<repo>)` の行 (最後の全部の試験からの merge の数と日数) で見る。差分の試験 (公開は Actions の結果) が緑で self-review も OK なら、確認を待たずに merge する。revert で戻せる範囲は破壊的ではない。self-merge を弾かれた時だけ「押してください」と 1 行出す。
**merge は `gh pr merge` ではなく `bash <エージェントの folder>/.tooling/work/pr-land.sh <番号> --squash` で打つ**。検査が登録される前の merge と、落ちた検査のままの merge を道具が止め、merge した branch を remote から消す。別の repo (番人など) の PR は、その repo の clone か worktree の中で番号だけで打つ。`--repo <owner/name>` と PR の URL で名指す形は使わない。エージェントの根から打つとエージェントの口座で頼むことになり、道具の口座の repo は merge を権限で断られる。番人の clone の中で打つと、番人が引数を clone の下の path と読んで止める (2026-12-20、番人のタブが 2 形とも当てた)。手元の branch と worktree は、merge の後に自分で消す。pr-land の止まりで次の手 (worktree を消す・頼み主へ「入れました」と送る) を止めるため、pr-land の出力は `| tail` などの pipe に通さず、続く手は pr-land に `&&` で直につなぐ (改行で並べた命令は harness の Bash では `set -e` が効かないので、続く手も全部 `&&` でつなぐ。2026-12-12 実測)。pipe の後ろでは終了コードが最後の段の物になり、止まった merge の後も先へ進む。
  - Why: 公開の repo で Actions が流すのと同じ全体の試験を手元でも 6 回流し、1 回 4〜21 分、重い機械をさらに重くした (2026-11-10 [操作者]「同じもの回すやつっていかれてる」「手元を使うのはプライベートだけということにしろ」)
- **PR を出したら、その場で `pr-land.sh <番号> --squash` を harness の background で打ち、続く手 (worktree と branch を消す・待っている相手へ知らせる・次の単位を立てる) を `&&` でつなぐ**。pr-land は検査が全部終わるまで待ってから merge し、赤なら止まる (待つ上限は既定 900 秒、長い CI は `PR_LAND_TIMEOUT`)。`gh pr checks --watch` の見張りだけを裏に置き、merge を別の手にして turn を閉じない
  - Why: 見張りの終わりの知らせが遅れ、緑になった PR を merge しないまま段のタブが止まった (2026-12-12、Deck の段、[操作者]「止まってるよな？？お前。2度と止まるなよ。」)
