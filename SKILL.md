---
name: skill-sync
description: Bi-directionally synchronize custom AI agent skills and rules across Claude CLI and Cursor, with interactive conflict resolution. macOS and Linux only.
repo: https://github.com/weijia-89/skill-sync
---

Security policy: [SECURITY.md](SECURITY.md).

# Skill & Rule Sync

Run `skill-sync` to sync skills/rules between Claude (`~/.claude/skills/`, `~/.claude/rules/`) and Cursor (`~/.cursor/rules/` plus full trees under `~/.cursor/skills/`). **Keep both IDEs on the same content:** edit global rules as `~/.claude/rules/{name}.md`, then run `skill-sync` (or rely on hooks below). Cursor-only `.mdc` files without a Claude source are imported into `~/.claude/rules/` on the next run.

**Hooks (recommended):** **Claude Code** — `~/.claude/config.json` → `"hooks": { "session-start": "~/.claude/hooks/session-start" }` and a `session-start` script that invokes `skill-sync`. **Cursor** — `~/.cursor/settings.json` → `"hooks": { "onSessionStart": "skill-sync" }` with `skill-sync` on `PATH`. After changing rules/skills, either reopen the IDE or run `skill-sync` once.

**Dev pull (default on):** each run overlays matching repos from `SKILL_SYNC_DEV_ROOTS` (default `$HOME/Projects`) into existing `~/.claude/skills/<name>/` folders when `<repo>/SKILL.md` exists. Use a colon list to add paths, e.g. `$HOME/Projects:$HOME/projects`. Folder renames: edit `~/.claude/skills/skill-sync/dev-skill-map` (`vibe-check:vibe-detect`). New slots: set `SKILL_SYNC_DEV_CREATE=1` once. Disable dev pull: `SKILL_SYNC_DEV_PULL=0`.

**Nested skills (deeper than maxdepth=1):** the roots scan only sees top-level dirs under each `SKILL_SYNC_DEV_ROOTS` entry. For skills nested deeper (e.g. `toren/corpovoice.skill/`), add their absolute paths via `SKILL_SYNC_EXTRA_SKILL_PATHS` (colon-separated env var) or the config file `~/.claude/skills/skill-sync/extra-paths` (one absolute path per line, `#` comments OK). Each path is treated as a single candidate and runs through the same validation pipeline. Folder-to-installed-name renames still go through `dev-skill-map` (e.g. `corpovoice.skill:corpovoice`).

**Non-interactive conflicts:** defaults to keeping Claude (`SKILL_SYNC_NONINTERACTIVE_CONFLICT=claude`). Use `cursor` or `skip` if you need different automation.

**Cursor skill mirror (default on):** rsync each `~/.claude/skills/<name>/` tree to `~/.cursor/skills/<name>/` (excluding junk dirs). Disable: `SKILL_SYNC_MIRROR_CURSOR_SKILLS=0`.

**Platform:** macOS and Linux only.

## Sync directions

| Direction | Flow |
|-----------|------|
| Projects → Claude | `SKILL_SYNC_DEV_ROOTS/*/` with `SKILL.md` → overlay `~/.claude/skills/<name>/` (see `dev-skill-map`) |
| Claude → Cursor | `~/.claude/skills/*/SKILL.md` + `~/.claude/rules/*.md` → `~/.cursor/rules/*.mdc` |
| Claude → Cursor (full) | `~/.claude/skills/<name>/` → `~/.cursor/skills/<name>/` (mirror) |
| Cursor → Claude | Cursor-only `.mdc` → `~/.claude/rules/` |
| Conflict | Interactive: prompt. Non-interactive: `SKILL_SYNC_NONINTERACTIVE_CONFLICT` (default `claude`) |

## Layout

```
~/.claude/
├── skills/{name}/SKILL.md
├── rules/{name}.md
└── hooks/session-start   # optional auto-run

~/.cursor/
├── rules/*.mdc
├── skills/{name}/   # full mirror of ~/.claude/skills/{name}/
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
| Non-interactive conflict | Default `claude` wins; set `SKILL_SYNC_NONINTERACTIVE_CONFLICT=skip` to block |
| Dev skill not updating | Folder name must match `~/.claude/skills/<name>/` or add `dev-skill-map` line |
| Cursor `.mdc` with no Claude source | Import path above |
| `.backup` files | Purged after 7 days |
| Cloud-only Cursor rule | Manual copy to `~/.claude/rules/` |

## Security

- Do not store credentials in skills/rules; patterns like `api_key`/`secret`/`token`/`password`/`bearer` + long value → block before copy.
- Writes are `644`; backups before overwrite.
- Optional: `cd ~/.claude/rules && git init && git add . && git commit -m "init"` for provenance.
- Details: [SECURITY.md](SECURITY.md).
