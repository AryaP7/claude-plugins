#!/usr/bin/env bash
# PreToolUse(Write|Edit): denies writing an implementation file before its test exists.
#
# v2 bug this fixes: the old fallback ran `find . -iname "*test*<stem>*" -o -iname
# "*<stem>*test*"` across the whole repo. Once ANY loosely-named test existed the
# gate opened for everything, so the "enforcement" was decorative -- and the
# unbounded find ran on every single write.
#
# Self-gating: exits 0 unless a build is actually in flight, so it is safe to
# register globally (required for the plugin variant, where agent frontmatter
# cannot carry hooks).
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/../scripts/sp-common.sh"

command -v jq >/dev/null 2>&1 || exit 0
[[ "$(sp_cfg '.enabled' 'true')" == "true" ]] || exit 0
sp_build_active || exit 0

input=$(cat)
file_path=$(jq -r '.tool_input.file_path // .tool_input.path // empty' <<<"$input")
[[ -n "$file_path" ]] || exit 0

ROOT="$(sp_project_dir)"
rel="${file_path#"$ROOT"/}"
base=$(basename -- "$rel"); ext="${base##*.}"; stem="${base%.*}"; dir=$(dirname -- "$rel")

# 1. only gate configured source roots
in_src=0
while IFS= read -r r; do
  [[ -z "$r" ]] && continue
  [[ "$r" == "." ]] && { in_src=1; break; }
  [[ "$rel" == "$r"/* || "$rel" == */"$r"/* ]] && { in_src=1; break; }
done < <(sp_cfg_arr '.source_roots')
[[ $in_src -eq 1 ]] || exit 0

# 2. only gate source file extensions
is_src=0
while IFS= read -r e; do [[ "$ext" == "$e" ]] && { is_src=1; break; }; done < <(sp_cfg_arr '.source_exts')
[[ $is_src -eq 1 ]] || exit 0

# 3. the file IS a test
case "$rel" in *.test.*|*.spec.*|*/test_*|*_test.*) exit 0 ;; esac
while IFS= read -r t; do
  [[ -z "$t" ]] && continue
  [[ "$rel" == "$t"/* || "$rel" == */"$t"/* ]] && exit 0
done < <(sp_cfg_arr '.test_roots')

# 4. exempt types/schemas (build-spec Phase 1 pre-flight writes these first)
while IFS= read -r p; do
  [[ -z "$p" ]] && continue
  [[ "/$rel" == *"$p"* ]] && exit 0
done < <(sp_cfg_arr '.exempt_path_patterns')

# 5. resolve candidate test paths from config patterns only -- no wildcard sweep
expected=""
while IFS= read -r pat; do
  [[ -z "$pat" ]] && continue
  c="${pat//\{dir\}/$dir}"; c="${c//\{stem\}/$stem}"; c="${c//\{ext\}/$ext}"
  c="${c#./}"
  [[ -z "$expected" ]] && expected="$c"
  [[ -f "$ROOT/$c" ]] && exit 0
done < <(sp_cfg_arr '.test_name_patterns')

# 6. bounded fallback: configured test roots only, exact stem, test-shaped name
while IFS= read -r t; do
  [[ -z "$t" || ! -d "$ROOT/$t" ]] && continue
  if find "$ROOT/$t" -maxdepth 4 -type f \
       \( -name "test_${stem}.*" -o -name "${stem}_test.*" \
          -o -name "${stem}.test.*" -o -name "${stem}.spec.*" \) \
       -print -quit 2>/dev/null | grep -q .; then exit 0; fi
done < <(sp_cfg_arr '.test_roots')

[[ -n "$expected" ]] || expected="${dir}/${stem}.test.${ext}"

jq -n --arg path "$rel" --arg exp "$expected" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny",
    permissionDecisionReason: ("TEST-FIRST GATE: no test exists for \($path). Write \($exp) first, with one test per bdd_scenario listed for this module in the manifest, and assert the Given/When/Then conditions verbatim. Do not rename this file to evade the gate; if this file genuinely holds only types or schemas, place it under an exempt path from .claude/spec-pipeline.json.")
  }
}'
