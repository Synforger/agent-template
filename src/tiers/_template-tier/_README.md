---
title: <段の名前>
description: <段の名前> の段が何を射程に持つか
updated: "{{YYYY-MM-DD}}"
capacity: 5KB
---

# <段の名前>

> 新しい段はこの `_template-tier/` を `cp -R` して、 上の段の `tiers/<新名>/` (= 根の直下なら根の `tiers/<新名>/`) を立て、 下記 4 section を埋める。 **folder 名がそのまま判定キーワード**なので、 置くだけで起動判定に編入される (= 親 `CLAUDE.md` は触らない)。 上の段の `_README.md` と `rules/always.md` は起動で一緒に読むので、 ここにはこの段で違う所だけを書く。

## この段は何か

<射程を 1-3 文で書く>。

### 含む / 含まない
- 含む: <活動・対象>
- 含まない: <上の段か別の段へ送る物>

## repo

<この階層に紐づく repo の path。 無ければ「無し」 と書く>

## エージェントの役割 / 挙動ルール (= この段の時)

- <この段でのポジション = 共同開発者 / 水先案内 / 代理実行 等>
- (= 行動制約はここに書かない。 この階層だけのものは `rules/always.md`、 全部の段に共通のものは親 `rules/always.md`、 全エージェントに共通のものは `rules/base.md` が持つ)

## 関連 link

- 外部リポ / 参照先: <該当時>

---

## 新規立ち上げ checklist

雛形を写した後に埋める場所。 `bash .tooling/docs-check/docs-check.sh` の **step 5 (= placeholder 残し)** が雛形由来の `{{...}}` / `<日本語含む 文>` を全部拾うので、 埋め忘れは FAIL で出る。

- [ ] **`_README.md`** の 4 section を埋める (= 射程 / 含む含まない / repo / 役割)
- [ ] この階層でだけ起動で読む file か、 起動で最後の commit を見たい repo があれば **`load.txt`** に書く (= 無ければ雛形のまま)
- [ ] **`vision.md`** の 2 節を埋める (= 今どこ / 到達点。 状態だけを書く)
- [ ] **`rules/always.md`** の `<段の名前>` を実名に置換 (= 固有 rule が無い間も file は置いたまま)
- [ ] **各 `*/_template.md`** (= 雛形そのもの) は**触らない** (= cp 元として残す、 placeholder 残しは想定内)
- [ ] 常時読み込み (= `_README.md` + `rules/always.md`) が段の上限に収まるか確認 (= 根の直下の段は 20KB、 その下の段は 10KB。 下の段では frontmatter の `capacity` も下げる)
- [ ] 根の直下でない段は `python3 -I .claude/skills/explainer-pages/scripts/install_toc.py <この段の folder>/pages` を打つ (= ページの目次の相対 path を深さに合わせる)
- [ ] `bash .tooling/docs-check/docs-check.sh` で FAIL 0 を確認
