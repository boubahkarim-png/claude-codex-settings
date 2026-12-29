#!/usr/bin/env bash
# Stop hook — runs project diagnostic on EVERY session end
set -uo pipefail
/home/ubuntu/projects/claude-code-optimizations/scripts/diag/project-diagnostic.sh >/dev/null 2>&1 &
