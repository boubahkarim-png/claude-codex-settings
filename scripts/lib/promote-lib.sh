#!/usr/bin/env bash
# promote-lib.sh — shared library for atomic, rollback-safe config promotion.
#
# Provides:
#   promote_lock / promote_unlock   exclusive flock for the promotion
#   atomic_install <src> <dest> <mode>  write src -> temp in dest dir -> fsync -> rename -> chmod
#   backup_file <file>              copy file to timestamped backup under ~/.claude/backups
#   restore_backup <backup> <dest>  restore backup over dest
#   assert_not_running              refuse if background Claude Code sessions exist
set -uo pipefail

PROMOTE_LOCK="${PROMOTE_LOCK:-/tmp/promote-config.lock}"

promote_lock() {
  exec 9>"$PROMOTE_LOCK"
  flock -x 9
}

promote_unlock() {
  flock -u 9 2>/dev/null || true
}

# Atomic write: temp file in SAME directory as dest -> fsync -> rename -> chmod.
# rename() on the same filesystem is a single metadata update (atomic on Linux).
# Returns non-zero on ANY failure — the caller MUST check it. A silent failure
# here would leave prod untouched but the script would claim success.
atomic_install() {
  local src="$1" dest="$2" mode="${3:-0644}"
  local dest_dir tmp
  dest_dir="$(dirname "$dest")"
  tmp="$(mktemp -p "$dest_dir" .promote.XXXXXX)" || { echo "ERROR: mktemp in $dest_dir failed" >&2; return 1; }
  if ! cp "$src" "$tmp"; then echo "ERROR: cp to $tmp failed" >&2; rm -f "$tmp"; return 1; fi
  if ! chmod "$mode" "$tmp"; then echo "ERROR: chmod $tmp failed" >&2; rm -f "$tmp"; return 1; fi
  sync "$tmp" 2>/dev/null || true
  if ! mv "$tmp" "$dest"; then echo "ERROR: mv $tmp -> $dest failed" >&2; rm -f "$tmp"; return 1; fi
  return 0
}

# Copy src to a timestamped backup under ~/.claude/backups, print backup path.
backup_file() {
  local src="$1" ts backup_dir
  ts="$(date +%Y%m%d-%H%M%S)"
  backup_dir="${PROMOTE_BACKUP_DIR:-$HOME/.claude/backups}"
  mkdir -p "$backup_dir" || { echo "ERROR: mkdir $backup_dir failed" >&2; return 1; }
  cp -a "$src" "$backup_dir/$(basename "$src").$ts" || { echo "ERROR: backup copy failed" >&2; return 1; }
  echo "$backup_dir/$(basename "$src").$ts"
}

# Restore backup over dest.
restore_backup() {
  local backup="$1" dest="$2"
  [ -f "$backup" ] || { echo "ERROR: backup missing: $backup" >&2; return 1; }
  cp -a "$backup" "$dest" || { echo "ERROR: restore copy failed" >&2; return 1; }
  return 0
}

# Return 0 if no OTHER background Claude Code sessions are running (safe to
# promote). Background sessions are visible via `claude agents --json`.
#
# Self-exclusion: the promoting session is itself a Claude Code process, so a
# naive count always includes it and the gate would never pass. The ancestor
# claude pid chain is walked to identify our own process and excluded.
#
# NOTE: `claude agents --json` only sees agents OUTSIDE the sandbox. Run this
# unsandboxed, otherwise it reports 0 and the gate is blind.
assert_not_running() {
  local others self_pids ancestors pid agents_json

  # Ancestor pids of this script (walk up the process tree).
  self_pids=""
  pid="$$"
  local i
  for i in $(seq 1 12); do
    [ -n "$pid" ] && [ "$pid" != "0" ] && [ "$pid" != "1" ] || break
    self_pids="$self_pids $pid"
    local ppid
    ppid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')"
    [ -n "$ppid" ] || break
    pid="$ppid"
  done

  agents_json="$(claude agents --json 2>/dev/null)"
  [ -n "$agents_json" ] || agents_json='[]'

  others="$(printf '%s' "$agents_json" | python3 -c '
import json, sys
try:
    agents = json.load(sys.stdin)
except Exception:
    print(0); raise SystemExit
if not isinstance(agents, list):
    print(0); raise SystemExit
mine = set(int(x) for x in sys.argv[1].split()) if len(sys.argv) > 1 and sys.argv[1].strip() else set()
others = [a for a in agents if int(a.get("pid", -1)) not in mine]
print(len(others))
' "$self_pids" 2>/dev/null || echo 0)"

  if [ "${others:-0}" -gt 0 ]; then
    echo "Other Claude Code sessions still running:" >&2
    printf '%s' "$agents_json" | python3 -c '
import json, sys
try:
    agents = json.load(sys.stdin)
except Exception:
    raise SystemExit
mine = set(int(x) for x in sys.argv[1].split()) if len(sys.argv) > 1 and sys.argv[1].strip() else set()
for a in agents:
    if int(a.get("pid", -1)) in mine:
        continue
    print("  - %s (pid=%s, cwd=%s, status=%s)" % (
        a.get("name", "?"), a.get("pid", "?"), a.get("cwd", "?"), a.get("status", "?")))
' "$self_pids" >&2 2>/dev/null || true
    return 1
  fi
  return 0
}
