---
title: <org> org
description: <org> が何を射程に持つか + この階層でだけ要る追加の読み物
updated: "{{YYYY-MM-DD}}"
capacity: 5KB
---

# <org> org

> 新しい org はこの `_template-org/` を `cp -R` して `orgs/<新名>/` を立て、 下記 5 section を埋める。 **folder 名がそのまま判定キーワード**なので、 置くだけで起動判定に編入される。 運用の真値は `orgs/_README.md`。

## この org は何か

<射程を 1-3 文で書く。 どの組織の仕事を持ち、 下にどんな project を置くか>。

### 含む / 含まない
- 含む: <活動・対象>
- 含まない: <別の org か根の project へ送る物>

## repo

<この階層に紐づく repo の path。 無ければ「無し」 と書く>

## 起動時の追加読み

起動時に踏む共通 5 点は親 `CLAUDE.md § Phase B-階層固有` が真値 (= ここには書かない)。 **この階層でだけ追加で要る読み物**があれば列挙する、 無ければ「無し」。

## エージェントの役割 / 挙動ルール (= 本 org 時)

- <この org でのポジション>
- (= 行動制約はここに書かない。 org の中の全 project に効くものは `rules/always.md`、 project ごとのものはその project の `rules/always.md` が持つ)

## 関連 link

- 外部リポ / 参照先: <該当時>

---

## 新規立ち上げ checklist

`cp -R orgs/_template-org/ orgs/<新名>/` した後に埋める場所。 `bash .tooling/docs-check/docs-check.sh` の **step 5 (= placeholder 残し)** が雛形由来の `{{...}}` / `<日本語含む 文>` を全部拾うので、 埋め忘れは FAIL で出る。

- [ ] **`_README.md`** の 5 section を埋める (= 射程 / 含む含まない / repo / 起動時の追加読み / 役割)
- [ ] **`vision.md`** の 2 節を埋める (= 今どこ / 到達点。 状態だけを書く)
- [ ] **`rules/always.md`** の `<org 名>` を実名に置換 (= 固有 rule が無い間も file は置いたまま)
- [ ] org の中に project を立てる時は、 根の `projects/_template-project/` を `orgs/<新名>/projects/<P>/` へ `cp -R` して、 その雛形の checklist を踏む (= org の雛形は project の雛形を持たない)
- [ ] `bash .tooling/docs-check/docs-check.sh` で FAIL 0 を確認
