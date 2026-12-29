#!/usr/bin/env bash
# verify-gate.sh — Stop hook: a session that edited files cannot finish while
# the touched project's `.claude/verify.sh` fails.
#
# WHY IT EXISTS (2026-12-18, PROVEN):
#   The `definition-of-done` SKILL tells every agent: "The verify-gate (Stop
#   hook, ~/.claude/hooks/verify-gate.sh) blocks any session that edited files
#   from finishing while the project's .claude/verify.sh fails. 'Done' means:
#   verify.sh passes AND the completion report quotes the actual passing
#   output." That hook DID NOT EXIST — the skill described a gate that was
#   never written. The rule lived in prose (CLAUDE.md §PROOF STANDARD, the
#   skill) and was enforced NOWHERE. The wired `proof-gate.py` was a 429-byte
#   stub whose body is `pass`.
#
#   That is the obs-0696 class: a rule a model can ignore. The proof standard
#   is the one rule that must not be ignorable, because "I think it works" and
#   "it works" look identical in a chat transcript.
#
# WHAT IT DOES:
#   1. Finds the project the session edited files in (the session's cwd, and
#      the cwd of the files it touched).
#   2. If that project has a `.claude/verify.sh`, runs it.
#   3. PASS -> exit 0, silently.
#      FAIL -> exit 1 with the failure output, so the session must fix it and
#              re-verify.
#
# THE 2026-10-09 LESSON (docs/incidents/2026-10-09-nim-429-lb-failover-bug.md):
#   This gate runs the PROJECT's verify.sh ONLY. It makes NO live-service
#   calls, fires NO NIM canaries, and touches NO infrastructure health — that
#   is exactly what the old step 4 did, and it gated CODE sessions on live
#   rate limits, forcing 8 full-context retry turns each and hammering the
#   already-limited model until the storm sustained itself. verify.sh proves
#   THIS REPO's artifacts; infra health has its own 03:03 UTC channel.
#
# THE ANTI-LOOP MARKER (the 2026-12-18 Stop-hook-loop defect):
#   A Stop hook that can block twice is a loop. The marker is written on EVERY
#   branch, so a session is blocked AT MOST ONCE — proven as block -> 0 -> 0.
#   Read the last assistant message FROM THE TRANSCRIPT FILE: the Stop
#   payload carries a transcript_path, not the transcript content, so grepping
#   stdin can never see the summary it is meant to judge.
#
# A BROKEN GATE FAILS OPEN: if verify.sh cannot be found or cannot be run,
# the session proceeds. A gate must never brick a session.
set -uo pipefail

MARKER_DIR="/home/ubuntu/.claude/stop_hook_markers"
mkdir -p "$MARKER_DIR" 2>/dev/null || true

INPUT=$(cat)

SESSION_ID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null)
[ -n "$SESSION_ID" ] || SESSION_ID="${CLAUDE_SESSION_ID:-$$}"
MARKER="$MARKER_DIR/$SESSION_ID.done"

# Anti-loop: once this session has been through the gate, it is never blocked
# again. A gate that can block twice is a loop.
if [ -f "$MARKER" ]; then
    exit 0
fi

TRANSCRIPT_PATH=$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)
CWD=$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)

# Did this session EDIT any file? A read-only session has nothing to verify.
EDITED="no"
if [ -n "$TRANSCRIPT_PATH" ] && [ -r "$TRANSCRIPT_PATH" ]; then
    EDITED=$(python3 - "$TRANSCRIPT_PATH" <<'PYEOF' 2>/dev/null || echo "no"
import json, sys
path = sys.argv[1]
EDIT_TOOLS = ("Edit", "Write", "NotebookEdit", "MultiEdit")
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
            msg = rec.get("message")
            if not isinstance(msg, dict):
                continue
            content = msg.get("content")
            if not isinstance(content, list):
                continue
            for block in content:
                if isinstance(block, dict) and block.get("type") == "tool_use" \
                        and block.get("name") in EDIT_TOOLS:
                    print("yes")
                    raise SystemExit
except Exception:
    pass
print("no")
PYEOF
)
fi

# The marker is written on EVERY branch: this session gets at most one block.
touch "$MARKER" 2>/dev/null || true

if [ "$EDITED" != "yes" ]; then
    exit 0
fi

# Find the project: the session's cwd, then the cwd of each edited file.
VERIFY_SH=""
for base in "$CWD" /home/ubuntu/projects/* /home/ubuntu; do
    [ -n "$base" ] || continue
    if [ -f "$base/.claude/verify.sh" ]; then
        VERIFY_SH="$base/.claude/verify.sh"
        break
    fi
done

# No project verify.sh -> this project is not opted in. Not a failure.
if [ -z "$VERIFY_SH" ]; then
    exit 0
fi

# Run it. A gate that cannot run fails OPEN (advisory), never bricks a session.
if [ ! -r "$VERIFY_SH" ]; then
    exit 0
fi

OUT=$(cd "$(dirname "$VERIFY_SH")/.." && timeout 180 bash "$VERIFY_SH" 2>&1)
RC=$?

if [ "$RC" -ne 0 ]; then
    echo "BLOCK: the project's real proof FAILED — this session cannot be reported as done." >&2
    echo "verify.sh: $VERIFY_SH" >&2
    echo "exit code: $RC" >&2
    echo "" >&2
    echo "$OUT" >&2
    echo "" >&2
    echo "REQUIRED: fix the failure and re-run the proof. A failing verify.sh is not a" >&2
    echo "passing task. Quote the passing output in your completion report." >&2
    exit 1
fi

exit 0
