#!/usr/bin/env bash
# PreToolUse(Write|Edit): denies an implementation write until a real test exists.
#
# v3 bugs fixed here:
#   - paths resolved against CLAUDE_PROJECT_DIR while the build runs in a worktree,
#     so the gate silently allowed every write in the tree that mattered.
#   - the agent could disable the gate by writing .claude/spec-pipeline.json.
#   - an empty file with a test-shaped name satisfied the gate.
#   - __init__.py / mod.rs / any dir named spec|test exempted real implementation code.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../scripts/sp-common.sh
if ! source "$DIR/../scripts/sp-common.sh" 2>/dev/null; then
  # Fail closed: without the shared library we cannot evaluate anything.
  printf '%s' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"spec-pipeline: sp-common.sh is missing, so the test-first gate cannot evaluate this write. Reinstall the plugin."}}'
  exit 0
fi
sp_hook_preflight pre

input=$(cat)
file_path=$(jq -r '.tool_input.file_path // .tool_input.path // empty' <<<"$input")
[[ -n "$file_path" ]] || exit 0

# --- 1. self-protection: never let the agent edit what arms the gate ---
if sp_is_protected "$file_path"; then
  sp_deny "PROTECTED FILE: $file_path arms the spec-pipeline gates and cannot be modified during a build. If the stack configuration is genuinely wrong, stop the build and tell the user what needs to change; do not edit it from inside the build."
fi

[[ "$(sp_cfg '.enabled' 'true')" == "true" ]] || exit 0

# --- 2. resolve against the tree the FILE lives in, not the caller's checkout ---
ROOT="$(sp_tree_for "$file_path")"
sp_build_active "$ROOT" || exit 0

case "$file_path" in /*) rel="${file_path#"$ROOT"/}" ;; *) rel="$file_path" ;; esac
[[ "$rel" == /* ]] && rel="${rel#/}"
base=$(basename -- "$rel"); ext="${base##*.}"; stem="${base%.*}"; dir=$(dirname -- "$rel")

# --- 3-7. shared gate decision (see sp_gate_reason in sp-common.sh) ---
if reason=$(sp_gate_reason "$ROOT" "$rel"); then
  sp_deny "TEST-FIRST GATE: $reason Do not rename this file, move it outside a source root, or widen the exempt directories to get past this gate."
fi
exit 0
