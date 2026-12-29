#!/bin/bash
# todo-checkpoint.sh — PreToolUse hook for TodoWrite: enforces 3rd/6th/9th checkpoint
# Called when TodoWrite marks items as completed

set -euo pipefail

# Read the tool input from stdin (JSON)
TOOL_INPUT=$(cat)

# Extract completed count from todo_write
COMPLETED_COUNT=$(echo "$TOOL_INPUT" | python3 -c "
import json, sys
try:
    data = json.load(sys.stdin)
    todos = data.get('todos', [])
    completed = sum(1 for t in todos if t.get('status') == 'completed')
    print(completed)
except:
    print(0)
")

# Check if this is a 3rd, 6th, 9th, etc. completion
if (( COMPLETED_COUNT > 0 && COMPLETED_COUNT % 3 == 0 )); then
  CHECKPOINT_MARKER="/home/ubuntu/.claude/skill-observations/.todo-checkpoint-${COMPLETED_COUNT}"

  # Check if checkpoint already satisfied for this count
  if [ ! -f "$CHECKPOINT_MARKER" ]; then
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] TODO CHECKPOINT $COMPLETED_COUNT: observation write required" >> /home/ubuntu/.claude/skill-observations/checkpoints.log

    cat >&2 <<EOF
TASK-OBSERVER CHECKPOINT ($COMPLETED_COUNT completed): Write observation or acknowledge none.
Run: bash /home/ubuntu/.claude/skills/task-observer/scripts/new-observation.sh <slug> /home/ubuntu/.claude
Or acknowledge: touch $CHECKPOINT_MARKER
EOF
    exit 1
  fi
fi

exit 0