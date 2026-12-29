#!/bin/bash
# proof-gate.sh — Stop hook wrapper: blocks once per turn when the session ends
# with an unverified URL/endpoint claim (no real browser proof).
#
# Wired to the Stop matcher; blocks at most once per stop sequence via the
# stop_hook_active anti-loop guard inside proof-gate.py.
set -uo pipefail
exec python3 -I "$(dirname "$0")/proof-gate.py"
