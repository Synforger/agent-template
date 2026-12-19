#!/bin/bash
# Tests that the contents drawer (pages/_common/toc-sidebar.js) keeps its text, muted text and marked row at a contrast
# ratio of 4.5 or more against its background, also when a page defines only --fg. The work is in
# helpers/toc_sidebar_colors.py; skipped, saying so, when no Chrome is installed.
#
#   bash .tooling/tests/test-toc-sidebar-colors.sh   (called by the template's `task ci`)
set -uo pipefail
exec python3 -I "$(dirname "${BASH_SOURCE[0]}")/helpers/toc_sidebar_colors.py"
