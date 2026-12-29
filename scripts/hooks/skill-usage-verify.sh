#!/bin/bash
# skill-usage-verify.sh — Stop hook: force the model to account for every
# injected skill before the session ends.
#
# Reads ~/.claude/skill-autouse.log for the current session. If any skills
# were matched (injected via UserPromptSubmit), prints them as a mandatory
# reminder. The model's final report must list which injected skills were
# invoked and which were skipped, with a one-line reason for each skip.
#
# Fail-open: never blocks a turn. Only reminds.
set -uo pipefail

LOG="$HOME/.claude/skill-autouse.log"
SESSION="${CLAUDE_SESSION_ID:-unknown}"

if [ ! -f "$LOG" ]; then
    exit 0
fi

# Find match events for this session (last 50 lines to keep it fast)
matches="$(grep '"event": "match"' "$LOG" 2>/dev/null | tail -50 | grep "$SESSION" || true)"

if [ -z "$matches" ]; then
    exit 0
fi

echo ""
echo "========================================================================"
echo "SKILL USAGE REMINDER — this session had skills injected via UserPromptSubmit"
echo "========================================================================"
echo ""
echo "The following skills were injected (matched against your prompt). You MUST"
echo "report in your final message which ones you invoked via the Skill tool,"
echo "and which ones you skipped — with a one-line reason for each skip."
echo ""
grep -oP '"skills": \[[^\]]*\]' <<< "$matches" | sort -u | while read -r line; do
    echo "  $line"
done
echo ""
echo "Rule: 'if there is even a 1% chance a skill applies, you MUST invoke it"
echo "BEFORE any response or action.' (Karim, 2026-12-04)"
echo "========================================================================"
echo ""

exit 0
