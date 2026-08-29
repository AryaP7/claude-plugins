#!/usr/bin/env bash
# Shared resolution and gating for the spec-pipeline. Source, don't execute.
#
# Two rules govern this file:
#   1. Paths resolve against the tree the EDITED FILE lives in, never against
#      CLAUDE_PROJECT_DIR. The build runs in a git worktree; resolving against the
#      caller's checkout silently disarmed every gate (the v3 worktree bug).
#   2. Anything ambiguous FAILS CLOSED. A corrupt state file, a missing jq or an
#      unreadable config must arm the gate, not disable it.

# The caller's project root. Used only for locating config/state, never for
# deciding whether a write is gated.
sp_project_dir() {
  if [[ -n "${CLAUDE_PROJECT_DIR:-}" && -d "$CLAUDE_PROJECT_DIR" ]]; then
    printf '%s' "$CLAUDE_PROJECT_DIR"; return
  fi
  git rev-parse --show-toplevel 2>/dev/null || pwd
}

# The git tree that actually contains <file> -- the worktree during a build.
# Falls back to the file's own directory, then the project dir.
sp_tree_for() {
  local f="$1" d
  d=$(dirname -- "$f")
  while [[ ! -d "$d" && "$d" != "/" && "$d" != "." ]]; do d=$(dirname -- "$d"); done
  [[ -d "$d" ]] || { sp_project_dir; return; }
  git -C "$d" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$d"
}

# State lives in the COMMON git dir: shared by every worktree, outside all of them,
# so it survives deleting the worktree a build ran in.
# --git-common-dir is relative to the CWD, not the toplevel -- resolve by cd.
sp_state_dir() {
  local ref="${1:-$(sp_project_dir)}" common
  [[ -d "$ref" ]] || ref=$(sp_project_dir)
  common=$(git -C "$ref" rev-parse --git-common-dir 2>/dev/null) || {
    printf '%s' "$(sp_project_dir)/.spec-pipeline"; return; }
  case "$common" in
    /*) : ;;
    *)  common=$(cd "$ref" && cd "$common" 2>/dev/null && pwd -P) || {
          printf '%s' "$(sp_project_dir)/.spec-pipeline"; return; } ;;
  esac
  printf '%s' "$common/spec-pipeline"
}

sp_active_file() { printf '%s' "$(sp_state_dir "${1:-}")/active.json"; }
sp_dod_file()    { printf '%s' "$(sp_state_dir "${1:-}")/dod.json"; }
sp_config_file() { printf '%s' "$(sp_project_dir)/.claude/spec-pipeline.json"; }

# Is a build in flight? FAILS CLOSED: unreadable or malformed state counts as
# active, so a torn write cannot silently switch the gates off.
sp_build_active() {
  local f; f=$(sp_active_file "${1:-}")
  [[ -f "$f" ]] || return 1
  local st
  st=$(jq -r '.status // "CORRUPT"' "$f" 2>/dev/null) || st="CORRUPT"
  [[ -z "$st" ]] && st="CORRUPT"
  [[ "$st" == "IN_PROGRESS" || "$st" == "CORRUPT" ]]
}

sp_cfg() { # sp_cfg <jq-path> <default>
  local f v=""; f=$(sp_config_file)
  [[ -f "$f" ]] && v=$(jq -r "$1 // empty" "$f" 2>/dev/null)
  [[ -n "$v" && "$v" != "null" ]] && printf '%s' "$v" || printf '%s' "$2"
}

sp_cfg_arr() { # newline separated; empty when unset
  local f; f=$(sp_config_file)
  [[ -f "$f" ]] || return 0
  jq -r "$1 // [] | .[]" "$f" 2>/dev/null || true
}

# Files that ARM the gates. The agent must never write these -- otherwise it can
# disable its own enforcement with a single Write call.
sp_is_protected() { # sp_is_protected <abs-or-rel path>
  local p="$1"
  case "$p" in
    */.claude/spec-pipeline.json|.claude/spec-pipeline.json) return 0 ;;
    */spec-pipeline/active.json|*/spec-pipeline/dod.json)    return 0 ;;
  esac
  case "$p" in */.git/spec-pipeline/*) return 0 ;; esac
  return 1
}

# Emit a PreToolUse deny and exit. Every refusal goes through here.
sp_deny() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",
    permissionDecision:"deny", permissionDecisionReason:$r}}'
  exit 0
}

# Shared hook preamble. Prints a deny and exits non-zero to the caller's `return`
# when the environment cannot support enforcement.
sp_hook_preflight() { # sp_hook_preflight <event: pre|post>
  if ! command -v jq >/dev/null 2>&1; then
    if [[ "$1" == "pre" ]]; then
      sp_deny "spec-pipeline: jq is not installed, so the test-first gate cannot evaluate this write. Install jq, or set \"enabled\": false in .claude/spec-pipeline.json to disable the pipeline deliberately."
    fi
    exit 0
  fi
  return 0
}
