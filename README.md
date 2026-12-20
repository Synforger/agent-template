# agent-template

> 🇯🇵 日本語版: [README.ja.md](README.ja.md)

> A **scaffold for long-lived agents** running on Claude Code / the Anthropic SDK. Machinery, structural templates, and a revision culture live in one base; each derived agent is spun up with `init-new-agent.sh` and shares improvements through two-way sync.

## Design ideas

- **An agent is persona + its own projects + machinery.** The machinery is factored into this base; persona and projects stay in the derived repo — so machinery improvements are shared by every agent.
- **A continuous self-reinforcement loop.** Machinery quality is swept mechanically (`docs-check.sh` / `detect-duplicates.py` / `detect-stale-rules.sh`); the agent only reacts to the output, spending no context on re-derivation.
- **Built to be published.** Personal and workplace identifiers are blocked mechanically at the commit / push boundary by the machine-resident guard-dispatcher (a separate repo).
- **One truth per folder, one boot procedure per tier.** How a folder is used is written once, at the top of the tree; the root and every tier below it are all entered by reading the *same five files in the same order*, and that list lives in `CLAUDE.md` alone — a tier's own `_README.md` only names what is extra there.
- **Rules are written as instructions, and kept short enough to be followed.** Always-loaded files stay under 200 lines; what does not fit is pushed down to Claude Code skills (`.claude/skills/`, loaded only when their scene comes up), chosen by which sections actually fire rather than by which are longest.
- **Minimal constraints on derivations.** The base owns only the machinery, the required rule file, and the structural templates; everything else is the derivation's free territory.

## Repository layout

```
agent-template/
├── LICENSE                            # Apache 2.0
├── README.md / README.ja.md           # this file + Japanese version
├── .gitignore                         # the template repo's own gitignore
├── CONTRIBUTING.md                    # how a change is proposed and verified
├── Taskfile.yml                       # this repository's tasks (`task ci` is the full gate suite)
├── .githooks/
│   ├── pre-commit                     # branch guard, secret scan, template drift check
│   └── pre-commit.repo                # this repository's own commit steps: docs check, conflict markers, shipped capacity
├── .github/                           # the pull request workflow, its setup action, issue and pull request forms
├── docs/internals/verification.md     # what is particular to checking this repository
├── .tooling/                          # what operates this repository
│   ├── Taskfile.yml                   # the common tasks, included by the root Taskfile.yml
│   ├── init-new-agent.sh              # spin up a derivation
│   ├── distribute/sync-from-base.sh   # base → derivation (pull down)
│   ├── distribute/promote-to-base.sh  # derivation → base (promote up)
│   ├── distribute/agent-pre-commit    # the commit hook a new agent gets (anon scanning is delegated to guard-dispatcher)
│   ├── local-ci/synced-paths-check.sh # .synced-paths.txt vs the shipped payload
│   ├── local-ci/test-sync-from-base.sh # sync-from-base.sh against a fake base and derivation
│   ├── local-ci/test-promote-to-base.sh # promote-to-base.sh against a fake base and derivation
│   ├── repo/                          # this repository's declarations and values: contract table, docs-check exceptions, versions
│   ├── runners/run_scripts.py         # runs the test scripts under a time limit each, naming the slowest 10
│   └── template/                      # takes the files shared with Synforger/personal-template and refuses hand edits of them
├── .synced-paths.txt                  # the paths shipped down to derivations
└── src/                               # ★ what a derived agent receives
    ├── CLAUDE.template.md             # becomes the derivation's CLAUDE.md (persona)
    ├── .githooks/pre-commit           # the commit hook a derivation shares; its own steps go in .githooks/pre-commit.repo
    ├── .gitignore.template            # expands to the derivation's .gitignore
    ├── .tooling/                      # machinery scripts (the truth that runs in derivations), one folder per role
    │   ├── startup/                   # startup checks: steps.sh and its 3 entries (startup-status.sh for the start hook, resident-checks.sh for the platform update, close-checks.sh for the closing tab)
    │   ├── session-end/               # the scripts the session-end steps call
    │   ├── docs-check/                # docs-check.sh (multi-axis docs verification) and the body of each step
    │   ├── rules/                     # build-rule-registry.py: per-tier rule ID ledger; rule-hits-summary.py: what fired, what was broken, read from the session records
    │   ├── hooks/                     # skill_gate.py: a skill is asked for the first time a session does what it is for, and again after its SKILL.md changes (table: skill-triggers.toml)
    │   ├── commit/                    # what the git hooks call, and setup-hooks.sh that installs them
    │   ├── distribute/                # sync with the base (init puts the two sync scripts here) and the guard update
    │   ├── lib/                       # parts called from more than one role
    │   └── _README.md                 # what each folder holds
    ├── rules/
    │   ├── base.md                    # ★ required: the rules every agent shares, synced and read before always.md
    │   └── always.md                  # ★ required: the rules of this agent alone
    ├── .claude/skills/                # rules that apply only in one scene (the harness lists them)
    │   ├── _README.md                 # how the skills folder is run
    │   ├── _template.md               # scaffold for a new skill
    │   ├── automation-machinery/SKILL.md
    │   ├── base-sync/SKILL.md         # syncing with the template, and standing the agent up on a new machine
    │   ├── code-writing/SKILL.md      # how a code file is written
    │   ├── explainer-pages/SKILL.md   # requests, documents for the operator, explainer pages
    │   ├── external-implementation/SKILL.md
    │   ├── implementation-plan/SKILL.md
    │   ├── public-repo/SKILL.md       # docs and checks for public repositories
    │   ├── review-rules/SKILL.md
    │   ├── rule-registry/SKILL.md
    │   ├── session-end/SKILL.md
    │   └── sub-agent/SKILL.md         # how to use sub-agents and child tabs
    ├── tiers/_template-tier/          # scaffold of a tier (tiers nest under `tiers/` to any depth)
    ├── journal/                       # session log structure (append only)
    ├── pages/                         # explainer pages and tab memos for the operator (index.html + a tab folder scaffold; memo.md is gitignored)
    ├── plans/                         # what to do and how (tasks live as headings inside a plan)
    ├── research/                      # what has been looked up
    ├── profile/                       # user profile structure
    │   └── profile.template.md
    └── vision.template.md             # where the agent currently stands (state only)
```

Everything under `src/` is the derived agent's content; everything at the root operates the template itself. `init-new-agent.sh` copies the files git tracks under `src/` into the derivation root (untracked leftovers in the base checkout stay behind), expands every `*.template` into a real file, fills the date placeholders in the expanded ones, and builds the rule ledger so the shipped checks have something to verify against. It deliberately leaves `core.hooksPath` unset: git honours exactly one hooks path, so setting it per-repo would switch off the machine-wide guard (which already delegates to the repo's `.githooks/`).

## Spinning up a derivation

```bash
git clone git@github.com:synforger/agent-template.git
cd agent-template
./.tooling/init-new-agent.sh ~/path/to/<new-agent>
```

Then, inside the derivation:

1. Edit `CLAUDE.md` (persona / user relationship / agent constellation)
2. Edit `profile/profile.md` (your primary user's core + judgement axes, kept in one file)
3. Add your private vocabulary to the machine-side guard-dispatcher word list (`~/.config/anon-words/`)
4. Write the rules of this agent alone in `rules/always.md` (names to keep out, accounts, where it differs from `rules/base.md`)
5. `git remote add origin <your-repo>` and push

## Two-way sync

### Base → derivation (pull down)

When a derivation wants the latest base:

```bash
cd ~/path/to/<your-agent>
./.tooling/distribute/sync-from-base.sh
```

The sync overwrites every path the base's `.synced-paths.txt` lists, plus any path the derivation's own `.synced-paths.txt` adds, except the ones the derivation keeps out with `!path  # why`; derivation-specific files are never touched. A path the base adds later therefore reaches every derivation on its next sync, with nothing to declare. Keeping out a path the base lists needs the reason after `#`: a `!` line without one is named and the sync stops before copying anything. Every sync lists what the derivation keeps out, with its reason. A listed path that no longer exists in the base is reported in the completion summary — a sync never claims a clean success while silently dropping entries.

Each sync records the base commit it copied from as a `# synced from base: <sha>` line in the derivation's `.synced-paths.txt`. The next sync compares against that version: a file the derivation changed, deleted, or added inside a synced folder since then is named, and the sync stops before copying anything. Without a record (the first sync, or a recorded version the base no longer has), a file is named when the derivation holds a version that never appeared in the base's history. Promote the change (`promote-to-base.sh --file <path>`), keep the path out with `!path  # why`, or drop the change and sync again with `SYNC_OVERWRITE=1`. The sync pulls the base's `develop` branch unless `BASE_BRANCH` says otherwise. After copying, it runs the derivation's docs-check when there is one; if that fails, it lists the FAIL lines and does not print the commit command. Otherwise review with `git diff` and commit with the printed command, which names only the synced paths.

The base's `.synced-paths.txt` is the single truth for both directions, and it declares both halves: listed paths ship, and `!path  # why` lines record what the base deliberately keeps derivation-owned (an index whose content is the derivation's own, a rule file the derivation merges by hand). Anything shipped under `src/.tooling/` or `src/rules/` that is neither listed nor declared fails the base's own CI (`task synced-paths`) — the control file cannot sync itself, so a forgotten entry would otherwise mean "the base ships it, but no derivation receives it" with nothing to catch it.

### Where a derivation adds its own steps

Two files are the derivation's own and the sync never touches them; the shipped steps look for them and skip them when they are absent.

- `session-end.md` at the derivation's root: steps of the session close that only this derivation has. The `session-end` skill follows them after its Step 2 and before its Step 3.
- `.githooks/pre-commit.repo`: commit steps that only this derivation has. The shipped `.githooks/pre-commit` runs it first, then its own shared steps (conflict markers, static and declared capacity, the tooling tests a change selects, run side by side within the gate's minute and skipped for files that are exactly the template version the last sync copied, the duplicate-rule warning). A failing step stops the commit; a test that has not finished within the minute is deferred to the template's CI and noted in the state folder.

### Derivation → base (promote up)

When a derivation discovers a machinery improvement worth sharing:

```bash
cd ~/path/to/<your-agent>
./.tooling/distribute/promote-to-base.sh "feat: add a new docs-check step"
```

This cuts a feature branch from the base's `develop`, pushes it, and the change lands via a pull request. It writes back the same set of paths a sync copies; any other file is rejected.

When the machine holds a clone of the base (`BASE_CLONE`, by default `$AGENT_PLATFORM_ROOT/tools/agent-template`), the promote works in a worktree cut from it at `<clone>.worktrees/<feature branch>`. Git settings that apply to that folder, such as the commit name a `includeIf "gitdir:..."` sets for tools, apply there as well. The worktree stays until the pull request is merged from inside it. Without such a clone, the promote clones the base into a temporary folder, where those folder-scoped settings do not apply.

### Conflict policy

- **Always run `sync-from-base.sh` before promoting** (resolve conflicts on the derivation side).
- If a derivation wants to override a base file permanently, the policy is the derivation's choice: keep a differently-named local file, propose the change upstream via PR, or keep the path out with `!path  # why` in its local `.synced-paths.txt`.

## Required rules (do not delete in derivations)

The template ships only these; below this floor the machinery stops working.

- `rules/base.md` — the rules every agent shares: start and close, git, quality, style, what needs the operator, and how rules grow and retire. `src/load.txt` names it with a `shared` line, so every start reads it once, before `rules/always.md`
- `rules/always.md` — the rules of this agent alone, and where it differs from `rules/base.md`. It ships empty
- `.claude/skills/_template.md` — scaffold for a new skill
- `.claude/skills/automation-machinery/SKILL.md` — operational truth for `.tooling/*`
- `.claude/skills/rule-registry/SKILL.md` — the ledger and hit-record format the checks verify against

The template also ships the skills every agent shares: `sub-agent`, `explainer-pages`, `public-repo`, `review-rules`, `base-sync`, `session-end`, `implementation-plan`, `external-implementation`, `code-writing`, `child-tab`, `branch-merge`, `browser-use` and `office-edit`. They are synced like the files above, so every agent receives all of them, and one the template adds later, without listing anything. They name an agent's files by role (the always-loaded files `CLAUDE.md`'s startup steps list) rather than by path, so they fit an agent whose files are named differently. An agent that needs a different version keeps it under another name, or keeps the path out with `!path  # why` in its local `.synced-paths.txt`.

Derivation-specific rules (git conventions, prohibitions, subagent discipline, anything else) go freely into the derivation's `rules/always.md` / `.claude/skills/<name>/SKILL.md`; their content is not synced. Only `rules/base.md`, the rules every agent shares, is. A derivation that does not take it yet keeps it out with `!rules/base.md  # why`, and the start then skips it without a word.

## Machinery core

### `docs-check.sh`

Run at session end; any FAIL must be fixed within the same session. Verification axes (the script's own step output is the truth):

1. frontmatter
2. capacity (self-declared per file; skill bodies are uncapped, only the skill listing counts)
3. index consistency (`_README.md` ↔ sibling .md files)
4. dead links
5. leftover placeholders (unfilled scaffolds)
6. dynamic-search-pattern residue
7. tier folder consistency
8. synced-paths consistency (derivations only, diffed against base)
9. journal integrity (filename ↔ frontmatter ↔ date folder ↔ tier)
10. tier interface (each tier carries the required files and dirs)
11. rule registry (every rule section still has an entry to record hits against)
12. rule references (paths a rule points at still exist)
13. rule-hits coverage (sessions that recorded no fired / violated rules)
14. vision shape (the state sections are present and have not grown by accretion)
15. rule statements are written as what to do, not what to avoid

### `detect-duplicates.py`

Compares every rule at H2/H3 section granularity via longest-common-substring and reports consolidation candidates for split truths. Pairs judged as intentional shared references go into `.tooling/startup/duplicates-allowlist.txt` for permanent suppression — no re-judging every session.

### `detect-stale-rules.sh`

No update for 7 days = retirement candidate. Files with frontmatter `stable: true` and `_README.md` files are excluded mechanically, so only genuine dead-rule candidates are reported.

### The self-extension loop

Observe the same weakness twice, mechanise it immediately:

1. Assess whether it is machine-detectable (grep / awk / python)
2. If so, add a step to `docs-check.sh` or sharpen a `detect-*` script
3. If not, rewrite the rule that failed; a new one needs the operator's yes

The bar for "add a detector" is kept deliberately low — quality holds because the agent only has to react to machine output.

## Anonymity (for public publication)

The base ships with zero concrete agent names or operator identifiers. Scanning itself lives in the machine-resident guard-dispatcher (a separate repo) and is enforced for every repo at the commit / push boundary; the word list lives in machine config (`~/.config/anon-words/`) and is never committed.

The hooks this template ships are guardrails for a cooperating agent, not a security boundary: some let an operation through when the guard or a tool they call is absent.

## License

[Apache License 2.0](./LICENSE)

## Related

- [Synforger](https://github.com/synforger) — the organisation this template ships from
- Claude Code (Anthropic) — the harness this scaffold targets
