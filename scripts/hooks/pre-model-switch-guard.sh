#!/usr/bin/env bash
# pre-model-switch-guard.sh — PreModelSwitch hook: logs model switches and
# checks the target against the daily NIM probe matrix.
#
# Fixed 2026-11-06:
#  - The target model is carried by the payload's `to_model` field (CC 2.1.319
#    also emits from_model / from_model_scope / to_model_scope). The previous
#    version looked for .tool_input.model / .newModel / .targetModel, none of
#    which exist, so every real switch logged "(no target model in hook input)".
#  - Liveness is decided by EXACT match on the matrix's `slug` field, after
#    stripping the "anthropic/" and "nvidia_nim/" prefixes. The previous
#    shortened-key substring test false-WARNed on models that are PASS/PASS.
#  - A model that is FAIL on BOTH keys blocks the switch; a model simply
#    absent from the matrix only warns (the matrix is a daily snapshot, so a
#    newly published model must not be blocked). Any unexpected error exits 0
#    (fail-open) so a bug here can never lock the user out of switching models.
set -uo pipefail

LOG="$HOME/.claude/logs/model-switches.log"
PAYLOAD_LOG="$HOME/.claude/logs/pre-model-switch-payloads.log"
MATRIX="/home/ubuntu/projects/claude-code-optimizations/data/model-matrix.json"
mkdir -p "$(dirname "$LOG")"

HOOK_INPUT="$(cat 2>/dev/null || true)"
TS="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"

echo "$TS PreModelSwitch — model switch requested" >> "$LOG"

SESSION_ID="$(printf '%s' "$HOOK_INPUT" | jq -r '.session_id // empty' 2>/dev/null || true)"
if [ -n "$SESSION_ID" ]; then
  echo "$TS   session: $SESSION_ID" >> "$LOG"
fi

# Keep the raw payload for diagnosis — it is the only record of the shape.
printf '%s %s\n' "$TS" "$HOOK_INPUT" >> "$PAYLOAD_LOG" 2>/dev/null || true

# Target model: the documented field first, then the legacy spellings.
TARGET_MODEL="$(printf '%s' "$HOOK_INPUT" | jq -r '
  .to_model // .tool_input.to_model // .tool_input.model // .newModel //
  .targetModel // .model // empty
' 2>/dev/null || true)"
FROM_MODEL="$(printf '%s' "$HOOK_INPUT" | jq -r '.from_model // empty' 2>/dev/null || true)"

if [ -n "$FROM_MODEL" ]; then
  echo "$TS   from model: $FROM_MODEL" >> "$LOG"
fi

if [ -z "$TARGET_MODEL" ]; then
  echo "$TS   (no target model in hook input - fields present: $(printf '%s' "$HOOK_INPUT" | jq -r 'keys | join(",")' 2>/dev/null || echo 'unparseable'))" >> "$LOG"
  exit 0
fi

echo "$TS   target model: $TARGET_MODEL" >> "$LOG"

# Only NIM-routed models are checked against the NIM probe matrix.
case "$TARGET_MODEL" in
  *nvidia_nim/*) : ;;
  *) echo "$TS   (not a NIM model - matrix check skipped)" >> "$LOG"; exit 0 ;;
esac

if [ ! -f "$MATRIX" ]; then
  echo "$TS WARN: model-matrix.json not found at $MATRIX — cannot verify model liveness" >> "$LOG"
  exit 0
fi

# Strip the gateway prefix and the provider prefix to reach the NIM slug.
NORM="$(printf '%s' "$TARGET_MODEL" | sed -e 's|^anthropic/||' -e 's|^nvidia_nim/||')"
echo "$TS   normalized slug: $NORM" >> "$LOG"

ENTRY="$(jq -c --arg s "$NORM" '.models | to_entries[] | select(.value.slug == $s) | .value' "$MATRIX" 2>/dev/null | head -1)"

if [ -z "$ENTRY" ]; then
  echo "$TS WARN: target model $TARGET_MODEL (slug $NORM) is NOT in model-matrix.json — the model may not exist upstream; verify before relying on it" >> "$LOG"
  exit 0
fi

K1="$(printf '%s' "$ENTRY" | jq -r '.text_k1 // "?"' 2>/dev/null)"
K2="$(printf '%s' "$ENTRY" | jq -r '.text_k2 // "?"' 2>/dev/null)"
echo "$TS   matrix: text_k1=$K1 text_k2=$K2" >> "$LOG"

if [ "$K1" = "PASS" ] || [ "$K2" = "PASS" ]; then
  echo "$TS   OK: model confirmed alive by the daily probe" >> "$LOG"
  exit 0
fi

# FAIL on both keys: the model is known dead. Block the switch.
echo "$TS BLOCKED: target model $TARGET_MODEL is FAIL on both keys (text_k1=$K1 text_k2=$K2) — switch refused" >> "$LOG"
printf '%s\n' "Refused: model '$TARGET_MODEL' is FAIL on both NIM keys in the daily probe (text_k1=$K1 text_k2=$K2). Choose a model confirmed alive, or pick one that is not in the matrix only after verifying it upstream."
exit 2

