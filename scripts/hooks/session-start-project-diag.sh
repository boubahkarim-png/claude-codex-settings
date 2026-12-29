#!/usr/bin/env bash
# SessionStart hook — runs project diagnostic on EVERY session start
set -uo pipefail
/home/ubuntu/projects/claude-code-optimizations/scripts/diag/project-diagnostic.sh >/dev/null 2>&1 &
