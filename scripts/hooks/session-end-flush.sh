#!/bin/bash
# session-end-flush.sh — Logs open observations on session end (NON-BLOCKING)
# Called via Stop/StopFailure hooks. NEVER exits non-zero.
set -uo pipefail

PENDING_DIR="/home/ubuntu/.claude/skill-observations/observation-log"
CHECKPOINT_LOG="/home/ubuntu/.claude/skill-observations/checkpoints.log"

OPEN_COUNT=0
if [ -d "$PENDING_DIR" ]; then
  OPEN_COUNT=$(find "$PENDING_DIR" -name '*.md' -exec grep -l 'status: open' {} \; 2>/dev/null | wc -l || true)
fi

if (( OPEN_COUNT > 0 )); then
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] SESSION END: $OPEN_COUNT observations still OPEN" >> "$CHECKPOINT_LOG" 2>/dev/null || true
  find "$PENDING_DIR" -name '*.md' -exec grep -l 'status: open' {} \; 2>/dev/null | while read -r f; do
    [ -n "$f" ] || continue
    title=$(grep '^title:' "$f" 2>/dev/null | head -1 | sed 's/title: *//' || true)
    echo "  OPEN: $title ($f)" >> "$CHECKPOINT_LOG" 2>/dev/null || true
  done
fi

# Write session context for next session (best-effort, never fatal)
CONTEXT_FILE="/home/ubuntu/.claude/session-context-$(date -u +%Y%m%d-%H%M%S).json"
{
  echo "{"
  echo "  \"session_end\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\","
  echo "  \"open_observations\": $OPEN_COUNT,"
  echo "  \"working_dir\": \"$(pwd 2>/dev/null || echo unknown)\","
  echo "  \"git_branch\": \"$(git branch --show-current 2>/dev/null || echo 'unknown')\","
  echo "  \"last_commit\": \"$(git log -1 --oneline 2>/dev/null || echo 'unknown')\""
  echo "}"
} > "$CONTEXT_FILE" 2>/dev/null || true

exit 0