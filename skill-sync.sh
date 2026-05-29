#!/usr/bin/env bash
set -euo pipefail

CLEANUP_FILES=()
trap '[[ ${#CLEANUP_FILES[@]} -eq 0 ]] || rm -f "${CLEANUP_FILES[@]}"' EXIT INT TERM

SKILLS_DIR="$HOME/.claude/skills"
RULES_DIR="$HOME/.claude/rules"
CURSOR_RULES_DIR="$HOME/.cursor/rules"
CURSOR_PROJECTS_DIR="$HOME/.cursor/projects"
CURSOR_SKILLS_DIR="${CURSOR_SKILLS_DIR:-$HOME/.cursor/skills}"

mkdir -p "$CURSOR_RULES_DIR" "$CURSOR_PROJECTS_DIR" "$CURSOR_SKILLS_DIR" "$RULES_DIR"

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

# Map project folder basename → ~/.claude/skills/<name> via dev-skill-map (optional).
_dev_skill_target_name() {
    local folder="$1" map_file="$2" line left right
    [[ -f "$map_file" ]] || { echo "$folder"; return 0; }
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        [[ -z "${line//[[:space:]]/}" ]] && continue
        [[ "$line" != *:* ]] && continue
        left="${line%%:*}"
        right="${line#*:}"
        left="${left%"${left##*[![:space:]]}"}"
        left="${left#"${left%%[![:space:]]*}"}"
        right="${right%"${right##*[![:space:]]}"}"
        right="${right#"${right%%[![:space:]]*}"}"
        [[ "$left" == "$folder" ]] && { echo "$right"; return 0; }
    done < "$map_file"
    echo "$folder"
}

# Process one candidate dev skill directory: validate, rsync into ~/.claude/skills/<target>/.
# Returns 0 if synced, 1 if skipped/blocked. Prints status.
_pull_dev_skill_candidate() {
    local cand="$1" map_file="$2" create="$3"
    local base target
    [[ -d "$cand" ]] || return 1
    base=$(basename "$cand")
    [[ -f "$cand/SKILL.md" ]] || return 1
    if [[ -L "$cand/SKILL.md" ]]; then
        echo "  SKIPPED (dev pull): $base -- SKILL.md is a symlink"
        return 1
    fi
    if ! grep -q "^name:" "$cand/SKILL.md" 2>/dev/null; then
        echo "  SKIPPED (dev pull): $base -- missing name: frontmatter"
        return 1
    fi
    if grep -qiE "$_CRED_PAT" "$cand/SKILL.md" 2>/dev/null; then
        echo "  BLOCKED (dev pull): $base -- possible credential in SKILL.md"
        return 1
    fi

    target=$(_dev_skill_target_name "$base" "$map_file")
    if [[ ! -d "$SKILLS_DIR/$target" && "$create" != "1" ]]; then
        echo "  SKIPPED (dev pull): $base → $target (no ~/.claude/skills/$target; set SKILL_SYNC_DEV_CREATE=1 to create)"
        return 1
    fi
    mkdir -p "$SKILLS_DIR/$target"
    rsync -a \
        --exclude __pycache__/ \
        --exclude .git/ \
        --exclude .DS_Store \
        --exclude '*.pyc' \
        --exclude .venv/ \
        --exclude node_modules/ \
        "$cand/" "$SKILLS_DIR/$target/"
    echo "  OK (dev pull): $cand/ → ~/.claude/skills/$target/"
    return 0
}

# Pull skill repos from dev trees into ~/.claude/skills/<name>/ (rsync overlay).
# Inputs:
#   SKILL_SYNC_DEV_ROOTS         : colon-separated roots scanned at maxdepth=1 (default $HOME/Projects)
#   SKILL_SYNC_EXTRA_SKILL_PATHS : colon-separated absolute paths to specific nested skill dirs
#   SKILL_SYNC_EXTRA_PATHS_FILE  : config file with one absolute path per line (# comments OK)
#                                  default: $SKILLS_DIR/skill-sync/extra-paths
#   SKILL_SYNC_DEV_CREATE        : if 1, create ~/.claude/skills/<target>/ when missing
_pull_dev_skills_into_claude() {
    local map_file="${SKILL_SYNC_DEV_MAP_FILE:-$SKILLS_DIR/skill-sync/dev-skill-map}"
    local roots_raw="${SKILL_SYNC_DEV_ROOTS:-$HOME/Projects}"
    local create="${SKILL_SYNC_DEV_CREATE:-0}"
    local extra_raw="${SKILL_SYNC_EXTRA_SKILL_PATHS:-}"
    local extra_file="${SKILL_SYNC_EXTRA_PATHS_FILE:-$SKILLS_DIR/skill-sync/extra-paths}"
    local pulled=0 skipped=0

    # (a) Top-level dirs under each root (legacy behaviour)
    IFS=':' read -ra _dev_roots <<< "$roots_raw"
    for _root in "${_dev_roots[@]}"; do
        [[ -n "${_root// }" ]] || continue
        [[ -d "$_root" ]] || continue
        while IFS= read -r -d '' cand; do
            if _pull_dev_skill_candidate "$cand" "$map_file" "$create"; then
                pulled=$(( pulled + 1 ))
            else
                skipped=$(( skipped + 1 ))
            fi
        done < <(find "$_root" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)
    done

    # (b) Explicit nested skill paths (env var + config file)
    local -a _extra=()
    if [[ -n "$extra_raw" ]]; then
        local _e
        IFS=':' read -ra _e <<< "$extra_raw"
        _extra+=("${_e[@]}")
    fi
    if [[ -f "$extra_file" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ "$line" =~ ^[[:space:]]*# ]] && continue
            [[ -z "${line//[[:space:]]/}" ]] && continue
            _extra+=("$line")
        done < "$extra_file"
    fi
    for _cand in "${_extra[@]}"; do
        [[ -n "${_cand// }" ]] || continue
        if [[ ! -d "$_cand" ]]; then
            echo "  SKIPPED (extra path): $_cand -- not a directory"
            skipped=$(( skipped + 1 ))
            continue
        fi
        if _pull_dev_skill_candidate "$_cand" "$map_file" "$create"; then
            pulled=$(( pulled + 1 ))
        else
            skipped=$(( skipped + 1 ))
        fi
    done

    echo "  Done. Dev pull: $pulled updated, $skipped skipped."
}

echo "[skill-sync] Syncing Skills & Rules (bi-directional)"
echo ""

# ─────────────────────────────────────────────────────────────────────
# Phase 0: Dev skill repos → ~/.claude/skills/
# ─────────────────────────────────────────────────────────────────────
if [[ "${SKILL_SYNC_DEV_PULL:-1}" == "1" ]]; then
    echo "- Dev skills (Projects → ~/.claude/skills)"
    _pull_dev_skills_into_claude
    echo ""
else
    echo "- Dev skills pull disabled (SKILL_SYNC_DEV_PULL=0)"
    echo ""
fi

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
        local ni="${SKILL_SYNC_NONINTERACTIVE_CONFLICT:-claude}"
        case "$ni" in
            claude|cursor)
                echo "  CONFLICT (non-interactive): $name → $ni (set SKILL_SYNC_NONINTERACTIVE_CONFLICT=skip to block)"
                _set_resolution "$name" "$ni"
                ;;
            *)
                echo "  CONFLICT (non-interactive): $name -- run skill-sync manually to resolve (or SKILL_SYNC_NONINTERACTIVE_CONFLICT=claude|cursor)"
                _set_resolution "$name" "skip"
                ;;
        esac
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

# Apply "keep claude" resolutions (non-interactive default path)
for mdc_file in "$CURSOR_RULES_DIR"/*.mdc; do
    [[ -f "$mdc_file" ]] || continue
    name=$(basename "$mdc_file" .mdc)
    [[ "$(_get_resolution "$name")" == "claude" ]] || continue

    if [[ -d "$SKILLS_DIR/$name" && -f "$SKILLS_DIR/$name/SKILL.md" && ! -L "$SKILLS_DIR/$name/SKILL.md" ]]; then
        cp "$SKILLS_DIR/$name/SKILL.md" "$mdc_file"
        chmod 644 "$mdc_file"
        echo "  RESOLVED: $name -- Claude skill saved to Cursor rule"
    elif [[ -f "$RULES_DIR/$name.md" ]]; then
        cp "$RULES_DIR/$name.md" "$mdc_file"
        chmod 644 "$mdc_file"
        echo "  RESOLVED: $name -- Claude rule saved to Cursor rule"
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
# Phase 2b: Full skill trees → ~/.cursor/skills/
# ─────────────────────────────────────────────────────────────────────
if [[ "${SKILL_SYNC_MIRROR_CURSOR_SKILLS:-1}" == "1" ]]; then
    echo "- Mirroring skill directories (Claude → ~/.cursor/skills)"
    mirrored=0
    for skill_dir in "$SKILLS_DIR"/*/; do
        [[ -d "$skill_dir" ]] || continue
        skill_name=$(basename "$skill_dir")
        [[ -f "$skill_dir/SKILL.md" ]] || continue
        if [[ -L "$skill_dir/SKILL.md" ]]; then
            echo "  SKIPPED (mirror): $skill_name -- SKILL.md is a symlink"
            continue
        fi
        mkdir -p "$CURSOR_SKILLS_DIR/$skill_name"
        rsync -a \
            --delete \
            --exclude __pycache__/ \
            --exclude .git/ \
            --exclude .DS_Store \
            --exclude '*.pyc' \
            --exclude .venv/ \
            --exclude node_modules/ \
            "$skill_dir" "$CURSOR_SKILLS_DIR/$skill_name"
        echo "  OK (mirror): $skill_name"
        mirrored=$(( mirrored + 1 ))
    done
    echo "  Done. $mirrored skill tree(s) mirrored."
    echo ""
else
    echo "- Cursor skills mirror disabled (SKILL_SYNC_MIRROR_CURSOR_SKILLS=0)"
    echo ""
fi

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
        # BSD sed rejects /^##/!p inside { }; use awk for portable ## Rules → next ## section extract
        awk '/^## Rules$/ { inrules=1; next } inrules && /^## / { exit } inrules { print }' "$claude_md"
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
