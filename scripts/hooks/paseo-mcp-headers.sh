#!/usr/bin/env bash
# Emit Paseo MCP authentication without storing a credential in ~/.claude.json.
# Claude Code headersHelper executes this at connection time; the daemon rotates
# local-credential on startup, so reading it fresh is part of the contract.
set -euo pipefail
credential_file="${PASEO_HOME:-$HOME/.paseo}/local-credential"
exec python3 -I - "$credential_file" <<'PY'
import json
import os
import re
import subprocess
import sys
from pathlib import Path

path = Path(sys.argv[1])
try:
    token = path.read_text(encoding="utf-8").strip()
except OSError as exc:
    raise SystemExit(f"Paseo local credential is unavailable: {exc.strerror}") from None
if not re.fullmatch(r"[A-Za-z0-9_-]{43}", token):
    raise SystemExit("Paseo local credential has an invalid format")

cwd = os.path.realpath(os.getcwd())
if "\n" in cwd or "\r" in cwd:
    raise SystemExit("Paseo workspace path contains a newline")


def workspace_call(arguments, timeout):
    try:
        proc = subprocess.run(
            ["/usr/bin/paseo", "workspace", *arguments, "--json"],
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise SystemExit(f"Paseo workspace command failed: {type(exc).__name__}") from None
    if proc.returncode != 0:
        raise SystemExit(f"Paseo workspace command exited {proc.returncode}")
    try:
        return json.loads(proc.stdout)
    except json.JSONDecodeError:
        raise SystemExit("Paseo workspace command returned invalid JSON") from None


records = workspace_call(["ls"], 4)
rows = records if isinstance(records, list) else records.get("workspaces", [])
matches = [
    row for row in rows
    if isinstance(row.get("cwd"), str) and os.path.realpath(row["cwd"]) == cwd
]
matches.sort(
    key=lambda row: str(row.get("updatedAt") or row.get("createdAt") or ""),
    reverse=True,
)
if matches:
    workspace_id = matches[0].get("workspaceId")
else:
    created = workspace_call(
        ["create", "--isolation", "local", "--path", cwd,
         "--title", "Claude Code browser"],
        5,
    )
    workspace_id = created.get("workspaceId")
if not isinstance(workspace_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]{3,128}", workspace_id):
    raise SystemExit("Paseo workspace id is missing or invalid")

print(json.dumps({
    "Authorization": f"Bearer {token}",
    "X-Paseo-Workspace-Id": workspace_id,
    "X-Paseo-Cwd": cwd,
}))
PY
