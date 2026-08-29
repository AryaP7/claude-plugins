#!/usr/bin/env bash
# Prints a compact context block for injection into a SKILL.md via !`...`.
# ALWAYS exits 0: a non-zero exit from an injected command aborts the entire
# skill invocation, and Claude never sees the skill body at all.
#   sp-context.sh spec     -- stack + existing specs
#   sp-context.sh build    -- stack + manifest validation + build cursor
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/sp-common.sh" 2>/dev/null || true
trap 'exit 0' ERR
mode="${1:-spec}"; shift || true
ROOT="$(sp_project_dir 2>/dev/null || pwd)"; cd "$ROOT" 2>/dev/null || true

command -v jq >/dev/null 2>&1 || { echo "SETUP: jq is not installed. Hooks and state tracking are disabled until it is. Tell the user before proceeding."; exit 0; }

cfg="$ROOT/.claude/spec-pipeline.json"
[[ -f "$cfg" ]] || bash "$DIR/detect-stack.sh" >/dev/null 2>&1 || true
if [[ -f "$cfg" ]]; then
  echo "stack: $(jq -r '.stack' "$cfg")  |  typecheck: $(jq -r '.typecheck_cmd // "none"' "$cfg")  |  tests: $(jq -r '.test_all_cmd // "none"' "$cfg") (reporter: $(jq -r '.test_reporter // "none"' "$cfg"))"
  [[ "$(jq -r '.stack' "$cfg")" == "unknown" ]] && echo "WARNING: stack not detected. The test-first hook and check hook will no-op until .claude/spec-pipeline.json is filled in."
else
  echo "stack: unconfigured"
fi

# product-level progress, shown in every mode when a product manifest exists
pm="$ROOT/docs/product/product.manifest.json"
if [[ -f "$pm" ]]; then
  echo "product: $(jq -r '.product // "?"' "$pm")  |  features: $(jq -r '[.features[]|.spec_status] | group_by(.) | map("\(.[0]): \(length)") | join(", ")' "$pm" 2>/dev/null || echo '?')"
fi

case "$mode" in
  product)
    if [[ -f "$pm" ]]; then
      echo "--- product validation ---"
      python3 "$DIR/validate-product.py" "$pm" 2>&1 | tail -25 || true
      echo "--- next unspecced feature ---"
      jq -r '.build_order[] as $f | .features[] | select(.id==$f and .spec_status=="pending") | "\(.id) \(.name) [\(.priority)] -> /master-spec --feature \(.id)"' "$pm" 2>/dev/null | head -3 || true
    else
      echo "no product manifest yet -- this run creates docs/product/product.manifest.json"
    fi
    ;;
  spec)
    echo "existing specs: $(ls docs/specs/*.md 2>/dev/null | tr '\n' ' ' | sed 's/ $//' || true)"
    if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      br=$(git symbolic-ref --short HEAD 2>/dev/null || echo detached)
      echo "git: $br ($(git status --porcelain 2>/dev/null | wc -l | tr -d ' ') uncommitted)"
    else
      echo "git: not a repository -- /build-spec needs one (worktree isolation and per-module commits)"
    fi
    ;;
  build)
    man="${1:-}"
    [[ -z "$man" ]] && man=$(bash "$DIR/spec-state.sh" show 2>/dev/null | jq -r '.manifest // empty' 2>/dev/null)
    if [[ -n "$man" && -f "$man" ]]; then
      echo "manifest: $man"
      echo "--- manifest validation ---"
      python3 "$DIR/validate-manifest.py" "$man" 2>&1 | tail -25 || true
      echo "--- build cursor ---"
      bash "$DIR/spec-state.sh" show 2>/dev/null | jq -c '{status, completed: (.completed_modules//[]|length), blocked: (.blocked//{}|keys), retries: .failed_retries}' 2>/dev/null || echo "no build in progress"
      echo "next module: $(bash "$DIR/spec-state.sh" current 2>/dev/null || true)"
    else
      echo "manifest: NOT FOUND at '${man:-<none given>}' -- run /master-spec first, or pass the correct path."
    fi
    ;;
esac
exit 0
