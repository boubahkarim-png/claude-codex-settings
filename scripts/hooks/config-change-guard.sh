#!/usr/bin/env bash
# config-change-guard.sh — ConfigChange hook: logs settings changes mid-session
# and verifies critical invariants are still intact.
set -uo pipefail

LOG="$HOME/.claude/logs/settings-changes.log"
LIVE="$HOME/.claude/settings.json"
mkdir -p "$(dirname "$LOG")"

HOOK_INPUT="$(cat 2>/dev/null || true)"
TS="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"

echo "$TS ConfigChange detected — settings.json modified" >> "$LOG"

SESSION_ID="$(printf '%s' "$HOOK_INPUT" | jq -r '.session_id // empty' 2>/dev/null || true)"
if [ -n "$SESSION_ID" ]; then
  echo "$TS   session: $SESSION_ID" >> "$LOG"
fi

if [ -f "$LIVE" ]; then
  # OS sandboxing was explicitly disabled by Karim on 2026-12-03. A disabled
  # sandbox is intentional, not an alert; an enabled one must still fail closed.
  if ! jq -e '(.sandbox.enabled | type) == "boolean"' "$LIVE" >/dev/null 2>&1; then
    echo "$TS ALERT: sandbox.enabled is missing or not a boolean" >> "$LOG"
  fi
  if ! jq -e '.sandbox.enabled != true or .sandbox.failIfUnavailable == true' "$LIVE" >/dev/null 2>&1; then
    echo "$TS ALERT: sandbox is enabled but failIfUnavailable is NOT true" >> "$LOG"
  fi
  if ! jq -e '.sandbox.filesystem.disabled == true' "$LIVE" >/dev/null 2>&1; then
    echo "$TS ALERT: sandbox.filesystem.disabled is NOT true" >> "$LOG"
  fi
  if ! jq -r '[.hooks.PreToolUse[]?.hooks[]?.command] | join(" ")' "$LIVE" \
      | grep -q 'settings-guard.sh'; then
    echo "$TS ALERT: settings-guard.sh PreToolUse hook missing — live config unprotected" >> "$LOG"
  fi
  if ! jq -r '[.hooks.PreToolUse[]?.hooks[]?.command] | join(" ")' "$LIVE" \
      | grep -q 'proof-gate'; then
    echo "$TS ALERT: proof-gate.sh PreToolUse hook missing — write proof enforcement lost" >> "$LOG"
  fi
else
  echo "$TS ALERT: live settings.json not found at $LIVE" >> "$LOG"
fi

exit 0
