#!/usr/bin/env bash
set -euo pipefail

CLEANUP_FILES=()
trap '[[ ${#CLEANUP_FILES[@]} -eq 0 ]] || rm -f "${CLEANUP_FILES[@]}"' EXIT INT TERM

SKILLS_DIR="$HOME/.claude/skills"
RULES_DIR="$HOME/.claude/rules"
CURSOR_RULES_DIR="$HOME/.cursor/rules"
CURSOR_PROJECTS_DIR="$HOME/.cursor/projects"

mkdir -p "$CURSOR_RULES_DIR" "$CURSOR_PROJECTS_DIR" "$RULES_DIR"

# Pattern for detecting potential credentials in skill/rule files before syncing
_CRED_PAT='(api_key|apikey|secret|password|token|bearer|auth)\s*[=:]\s*["\x27]?[A-Za-z0-9+/]{16,}'

# Temp file for conflict resolutions: lines of "name=resolution"
_RESOLUTIONS=$(mktemp)
chmod 600 "$_RESOLUTIONS" 2>/dev/null || true
CLEANUP_FILES+=("$_RESOLUTIONS")

_get_resolution() {
    grep -m1 "^${1}=" "$_RESOLUTIONS" 2>/dev/null | cut -d= -f2- || true
}

_set_resolution() {
    echo "${1}=${2}" >> "$_RESOLUTIONS"
}

_is_interactive() {
    [[ -t 0 ]]
}

# Print file info: last modified date/time and line count
_file_info() {
    local f="$1" mod lines
    mod=$(stat -f "%Sm" -t "%Y-%m-%d %H:%M" "$f" 2>/dev/null \
        || stat --format="%y" "$f" 2>/dev/null | cut -c1-16)
    lines=$(wc -l < "$f" | tr -d ' ')
    echo "modified: $mod | lines: $lines"
}

# Prompt user to resolve a conflict; echoes "claude", "cursor", or "skip"
_prompt_conflict() {
    local name="$1" claude_src="$2" cursor_dst="$3"
    echo ""
    echo "  ┌─ CONFLICT: $name"
    echo "  │  [Claude] $claude_src"
    echo "  │           $(_file_info "$claude_src")"
    echo "  │  [Cursor] $cursor_dst"
    echo "  │           $(_file_info "$cursor_dst")"
    echo "  │"
    echo "  │  1) Keep Claude  (overwrite Cursor)"
    echo "  │  2) Keep Cursor  (overwrite Claude)"
    echo "  │  3) Skip         (leave both unchanged)"
    echo -n "  └─ Choice [1/2/3]: "
    local choice
    read -r choice </dev/tty
    case "$choice" in
        1) echo "claude" ;;
        2) echo "cursor" ;;
        *) echo "skip"   ;;
    esac
}

# Validate and copy a Claude source file to ~/.cursor/rules/<name>.mdc.
# Returns 0 if synced, 1 if skipped/blocked.
# Usage: _sync_to_cursor <src> <name> [<ok_label>]
_sync_to_cursor() {
    local src="$1" name="$2" ok_label="${3:-$2}"
    local dst="$CURSOR_RULES_DIR/$name.mdc"

    if [[ -L "$src" ]]; then
        echo "  SKIPPED: $name -- source is a symlink (not followed)"; return 1
    fi
    if ! grep -q "^name:" "$src"; then
        echo "  SKIPPED: $name -- missing 'name:' field in frontmatter"; return 1
    fi
    if grep -qiE "$_CRED_PAT" "$src"; then
        echo "  BLOCKED: $name -- possible credential detected; review before syncing"; return 1
    fi
    if [[ "$(_get_resolution "$name")" == "skip" ]]; then
        echo "  SKIPPED: $name -- conflict unresolved"; return 1
    fi

    [[ -f "$dst" ]] && cp "$dst" "$dst.backup"
    cp "$src" "$dst"
    chmod 644 "$dst"
    echo "  OK: $ok_label"
}

echo "[skill-sync] Syncing Skills & Rules (bi-directional)"
echo ""

# ─────────────────────────────────────────────────────────────────────
# Phase 1: Conflict Detection
# ─────────────────────────────────────────────────────────────────────
echo "- Checking for Conflicts"
conflicts_found=0

_check_conflict() {
    local name="$1" claude_src="$2"
    local cursor_dst="$CURSOR_RULES_DIR/$name.mdc"
    [[ -f "$cursor_dst" ]] || return 0
    diff -q "$claude_src" "$cursor_dst" > /dev/null 2>&1 && return 0

    conflicts_found=$(( conflicts_found + 1 ))
    if _is_interactive; then
        local resolution
        resolution=$(_prompt_conflict "$name" "$claude_src" "$cursor_dst")
        _set_resolution "$name" "$resolution"
        echo "  -> $name: keeping $resolution"
    else
        echo "  CONFLICT (non-interactive): $name -- run skill-sync manually to resolve"
        _set_resolution "$name" "skip"
    fi
}

for skill_dir in "$SKILLS_DIR"/*/; do
    [[ -d "$skill_dir" ]] || continue
    skill_name=$(basename "$skill_dir")
    [[ -f "$skill_dir/SKILL.md" ]] || continue
    [[ -L "$skill_dir/SKILL.md" ]] && continue
    _check_conflict "$skill_name" "$skill_dir/SKILL.md"
done

if [[ -d "$RULES_DIR" ]]; then
    for rule_file in "$RULES_DIR"/*.md; do
        [[ -f "$rule_file" ]] || continue
        [[ -L "$rule_file" ]] && continue
        rule_name=$(basename "$rule_file" .md)
        _check_conflict "$rule_name" "$rule_file"
    done
fi

if [[ $conflicts_found -eq 0 ]]; then
    echo "  No conflicts found."
fi
echo ""

# Apply "keep cursor" resolutions
for mdc_file in "$CURSOR_RULES_DIR"/*.mdc; do
    [[ -f "$mdc_file" ]] || continue
    name=$(basename "$mdc_file" .mdc)
    [[ "$(_get_resolution "$name")" == "cursor" ]] || continue

    if [[ -d "$SKILLS_DIR/$name" && -f "$SKILLS_DIR/$name/SKILL.md" ]]; then
        cp "$mdc_file" "$SKILLS_DIR/$name/SKILL.md"
        echo "  RESOLVED: $name -- Cursor version saved to Claude skill"
    elif [[ -f "$RULES_DIR/$name.md" ]]; then
        cp "$mdc_file" "$RULES_DIR/$name.md"
        echo "  RESOLVED: $name -- Cursor version saved to Claude rule"
    fi
done

# ─────────────────────────────────────────────────────────────────────
# Phase 2: Claude → Cursor (Skills)
# ─────────────────────────────────────────────────────────────────────
echo "- Syncing Skills (Claude → Cursor)"
synced_skills=0
for skill_dir in "$SKILLS_DIR"/*/; do
    [[ -d "$skill_dir" ]] || continue
    skill_name=$(basename "$skill_dir")
    src="$skill_dir/SKILL.md"
    [[ -f "$src" ]] || continue
    if _sync_to_cursor "$src" "$skill_name"; then
        synced_skills=$(( synced_skills + 1 ))
    fi
done

echo "  Done. $synced_skills skill(s) synced."
echo ""

# ─────────────────────────────────────────────────────────────────────
# Phase 3: Claude → Cursor (Rules)
# ─────────────────────────────────────────────────────────────────────
echo "- Syncing Rules (Claude → Cursor)"
synced_rules=0
if [[ -d "$RULES_DIR" ]]; then
    for rule_file in "$RULES_DIR"/*.md; do
        [[ -f "$rule_file" ]] || continue
        rule_name=$(basename "$rule_file" .md)
        if _sync_to_cursor "$rule_file" "$rule_name" "$rule_name (from ~/.claude/rules/)"; then
            synced_rules=$(( synced_rules + 1 ))
        fi
    done
fi

echo "  Done. $synced_rules rule(s) synced."
echo ""

# ─────────────────────────────────────────────────────────────────────
# Phase 4: Cursor → Claude (new .mdc files with no Claude source)
# ─────────────────────────────────────────────────────────────────────
echo "- Syncing New Rules (Cursor → Claude)"
synced_from_cursor=0
for mdc_file in "$CURSOR_RULES_DIR"/*.mdc; do
    [[ -f "$mdc_file" ]] || continue
    [[ "$mdc_file" == *.backup ]] && continue

    name=$(basename "$mdc_file" .mdc)

    [[ -d "$SKILLS_DIR/$name" ]] && continue
    [[ -f "$RULES_DIR/$name.md" ]] && continue
    [[ "$(_get_resolution "$name")" == "skip" ]] && continue

    if grep -qiE "$_CRED_PAT" "$mdc_file"; then
        echo "  BLOCKED: $name -- possible credential in Cursor rule; review before syncing"
        continue
    fi

    if ! grep -q "^name:" "$mdc_file"; then
        echo "  SKIPPED: $name -- no 'name:' frontmatter in Cursor rule; add frontmatter to import"
        continue
    fi

    cp "$mdc_file" "$RULES_DIR/$name.md"
    echo "  OK: $name (Cursor → ~/.claude/rules/)"
    synced_from_cursor=$(( synced_from_cursor + 1 ))
done

echo "  Done. $synced_from_cursor new rule(s) imported from Cursor."
echo ""

# ─────────────────────────────────────────────────────────────────────
# Phase 5: Project-Specific CLAUDE.md Rules
# ─────────────────────────────────────────────────────────────────────
echo "- Checking Project-Specific Rules"
project_rules=0
_project_rule_names=()

if [[ -n "${SKILL_SYNC_SEARCH_DIRS:-}" ]]; then
    IFS=':' read -ra _search_dirs <<< "$SKILL_SYNC_SEARCH_DIRS"
else
    _search_dirs=(
        "$HOME"
        "$HOME/Documents"
        "$HOME/Projects"
        "$HOME/projects"
        "$HOME/Dev"
        "$HOME/Work"
        "$HOME/Sites"
        "$HOME/src"
    )
fi

while IFS= read -r claude_md; do
    [[ -z "$claude_md" ]] && continue
    [[ -L "$claude_md" ]] && continue

    project_dir=$(dirname "$claude_md")
    project_name=$(basename "$project_dir" | tr '[:upper:] ' '[:lower:]_')
    dst="$CURSOR_PROJECTS_DIR/$project_name-rules.mdc"

    if ! grep -q "^## Rules" "$claude_md"; then
        continue
    fi

    _project_rule_names+=("$project_name-rules")

    _tmp=$(mktemp)
    chmod 600 "$_tmp" 2>/dev/null || true
    CLEANUP_FILES+=("$_tmp")

    {
        echo "---"
        echo "name: $project_name-rules"
        echo "description: Project-specific rules for $project_name"
        echo "---"
        echo ""
        sed -n '/^## Rules/,/^##/{/^## Rules/d; /^##/!p}' "$claude_md"
    } > "$_tmp"

    if [[ -s "$_tmp" && $(wc -l < "$_tmp") -gt 5 ]]; then
        [[ -f "$dst" ]] && cp "$dst" "$dst.backup"
        mv "$_tmp" "$dst"
        chmod 644 "$dst"
        echo "  OK: $project_name-rules (from $project_dir/CLAUDE.md)"
        project_rules=$(( project_rules + 1 ))
    fi
done < <(
    for _d in "${_search_dirs[@]}"; do
        [[ -d "$_d" ]] && find "$_d" -maxdepth 2 -name "CLAUDE.md" -type f 2>/dev/null
    done | sort -u | head -10
)

echo "  Done. $project_rules project-specific rule(s) synced."
echo ""

# ─────────────────────────────────────────────────────────────────────
# Phase 6: Stale File Detection
# ─────────────────────────────────────────────────────────────────────
echo "- Checking for Stale Rules"

stale=0
for mdc_file in "$CURSOR_RULES_DIR"/*.mdc; do
    [[ -f "$mdc_file" ]] || continue
    [[ "$mdc_file" == *.backup ]] && continue
    rule_name=$(basename "$mdc_file" .mdc)

    if [[ -d "$SKILLS_DIR/$rule_name" ]] || [[ -f "$RULES_DIR/$rule_name.md" ]]; then
        continue
    fi

    _found=0
    for _prn in "${_project_rule_names[@]}"; do
        [[ "$_prn" == "$rule_name" ]] && { _found=1; break; }
    done
    [[ $_found -eq 1 ]] && continue

    echo "  WARNING: Stale rule -- no matching source:"
    echo "    $mdc_file"
    echo "    -> To remove: rm \"$mdc_file\""
    stale=$(( stale + 1 ))
done

if [[ $stale -eq 0 ]]; then
    echo "  No stale files found."
fi

# Cleanup .backup files older than 7 days
find "$CURSOR_RULES_DIR" -name "*.backup" -mtime +7 -delete 2>/dev/null || true
find "$CURSOR_PROJECTS_DIR" -name "*.backup" -mtime +7 -delete 2>/dev/null || true

echo ""
echo "NOTE: Rules written in Cursor's Settings UI (Settings > Rules, Skills, Subagents)"
echo "      are stored in Cursor's cloud and do NOT exist as local .mdc files. They"
echo "      cannot be detected or synced automatically. To bring them under sync:"
echo "        1. Copy the rule content from Cursor's Settings UI"
echo "        2. Save as ~/.claude/rules/{name}.md with name: frontmatter"
echo "        3. Re-run skill-sync"
echo ""
echo "[skill-sync] Done"
