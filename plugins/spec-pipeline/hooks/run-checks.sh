#!/usr/bin/env bash
# PostToolUse(Write|Edit): runs typecheck + the edited file's test, feeds results back.
#
# v2 bugs this fixes:
#  - emitted {"decision":"block"}; PostToolUse cannot block, so that was a no-op
#    dressed as enforcement. Now it reports honestly via additionalContext.
#  - ran a full `npx tsc --noEmit` after EVERY edit with no timeout, on any file.
#    Now: extension-filtered, timeout-bounded, incremental where supported, and
#    debounced so a burst of edits triggers one typecheck.
#  - dumped whole compiler logs into context. Now errors for the edited file come
#    first and the rest is collapsed to a count.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/../scripts/sp-common.sh"

command -v jq >/dev/null 2>&1 || exit 0
[[ "$(sp_cfg '.enabled' 'true')" == "true" ]] || exit 0
sp_build_active || exit 0

input=$(cat)
file_path=$(jq -r '.tool_input.file_path // .tool_input.path // empty' <<<"$input")
[[ -n "$file_path" ]] || exit 0

ROOT="$(sp_project_dir)"; cd "$ROOT" || exit 0
rel="${file_path#"$ROOT"/}"
base=$(basename -- "$rel"); ext="${base##*.}"; stem="${base%.*}"; dir=$(dirname -- "$rel")

relevant=0
while IFS= read -r e; do [[ "$ext" == "$e" ]] && { relevant=1; break; }; done < <(sp_cfg_arr '.source_exts')
[[ $relevant -eq 1 ]] || exit 0

STATE="$(sp_state_dir)"; mkdir -p "$STATE"
MAXL=$(sp_cfg '.max_report_lines' '40')
TC_TIMEOUT=$(sp_cfg '.typecheck_timeout' '120')
T_TIMEOUT=$(sp_cfg '.test_timeout' '180')
run() { if command -v timeout >/dev/null 2>&1; then timeout "$1" bash -c "$2" 2>&1; else bash -c "$2" 2>&1; fi; }

report=""; failed=0

# ---- typecheck (debounced: at most once every 20s across a burst of edits) ----
tc=$(sp_cfg '.typecheck_cmd' '')
tc_req=$(sp_cfg '.typecheck_requires' '')
# A config generated once can outlive the file its command needs (tsconfig.json
# deleted, project restructured). Without this guard the compiler prints its help
# text, exits non-zero, and 40 lines of usage land in context as a "failure".
if [[ -n "$tc_req" && ! -e "$ROOT/$tc_req" ]]; then
  report+=$'\n[typecheck] skipped: '"$tc_req"$' not found (typecheck_cmd in .claude/spec-pipeline.json expects it; re-run detect-stack.sh --force if the project layout changed)'
  tc=""
fi
if [[ -n "$tc" ]]; then
  stampf="$STATE/.last-typecheck"; now=$(date +%s); last=0
  [[ -f "$stampf" ]] && last=$(cat "$stampf" 2>/dev/null || echo 0)
  cachef="$STATE/.typecheck-result"
  if (( now - last < 20 )) && [[ -f "$cachef" ]]; then
    report+=$'\n[typecheck] (cached <20s) '"$(head -1 "$cachef")"
    grep -q '^FAILED' "$cachef" && failed=1
  else
    cmd="${tc//\{file\}/$rel}"
    if out=$(run "$TC_TIMEOUT" "$cmd"); then
      echo "clean" > "$cachef"; report+=$'\n[typecheck] clean'
    else
      failed=1
      mine=$(grep -F -- "$rel" <<<"$out" | head -n "$MAXL")
      others=$(grep -vF -- "$rel" <<<"$out" | grep -cE 'error|Error' || true)
      if [[ -n "$mine" ]]; then
        report+=$'\n[typecheck] FAILED in this file:\n'"$mine"
      else
        report+=$'\n[typecheck] FAILED (no errors in this file):\n'"$(head -n "$MAXL" <<<"$out")"
      fi
      [[ "$others" -gt 0 ]] && report+=$'\n[typecheck] + '"$others"' error line(s) in other files (expected mid-build if their modules are not written yet; ignore unless this module depends on them).'
      echo "FAILED" > "$cachef"
    fi
    echo "$now" > "$stampf"
  fi
fi

# ---- the edited file's own test ----
tf=$(sp_cfg '.test_file_cmd' '')
if [[ -n "$tf" ]]; then
  target=""
  case "$rel" in
    *.test.*|*.spec.*|*/test_*|*_test.*) target="$rel" ;;
    *) while IFS= read -r pat; do
         [[ -z "$pat" ]] && continue
         c="${pat//\{dir\}/$dir}"; c="${c//\{stem\}/$stem}"; c="${c//\{ext\}/$ext}"; c="${c#./}"
         [[ -f "$c" ]] && { target="$c"; break; }
       done < <(sp_cfg_arr '.test_name_patterns') ;;
  esac
  if [[ -n "$target" ]]; then
    cmd="${tf//\{file\}/$target}"
    if out=$(run "$T_TIMEOUT" "$cmd"); then
      report+=$'\n[test] '"$target"' passing'
    else
      failed=1
      report+=$'\n[test] FAILED ('"$target"$'):\n'"$(tail -n "$MAXL" <<<"$out")"
    fi
  else
    report+=$'\n[test] no test file resolved for '"$rel"
  fi
fi

[[ -n "$report" ]] || exit 0
report=$(printf '%s' "$report" | head -c 6000)

if [[ $failed -eq 1 ]]; then
  jq -n --arg ctx "$report" '{
    hookSpecificOutput: {
      hookEventName: "PostToolUse",
      additionalContext: ("AUTOMATED CHECKS FAILED after this edit. Fix before moving to the next module; do not re-run these commands yourself, this hook already ran them." + $ctx),
      systemMessage: "spec-pipeline: checks failed"
    }
  }'
else
  jq -n --arg ctx "$report" '{
    hookSpecificOutput: { hookEventName: "PostToolUse", additionalContext: ("Automated checks:" + $ctx) }
  }'
fi
