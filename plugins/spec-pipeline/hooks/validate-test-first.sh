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

# --- 3. only gate configured source roots and source extensions ---
in_src=0
while IFS= read -r r; do
  [[ -z "$r" ]] && continue
  [[ "$r" == "." ]] && { in_src=1; break; }
  [[ "$rel" == "$r"/* || "$rel" == */"$r"/* ]] && { in_src=1; break; }
done < <(sp_cfg_arr '.source_roots')
[[ $in_src -eq 1 ]] || exit 0

is_src=0
while IFS= read -r e; do [[ "$ext" == "$e" ]] && { is_src=1; break; }; done < <(sp_cfg_arr '.source_exts')
[[ $is_src -eq 1 ]] || exit 0

# --- 4. the file IS a test (filename shape only -- directories are NOT exempt) ---
case "$base" in *.test.*|*.spec.*|test_*|*_test.*) exit 0 ;; esac
# a real test directory, matched as a whole path segment
while IFS= read -r t; do
  [[ -z "$t" ]] && continue
  [[ "$rel" == "$t"/* || "$rel" == */"$t"/* ]] && exit 0
done < <(sp_cfg_arr '.test_roots')

# --- 5. type/schema exemption: whole directory segments only, never substrings ---
while IFS= read -r p; do
  [[ -z "$p" ]] && continue
  p="${p#/}"; p="${p%/}"
  [[ "$rel" == "$p"/* || "$rel" == */"$p"/* ]] && exit 0
done < <(sp_cfg_arr '.exempt_dirs')

# --- 6. resolve the expected test from configured patterns ---
expected=""; found=""
while IFS= read -r pat; do
  [[ -z "$pat" ]] && continue
  c="${pat//\{dir\}/$dir}"; c="${c//\{stem\}/$stem}"; c="${c//\{ext\}/$ext}"; c="${c#./}"
  [[ -z "$expected" ]] && expected="$c"
  [[ -f "$ROOT/$c" ]] && { found="$ROOT/$c"; break; }
done < <(sp_cfg_arr '.test_name_patterns')

# bounded fallback: configured test roots only, exact stem, test-shaped filename
if [[ -z "$found" ]]; then
  while IFS= read -r t; do
    [[ -z "$t" || ! -d "$ROOT/$t" ]] && continue
    hit=$(find "$ROOT/$t" -maxdepth 4 -type f \
           \( -name "test_${stem}.*" -o -name "${stem}_test.*" \
              -o -name "${stem}.test.*" -o -name "${stem}.spec.*" \) -print -quit 2>/dev/null)
    [[ -n "$hit" ]] && { found="$hit"; break; }
  done < <(sp_cfg_arr '.test_roots')
fi

[[ -n "$expected" ]] || expected="${dir}/${stem}.test.${ext}"

if [[ -z "$found" ]]; then
  sp_deny "TEST-FIRST GATE: no test exists for $rel. Write $expected first, with one test per bdd_scenario listed for this module in the manifest, asserting its Given/When/Then. Do not rename this file, move it outside a source root, or widen the exempt directories to get past this gate."
fi

# --- 7. the test must actually declare a test, not merely exist ---
if ! grep -Eq '(^|[^A-Za-z0-9_])(it|test|describe|expect)[[:space:]]*\(|def[[:space:]]+test_|func[[:space:]]+Test[A-Z]|#\[(test|tokio::test)\]|@Test|it_should' "$found" 2>/dev/null; then
  sp_deny "EMPTY TEST: $found exists but declares no test case. A placeholder file does not satisfy the test-first gate. Write the actual assertions for this module's bdd_scenarios, then retry this write."
fi

exit 0
