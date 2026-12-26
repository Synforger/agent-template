---
title: rules/ の運用 (全階層共通の真値)
description: 毎 session 効くルールの置き場 / 置き場と書式の真値 / 台帳とワード master
updated: 2026-12-21
capacity: 3KB
---

# rules/ の運用

> **全階層共通の真値**。どの段の `<階層>/rules/` も同じ運用で、**下の階層に本 file の写しは置かない**。

## 常時 load

- `base.md` (根だけ) — 型が配る全エージェント共通の決まり。根の `load.txt` の `shared` の行が `always.md` より先に読ませる。直すのは AP だけで (真値は `base.md` の頭)、直したら同じ turn で `promote-to-base.sh --file rules/base.md` で型へ上げる
- `always.md` (全階層同じ形) — そのエージェント・その段の決まり。段の決まりは共通を狭めるだけにし、広げる物は根の `always.md` の「共通と違う所」に理由つきで書く
- どちらも起動時に全文 Read
- 特定の作業中にだけ効く手順は skill が持つ。skill の運用は `.claude/skills/_README.md`

## 置き場 / 書式 / 容量 / 退役

**どの階層に置くか / どの層か / 表現形式 / 容量上限 / 押し出しと退役の判断は `.claude/skills/rule-registry/SKILL.md` が真値**。ルールを足す / 改訂する直前に読む。

## その他の file

- `registry.jsonl` — ルール ID 台帳。階層ごとに 1 本で、`build-rule-registry.py` が生成する。ID は不変で、頭の文字が段の深さを表す (親 R- / 1 段目 P- / 2 段目より下 S-・S2-…)
- `hits-since.json` — 発火記録の数え方の宣言。在る階層だけが持つ。記録を ID で書き始めた日と、ID の頭の文字を分けた時刻を持ち、集計が読む
- `anon-words.txt` — 匿名性スキャンのワード master。親だけが持つ。単一の真値で、1 行 1 PCRE。各 repo へは `~/.config/anon-words/` 経由で配る。派生が足す別の読者向けの一覧も、同じ folder に置く
