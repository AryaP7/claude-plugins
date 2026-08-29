#!/usr/bin/env bash
# PostToolUse(Write|Edit): runs typecheck + the edited file's test, reports the result.
#
# PostToolUse cannot block -- the tool already ran -- so this reports through
# additionalContext and says so honestly.
#
# v3 bugs fixed: resolved against the wrong tree; interpolated a model-controlled
# file path into `bash -c` (a path containing ';' executed); re-reported an
# identical failure on every retry of the same fix.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/../scripts/sp-common.sh" 2>/dev/null || exit 0
command -v jq >/dev/null 2>&1 || exit 0
[[ "$(sp_cfg '.enabled' 'true')" == "true" ]] || exit 0

input=$(cat)
file_path=$(jq -r '.tool_input.file_path // .tool_input.path // empty' <<<"$input")
[[ -n "$file_path" ]] || exit 0
sp_is_protected "$file_path" && exit 0

ROOT="$(sp_tree_for "$file_path")"          # the worktree, when one is in use
sp_build_active "$ROOT" || exit 0
cd "$ROOT" || exit 0

case "$file_path" in /*) rel="${file_path#"$ROOT"/}" ;; *) rel="$file_path" ;; esac
[[ "$rel" == /* ]] && rel="${rel#/}"
base=$(basename -- "$rel"); ext="${base##*.}"; stem="${base%.*}"; dir=$(dirname -- "$rel")

relevant=0
while IFS= read -r e; do [[ "$ext" == "$e" ]] && { relevant=1; break; }; done < <(sp_cfg_arr '.source_exts')
[[ $relevant -eq 1 ]] || exit 0

STATE="$(sp_state_dir "$ROOT")"; mkdir -p "$STATE" 2>/dev/null || exit 0
MAXL=$(sp_cfg '.max_report_lines' '40')
TC_TIMEOUT=$(sp_cfg '.typecheck_timeout' '120')
T_TIMEOUT=$(sp_cfg '.test_timeout' '180')

# Run a configured command safely: {file} becomes a positional arg, never text
# spliced into a shell string.
run_cmd() { # run_cmd <timeout> <cmd-template> [file]
  local to="$1" tpl="$2" f="${3:-}"
  if [[ "$tpl" == *"{file}"* && -n "$f" ]]; then
    local pre="${tpl%%\{file\}*}" post="${tpl#*\{file\}}"
    if command -v timeout >/dev/null 2>&1; then
      timeout "$to" bash -c 'eval "$1" "$2" "$3"' _ "$pre" "$f" "$post" 2>&1
    else
      bash -c 'eval "$1" "$2" "$3"' _ "$pre" "$f" "$post" 2>&1
    fi
  else
    if command -v timeout >/dev/null 2>&1; then timeout "$to" bash -c "$tpl" 2>&1
    else bash -c "$tpl" 2>&1; fi
  fi
}

report=""; failed=0

# ---- typecheck, debounced across a burst of edits ----
tc=$(sp_cfg '.typecheck_cmd' ''); tc_req=$(sp_cfg '.typecheck_requires' '')
if [[ -n "$tc_req" && ! -e "$ROOT/$tc_req" ]]; then
  report+=$'\n[typecheck] skipped: '"$tc_req"$' not found (re-run detect-stack.sh --force if the layout changed)'
  tc=""
fi
if [[ -n "$tc" ]]; then
  stampf="$STATE/.last-typecheck"; cachef="$STATE/.typecheck-result"; now=$(date +%s); last=0
  [[ -f "$stampf" ]] && last=$(cat "$stampf" 2>/dev/null || echo 0)
  if (( now - last < 20 )) && [[ -f "$cachef" ]]; then
    report+=$'\n[typecheck] (cached <20s) '"$(head -1 "$cachef")"
    grep -q '^FAILED' "$cachef" && failed=1
  else
    if out=$(run_cmd "$TC_TIMEOUT" "$tc" "$rel"); then
      echo clean > "$cachef"; report+=$'\n[typecheck] clean'
    else
      failed=1
      mine=$(grep -F -- "$rel" <<<"$out" | head -n "$MAXL")
      others=$(grep -vF -- "$rel" <<<"$out" | grep -cE 'error|Error' || true)
      if [[ -n "$mine" ]]; then report+=$'\n[typecheck] FAILED in this file:\n'"$mine"
      else report+=$'\n[typecheck] FAILED (no errors in this file):\n'"$(head -n "$MAXL" <<<"$out")"; fi
      [[ "$others" -gt 0 ]] && report+=$'\n[typecheck] + '"$others"' error line(s) elsewhere (expected mid-build for modules not yet written).'
      echo FAILED > "$cachef"
    fi
    echo "$now" > "$stampf"
  fi
fi

# ---- the edited file's own test ----
tf=$(sp_cfg '.test_file_cmd' '')
if [[ -n "$tf" ]]; then
  target=""
  case "$base" in
    *.test.*|*.spec.*|test_*|*_test.*) target="$rel" ;;
    *) while IFS= read -r pat; do
         [[ -z "$pat" ]] && continue
         c="${pat//\{dir\}/$dir}"; c="${c//\{stem\}/$stem}"; c="${c//\{ext\}/$ext}"; c="${c#./}"
         [[ -f "$c" ]] && { target="$c"; break; }
       done < <(sp_cfg_arr '.test_name_patterns')
       if [[ -z "$target" ]]; then
         while IFS= read -r t; do
           [[ -z "$t" || ! -d "$t" ]] && continue
           hit=$(find "$t" -maxdepth 4 -type f \( -name "test_${stem}.*" -o -name "${stem}_test.*" \
                  -o -name "${stem}.test.*" -o -name "${stem}.spec.*" \) -print -quit 2>/dev/null)
           [[ -n "$hit" ]] && { target="$hit"; break; }
         done < <(sp_cfg_arr '.test_roots')
       fi ;;
  esac
  if [[ -n "$target" ]]; then
    if out=$(run_cmd "$T_TIMEOUT" "$tf" "$target"); then
      report+=$'\n[test] '"$target"' passing'
    else
      failed=1; report+=$'\n[test] FAILED ('"$target"$'):\n'"$(tail -n "$MAXL" <<<"$out")"
    fi
  else
    report+=$'\n[test] no test file resolved for '"$rel"
  fi
fi

[[ -n "$report" ]] || exit 0
report=$(printf '%s' "$report" | head -c 6000)

# Suppress a byte-identical repeat for the same file: re-injecting an unchanged
# 40-line failure on every retry of the same fix is pure token cost.
sig="$STATE/.last-report.$(printf '%s' "$rel" | tr -c 'A-Za-z0-9' '_')"
if [[ -f "$sig" ]] && [[ "$(cat "$sig" 2>/dev/null)" == "$report" ]]; then
  jq -n '{hookSpecificOutput:{hookEventName:"PostToolUse",
    additionalContext:"Automated checks: unchanged since the previous edit to this file (same result, suppressed)."}}'
  exit 0
fi
printf '%s' "$report" > "$sig" 2>/dev/null || true

if [[ $failed -eq 1 ]]; then
  jq -n --arg ctx "$report" '{hookSpecificOutput:{hookEventName:"PostToolUse",
    additionalContext:("AUTOMATED CHECKS FAILED after this edit. Fix before the next module; these already ran, do not re-run them." + $ctx),
    systemMessage:"spec-pipeline: checks failed"}}'
else
  jq -n --arg ctx "$report" '{hookSpecificOutput:{hookEventName:"PostToolUse",
    additionalContext:("Automated checks:" + $ctx)}}'
fi
