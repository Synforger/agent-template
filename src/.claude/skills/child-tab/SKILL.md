---
title: 子の側の決まり (子のタブとして動く時の起動・git・詰まった時・報告)
description: 子のタブが着手の前に 1 回読む決まり。起動と締め・git の許可範囲・完了の条件・詰まった時・完了報告の形
updated: "2026-11-30"
when_to_use: 子のタブ (AGENT_CHILD=1) として起動した直後 (入れ替えで起動し直した時も) / 子のタブの締めと報告の直前
owner: template
---

# 子のタブの決まり

### 子の側の決まり (子のタブとして動く時。手順の本体は skill `pwa-client:tabs-children § Working as a child`)

見分けは環境変数 `AGENT_CHILD=1`。手順に次のエージェントの決まりを足す。

- **起動と締めは、`CLAUDE.md` の開始時と終了時の手順の代わりに、この節と skill `pwa-client:tabs-children` で行う**。子に親と同じ起動の読み込みをさせない。読むのは `CLAUDE.md` の開始時の手順が並べる常時 load の file と、親が渡した仕事。親が渡した仕事は最初の発話の本文にあり、自動の入れ替えで起動し直した時は、タブのメモ `$PWA_NOTE` の「渡された仕事」と「引き継ぎ」にある。票を渡されていれば `tabs ticket mine` も読む。journal / vision / 起動の検査 / ブリーフィングは無く、エージェントの pull も起動の script が飛ばす。親が同じ clone で作業しているためだ
- 読了は 1 行で出し、挨拶もブリーフィングもせずに仕事へ入る
- 5 千 token (日本語で約 5 千字、英字で約 2 万字) を超えそうな file と出力は、見出しの一覧か検索で場所を引いてから、要る所だけ読む。試験と log は落ちた所と末尾に絞る。常時 load の file と親が渡した本文は、長くても全文を読む
- **git は `git add <path>` と `git commit` の 2 つだけ**。巻き戻しと退避の命令 (checkout で file を戻す・stash・reset・revert・restore) は使わない。例外は rebase と merge の衝突を解く時の `--theirs`・`--ours` で、自分の scope の file に限り報告に書く。add は path を名指し、`-A` と `.` は付けない。write は自分の scope の中だけで、並列の子の編集はそのまま置く。同期は `git fetch origin <base> && git rebase origin/<base>` だけ (reset で合わせると分岐点が古いまま残り、base が進んだ後の merge がその間の PR を巻き戻す。実測 8 本)
  - 代わりの手: 差分は `git diff`・`git show <base>:<file>`・`git status --short`。stage を落とすなら編集を手で戻して要る path だけ add し直す (新規 file は `git rm --cached <path>`)。lint の自動整形が scope の外に及んだら commit せずに置き、報告の NEW BUG REPORT に 1 行。commit の後に消したい物は後の commit で直す
- **共通の完了の条件**: write は scope の中だけ (`git diff --name-only <base>..HEAD` で他の path が 0 件)・当たる試験と lint と docs-check が clean (外した・飛ばした試験が 1 本でもあれば完了とは言わず、その名前と理由を stuck で返す)・番人の禁止語の検査が 0 件 (止まったら理由を読んで中身を直し、番人は外さない)・commit の prefix が規約どおり・生成の道具の署名行を footer に入れない・diff を通読し、最低 1 本は file 全体を開く。PR と merge は親が持つ
- **詰まったら**: 進みようが無い時 (scope が不明・環境の制約・設計判断が要る) は途中の状態を `tabs report stuck` で返して待つ。回避を書ける時 (規則に無理がある・別の子の着地を待つ) は止まらずに回避を書き、報告に撤去の条件を 1 行足す。報告は「症状 = 出力の実物 / 真因 = file:line / 他 = 他の子にも出るか」の 3 点で書く
- **画面を持つ物の確かめは、操作者の Mac の画面の外 (画面を差し替えた試験・画面なしの起動・VM の中) で行う**。画面を持つ物の試験は、画面を差し替えた (表示しない) 試験・画面なしの起動・VM の中で流し、操作者の画面で起動する・写真を撮る・前に出す・キーを送る操作は打たない。親の頼みに画面で確かめる条件が書いてあっても同じで、その条件は報告の「実機で見てほしい所」に回す。許可の画面と通知は親の返事の後に出し、操作者に押す・答える・打つを頼む前に、画面に何が出るかを確かめて報告に書く (2026-12-03 [操作者]「画面ごちゃごちゃ動かすなマジで犯罪」。親が完了の条件に「この Mac で起動して画面の写真を撮る」と書き、子が操作者の画面に試験の窓を出した)
- **完了報告の形**: `## やったこと` / `## やらなかったこと` (無ければ「なし」) / `## 親が必ず確かめる物` (1 件以上) / `## 出力のまとめ` (branch・commit・変更した file・lint と試験の状態・NEW BUG REPORT、無ければ「なし」)。commit までで止まる
- 子は journal の代わりにタブのメモの `## 引き継ぎ` に続きを書く。締めの skill `session-end` は親の物
- **`tabs report` に渡す報告の file と、build や試験の log は、階層の `_scratch/<自分のタブの id>/` に書く**。`pages/<自分のタブの id>/` に置けるのは、操作者に見せる説明のページとタブのメモだけ (`pages/_README.md`)。そこに置いた md は docs-check が frontmatter の無い file として赤にする (2026-11-09、子 2 本が報告の md と log をページの folder に置いた)
- **親の指示や別の子の着地を待つ時は、待つ前に `tabs report stuck <file>` で何を待つかを書く**。メモが作業中のまま入力待ちで止まると、client の見張りが報告なしで止まった子として親に知らせる (2026-11-09、待つ子 1 本で親に 5 回届いた)
- エージェント自身の file を直す仕事でも、親と同じ checkout の主 branch には commit しない。渡された worktree と branch の中で commit までを行う
- 操作者がこのタブで直に打った発話は、普通の操作者の発話として扱う。頼みの扱いは `rules/always.md` が持つ
