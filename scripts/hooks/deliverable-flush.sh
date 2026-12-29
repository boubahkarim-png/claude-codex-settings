#!/bin/bash
# deliverable-flush.sh — REMINDS about observation flush on deliverable completion
# Called via PostToolUse hook on Task/Write/Edit completion
# Does NOT block — only warns and logs. Sessions must never be blocked by
# observation flush; that caused the "DELIVERABLE FLUSH BLOCKED" errors.

set -uo pipefail

PENDING_DIR="/home/ubuntu/.claude/skill-observations/observation-log"
RECENT_THRESHOLD=300  # 5 minutes

# Find OPEN observation files modified in last 5 minutes
recent_open=0
if [ -d "$PENDING_DIR" ]; then
  recent_open=$(find "$PENDING_DIR" -name '*.md' -mmin -5 -exec grep -l 'status: open' {} \; 2>/dev/null | wc -l || true)
fi

# Also check for the session marker indicating observations were written this task
SESSION_MARKER="/home/ubuntu/.claude/skill-observations/.task-observations-flushed"

if (( recent_open > 0 )) && [ ! -f "$SESSION_MARKER" ]; then
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] DELIVERABLE FLUSH REMINDER: $recent_open pending observation(s) not yet flushed" >> /home/ubuntu/.claude/skill-observations/checkpoints.log

  # Non-blocking reminder to stderr (does not exit 1, does not block session)
  cat >&2 <<EOF
DELIVERABLE FLUSH REMINDER: $recent_open observation(s) pending flush.
Run: bash /home/ubuntu/.claude/skills/task-observer/scripts/new-observation.sh <slug> /home/ubuntu/.claude
Or acknowledge: touch /home/ubuntu/.claude/skill-observations/.task-observations-flushed
EOF
fi

# Clean up marker for next task
rm -f "$SESSION_MARKER" 2>/dev/null || true

# Log successful check
if (( recent_open > 0 )); then
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] DELIVERABLE FLUSH REMINDER LOGGED: $recent_open observation(s) pending" >> /home/ubuntu/.claude/skill-observations/checkpoints.log
fi

exit 0