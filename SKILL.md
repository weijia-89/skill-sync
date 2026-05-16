---
name: skill-sync
description: Bi-directionally synchronize custom AI agent skills and rules across Claude CLI and Cursor, with interactive conflict resolution. macOS and Linux only.
repo: https://github.com/weijia-89/skill-sync
---

Security policy: [SECURITY.md](SECURITY.md).

# Skill & Rule Sync

Run `skill-sync` to sync skills/rules between Claude (`~/.claude/skills/`, `~/.claude/rules/`) and Cursor (`~/.cursor/rules/`). Optional: session-start hook runs it automatically.

**Platform:** macOS and Linux only.

## Sync directions

| Direction | Flow |
|-----------|------|
| Claude → Cursor | `~/.claude/skills/*/SKILL.md` + `~/.claude/rules/*.md` → `~/.cursor/rules/*.mdc` |
| Cursor → Claude | Cursor-only `.mdc` → `~/.claude/rules/` |
| Conflict | Same basename, different bytes → interactive prompt (mtime + line count); non-interactive → skip + log |

## Layout

```
~/.claude/
├── skills/{name}/SKILL.md
├── rules/{name}.md
└── hooks/session-start   # optional auto-run

~/.cursor/
├── rules/*.mdc
└── projects/{name}-rules.mdc   # from CLAUDE.md ## Rules
```

## Setup

```bash
mkdir -p ~/.local/bin
cp ~/.claude/skills/skill-sync/skill-sync.sh ~/.local/bin/skill-sync
chmod +x ~/.local/bin/skill-sync
# PATH: export PATH="$HOME/.local/bin:$PATH" in ~/.zshrc
```

**Auto-sync** — `~/.claude/config.json`:

```json
{"hooks": {"session-start": "~/.claude/hooks/session-start"}}
```

`~/.claude/hooks/session-start`:

```bash
#!/bin/bash
skill-sync
```

```bash
chmod +x ~/.claude/hooks/session-start
```

## File format

Skills/rules need YAML frontmatter:

```yaml
---
name: rule-name
description: One-line description.
---

Content here.
```

Project rules: add `## Rules` to a project `CLAUDE.md` → `~/.cursor/projects/{project-name}-rules.mdc`.

## Troubleshooting & edge cases

| Symptom / scenario | What to do |
|--------------------|------------|
| Rule missing in Cursor | Confirm `.mdc` exists; restart Cursor |
| `skill-sync: command not found` | Put `~/.local/bin` on `$PATH` |
| Conflict at session start | Run `skill-sync` in a real TTY to resolve |
| Cursor Settings UI rule missing | Cloud-only UI — copy to `~/.claude/rules/{name}.md` with `name:` frontmatter |
| Skill BLOCKED | Credential regex hit — edit file, remove secrets |
| Cursor rule not imported | Add `name:` frontmatter to `.mdc` |
| Stale rule warning | Delete one side; rerun |
| SKILL.md is symlink | Skipped + warning |
| Empty `## Rules` | Skipped |
| Non-interactive conflict | Auto-skip + report |
| Cursor `.mdc` with no Claude source | Import path above |
| `.backup` files | Purged after 7 days |
| Cloud-only Cursor rule | Manual copy to `~/.claude/rules/` |

## Security

- Do not store credentials in skills/rules; patterns like `api_key`/`secret`/`token`/`password`/`bearer` + long value → block before copy.
- Writes are `644`; backups before overwrite.
- Optional: `cd ~/.claude/rules && git init && git add . && git commit -m "init"` for provenance.
- Details: [SECURITY.md](SECURITY.md).
