#!/usr/bin/env bash
# session-summary-check.sh — Stop hook: verifies the session summary carries proof.
#
# WHY IT EXISTS (2026-11-09, proven live): a Stop hook that only READS the
# transcript is the one kind of stop-blocking gate that is allowed — it closes
# the "I fixed it, the script said 0 errors" hole without depending on any
# live service.
#
# WHY IT MUST BLOCK AT MOST ONCE (2026-12-18, PROVEN): the 2026-12-06 revision
# removed the marker file ("no marker bypass"). A Stop hook with no marker
# blocks EVERY stop whose summary lacks the proof vocabulary, so the agent
# finishes -> blocked -> finishes again -> blocked again: an infinite loop in
# the user's session. It was invisible while the hook was absent from the
# live settings.json (2026-12-13 -> 2026-12-18); promoting the template
# re-installed it and the loop came straight back. The marker is restored
# here, and it is written on BOTH branches, so the hook can block a session
# at most ONCE (block -> 0 -> 0, the verified behaviour of 2026-11-09).
#
# It reads the TRANSCRIPT FILE, not the stdin JSON: the Stop payload carries
# `transcript_path`, not the transcript content, so grepping stdin could never
# see the summary it is meant to judge.
set -uo pipefail

MARKER_DIR="/home/ubuntu/.claude/stop_hook_markers"
mkdir -p "$MARKER_DIR" 2>/dev/null || true

INPUT=$(cat)

# Session id: the Stop payload carries it; the env var is the fallback.
SESSION_ID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null)
[ -n "$SESSION_ID" ] || SESSION_ID="${CLAUDE_SESSION_ID:-$$}"
MARKER="$MARKER_DIR/$SESSION_ID.done"

# Anti-loop: once this session has been through the gate, it is never blocked
# again. A gate that can block twice is a loop.
if [ -f "$MARKER" ]; then
    exit 0
fi

TRANSCRIPT_PATH=$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)

# The last assistant message is the summary the user reads.
LAST_MESSAGE=""
if [ -n "$TRANSCRIPT_PATH" ] && [ -r "$TRANSCRIPT_PATH" ]; then
    LAST_MESSAGE=$(python3 - "$TRANSCRIPT_PATH" <<'PYEOF' 2>/dev/null || true
import json, sys
path = sys.argv[1]
texts = []
try:
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
            except Exception:
                continue
            msg = rec.get("message") if isinstance(rec, dict) else None
            if not isinstance(msg, dict):
                continue
            if msg.get("role") != "assistant":
                continue
            content = msg.get("content")
            if isinstance(content, str):
                texts.append(content)
            elif isinstance(content, list):
                for block in content:
                    if isinstance(block, dict) and block.get("type") == "text":
                        texts.append(block.get("text") or "")
except Exception:
    pass
print(texts[-1] if texts else "")
PYEOF
)
fi

# Fall back to the raw payload when the transcript is unreadable, so a missing
# file cannot silently disable the gate.
[ -n "$LAST_MESSAGE" ] || LAST_MESSAGE="$INPUT"

# MANDATORY PROOF REQUIREMENTS — at least one of each category:
#   1. VERIFICATION METHOD  2. EVIDENCE OF RESULT  3. SPECIFIC OUTCOME
VERIFICATION_METHODS="browser test|command output|curl --noproxy|curl_cffi|api_get|api_post|cf_api_get|cf_api_post|wrangler deploy|wrangler pages deploy|pdftotext|patchright|playwright|agent-browser|agent-reach|systemctl|docker|git |gh api|gh pr|gh issue|read-back|read back"
EVIDENCE_PATTERNS="success: true|status: active|HTTP 200|HTTP 201|HTTP 404|exit 0|exit 1|status:|PASSED|FAILED|BLOCKED|DEPLOYED|LIVE|ACTIVE|EMPTY|SET|OK|VERIFIED|CONFIRMED"
OUTCOME_PATTERNS="live at|deployed at|url:|screenshot|deployed|deployed to|created|updated|deleted|fixed|resolved|completed|done|finished"

missing_categories=()
echo "$LAST_MESSAGE" | grep -qiE "$VERIFICATION_METHODS" || \
    missing_categories+=("verification method (browser test, command output, curl, api call, deploy, etc.)")
echo "$LAST_MESSAGE" | grep -qiE "$EVIDENCE_PATTERNS" || \
    missing_categories+=("evidence of result (HTTP status, exit code, success/fail, verified, deployed, etc.)")
echo "$LAST_MESSAGE" | grep -qiE "$OUTCOME_PATTERNS" || \
    missing_categories+=("specific outcome (URL, screenshot, deployed, created, fixed, completed, etc.)")

# The marker is written on EVERY branch: this session gets at most one block.
touch "$MARKER" 2>/dev/null || true

if [ ${#missing_categories[@]} -ge 2 ]; then
    echo "BLOCK: Session summary missing MANDATORY PROOFS (one block per session)." >&2
    echo "Missing categories:" >&2
    for cat in "${missing_categories[@]}"; do
        echo "  - $cat" >&2
    done
    echo "" >&2
    echo "REQUIRED: include at least 2 of these 3 categories in your final summary:" >&2
    echo "  1. VERIFICATION METHOD: browser test, command output, curl, api call, deploy, etc." >&2
    echo "  2. EVIDENCE OF RESULT: HTTP status, exit code, success/fail, verified, deployed, etc." >&2
    echo "  3. SPECIFIC OUTCOME: URL, screenshot, deployed, created, fixed, completed, etc." >&2
    echo "" >&2
    echo 'Example: "Deployed via wrangler deploy (method). Got success: true, URL: https://site.pages.dev (evidence + outcome)."' >&2
    exit 1
fi

exit 0
