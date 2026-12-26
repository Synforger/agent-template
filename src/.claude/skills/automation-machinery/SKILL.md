---
title: 自動化機構運用
description: 自動化 script の発火経路 / 出力 / 反応規律 (機構改修時の参照)
updated: "2026-12-21"
stable: true
when_to_use: 自動化機構 (`.tooling/*`) を改修する直前 / settings.json の hook 配列を編集する直前
owner: normal
---

# 自動化機構運用

出荷する自動化は全部 LLM 不使用で、`git log` + `regex` + `grep` で機械抽出する。token の自動消費はゼロである。

## 機構と発火

下の表は base が出荷する script。**派生で script を足したらこの表に 1 行足す**。`.tooling/_README.md` は表を持たず、本 file を真値として指すだけである。

| script | 発火 | 出力 |
|---|---|---|
| `.tooling/startup/startup-status.sh` | 起動時にタブが background で打つ | stdout 1 ブロック。冒頭は `PC: <label>` 行である |
| `.tooling/startup/tier_load.py` | SessionStart の hook (`--part 1`〜`10`) + 手打ち | 起動で読む物の全文を `[tier-load k/N]` の本に割って出す。何を読むかは根と段の `load.txt`、形の真値は script の頭書き |
| `.claude/skills/explainer-pages/scripts/install_toc.py --tier-only` | startup-status から (`step_page_list`) | 起動した階層の `pages/_toc.json` (横の目次の一覧。git に載せない生成物) を黙って書き直す。失敗した時だけ `page_list: FAILED` の 1 行 |
| `.tooling/startup/tree_checks.py` | startup-status から (`step_tree_checks`) | 重複・容量・docs-check の赤の行だけ。緑なら何も出さず、緑だった検査は作業の木が同じ間は流し直さない。test は `tests/test-tree-checks.sh` である |
| `.tooling/startup/plans_stale.py` | startup-status から (`step_plans_stale`) | `plans_stale: <数> (…名前)`。起動した階層の生きている plan のうち 14 日変わっていない物。test は `tests/test-plans-stale.sh` である |
| `.tooling/startup/journal_index.py` | 起動の手順 (階層ごと) | 全文で読む journal・ほかのタブの一覧・直近の「決まった設計と決めた事」の束。形の真値は script の頭書き |
| `.tooling/startup/check-launch-pins.py` | startup-status から (`step_launch_pins`) | `model_pin: ok` / `PINNED <場所>` / `UNPINNED`、`effort_pin: ok` / `OVERRIDDEN <場所>` / `UNPINNED`。起動の経路が model の版を名指ししていないか、launcher の `--effort` が環境変数に上書きされていないかを測る。起動 launcher を持つ派生でだけ測り、無ければ `skipped` である |
| `.tooling/startup/check_claude_version.py` | resident-checks から (`step_claude_version`) | `claude_code: ok (<版> = latest)` / `BEHIND (installed <版>, latest <版>)` / `UNKNOWN (<理由>)`。自動の更新を止めている間も、新しい Claude Code が出た事を持ち主の起動に出し、変更の記録を読んで上げる手順へ渡す |
| `.tooling/startup/action_policy.py` (+ 本文 `action-policy.txt`) | startup-status から (最後の段) | `action policy:` と、ok でない行に当たる反応の決まりだけ。当たる物が無ければ `nothing to act on` の 1 行である。test は `tests/test-action-policy.sh` である |
| guard deploy (startup-status 内蔵) | 起動時 startup-status | `guard_deploy: ok` / `STALE` / `UNKNOWN`。動いている番人の clone が origin/develop と揃っているかを見る。番人の直しは merge しただけでは効かない |
| `.tooling/distribute/guard-update.sh` | 手動。`guard_deploy STALE` が出た時に流す | repo の pull・番人の clone を develop に揃えて導入し直す・設定の配布。配る script を持つ派生だけが持つ |
| `.tooling/startup/check-deployed-clones.sh` | startup-status から (`step_clone_deploys`) | `clone_deploy(<名前>): ok` / `BEHIND <n>` / `UNKNOWN`。この機械が手元の clone から配備している repo が、追う branch の origin より遅れていないかを見る。器の自動の更新が CI 待ちで止めていて HEAD が配備済みの commit なら `ok (held at …, CI pending on …)` と出し (判定は `deployed_clone_hold.py`。30 分より古い記録は held と言わず、`(held: ci-pending (stale))` を足す)、止めがほかの理由か HEAD が違う時は BEHIND の行の末尾に `(held: <理由>)` を足す。自動の更新が今その clone を進めている最中 (lock が持たれ、記録の applied が HEAD の祖先) は `ok (the update is moving …)`、HEAD が配備済みで遅れた commit が全部その最後の回の後の物なら `ok (HEAD is what the update applied; …)` と出す。見るのは派生が `.tooling/startup/deployed-clones.txt` に宣言した clone だけで、file が無ければ何も出さない。雛形は `deployed-clones.example.txt`、test は `tests/test-deployed-clones.sh` である |
| `.tooling/startup/pc-labels.txt` | startup-status から | PC 識別。雛形は `pc-labels.example.txt` である |
| `.tooling/startup/detect-stale-rules.sh` | startup-status から | 7 日無更新 rule 一覧。`stable: true` と `_README.md` は除外する |
| `.tooling/startup/detect-duplicates.py` | tree_checks (`--summary`) + 手動 | `dup_pairs=<数>`。引数なしで流すと全部の組を `.tooling/_output/duplicates.md` に書く |
| `.tooling/session-end/close-checks.sh` | 終了時 Step 2。引数に当 session の `<段>/journal` と番号を取る | 段ごとに 1 行。段は順に artifact-index・tab-health・operator-words・log-words・complaint-destinations・touched-tasks・precheck (`--boundary` の時)。最後の行が `close-checks: OK` / `RED (…)` |
| `.tooling/session-end/extract-operator-words.py` | 終了時 Step 1 + close-checks | 操作者の発話を `session-NN-operator-words.jsonl` に足し、番号つきの一覧を出す |
| `.tooling/session-end/check_complaint_destinations.py` | close-checks (`complaint-destinations`) | 段の `log.md` のこの session の 1 件の `### 言われた事` のうち、発話の原文に苦言の語 (`complaint-words.txt`) を含む行の行き先が、`意見 <帳面>#<番号>` も `直した <file:行 か commit>` も持たない所を 1 行ずつ出して exit 1 (言語 model は呼ばない)。語の一覧が無ければ見ずに exit 0。test は `tests/test-complaint-destinations.sh` である |
| `.tooling/session-end/check_log_words.py` | close-checks (`log-words`) | 段の `log.md` のこの session の 1 件の `### 言われた事` の番号が発話の全部と重ならない所を 1 行ずつ出して exit 1 (言語 model は呼ばない)。test は `tests/test-log-words.sh` である |
| `.tooling/session-end/extract-touched-tasks.py` | 終了時 Step 1 + close-checks (`touched-tasks`) | この session で触った Deck の行を会話の記録から一覧にし、書いた行に `tabs deck log` の経緯が無ければ exit 1。test は `tests/test-touched-tasks.sh` である |
| `.tooling/session-end/extract-artifact-index.sh` | close-checks (`artifact-index`) | `journal/<date>/session-NN-auto-index.jsonl`。commit subject は 100 字で切る。引数の階層へ書けない session では、書かずに exit 1 する |
| `.tooling/commit/check-conflict-markers.sh` | git pre-commit hook (`--staged`) + 型の CI (`--tree`) | 衝突の印の在る file と行を名指して exit 1。.md に限らない。test は `tests/test-conflict-markers.sh` である |
| `.tooling/commit/precommit-conflict-check.sh` | git pre-commit hook | stderr で重複警告を出す。blocking はしない |
| `.tooling/docs-check/docs-check.sh` | tree_checks + 手動 + 型の取り込みの後 | PASS / WARN / FAIL。FAIL ≥ 1 は同 session で fix する |
| `.tooling/docs-check/docs-scan.py` | docs-check step 1-5 | `step \| level \| message` の TSV。文言は docs-check.sh と 1 対 1 で対応する |
| `.tooling/docs-check/journal-integrity.py` | docs-check step 9 | 違反 1 行ずつ。単一パスで数百 file を捌く |
| `.tooling/docs-check/check-rule-references.py` | docs-check step 12 | 実在しない参照 1 行ずつ。常時 load / skill に加えて `_README.md` と `vision.md` も見る。階層が `## repo` で宣言した repo は、実在する入口 dir で始まる綴りだけ測る。裸の file 名 / placeholder / `external-paths: true` の file は対象外である |
| `.tooling/docs-check/check-rule-hits.py` | docs-check step 13 | 記録を書き漏らした session 1 行ずつ。その階層が記録を始めた日から、締めが発話の行き先を書き始めた日の前までが対象である |
| `.tooling/docs-check/check-vision-shape.py` | docs-check step 14 | 必須節の欠落と段落数超過 1 行ずつ。上限の根拠は script の docstring が持つ |
| `.tooling/docs-check/check-bare-files.py` | docs-check step 19 | `plans/`・`research/` の直下の `*.md` が 8 本を超えた folder 1 行ずつ。上限は script の `BARE_FILES_MAX`、数え方は docstring が持つ |
| `.tooling/docs-check/check-unit-body.py` | docs-check step 20 | `plans/` の下の作業単位の表のうち `体`・`終わり`・`待つ` の欄の無い表 (見出しの行の file:line) と、`終わり` の値が違う行・`待つ` の項目に `(中身: 理由)` の無い行・`要る` の単位が `後から載る` の単位を待つ行 (その行の file:line)。欄の値の真値は `.claude/skills/implementation-plan/SKILL.md`、見出しの読み方は docstring が持つ |
| `.tooling/rules/build-rule-registry.py` | 手動 + docs-check step 11 (`--check`) | **階層ごと**の `<tier>/rules/registry.jsonl`。ID 台帳で、ID は階層内で一意かつ不変である。中身が変わる台帳だけ書き、書けない階層は書かずに exit 1 する。書式と使い方は `.claude/skills/rule-registry/SKILL.md` が持つ |
| `.tooling/rules/rule-hits-summary.py` | startup-status + 手動 | 発火実績 1 行 summary。全階層の台帳と `*-rule-hits.jsonl` を読む。`--detail` は内訳、`--drift` は出自、`--unresolved` は寄らなかった記録、`--find` は ID 検索である。容量超過時の候補出しもこの集計を借りる。test は `tests/test-rule-hits-summary.sh` である |
| `.tooling/startup/check-static-capacity.sh` | tree_checks + commit の hook + close-push | `static_capacity: OK` / 超過した階層と削減候補。階層ごとの常時 load と skill の一覧を数える。上限の真値は script 冒頭にあり、超過は exit 1 である |
| `.tooling/lib/guard-may-write.py` | 引数や走査で決まる階層へ書く script が、書く前に呼ぶ。extract-artifact-index と build-rule-registry が当たる | exit 0 = 書いてよい。番人が無い機械 / session の外 / 訊く口の無い古い番人もここに入る。exit 1 = 入口の番人が拒んだ。番人の 1 行を stderr に出す。判定は番人が持ち、ここは訊くだけである |
| `.tooling/lib/skill-listing.py` | check-static-capacity (階層ごと) + tier_load (`--list`、gitignored の階層) | 1 行 1 file の一覧バイト数 (`description` + `when_to_use`)。`--list` はその階層の一覧で、ハーネスが gitignored な folder を探さない分の代わりになる |
| `.tooling/docs-check/check-positive-form.py` | docs-check step 15 | 否定形の主文 1 行ずつ。書式の真値は `.claude/skills/rule-registry/SKILL.md § 表現形式` が持つ |
| `.tooling/docs-check/check-declarations.py` | docs-check step 16 + 手動 (物・道具・テストを足す時) | 置き場の宣言 `.tooling/layout.txt` に無い file と folder、約束の表 `.tooling/contracts.txt` に載っていない道具とテスト、実物の無い行を 1 行ずつ。件が在れば exit 1 |
| `.tooling/docs-check/check-equals-asides.py` | docs-check step 17 + 手動 (file を引数で渡すと、その file だけ) | `(= …)` の言い足しが残る file 1 行ずつ。code block と `code` の中は数えない。書式の真値は `.claude/skills/rule-registry/SKILL.md § 表現形式` が持つ |
| `.tooling/docs-check/check-rewrite-keeps.py` | 手動 (文を書き直した時。`--ref <前の版>`) | 書き直した file と前の版で、`code`・「引用」・日付・URL・[発言者] の増減を 1 行ずつ出し、差が在れば exit 1。見出しは段と並びが同じなら文だけ直してよい |
| `.tooling/lib/md_fences.py` | `check-positive-form.py`・`check-equals-asides.py`・`build-rule-registry.py` が import する | 行ごとに code block の中かを返す。block は開いた印と同じ字で同じ本数以上の印だけの行で閉じる |
| `.tooling/startup/capacity-candidates.py` | check-static-capacity の超過時 | バイト数降順の削減候補 + 発火実績。「少し削って測り直す」の往復を作らないための出力である |
| `.tooling/hooks/skill_gate.py` (+ `skill_triggers.py`・`skill_reads.py`・表 `skill-triggers.toml`) | PreToolUse (全部の道具)・UserPromptSubmit・SessionStart hook | 表の操作に当たり、会話の記録にその skill を呼んだ跡か Read で読んだ跡が無ければ、道具は止めずに通して全部まとめて名指す。読んだ後に書き換わった skill は、読んだ版からの差分を見せる。表の操作は、道具・path・命令・作業の folder・発話・起動の環境である。サブエージェントは自分の記録を見る。skill ごとに 1 session に 1 回で、最後に読んだ後に SKILL.md が書き換わっていれば (自分の Edit・Write は除く) 次の当たりで差分を見せ、差分が取れない時と長い時だけ読み直しを名指す。読めない時は通す。test は `tests/test-skill-gate.sh` である |
| `.tooling/hooks/answer_only_mark.py` + `answer_only_gate.py` (+ `lib/answer_only.py`・`answer_only_store.py`) | `templates/claude-parent.json` の UserPromptSubmit (印を置く・外す)・Stop (印を外す)・PreToolUse (全部の道具。止める) hook | 操作者が打った文に疑問形の記号 (`？`・`?`。URL の中は除く) か「何もせず・何もしないで・保留・待って (待ってます・待ってる・待ってから の類は除く)・声をかけるまで待」か、答えを先にと順を指す語 (まず答え・まずは答え・先に答え・答えてまず・答えを先に の類) が在る発話に印を置く。「答えて・どう思う・確認して」の語だけでは置かない。印の間は書く手 (Edit・Write・書く Bash・票の書き足し) を、当たった記号と語を出す 1 行で止める。読む手と、別のタブに訊く `tabs send` は通る。turn の終わり (Stop) と次の操作者の発話が印を外し、別のタブの連絡と封筒は発話に数えない。外す時は `templates/claude-parent.json` の 3 行を消す。test は `tests/test-answer-only-gate.sh` である |
| `.tooling/hooks/close_announce_gate.py` (+ `lib/close_announce.py`・`lib/stranded_question.py`) | `templates/claude-parent.json` の Stop hook | 今の turn (最後の操作者の発話か client が送った発話の後) の最後の assistant の文が、自分の締めを今より後に予告する形 (締めます・次で締めて引き継ぎます・締めに入ります・締める) で、同じ turn に締めに入った跡 (skill `session-end` の呼び出し・その SKILL.md の Read・`tabs rollover` か `.tooling/session-end/` の script を打つ Bash・journal か `log.md` への書き込み) が 1 つも在らず、`stop_hook_active` が偽で、`AGENT_CHILD` が 1 でない時に、`{"decision": "block"}` で止め、skill `session-end` を呼んで Step 0 から入るか、予告の文を書き直すかを返す。通る物は、条件の形 (たら・れば・時は)・疑問・過去と済・否定・ほかのタブが主語の文・「」と code の中の引用。迷う物は通す側に倒す。記録は末尾から読み、今の turn の頭で止める。もう 1 つ、操作者の発話で始まらず途中で操作者が打ってもいない turn が操作者への問いで終わり、このタブが出した操作者待ちの Deck の行が無い時に、`tabs deck ask` で出すと 1 回だけ返す (Deck は他の条件が全部そろった時だけ読み、読めなければ通す)。外す時は `templates/claude-parent.json` の 1 行を消す。test は `tests/test-close-announce-gate.sh` である |
| `.tooling/startup/children_done.py` | 起動の `step_children_done` と締めの `step_children` (完了の子が在る時だけ) | 完了を報告してから 1 時間を超えて残る子を `children_done: <id> reported done <時間> ago, still open: <題>` で名指す。締めはその行で赤、起動は名指すだけ。時刻は子のメモの最終更新で、読めなければ UNKNOWN (赤にしない)。test は `tests/test-startup-entries.sh` である |
| `.tooling/hooks/process_name_gate.py` (+ `lib/process_name.py`) | `templates/claude-parent.json` の PreToolUse (Bash) hook | `pkill`・`killall` の命令と、出力が `kill` に流れる `pgrep` の形 (`kill $(pgrep …)`・`pgrep … \| xargs kill` の類) を打つ前に止め、止めた形・名前で当てるとほかのタブの実行にも当たる事・代わりの止め方 (起こす時に pid を file へ書く・port から pid を引く・道具の止める口) を 4 行で返す。読むだけの `pgrep`・pid の数や file や port から引いた pid の `kill`・引用符の中の語は通る。外す時は `templates/claude-parent.json` の 1 行を消す。test は `tests/test-process-name-gate.sh` である |
| `.tooling/hooks/budget_gate.py` (+ `lib/budget_gate.py`) | `templates/claude-parent.json` の PreToolUse (Bash) hook | `tabs new` の命令の段がある時だけ動く。立てる子が走る口座の台帳 (`work/ledgers/<口座>.toml`) のどれかの計画の公式の 7 日枠の % (`plan_run.py budget` の `plan_budget` と同じ関数) が `cap_pct` に届いた間、本文の file か命令の文字列に `頼み主: 操作者` の行が無い `tabs new` を打つ前に止め、線の値 (`<計画>(<口座>) 公式 N% / 上限 M%`)・改善の作業なら立てずに止まる事・操作者の頼みなら本文へ `頼み主: 操作者` を書いて立て直す事を 3 行で返す。口座は client の `tabs child-account` の答えで (`tabs new` に `--account` が在れば同じ値を付けて聞く。どの口座も線の下なら聞かない)、終了コード 0 で名前 1 行の答えでなければ (時間切れと命令が無い時も) 全部の口座の台帳を見る。`plan_run.py unit start` は打ったタブの口座 (`CLAUDE_CONFIG_DIR` と設定の `[account_roots]` から引き、引けなければ全部) の台帳で同じ判定をし、線を超えた間は記録を書かずに終了コード 1 を返す (操作者の頼みを始める旗は無い)。線の下・印が在る・台帳が無いか読めない・値が読めない・ほかの `tabs` の命令は何も出さずに通す。試験は台帳の folder を環境変数 `BUDGET_GATE_LEDGERS`、`tabs` の命令を `BUDGET_GATE_TABS`、7 日枠の行を `AGENT_PLATFORM_ROOT` で差し替える。外す時は `templates/claude-parent.json` の 1 行を消す。test は `tests/test-budget-gate.sh` である |
| `.tooling/hooks/deployed_clone_gate.py` (+ `lib/deployed_clone.py`・`lib/deployed_clone_store.py`) | `templates/claude-parent.json` の PreToolUse (Bash) hook | 作業の folder が配備の clone (`.tooling/startup/deployed-clones.txt` の 2 列目) の根か下になる git の呼びのうち、副命令が許す一覧 (読む物・`fetch`・`worktree add` など本線の checkout を変えない物) に無い物 (`pull`・`merge`・`checkout`・`reset`・`commit` ほか) を打つ前に止め、止めた形と clone・本番が動く code を手で動かすと build と再起動の無いまま変わる事・代わりの手 (`<clone>.worktrees/` の worktree・`platform update`) を 4 行で返す。作業の folder は payload の `cwd`・先行する `cd`・`git -C` で決め、`--git-dir`・`--work-tree` が clone を指す物も止める。`<clone>.worktrees/` の兄弟・一覧が無い・解けない変数の path は通る。器の自動の更新は launchd から動き hook を通らないので見分けは要らない。試験は一覧を環境変数 `DEPLOYED_CLONES_FILE` で差し替える。外す時は `templates/claude-parent.json` の 1 行を消す。test は `tests/test-deployed-clone-gate.sh` である |
| `.tooling/hooks/tool_time_line.py` (+ `lib/tool_time.py`・`lib/parent_hands.py`・`lib/turn_hands_store.py`) | `templates/claude-parent.json` の PostToolUse と PostToolUseFailure の hook | 所要が 1 秒以上の呼び出しにだけ `[time] <道具> <秒>s` の 1 行を呼んだ本人の文脈に返す。頭のタブ (子でないタブ) では、同じ turn (`prompt_id`) の読む・探す・試験の呼びが `HAND_LIMIT` (12) に届いた最初の 1 回だけ `[hands] 12 (読む 10・試験 2)` を返す。止めない。会話の最初の turn (起動) では出さない。線の根拠は `lib/tool_time.py` と `lib/parent_hands.py` の頭書きである。外す時は `templates/claude-parent.json` の 2 行を消す。test は `tests/test-tool-time-line.sh` と `tests/test-parent-hands.sh` である |
| `.tooling/startup/question_marks.py` (+ `lib/question_counts.py`) | startup-status から (`step_question_marks`) | 週が明けた最初の起動に 1 回だけ `question_marks: <週> <発話数> utterances: ? <%> / ?? <%> / starts with ? <%>; before: <前の週>`。起動した階層とその下の journal の操作者の発話から数え、線は引かない。test は `tests/test-question-marks.sh` である |
| `.tooling/startup/parent_hands_line.py` (+ `lib/parent_hands.py`・`lib/parent_hands_store.py`) | startup-status から (`step_parent_hands`) | `parent_hands: <階層> 7d head read/search/test <n> of <m> calls (<p>%; …) / child units <k> / turns at 12+ <u> (<c> calls)`。起動した階層の頭のタブ (子でないタブ) の直近 7 日の会話の記録から、自分で打った読む・探す・試験の割合と、`tabs new` で立てた子の数と、起動の外で 12 に届いた turn を数える。行は名指す階層のタブにだけ出る。test は `tests/test-parent-hands.sh` である |
| git hook guard (startup-status 内蔵) | 起動時 startup-status | `armed` / `DISARMED` / repo 名一覧。git は hooksPath を 1 つしか見ず、local 上書き 1 個で scan が丸ごと死ぬ |

派生で足す例は、禁止語 detector (`detect-company-terms.sh`) / 起動 launcher / 終了時の事前検証 / 発火記録の集計である。置けば startup-status が拾い、無ければ skip する。台帳と記録は base が出荷し、どう集計するかは派生の持ち物である。

## 反応規律

| timing | 反応すべき出力 | 行動 |
|---|---|---|
| 起動時 | `docs-check FAIL ≥ 1` | 同 session fix |
| 起動時 | `dup_pairs ≥ 1` | 中身確認。真値分散なら集約、reference なら残置する |
| 起動時 | `static_capacity` の超過 | 規則を削ってから仕事に戻る |
| 起動時 | `plans_stale ≥ 1` | 終わった plan は `_archive/` へ、生きている plan は今の形へ直す |
| 起動時 | `stale_rules ≥ 1` | 真の dead rule のみ退役 commit。自走する |
| 起動時 | `PC: unknown` (pc-labels.txt 未登録) | `<LocalHostName> <label>` を追記、即報告 |
| 起動時 | `clone_deploy BEHIND` | ブリーフィングで伝え、その repo の配備の手順を踏む。手順は派生が持つ |
| 終了時 Step 2 | `close-checks: RED` | 直して同じ命令を打ち直す |

起動の反応の本文の真値は `action-policy.txt` で、ok でない行の分だけが出る。失敗は revert。hook install = `setup-hooks.sh`。

### detector を書く時の実装規律

- **opt-out / suppress marker は「対象行の上」も見る**: 理由を書く長さのコメントは行末に収まらないので上に書かれる。同一行だけ見る実装は、既に打たれている marker を黙って無効化する
  - Why: path を見る gate が同一行限定で、数か月前から打たれていた marker が効かず fresh clone で常時赤だった実例がある。marker を同一行に押し込む対症より判定側を広げるのが正
- **検出は環境に依らず同じ色を出す形で作る**: build 生成物 / 実行時生成物への参照は「未 build なら赤」になる。opt-out を用意するだけでなく**既存の全該当箇所に打ってから** landed させる
- **allow-list は構造で書く**: exact 一致の行は次の 1 件で破れる。例えば雛形とその複製のような「構造上かならず一致する組」は、判定側で外す
- **baseline 方式の出力に「どこに残っているか」を含める**: 件数だけ出すと、1 箇所直しても数が減らない時に担当が判断できない。例えば basename 単位 dedup が当たる

### ドリフトの守り手を選ぶ

- **「完治」の定義 = 全 claim に守り手が割り当たり、無所属の文が無い状態**。守り手の優先順 = 生成 (手書き廃止) > 契約テスト (挙動主張はテスト名を pin) > 真値一冊化 > anchor 検査
  - Why: 検査 tool を強くする方向より、主張を強い守り手へ押し込む方向が効く
- **同じ事実を 2 箇所に書くのは運用上あり**。条件 = **宣言結線** (pair / mirror 化)。敵は複製そのものでなく**未宣言の複製**で、誰にも結線されず別々に育って割れる
- **恒常 WARN は 0 が定常**。掃除は「除外で黙らせる」でなく対象別に正しい形 (機械修正 / 参照修正 / 構造 skip) を選ぶ
- 操作者の「表示が違う」報告は、成果物より先に配信経路 (キャッシュ / 常駐 service) の故障を疑う

## 新 script 追加手順

1. **置き場所** = `.tooling/<役割の folder>/<name>.{sh,py}`。folder の意味の真値は `.tooling/_README.md § folder` が持つ。複数の役割から呼ばれる部品だけ `lib/` に置く。LLM 不使用 / token 自動消費ゼロを死守
2. **発火経路** = 起動時 `startup-status.sh` 集約 (軽量 1 行 summary のみ) / 終了時の `close-checks.sh` (この session の物だけを見る段) / git pre-commit の 3 択。PreToolUse 系は「発火時 = 判断後で手遅れ」で非推奨である
3. **失敗は fail-open**: `exit 0` で main 処理を止めない、stderr に 1 行ログのみ
4. **重い script は最後に `elapsed: N.Ns` を出す**。対象は test / build / gate / CI と、それを束ねる入口である
   - Why: 遅くなったことに気づけるのは数字が出ている時だけ。出ていないと「そういうもの」として受け入れてしまう
   - 閾値で止めない。仕方ないのか壊れているのかは、数字を見てから**中身を読んで**決める。1 回の測定で決めつけない。初回はキャッシュが冷たく数倍出るためである
5. **出力先**: 1 行 summary → stdout / session 毎の生成物 → `.tooling/_output/<name>.md` (gitignore 済) / 履歴 → `journal/<date>/session-NN-<name>.jsonl`
6. **本 file の § 機構と発火 の表に追記**する。`.tooling/_README.md` は表を持たず、本 file を真値として指すだけである。出力に反応が要るなら § 反応規律 の表にも 1 行足し、起動時 / 終了時 / commit 時のどこで反応するかを書く
7. **`setup-hooks.sh` 更新**。新 hook を install すべき手順を idempotent に追加する
8. **docs-check FAIL 0 維持確認**

決まりを機構へ移す時の流れは `rules/base.md § meta` が持ち、本 file は具体実装に集中する。型との同期の経路は `.claude/skills/base-sync/SKILL.md` が真値で、`sync-from-base.sh` / `promote-to-base.sh` / `.synced-paths.txt` の書き方を持つ。
