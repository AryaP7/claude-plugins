#!/usr/bin/env bash
# Shared helpers for the spec-pipeline. Source, don't execute.
# Resolves the project root, the durable state dir, and the stack config.

sp_project_dir() {
  if [[ -n "${CLAUDE_PROJECT_DIR:-}" && -d "$CLAUDE_PROJECT_DIR" ]]; then
    printf '%s' "$CLAUDE_PROJECT_DIR"; return
  fi
  git rev-parse --show-toplevel 2>/dev/null || pwd
}

# State lives inside the COMMON git dir, not the worktree. A build running in an
# isolated worktree writes here, so deleting that worktree does not delete the
# resume cursor -- v2's .claude/build-state.json died with the worktree.
sp_state_dir() {
  local common
  common=$(git rev-parse --git-common-dir 2>/dev/null) || { printf '%s' "$(sp_project_dir)/.spec-pipeline"; return; }
  case "$common" in /*) : ;; *) common="$(git rev-parse --show-toplevel 2>/dev/null)/$common" ;; esac
  printf '%s' "$common/spec-pipeline"
}

sp_active_file() { printf '%s' "$(sp_state_dir)/active.json"; }
sp_config_file() { printf '%s' "$(sp_project_dir)/.claude/spec-pipeline.json"; }

# Fast gate: is a build actually in flight? Hooks call this first and exit 0 if
# not, which is what makes it safe to register these hooks globally (the plugin
# variant has no choice -- plugin agents cannot carry hooks in frontmatter).
sp_build_active() {
  local f; f=$(sp_active_file)
  [[ -f "$f" ]] || return 1
  [[ "$(jq -r '.status // empty' "$f" 2>/dev/null)" == "IN_PROGRESS" ]]
}

sp_cfg() { # sp_cfg <jq-path> <default>
  local f; f=$(sp_config_file)
  local v=""
  [[ -f "$f" ]] && v=$(jq -r "$1 // empty" "$f" 2>/dev/null)
  [[ -n "$v" && "$v" != "null" ]] && printf '%s' "$v" || printf '%s' "$2"
}

sp_cfg_arr() { # sp_cfg_arr <jq-path> -> newline separated
  local f; f=$(sp_config_file)
  [[ -f "$f" ]] || return 0
  jq -r "$1 // [] | .[]" "$f" 2>/dev/null || true
}

sp_require_jq() {
  command -v jq >/dev/null 2>&1 && return 0
  echo "spec-pipeline: 'jq' is required but not installed. Hooks are disabled until it is." >&2
  return 1
}
