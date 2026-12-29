#!/usr/bin/env bash
# read-guard.sh — PreToolUse hook: blocks Read tool on directories

set -euo pipefail

INPUT="$(cat 2>/dev/null || true)"

tool_name=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)
file_path=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null)

# Only check Read tool
[[ "$tool_name" == "Read" ]] || exit 0
[[ -n "$file_path" ]] || exit 0

# Check if path is a directory
if [[ -d "$file_path" ]]; then
    cat >&2 <<EOF
BLOCKED by read-guard.sh: Read tool cannot read directories.
Path: $file_path
Use LS or Glob to list directory contents instead.
EOF
    exit 2
fi

exit 0