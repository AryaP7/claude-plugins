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

# A file that merely looks like a test must still declare one. Defined once as a
# variable so it is never re-quoted inside another shell string.
SP_TEST_DECL_RE='(^|[^A-Za-z0-9_])(it|test|describe|expect)[[:space:]]*\(|def[[:space:]]+test_|func[[:space:]]+Test[A-Z]|#\[(test|tokio::test)\]|@Test|it_should'

# ---------------------------------------------------------------------------
# Shared gate decision. Used by BOTH validate-test-first.sh (Write/Edit) and
# bash-guard.sh (Bash mutations), so the two can never disagree about what
# counts as an ungated implementation write.
#
#   sp_gate_reason <root> <relpath>
#     prints a deny reason and returns 0  -> this file needs a test and has none
#     prints nothing and returns 1        -> allowed (not gated, or test present)
# ---------------------------------------------------------------------------
sp_gate_reason() {
  local ROOT="$1" rel="$2"
  local base ext stem dir
  base=$(basename -- "$rel"); ext="${base##*.}"; stem="${base%.*}"; dir=$(dirname -- "$rel")

  # only configured source roots
  local in_src=0 r
  while IFS= read -r r; do
    [[ -z "$r" ]] && continue
    [[ "$r" == "." ]] && { in_src=1; break; }
    [[ "$rel" == "$r"/* || "$rel" == */"$r"/* ]] && { in_src=1; break; }
  done < <(sp_cfg_arr '.source_roots')
  [[ $in_src -eq 1 ]] || return 1

  # only configured source extensions
  local is_src=0 e
  while IFS= read -r e; do [[ "$ext" == "$e" ]] && { is_src=1; break; }; done < <(sp_cfg_arr '.source_exts')
  [[ $is_src -eq 1 ]] || return 1

  # the file IS a test (filename shape only -- directories are not exempt by name)
  case "$base" in *.test.*|*.spec.*|test_*|*_test.*) return 1 ;; esac
  local t
  while IFS= read -r t; do
    [[ -z "$t" ]] && continue
    [[ "$rel" == "$t"/* || "$rel" == */"$t"/* ]] && return 1
  done < <(sp_cfg_arr '.test_roots')

  # type/schema exemption -- whole directory segments only
  local pth
  while IFS= read -r pth; do
    [[ -z "$pth" ]] && continue
    pth="${pth#/}"; pth="${pth%/}"
    [[ "$rel" == "$pth"/* || "$rel" == */"$pth"/* ]] && return 1
  done < <(sp_cfg_arr '.exempt_dirs')

  # resolve the expected test from configured patterns
  local expected="" found="" pat c
  while IFS= read -r pat; do
    [[ -z "$pat" ]] && continue
    c="${pat//\{dir\}/$dir}"; c="${c//\{stem\}/$stem}"; c="${c//\{ext\}/$ext}"; c="${c#./}"
    [[ -z "$expected" ]] && expected="$c"
    [[ -f "$ROOT/$c" ]] && { found="$ROOT/$c"; break; }
  done < <(sp_cfg_arr '.test_name_patterns')

  # bounded fallback: configured test roots only, exact stem, test-shaped name
  if [[ -z "$found" ]]; then
    local hit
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
    printf 'no test exists for %s. Write %s first, with one test per bdd_scenario for this module, asserting its Given/When/Then.' "$rel" "$expected"
    return 0
  fi

  # the test must declare a test case, not merely exist
  if ! grep -Eq "$SP_TEST_DECL_RE" "$found" 2>/dev/null; then
    printf '%s exists but declares no test case. A placeholder file does not satisfy the test-first gate.' "${found#"$ROOT"/}"
    return 0
  fi
  return 1
}

# Would this path be gated if it existed? Path shape only -- no test-existence check,
# so it can be asked about a file that was just deleted.
sp_is_gated_path() {
  local rel="$1" base ext
  base=$(basename -- "$rel"); ext="${base##*.}"
  case "$base" in *.test.*|*.spec.*|test_*|*_test.*) return 1 ;; esac
  local in_src=0 r
  while IFS= read -r r; do
    [[ -z "$r" ]] && continue
    [[ "$r" == "." ]] && { in_src=1; break; }
    [[ "$rel" == "$r"/* || "$rel" == */"$r"/* ]] && { in_src=1; break; }
  done < <(sp_cfg_arr '.source_roots')
  [[ $in_src -eq 1 ]] || return 1
  local is_src=0 e
  while IFS= read -r e; do [[ "$ext" == "$e" ]] && { is_src=1; break; }; done < <(sp_cfg_arr '.source_exts')
  [[ $is_src -eq 1 ]] || return 1
  local t
  while IFS= read -r t; do
    [[ -z "$t" ]] && continue
    [[ "$rel" == "$t"/* || "$rel" == */"$t"/* ]] && return 1
  done < <(sp_cfg_arr '.test_roots')
  local pth
  while IFS= read -r pth; do
    [[ -z "$pth" ]] && continue
    pth="${pth#/}"; pth="${pth%/}"
    [[ "$rel" == "$pth"/* || "$rel" == */"$pth"/* ]] && return 1
  done < <(sp_cfg_arr '.exempt_dirs')
  return 0
}

# Fingerprint of every source file under the configured roots.
# Delegated to python because `find -printf ... \n` is line-based: a filename
# containing a newline splits into two records and the mutation is missed, and
# `-type f` skips symlinks entirely. Both were working evasion vectors.
sp_source_state() {
  local ROOT="$1"
  python3 "$(dirname "${BASH_SOURCE[0]}")/sp_fingerprint.py" "$ROOT" 2>/dev/null || true
}

sp_mutations_file() { printf '%s' "$(sp_state_dir "${1:-}")/bash-mutations.json"; }
