# Changelog

## [Unreleased]

### Added

- `SECURITY.md`: local-only threat model, symlink and credential handling, reporting.
- `CHANGELOG.md`.
- **Nested skill support**: `SKILL_SYNC_EXTRA_SKILL_PATHS` env var and `extra-paths` config file let you register skills nested deeper than the `maxdepth=1` roots scan (e.g. `toren/corpovoice.skill/`). Paths run through the same validation pipeline as roots-scanned candidates; rename mapping still goes through `dev-skill-map`.

### Changed

- `skill-sync.sh`: `chmod 600` on conflict-resolution temp file and on project-rule staging temp files.
- `skill-sync.sh`: refactored per-candidate logic in `_pull_dev_skills_into_claude` into the reusable helper `_pull_dev_skill_candidate`. No behaviour change for existing roots-scan path.
