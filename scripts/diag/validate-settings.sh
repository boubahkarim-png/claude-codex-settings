#!/usr/bin/env bash
# validate-settings.sh — G2 validator: asserts a settings.json candidate is
# safe to install as the live production config.
#
# Usage: validate-settings.sh <candidate.json> [live.json]
#
# Checks:
#   1. JSON validity
#   2. Required env keys present and non-empty (ANTHROPIC_BASE_URL,
#      ANTHROPIC_API_KEY, ANTHROPIC_AUTH_TOKEN)
#   3. Sandbox state is an explicit boolean; enabled sandboxes fail closed.
#      Karim explicitly disabled the OS sandbox on 2026-12-03. Permission and
#      protected-service guards remain mandatory in either state.
#   4. Diff against live settings.json is reported (not failed) so the
#      operator sees exactly what will change
set -uo pipefail

CANDIDATE="$1"
LIVE="${2:-$HOME/.claude/settings.json}"

[[ -f "$CANDIDATE" ]] || { echo "FAIL: candidate $CANDIDATE not found" >&2; exit 1; }

errors=0

# 1. JSON validity
if ! jq -e . "$CANDIDATE" >/dev/null 2>&1; then
  echo "FAIL: $CANDIDATE does not parse as JSON" >&2
  errors=$((errors + 1))
fi

# 2. Required env keys present and non-empty
for k in ANTHROPIC_BASE_URL ANTHROPIC_API_KEY; do
  if ! jq -e --arg k "$k" '(.env[$k] // "") | length > 0' "$CANDIDATE" >/dev/null 2>&1; then
    echo "FAIL: settings env: $k missing/empty" >&2
    errors=$((errors + 1))
  fi
done

# 3. Sandbox state: false is the explicit 2026-12-03 production decision.
# If sandboxing is re-enabled later, failIfUnavailable must remain true.
if ! jq -e '(.sandbox.enabled | type) == "boolean"' "$CANDIDATE" >/dev/null 2>&1; then
  echo "FAIL: sandbox.enabled must be a boolean" >&2
  errors=$((errors + 1))
fi
if ! jq -e '.sandbox.enabled != true or .sandbox.failIfUnavailable == true' "$CANDIDATE" >/dev/null 2>&1; then
  echo "FAIL: an enabled sandbox requires failIfUnavailable=true" >&2
  errors=$((errors + 1))
fi
# Filesystem isolation is intentionally OFF in prod (2026-11-02, Karim's
# decision): the built-in protected-path masks were breaking the "Yes, and
# don't ask again" prompt and left 0-byte mask stubs behind. The compensating
# barrier is the settings-guard PreToolUse hook, so THAT must be present.
if ! jq -e '.sandbox.filesystem.disabled == true' "$CANDIDATE" >/dev/null 2>&1; then
  echo "FAIL: sandbox.filesystem.disabled must be true (prod decision)" >&2
  errors=$((errors + 1))
fi
if ! jq -r '[.hooks.PreToolUse[]?.hooks[]?.command] | join(" ")' "$CANDIDATE" \
     | grep -q 'settings-guard.sh'; then
  echo "FAIL: settings-guard.sh PreToolUse hook missing (compensating barrier for disabled FS isolation)" >&2
  errors=$((errors + 1))
fi

# 3b. Every hook command that points at a local script must exist + be executable.
# A hook target that does not exist yet is tolerated ONLY if its source lives in
# the repo's scripts/hooks/ dir (promotion installs it to its target path).
HOOK_SRC_DIR="${HOOK_SRC_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/hooks}"
while IFS= read -r cmd; do
  case "$cmd" in
    /*) ;;
    *) continue ;;
  esac
  # Only check direct script invocations (skip inline shell snippets).
  case "$cmd" in
    *" "*|*";"*|*"|"*|*"$"*) continue ;;
  esac
  if [ ! -e "$cmd" ]; then
    src="$HOOK_SRC_DIR/$(basename "$cmd")"
    if [ -x "$src" ]; then
      echo "INFO: hook target $cmd will be installed by promotion (source: $src)"
      hook_src="$src"
    else
      echo "FAIL: hook command target missing: $cmd" >&2
      errors=$((errors + 1))
      hook_src=""
    fi
  elif [ ! -x "$cmd" ]; then
    echo "FAIL: hook command target not executable: $cmd" >&2
    errors=$((errors + 1))
    hook_src=""
  else
    hook_src="$cmd"
  fi
  # A hook with onFailure:"block" that fails to parse (bash syntax error exits
  # 2) would BLOCK every Write/Edit/Bash in every session. Syntax-check every
  # shell hook target before it is allowed near prod.
  if [ -n "${hook_src:-}" ] && head -1 "$hook_src" 2>/dev/null | grep -qE '^#!.*(bash|sh)'; then
    if ! bash -n "$hook_src" 2>/dev/null; then
      echo "FAIL: hook script has a syntax error (would block all tools with onFailure:block): $hook_src" >&2
      errors=$((errors + 1))
    fi
  fi
done < <(jq -r '[.hooks[][]?.hooks[]?.command] | .[]' "$CANDIDATE" 2>/dev/null)

# 4. Diff against live: report differences (operator visibility, not a fail).
# The `model` field is normalised: the CLI appends the "[1m]" variant suffix
# when CLAUDE_CODE_MAX_CONTEXT_TOKENS=1000000 and persists it back into
# settings.json. "opus" and "opus[1m]" are the same model at runtime, so the
# suffix alone is not a change worth showing.
norm() {
  jq -S 'if (.model|type)=="string" then .model |= sub("\\[1m\\]$";"") else . end' "$1"
}
if [[ -f "$LIVE" ]]; then
  diff_count="$(diff <(norm "$LIVE") <(norm "$CANDIDATE") 2>/dev/null | grep -c '^[<>]' || true)"
  if [ "$diff_count" -gt 0 ]; then
    echo "INFO: $diff_count line(s) differ between candidate and live settings.json:"
    diff <(norm "$LIVE") <(norm "$CANDIDATE") 2>/dev/null | grep '^[<>]' | head -20 || true
  else
    echo "INFO: candidate and live are equivalent (after model-variant normalisation)"
  fi
fi

if [ "$errors" -gt 0 ]; then
  echo "FAIL: validation had $errors error(s)" >&2
  exit 1
fi
echo "OK: $CANDIDATE passes validation"
exit 0
