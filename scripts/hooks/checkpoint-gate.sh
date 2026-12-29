#!/bin/bash
# checkpoint-gate.sh — Enforces observation checkpoint every 3 tool calls
# Called via PreToolUse hook on Task/Write/Edit

set -euo pipefail

COUNT_FILE="/tmp/claude-tool-count-$$"
SESSION_ID="${CLAUDE_SESSION_ID:-$$}"

# Use session-specific count file
COUNT_FILE="/tmp/claude-tool-count-${SESSION_ID}"

count=$(($(cat "$COUNT_FILE" 2>/dev/null || echo 0) + 1))
echo "$count" > "$COUNT_FILE"

# Every 3rd tool call: enforce checkpoint
if (( count % 3 == 0 )); then
  # Log checkpoint event
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] CHECKPOINT $count: Enforcing observation log" >> /home/ubuntu/.claude/skill-observations/checkpoints.log

  # Inject into context via hookSpecificOutput (JSON to stdout)
  cat <<EOF
{
  "hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "additionalContext": "⚠️ CHECKPOINT $count: 3 tool calls completed. MANDATORY: Log any pending observations to skill-observations/observation-log/ now. Use: bash /home/ubuntu/.claude/skills/task-observer/scripts/new-observation.sh <slug> /home/ubuntu/.claude. PROOF REQUIRED: Every task must have real end-to-end verification (browser test for web, actual command output for CLI, delivery confirmation for notifications). No silent failures or claims without evidence."
  }
}
EOF
fi

exit 0