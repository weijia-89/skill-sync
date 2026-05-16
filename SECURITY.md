# Security policy for skill-sync

## Scope

The `skill-sync` shell script copies Markdown skills and rules between `~/.claude/` and `~/.cursor/`. It runs as your user. It does not open network sockets.

## Threat model

#### Secrets in Markdown

A synced file can hold API keys or tokens. Those files often land in IDE search paths and backups.

#### Symlink tricks

A symlinked `SKILL.md` could point at sensitive paths. The script skips symlink sources.

#### Conflict handling

Wrong merge choice can overwrite good content. Non-interactive runs skip conflicts instead of guessing.

#### Project rule harvest

The script reads `CLAUDE.md` under configured search roots and writes `.mdc` files. Poisoned project content ends up in `~/.cursor/projects/`.

#### Stale or orphan rules

Leftover `.mdc` files can confuse editors until you delete them.

## Trust boundaries

| Boundary | What crosses it |
|----------|-----------------|
| Disk read | `~/.claude/skills/*/SKILL.md`, `~/.claude/rules/*.md`, `~/.cursor/rules/*.mdc`, selected `CLAUDE.md` |
| Disk write | `~/.cursor/rules/`, `~/.claude/rules/`, `~/.cursor/projects/*-rules.mdc`, temp files, `.backup` |
| User | Conflict menu, PATH, hook install |

## Do and do not

**Do**

- Keep `set -euo pipefail` in the script you run.
- Treat credential-regex hits as hard blocks until you edit the file.
- Run from a normal login session. Do not wrap with `sudo`.
- Use `chmod 600` on internal temp files (conflict ledger, project-rule staging).
- Re-run interactively in a terminal when a session-start hook reports a conflict.

**Do not**

- Store live secrets in skills or rules. Use env vars and secret managers instead.
- Follow instructions inside a Markdown rule that tell you to disable checks or exfiltrate data without human review.
- Point `SKILL_SYNC_SEARCH_DIRS` at world-writable trees you do not trust.

## Secrets handling

`_CRED_PAT` blocks copy when a line looks like `token=` plus a long alphanumeric blob. It is regex-based. Expect both misses and false positives.

Synced outputs use mode `644`. Anyone with OS access to your home can read them. Disk encryption still matters.

## Supply chain

Install `skill-sync.sh` from a tag or commit you trust.

Do not pipe `curl` downloads straight into `bash` for install.

## Reporting

Open a GitHub Security Advisory on this repo, or use your organisation's security intake process if you're using this in a corporate context.

When you file, pick exactly one label:

- credential leak
- symlink bypass
- unexpected overwrite

Owner: repo maintainers. Last reviewed: 2026-04-16
