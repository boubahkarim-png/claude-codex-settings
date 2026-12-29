#!/bin/bash
# superpowers-session-start.sh — SessionStart reminder: superpowers skills are mandatory.
#
# Karim rule 2026-12-04: "if there is even a 1% chance a skill applies, you
# ABSOLUTELY MUST invoke the skill BEFORE any response or action."
# superpowers:using-superpowers states this rule; the 15 skills live under
# ~/.claude/plugins/cache/superpowers-marketplace/superpowers/ and the plugin
# is enabled in settings.json (enabledPlugins."superpowers@superpowers-marketplace").
#
# Fail-open: never blocks a turn. Only reminds.
set -uo pipefail

cat <<'EOF'

=======================================================================
SUPERPOWERS SKILLS — MANDATORY (Karim, 2026-12-04)
=======================================================================
If there is even a 1% chance a superpowers skill applies to your task,
you MUST invoke it via the Skill tool BEFORE any response or action —
including clarifying questions or exploring the codebase.

Available superpowers skills:
  systematic-debugging         — before any bug, test failure, or unexpected behaviour
  brainstorming                — before any new feature or behaviour change
  verification-before-completion — before claiming anything works
  test-driven-development      — before writing a fix
  writing-plans                — before a multi-step implementation
  executing-plans              — when executing an implementation plan inline
  dispatching-parallel-agents  — when facing 2+ independent tasks
  subagent-driven-development  — when executing plans with independent tasks
  receiving-code-review        — when receiving code review feedback
  requesting-code-review       — when completing tasks or before merging
  finishing-a-development-branch — when implementation is complete and tests pass
  using-git-worktrees          — before parallel feature work
  diagnosing-superpowers       — when a superpowers session went wrong
  using-superpowers            — how to find and use skills (read first)

Invoke skills through the Skill tool, not by reading the files.
=======================================================================

EOF

exit 0
