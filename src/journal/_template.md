---
date: "{{YYYY-MM-DD}}"
session: {{N}}
type: journal
pc: {{機械の label (= 締めの前の検査の machine: 行が出す物)}}
tab: {{締めの時の環境の PWA_SID (= 無い session は行を消す)}}
forked_from: {{fork のタブの時だけ、 元のタブの id (= そうでなければ行を消す)}}
description: {{1 文目に、 後で読むタブが知る必要のある事 (= 起動の一覧に出るのは 1 文目だけ)}}
---

# {{YYYY-MM-DD}} session-{{NN}} ({{HH:MM}}〜) — {{一行要約}}

## 入れ替えの時点 (= 自動の入れ替えで締めた時だけ。 書き方は skill `session-end` § 自動の入れ替えで締める時)

## 決めた事 (1 行 1 件。 起動の一覧が直近の物を束ねて出す。 操作者の言葉から出た行は、 操作者の文を全体のまま引く)
-

(= やった事は commit と票が持つ。 続きのある仕事も票が持つ (`tabs ticket mine`)。 client の外の session だけは `## 生きている依頼` を書く)
