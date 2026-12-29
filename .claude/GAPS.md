# GAPS.md — Baseline gap inventory

Baseline: fcakyon/claude-codex-settings (forked to boubahkarim-png/claude-codex-settings)

## What the baseline ships

| Block | Present? | Files |
|-------|----------|-------|
| settings.json | Yes | `.claude/settings.json` |
| CLAUDE.md | Yes | `.claude/CLAUDE.md` (Karpathy-aligned principles + working rules) |
| statusLine | Yes | `.claude/statusline.sh` |
| Hooks | Yes | PreToolUse (1), PostToolUse (1) in settings.json |
| Permissions | Yes | allow/deny/ask blocks in settings.json |
| Skills | Yes | `plugins/*/skills/*` (many, auto-registered via plugins) |
| Agents | Yes | plugin-based agents |
| Sandbox | **No** | Missing from settings.json |

## What must be added (source = existing fixed /home/ubuntu/.claude/settings.json)

| Block | Source | Reason |
|-------|--------|--------|
| Sandbox (excludedCommands, allowWrite, allowedDomains, filesystem.disabled) | Existing /home/ubuntu/.claude/settings.json | Guardrails the user wants kept |
| env: ANTHROPIC_BASE_URL=http://127.0.0.1:8090 | Existing | fcc model-routing chain |
| env: hub_base_url=http://127.0.0.1:8091 | Existing | hub |
| env: ANTHROPIC_API_KEY="test" | Existing | fcc local key |
| env: model defaults (ultra-550b/super-vl-120b/lightning) | Existing | Live served models via fcc |
| env: CLAUDE_CODE_SUBAGENT_MODEL=ultra-550b | Existing | Subagent model |
| env: subagentPromptCacheTtl="60m" | Existing | Subagent context retention |
| env: proxy 3128, FLARESOLVERR_URL | Existing | Cloudflare bypass |
| env: NO_PROXY list | Existing | Direct access to local services |
| env: credential deny list (GH_TOKEN, GITHUB_TOKEN, ANTHROPIC_AUTH_TOKEN) | Existing | Credential protection |
| Paseo hooks / MCP (mcp__paseo__*) | Existing ~/.claude/settings.json | Paseo integration (agents, workspaces, terminals) |
| NIM keys / model-routing env | Existing ~/.claude/settings.json | fcc NIM chain keys sourced via credential-get at runtime |

## What must NOT be migrated

- ~/.claude/issues/ledger.md (no issues migration)
- Task-observer observation statuses (no observation migration)
- Duplicate config mirrors (antibody-secrets-config-mirror rule)
- Credentials/secrets (must come from credential-get at runtime)

## Deployment

- Baseline repo: boubahkarim-png/claude-codex-settings
- Promote pipeline: scripts/promote-config.sh (render → validate → atomic install → post-verify → auto-rollback)
- Side-by-side: new settings installed alongside old; old kept working until new validated
- Cutover: remove old only after explicit user confirmation
