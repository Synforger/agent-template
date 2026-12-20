# agent-template

> 🇬🇧 English: [README.md](README.md)

> Claude Code / Anthropic SDK で動かす**長期エージェントの雛形**。 機構 + 構造テンプレ + 改訂文化を 1 つの base に集約し、 各派生エージェントは base から `init-new-agent.sh` で派生 → 双方向 sync で進化を共有する。

## 設計思想

- **エージェントは「人格 + 固有プロジェクト + 機構」 で出来てる**。 機構部分を base に切り出し、 人格 + プロジェクトは派生に残す = 機構改善を全エージェントで共有
- **継続的自己強化ループ**: 機構の品質は機械検出 (`docs-check.sh` / `detect-duplicates.py` / `detect-stale-rules.sh`) で自動 sweep、 エージェントは出力に反応するだけ = context 浪費しない
- **OSS 公開前提**: 個人情報・社内情報の混入はマシン常駐の guard-dispatcher (= git hooks dispatcher) が commit / push 境界で機械防止
- **フォルダの運用は 1 本、 起動の手順はどの階層でも同じ**: フォルダの使い方は木の上で 1 回だけ書き、 親とその下のどの段も**同じ 5 点を同じ順で**読んで立ち上がる。 その 5 点の真値は `CLAUDE.md` 1 箇所にあり、 各階層の `_README.md` はそこでだけ要る追加の読み物を挙げるだけ
- **ルールは指示形で書き、 読み切れる量に保つ**: 常時 load の 1 file は 200 行未満。 溢れた分は場面でだけ読まれる Claude Code の skill (= `.claude/skills/`) へ降ろし、 降ろす対象は**発火実績の下位**から選ぶ (= 行数が稼げる節から選ばない)
- **派生に縛りを最小化**: base が真値を持つのは「機構 + 必須 4 rule file + 構造テンプレ」 のみ、 残りは派生の自由領域

## リポジトリ構成

```
agent-template/
├── LICENSE                            # Apache 2.0
├── README.md / README.ja.md          # 本 file + 英語版
├── .gitignore                         # template リポ自体の gitignore
├── CONTRIBUTING.md                    # 直しの出し方と確かめ方
├── Taskfile.yml                       # この repo の task (= `task ci` が検査の全部)
├── .githooks/
│   ├── pre-commit                     # branch guard・秘密の走査・型の file のずれの検査
│   └── pre-commit.repo                # この repo だけの commit の段 (= docs の検査・衝突の印・配る file の容量)
├── .github/                           # PR の workflow と準備の action、 issue と PR の雛形
├── docs/internals/verification.md     # この repo だけの確かめ方
├── .tooling/                          # この repo の運用
│   ├── Taskfile.yml                   # 共通の task (= 根の Taskfile.yml が取り込む)
│   ├── init-new-agent.sh              # 派生立ち上げ
│   ├── distribute/sync-from-base.sh   # base → 派生 取り込み
│   ├── distribute/promote-to-base.sh  # 派生 → base 昇格
│   ├── distribute/agent-pre-commit    # 新しい派生が受け取る commit の hook (= anon scan は guard-dispatcher 委譲)
│   ├── local-ci/synced-paths-check.sh # .synced-paths.txt と出荷する中身の突き合わせ
│   ├── repo/                          # この repo の宣言と値 (= 約束の表・docs 検査の除外・版)
│   ├── runners/run_scripts.py         # 試験の script を 1 本ずつ上限つきで流し、遅い 10 本を出す
│   └── template/                      # Synforger/personal-template と共有する file の取り込みと、手の書き換えの検査
├── .synced-paths.txt                  # 派生に降ろす path 列挙
└── src/                               # ★ 派生に降りる中身
    ├── CLAUDE.template.md             # 派生で CLAUDE.md として人格を書く
    ├── .gitignore.template            # 派生で .gitignore に展開
    ├── .tooling/                      # 機構 script (= 派生で動く真値、 役割ごとの folder)
    │   ├── startup/                   # 起動の検査 (= steps.sh と入口 3 本: 起動の hook の startup-status.sh・器の更新の resident-checks.sh・締めの close-checks.sh)
    │   ├── session-end/               # 終了時の手順が呼ぶ script
    │   ├── docs-check/                # docs-check.sh (= 多軸 docs 検査) と step ごとの検査本体
    │   ├── rules/                     # build-rule-registry.py (= 階層ごとのルール ID 台帳、 発火記録の宛先)
    │   ├── hooks/                     # skill_gate.py (= 表の操作を初めてする時と、 読んだ後に SKILL.md が書き換わった時に、 その skill を読ませる。 表 = skill-triggers.toml)
    │   ├── commit/                    # git hook が呼ぶ script と、 その導入 (= setup-hooks.sh)
    │   ├── distribute/                # base との同期 (= init が同期 script 2 本をここへ置く) と番人の更新
    │   ├── lib/                       # 複数の役割から呼ばれる部品
    │   └── _README.md                 # folder ごとに入る物
    ├── rules/
    │   ├── base.md                    # ★ 必須: 全エージェント共通の決まり (= 同期で降り、 always.md より先に読む)
    │   └── always.md                  # ★ 必須: このエージェントだけの決まり
    ├── .claude/skills/                # 場面でだけ効く rule (= 一覧はハーネスが出す)
    │   ├── _README.md                 # skills folder の運用
    │   ├── _template.md               # 新 skill の雛形
    │   ├── automation-machinery/SKILL.md
    │   ├── base-sync/SKILL.md         # 型との同期と、 新しい機械での立ち上げ
    │   ├── code-writing/SKILL.md      # code の file の書き方
    │   ├── explainer-pages/SKILL.md   # 依頼文・操作者に見せる文書・説明のページ
    │   ├── external-implementation/SKILL.md
    │   ├── implementation-plan/SKILL.md
    │   ├── public-repo/SKILL.md       # 公開 repo の docs と検査
    │   ├── review-rules/SKILL.md
    │   ├── rule-registry/SKILL.md
    │   ├── session-end/SKILL.md
    │   └── sub-agent/SKILL.md         # 体と子のタブの使い方
    ├── tiers/_template-tier/          # 段の雛形 (= 段は `tiers/` に何段でも入れ子になる)
    ├── journal/                       # session の記録 (= 追記のみ)
    ├── pages/                         # 操作者に見せる説明のページとタブのメモ (= index.html とタブの folder の雛形。 memo.md は gitignore)
    ├── plans/                         # やること + どう進めるか (= やることは file 内の見出し)
    ├── research/                      # 調べたこと
    ├── profile/                       # ユーザプロファイル構造
    │   └── profile.template.md
    └── vision.template.md             # 現在地 (= 状態のみ)
```

`src/` 配下が「派生 agent の中身」、 root 配下は「template 自体の運用」。 `init-new-agent.sh` は `src/` 配下で git が追跡している file を派生 root へ写し (= base の checkout に残った追跡外の file は写さない)、 `*.template` を実 file に展開し、 展開した file の日付 placeholder を埋め、 ルール台帳を建てる (= 出荷した検査が突き合わせる先を最初から作る)。 `core.hooksPath` は**設定しない** (= git は hooksPath を 1 つしか見ないので、 repo ごとの設定はマシン常駐の guard を丸ごと無効化する。 guard は repo の `.githooks/` へ委譲するので branch guard は効いたまま)。

## 派生の立ち上げ

```bash
git clone git@github.com:synforger/agent-template.git
cd agent-template
./.tooling/init-new-agent.sh ~/path/to/<new-agent>
```

派生 dir で:

1. `CLAUDE.md` を編集 (= 人格 / ユーザ関係 / エージェント構成)
2. `profile/profile.md` を編集 (= ユーザの核 + 判断軸、 1 file に集約する)
3. マシン側の guard-dispatcher word list (= `~/.config/anon-words/`) に固有語彙を追記
4. このエージェントだけの決まりを `rules/always.md` に書く (伏せる名前・口座・`rules/base.md` と違う所 等)
5. `git remote add origin <your-repo>` + initial push

## 双方向 sync 運用

### base → 派生 (= 下り)

派生で base 最新を取り込みたい時:

```bash
cd ~/path/to/<your-agent>
./.tooling/distribute/sync-from-base.sh
```

base の `.synced-paths.txt` が列挙する path と、 派生の `.synced-paths.txt` が足した path を、 派生が `!path  # 理由` で外した物を除いて base 最新で上書き。 派生固有 file (= どちらにも列挙されていない path) は触らない。 base が後から足した path は、 派生が何も書かなくても次の取り込みで降りる。 base が列挙する path を外すには `#` の後ろの理由が要り、 理由の無い `!` 行は名指して、 何も写さずに止まる。 外している物は毎回、 理由つきで並べて出す。

取り込むたびに、 写した base の版を派生の `.synced-paths.txt` に `# synced from base: <sha>` の行で記録する。 次の取り込みはその版と比べ、 その後に派生が変えた・消した file と、 写す folder の中に派生が足した file を名指して、 何も写さずに止まる。 記録が無い時 (= 初めての取り込み・記録の版が base から消えた時) は、 base の履歴に一度も無かった版を持つ file を名指して止まる。 base へ上げる (`promote-to-base.sh --file <path>`) か、 `!path  # 理由` で外すか、 変更を捨てて `SYNC_OVERWRITE=1` で取り込み直す。 取り込む branch は、 `BASE_BRANCH` で変えない限り base の `develop`。 写した後に派生の docs-check があれば流し、 FAIL があれば FAIL の行を並べて commit の案内を出さない。 通れば `git diff` で確認し、 案内の命令 (= 写した path だけを名指す) で commit する。

### 派生が自分の段を足す口

次の 2 file は派生の持ち物で、 sync は触らない。 型の段はこれを探し、 無ければ飛ばす。

- 派生の根の `session-end.md`: この派生だけの締めの段。 skill `session-end` が Step 2 の後・Step 3 の前に踏む
- `.githooks/pre-commit.repo`: この派生だけの commit の段。 型の `.githooks/pre-commit` が最初に呼び、 続けて汎用の段 (衝突の印・静的な容量・宣言した容量・選ばれた試験・重複の警告) を流す。 落ちた段は commit を止める

### 派生 → base (= 上り)

派生で発見した機構改善を base に昇格:

```bash
cd ~/path/to/<your-agent>
./.tooling/distribute/promote-to-base.sh "feat: 新 docs-check step 追加"
```

base の `develop` から feature branch を切って push、 PR 経由で merge。 書き戻すのは sync が写す path と同じ集合で、 その外の派生固有 file は弾かれる。

機械に base の clone があれば (`BASE_CLONE`、 既定は `$AGENT_PLATFORM_ROOT/tools/agent-template`)、 そこから `<clone>.worktrees/<feature branch>` に worktree を切って上げる。 その folder に当てた git の設定 (= 道具に当てる commit の名前の `includeIf "gitdir:..."` など) が、 そのまま効く。 worktree は、 その中から PR を merge するまで残す。 clone が無い機械では一時の folder へ clone し、 そこには folder に当てた設定が効かない。

### 競合解決

- promote する前に**必ず先に sync-from-base.sh を実行** (= 競合を派生側で解決)
- 派生で base file を独自 override したい時の方針は派生側で決める (= 例: `<file>.local.md` で別名運用 / base への PR で改善提案 / 手元の `.synced-paths.txt` に `!path  # 理由` を書いて外す)

## 必須 rule (= 派生で消さない)

agent-template が出荷する rule は以下のみ。 これ未満では機構が動かない。

- `rules/base.md` — 全エージェント共通の決まり (起動と締め・git・品質・書き方・操作者の判断が要る物・決まりの増やし方と退役)。 `src/load.txt` の `shared` の行が名指すので、 起動のたびに `rules/always.md` より先に 1 回読む
- `rules/always.md` — このエージェントだけの決まりと、 `rules/base.md` と違う所。 出荷時は空
- `.claude/skills/_template.md` — 新 skill の雛形
- `.claude/skills/automation-machinery/SKILL.md` — `.tooling/*` 運用真値
- `.claude/skills/rule-registry/SKILL.md` — 検査が突き合わせる台帳と発火記録の書式

全エージェント共通の skill も出荷する: `sub-agent` / `explainer-pages` / `public-repo` / `review-rules` / `base-sync` / `session-end` / `implementation-plan` / `external-implementation` / `code-writing` / `child-tab` / `branch-merge` / `browser-use` / `office-edit`。 上と同じく sync で降りるので、 どのエージェントも全部を、 後から足された物も何も列挙せずに受け取る。 エージェントの file は path でなく役割 (= `CLAUDE.md` の開始時の手順が並べる常時 load の file) で名指すので、 file の名前が違うエージェントにも合う。 別の版が要る派生は別名で持つか、 手元の `.synced-paths.txt` に `!path  # 理由` を書いて外す。

派生固有の rule (= git 運用 / 禁止事項 / sub-agent 起動規律 / その他) は派生の `rules/always.md` / `.claude/skills/<name>/SKILL.md` に自由に追加。 この実コンテンツは sync 対象外で、 降りるのは全エージェント共通の `rules/base.md` だけ。 まだ受け取らない派生は `!rules/base.md  # 理由` で外し、 その時は起動も黙って飛ばす。

## 機構の中核

### `docs-check.sh`

セッション終了時に走らせ、 FAIL は同 session 内 fix 必須。 検査軸 (= 真値は script 自身の step 表示):

1. frontmatter
2. capacity (= file 自己宣言。 skill の本文は数えず、 一覧だけを数える)
3. 索引整合 (= `_README.md` ↔ 同フォルダ .md)
4. dead link
5. placeholder 残し (= 雛形 cp 後の埋め忘れ)
6. 動的検索パターン残骸
7. 段の folder 整合
8. synced-paths 整合 (= 派生のみ、 base と diff 検出)
9. journal 整合 (= file 名 ↔ frontmatter ↔ 日付フォルダ ↔ 階層)
10. 階層インターフェース (= 各段が必須 file と必須 dir を持つか)
11. ルール台帳 (= 発火を記録する先として、 全 rule section に entry があるか)
12. ルールの参照先 (= rule が指す path が実在するか)
13. 発火記録の網羅 (= 効いた / 違反した rule を 1 件も書かなかった session)
14. vision の形 (= 状態の節が在るか、 足し算で増えていないか)
15. ルールの主文が肯定形か (= やることで書く)

### `detect-duplicates.py`

H2/H3 section 単位で全 rule の LCS 比較、 真値分散の集約候補を出力。 reference 判定済 (= 意図的な共通参照) のペアは `.tooling/startup/duplicates-allowlist.txt` に登録して恒久 suppress (= 毎 session の再判定を消す)。

### `detect-stale-rules.sh`

7 日無更新 = 形骸化候補。 frontmatter `stable: true` + `_README.md` は機械除外、 真の dead 候補のみ報告。

### 自己拡張ループ

弱点パターンを 2 回観測したら即 detector 化:

1. 機械検出可能性を評価 (grep / awk / python)
2. 可能なら `docs-check.sh` に step 追加 / `detect-*` の精度向上
3. 機械化できないなら、 守られなかった決まりの文を書き直す。 足すのは操作者の答えの後

「detector 追加」 のハードルを意識的に下げる = 機械出力に反応するだけで品質維持。

## 匿名性 (= OSS 公開向け)

base 側は具体的なエージェント名・運用者個人情報ゼロで出荷。 スキャンの実体はマシン常駐の guard-dispatcher (= 別リポ) が持ち、 commit / push 境界で全リポ強制される (= word list はマシン config `~/.config/anon-words/` に置き、 リポには commit しない)。

本 template が配る hook は、協力的なエージェントのための手すりであり、セキュリティの境界ではない。guard や hook の呼ぶ道具が無い時に、操作を通す物がある。

## ライセンス

[Apache License 2.0](./LICENSE)

## 関連

- [Synforger](https://github.com/synforger) — 本 template の出元 organization
- Claude Code (Anthropic) — このエージェント雛形が想定する harness
