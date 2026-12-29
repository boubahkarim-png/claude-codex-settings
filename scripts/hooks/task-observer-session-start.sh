#!/usr/bin/env bash
# task-observer-session-start.sh — deliver the task-observer Session Start
# Protocol to every session, RELIABLY.
#
# WHY THIS FILE WAS REWRITTEN (2026-11-12)
# ----------------------------------------
# The previous version built the payload with:
#
#     scan=$(bash session-start-scan.sh "$ROOT" 2>&1)     # 294,372 bytes
#     load=$(bash skill-load.sh "$ROOT" task-observer)     #   1,261 bytes
#     jq -n --arg ctx "$PROOF_TEXT" '{...}'               # <-- ONE argv
#
# Linux caps a single argv at 131,072 bytes (MAX_ARG_STRLEN). The scan grew
# past that on 2026-11-09 (174 observation files, 626 KB of log). From that
# day on, EVERY session's protocol hook died with:
#
#     line 26: /usr/bin/jq: Argument list too long      (exit 126)
#
# exit 126 is a NON-BLOCKING hook error: Claude Code logged it and carried on.
# The result was that every session since 2026-11-09 received **no protocol
# at all** — no scan, no skill-load, no open-observation list — and the agent
# simply started working. Nothing alarmed, because a hook that fails
# non-blocking looks exactly like a hook that succeeded. (The session that
# reported the violation had exactly that transcript: the protocol was never
# delivered to it.)
#
# TWO RULES NOW HOLD, AND THEY ARE THE POINT:
#
#   1. NEVER PASS PAYLOAD AS AN ARGV. The JSON is built by python, which
#      reads the payloads from FILES on stdin — ARG_MAX cannot apply, and
#      the failure class is gone rather than patched.
#
#   2. DELIVER A POINTER, NOT A PAYLOAD. The session gets a bounded summary
#      (counts, the open observations that name the loaded skill, the exact
#      commands to run, and where the full text lives). The full bodies are
#      read on demand, by the skill, when they are needed. The old version
#      pushed 294 KB — about 73K tokens — of observation text into EVERY
#      session's context before the user had typed a word, which was itself a
#      major contributor to the context/RAM pressure on this 4 GiB box.
#
# And a third, which is the difference between a hook and a guard:
#
#   3. FAIL LOUD. If the protocol cannot be delivered, the hook says so in
#      the context AND in the log, and it tells the model to run the protocol
#      by hand. A silently undelivered protocol is the worst outcome
#      possible, because every session then looks compliant while running
#      without its rules.
set -uo pipefail

ROOT="/home/ubuntu/.claude"

# The hook input (JSON on stdin) carries `source` — startup, resume, clear,
# compact, fork. It decides whether the bootstrap prompt is injected: a
# RESUMED session has usually already run the protocol, and re-injecting a
# bootstrap prompt into a long conversation is noise. The input is consumed
# here and exported, because a hook that never reads stdin cannot know it.
HOOK_INPUT="$(cat 2>/dev/null || true)"
export CLAUDE_HOOK_SOURCE="$(printf '%s' "$HOOK_INPUT" | python3 -c '
import json, sys
try:
    print(json.load(sys.stdin).get("source", "") or "")
except Exception:
    print("")
' 2>/dev/null)"

SCAN_OUT="$(mktemp -t taskobs-scan.XXXXXX)"
LOAD_OUT="$(mktemp -t taskobs-load.XXXXXX)"
ERR_OUT="$(mktemp -t taskobs-err.XXXXXX)"
trap 'rm -f "$SCAN_OUT" "$LOAD_OUT" "$ERR_OUT"' EXIT

# The scan and the lookup are independent: a failing scan must not hide the
# skill lookup, and neither may hide the other. Each writes to a FILE; the
# payload never becomes an argv.
scan_rc=0
bash "$ROOT/skills/task-observer/scripts/session-start-scan.sh" "$ROOT" >"$SCAN_OUT" 2>>"$ERR_OUT" || scan_rc=$?
load_rc=0
bash "$ROOT/skills/task-observer/scripts/skill-load.sh" "$ROOT" task-observer >"$LOAD_OUT" 2>>"$ERR_OUT" || load_rc=$?

# Build and emit the JSON with python (stdin/stdout, no argv limits).
python3 - "$SCAN_OUT" "$LOAD_OUT" "$ERR_OUT" "$scan_rc" "$load_rc" <<'PYEOF'
import json, os, re, sys

scan_path, load_path, err_path, scan_rc, load_rc = sys.argv[1:7]
scan_rc, load_rc = int(scan_rc), int(load_rc)

def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""

scan = read(scan_path)
load = read(load_path)
err = read(err_path)

# --- BOUND the payload --------------------------------------------------
# The counts and the skill's open-observation list are what a session needs
# to START correctly. The bodies are read on demand by the skill.
def head(text, n=40):
    lines = [l for l in text.splitlines() if l.strip()]
    return "\n".join(lines[:n])

counts = ""
m = re.search(r"^files:\s*\d+\s+parsed:\s*\d+.*$", scan, re.M)
if m:
    counts = m.group(0)

# The scan's own counts line is a YAML-SHAPE floor: its awk pass looks for
# frontmatter that would BREAK yaml.safe_load (an unquoted ': ', an undefined
# escape, a backtick/@/% value). It does NOT check the observation invariant
# (id == filename prefix, status present, closing delimiter). A file that is
# valid YAML but carries auto-memory frontmatter instead (name/description/
# metadata) therefore reads CLEAN here while the authoritative gate reports
# it as a FAIL - measured 2026-11-27, and again on 2026-12-12 with 0521.
#
# So the line that reaches a session must never read as clearance: it says
# what the floor does NOT cover and names the check that does.
lost = ""
m_lost = re.search(r"^LOST ENTRIES .*?: (.*)$", scan, re.M)
if m_lost:
    lost = m_lost.group(1).strip()

# The observation titles the skill's lookup reported (skill-load prints the
# count and then the file names); the titles live in the files themselves.
open_files = [l.strip() for l in load.splitlines()
              if l.strip().endswith(".md")]

ctx = []
ctx.append("TASK-OBSERVER SESSION-START PROTOCOL (mandatory, delivered by hook)")
ctx.append("")
ctx.append("1) STORAGE + FRONTMATTER SCAN: " + (counts or "scan produced no counts"))
ctx.append("   NOTE: 'suspect' is a YAML-SHAPE floor, NOT the observation invariant. It does not")
ctx.append("   check id == filename prefix, status present, or the closing delimiter, so a file")
ctx.append("   that is valid YAML but carries auto-memory frontmatter reads CLEAN here. The")
ctx.append("   AUTHORITATIVE check is GATE OBSERVATIONS in scripts/quality-gate.sh (03:03):")
ctx.append("   a clean scan is NOT a clearance.")
if lost:
    ctx.append("   LOST ENTRIES (interrupted writes - report each, never reuse or delete): " + lost[:200])
ctx.append("   Full scan output (read the parts you need, do NOT dump it into context):")
ctx.append("   /home/ubuntu/.claude/skill-observations/observation-log/  (one file per observation)")
ctx.append("   " + head(scan, 12))
ctx.append("")
ctx.append("2) OPEN OBSERVATIONS NAMING task-observer: " + (head(load, 12) or "none reported"))
ctx.append("   Read the bodies of the files above before acting on this skill.")
ctx.append("")
ctx.append("3) CHECKPOINT (already recorded by the hook above):")
ctx.append("   bash /home/ubuntu/.claude/skills/task-observer/scripts/skill-load.sh "
           "/home/ubuntu/.claude <skill-name>")
ctx.append("")
ctx.append("4) WHEN YOU FINISH A TASK: log what you learned with")
ctx.append("   bash /home/ubuntu/.claude/skills/task-observer/scripts/new-observation.sh <slug> /home/ubuntu/.claude")
ctx.append("")
ctx.append("PROOF REQUIRED: every task needs real end-to-end verification (browser test for web, "
           "command output for CLI, delivery confirmation for notifications). No silent failures, "
           "no claims without evidence. All agents MUST flag the issues they find.")

if scan_rc or load_rc:
    ctx.append("")
    ctx.append(f"!! PROTOCOL DELIVERY DEGRADED (scan rc={scan_rc}, skill-load rc={load_rc}). "
               "The parts above may be incomplete. Run the protocol BY HAND before you rely on it:")
    ctx.append("   bash /home/ubuntu/.claude/skills/task-observer/scripts/session-start-scan.sh /home/ubuntu/.claude")
    ctx.append("   bash /home/ubuntu/.claude/skills/task-observer/scripts/skill-load.sh /home/ubuntu/.claude task-observer")
    if err.strip():
        ctx.append("   stderr: " + err.strip()[:400])

out = {"hookSpecificOutput": {"hookEventName": "SessionStart",
                              "additionalContext": "\n".join(ctx)}}
# `initialUserMessage` puts the protocol in front of the user's FIRST prompt
# instead of relying on the agent to notice the context block. Anthropic's
# own guidance is that CLAUDE.md-style instructions are "context, not enforced
# configuration" and that enforcement belongs in a PreToolUse hook — the gate
# below does the enforcing; this line makes sure the model knows what the gate
# will ask for, before it trips over it.
#
# It is NOT added for `resume`/`compact`: on a resumed session the protocol has
# usually already run (the transcript carries the evidence), and re-injecting a
# bootstrap prompt into a long conversation would be noise.
try:
    src = os.environ.get("CLAUDE_SESSION_SOURCE") or ""
except Exception:
    src = ""
if not src:
    # The hook input carries the source; the wrapper exports it.
    src = os.environ.get("CLAUDE_HOOK_SOURCE") or ""
if src in ("", "startup"):
    out["hookSpecificOutput"]["initialUserMessage"] = (
        "Session start: the task-observer session-start protocol must run before any "
        "other work. Run these two commands first (a PreToolUse gate will deny other "
        "tool calls until it has run):\n"
        "  bash /home/ubuntu/.claude/skills/task-observer/scripts/session-start-scan.sh /home/ubuntu/.claude\n"
        "  bash /home/ubuntu/.claude/skills/task-observer/scripts/skill-load.sh /home/ubuntu/.claude task-observer\n"
        "Then read the OPEN observations the second command lists before acting."
    )
sys.stdout.write(json.dumps(out))
PYEOF
emit_rc=$?

# --- FAIL LOUD -----------------------------------------------------------
# A protocol that is not delivered must never look like a protocol that was.
# The log line is what the daily health-check greps for.
if [ "$emit_rc" != "0" ]; then
  printf '%s TASK-OBSERVER PROTOCOL DELIVERY FAILED: the hook could not build its JSON (rc=%s)\n' \
    "$(date -u '+%F %T')" "$emit_rc" >> /home/ubuntu/.claude/logs/task-observer-session-start.log 2>/dev/null || true
fi
if [ "$scan_rc" != "0" ] || [ "$load_rc" != "0" ]; then
  printf '%s TASK-OBSERVER PROTOCOL DEGRADED: scan_rc=%s skill_load_rc=%s — %s\n' \
    "$(date -u '+%F %T')" "$scan_rc" "$load_rc" "$(tr '\n' ' ' < "$ERR_OUT" | cut -c1-200)" \
    >> /home/ubuntu/.claude/logs/task-observer-session-start.log 2>/dev/null || true
fi

# --- CREATE PROTOCOL MARKER FOR GATE -------------------------------------
# The protocol-gate.py (PreToolUse) checks this marker instead of transcript.
# Marker format: session_id<TAB>timestamp<TAB>scan_rc<TAB>load_rc
MARKER_DIR="/home/ubuntu/.claude/protocol-markers"
mkdir -p "$MARKER_DIR"
SESSION_ID="${CLAUDE_SESSION_ID:-$$}"
MARKER_FILE="$MARKER_DIR/$SESSION_ID.marker"
printf '%s\t%s\t%s\t%s\n' "$SESSION_ID" "$(date -u +%s)" "$scan_rc" "$load_rc" > "$MARKER_FILE"

exit 0
