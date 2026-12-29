#!/bin/bash
# settings-guard.sh — PreToolUse barrier protecting the LIVE production
# settings files from direct Write/Edit tool calls.
#
# Why: from 2026-11-02 the prod sandbox runs with
# `sandbox.filesystem.disabled: true` (network isolation kept). That removes
# the built-in filesystem write protection, so the only thing standing between
# a stray edit and a broken production config is THIS hook.
#
# Promotion path (the ONLY sanctioned writer) is:
#   scripts/promote-config.sh --dry-run <candidate>   (validate + diff)
#   scripts/promote-config.sh --apply   <candidate>   (atomic install + proof)
# promote-config.sh writes via shell redirection/mv, not via the Write/Edit
# tool, so this hook never blocks a sanctioned promotion.
#
# Exit codes (Claude Code hook contract):
#   0 = allow
#   2 = deny (stderr is fed back to the model)

set -uo pipefail

INPUT="$(cat 2>/dev/null || true)"

tool_name="$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)"
file_path="$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null)"
command_str="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)"

# Protected production targets.
protected=(
  "$HOME/.claude/settings.json"
  "$HOME/.claude/settings.local.json"
  "/etc/claude-code/managed-settings.json"
)

# Promotion marker: promote-config.sh creates it for the duration of the
# install. Without it (or if it is stale), every write path is blocked.
PROMOTE_MARKER="/tmp/claude-settings-promote.marker"
promote_in_progress() {
  [ -f "$PROMOTE_MARKER" ] || return 1
  local age now
  now="$(date +%s)"
  age="$(( now - $(stat -c %Y "$PROMOTE_MARKER" 2>/dev/null || echo 0) ))"
  [ "$age" -ge 0 ] && [ "$age" -lt 120 ]
}

block() {
  cat >&2 <<EOF
BLOCKED by settings-guard.sh: direct write to the LIVE production config
'$1' is not allowed.

Use the promotion pipeline instead:
  bash scripts/promote-config.sh --dry-run configs/claude/settings.template.json
  bash scripts/promote-config.sh --apply   configs/claude/settings.template.json

(promotion validates, backs up, installs atomically, proves the result and
auto-rolls-back on failure.)
EOF
  exit 2
}

case "$tool_name" in
  Write|Edit|MultiEdit|NotebookEdit)
    [ -n "$file_path" ] || exit 0
    promote_in_progress && exit 0

    # Normalize: resolve to an absolute path when possible.
    abs_path="$file_path"
    case "$file_path" in
      "~") abs_path="$HOME" ;;
      "~/"*) abs_path="$HOME/${file_path#\~/}" ;;
      /*) ;;
      *) abs_path="$PWD/$file_path" ;;
    esac

    for target in "${protected[@]}"; do
      # Resolve the target's real path if it exists (handles symlinks).
      if [ -e "$target" ]; then
        resolved="$(readlink -f "$target" 2>/dev/null || echo "$target")"
      else
        resolved="$target"
      fi
      resolved_file="$(readlink -f "$abs_path" 2>/dev/null || echo "$abs_path")"
      [ "$resolved_file" = "$resolved" ] && block "$target"
    done
    exit 0
    ;;

  Bash)
    [ -n "$command_str" ] || exit 0
    promote_in_progress && exit 0
    # Only flag commands where a protected path is the WRITE DESTINATION.
    # Read-only usage (cat/jq/grep/diff, or redirecting a read to /tmp) stays
    # allowed — a redirect is only a write to the file it points at.
    for target in "${protected[@]}"; do
      esc="$(printf '%s' "$target" | sed 's/[.[\*^$]/\\&/g')"
      if printf '%s' "$command_str" | grep -qE \
        "(>>?[[:space:]]*[\"']?${esc}|tee[[:space:]].*${esc}|\b(mv|cp|install)[[:space:]].*[[:space:]\"']${esc}|sed[[:space:]]+-i[^|;]*${esc}|truncate[^|;]*${esc}|dd[^|;]*of=${esc}|python[0-9.]*[^|;]*${esc})"; then
        block "$target"
      fi
    done
    exit 0
    ;;

  *)
    exit 0
    ;;
esac
