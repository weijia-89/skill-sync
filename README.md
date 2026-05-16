# skill-sync skill

AI skill to keep your skills and rules in sync across Claude Code, Cursor, and Windsurf. Store everything once in `~/.claude/` — skill-sync copies it to the right place in each IDE automatically. macOS and Linux only.

## What It Does

- Syncs skills from `~/.claude/skills/` → `~/.cursor/rules/`
- Syncs global rules from `~/.claude/rules/` → `~/.cursor/rules/`
- Syncs project rules from `CLAUDE.md` `## Rules` sections → Cursor project rules
- Runs automatically on IDE startup (once configured)

**Safety built in:**
- Blocks files containing credential patterns (API keys, tokens, secrets)
- Skips symlinked files
- Atomic writes with 7-day backup rotation

---

## Install

### Manual (from source)

**Step 1 — Install the script:**
```bash
mkdir -p ~/.local/bin
cp skill-sync.sh ~/.local/bin/skill-sync
chmod +x ~/.local/bin/skill-sync
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc && source ~/.zshrc
```
Verify: `which skill-sync` — should print a path.

**Step 2 — Copy the skill:**
```bash
mkdir -p ~/.claude/skills/skill-sync
cp SKILL.md ~/.claude/skills/skill-sync/SKILL.md
```

**Step 3 — Set up auto-run on startup:**

*Claude Code:*
```bash
mkdir -p ~/.claude/hooks
cat > ~/.claude/hooks/session-start << 'EOF'
#!/bin/bash
skill-sync
EOF
chmod +x ~/.claude/hooks/session-start
```

*Cursor* — add to `~/.cursor/settings.json`:
```json
{
  "hooks": {
    "onSessionStart": "skill-sync"
  }
}
```

*Windsurf* — add to `~/.codeium/windsurf/settings.json`:
```json
{
  "hooks": {
    "onSessionStart": "skill-sync"
  }
}
```

Restart your IDE. skill-sync now runs automatically on every session start.

---

## Creating Rules

Create a file in `~/.claude/rules/`:
```markdown
---
name: my-rule
description: What this rule does.
---

Rule content here.
```

Run `skill-sync` (or restart your IDE) — the rule appears in `~/.cursor/rules/` automatically.

To add a project-specific rule, add a `## Rules` section to any `CLAUDE.md`:
```markdown
## Rules

- Always use TypeScript
- Run tests before committing
```

---

## Security

See [SECURITY.md](SECURITY.md).

- Files with credential patterns (`API_KEY`, `token`, `secret` + a long value) are **blocked** — not copied. Remove the credential and re-run `skill-sync`.
- Symlinked source files are skipped.
- Synced files are written as `644`. Do not store secrets in rule files.

---

## Troubleshooting

| Issue | Fix |
|---|---|
| `skill-sync: command not found` | Add `~/.local/bin` to `$PATH` (Step 1 above) |
| Rule not appearing in Cursor | Fully restart Cursor (Cmd+Q, then reopen) |
| Rule shows old version | Full restart — Cmd+R reload is not enough |
| File blocked by credential pattern | Remove the credential from the file, then re-run `skill-sync` |
| Hook not running on startup | Verify `settings.json` has the correct `hooks` block; restart IDE |
| Project rule not syncing | Verify `## Rules` exists in your `CLAUDE.md` |
