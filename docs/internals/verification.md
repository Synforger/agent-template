# How this repository is verified

`task ci` is the full gate suite (see `CONTRIBUTING.md`). This repository's part of it, `ci:repo`, runs:

- `task synced-paths`: `.synced-paths.txt` and the files under `src/` agree
- the conflict-marker check over every committed text file
- every test script in `.tooling/local-ci/` and `src/.tooling/tests/`, one at a time and each under a time limit

A change under `src/` is a change to what every agent receives: `src/.tooling/tests/test-check-declarations.sh` also creates a new agent from the checkout and runs the shipped declaration check inside it.

## What `task ci` does not cover

- The component test of the contents sidebar (`.tooling/local-ci/test-explainer-pages-toc.sh`) needs `node`; without it that part is skipped and says so.
- Some tests of the shipped guard scripts need the maintainer's machine-wide guard; on a machine without it, such as a GitHub Actions runner, those cases are skipped and say so.
- `task lint` and `task anon` scan for private words with the maintainer's guard-dispatcher, which has to be installed on the machine.
- `task publish:check` and `task audit` are run on demand.
