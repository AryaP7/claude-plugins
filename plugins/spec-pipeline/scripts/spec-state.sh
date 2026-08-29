#!/usr/bin/env bash
# Durable build cursor. Lives in the COMMON git dir, so it survives deletion of
# the isolated worktree the build runs in (v2 kept it inside the worktree, where
# it died with the thing it was supposed to help you recover from).
#
#   spec-state.sh init <manifest>       start/resume a build
#   spec-state.sh show                  print current state (or "{}")
#   spec-state.sh done <module>         mark a module complete
#   spec-state.sh fail <module>         increment retry counter, print the count
#   spec-state.sh block <module> <why>  mark blocked + cascade to dependents
#   spec-state.sh finish                mark build COMPLETE (disarms the hooks)
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/sp-common.sh"
sp_require_jq || exit 1
S="$(sp_state_dir)"; mkdir -p "$S"; F="$S/active.json"
cmd="${1:-show}"

case "$cmd" in
  init)
    man="${2:?manifest path required}"
    jq -n --arg m "$man" --arg t "$(date -u +%FT%TZ)" \
      '{status:"IN_PROGRESS", manifest:$m, started:$t, completed_modules:[], failed_retries:{}, blocked:{}, current:null}' > "$F"
    cat "$F" ;;
  show) [[ -f "$F" ]] && cat "$F" || echo '{}' ;;
  current)
    man=$(jq -r '.manifest // empty' "$F" 2>/dev/null)
    [[ -f "$man" ]] || { echo ""; exit 0; }
    jq -r --slurpfile s "$F" '
      .build_order[] as $m
      | select(($s[0].completed_modules // []) | index($m) | not)
      | select((($s[0].blocked // {}) | has($m)) | not)
      | $m' "$man" | head -1 ;;
  done)
    m="${2:?module}"; tmp=$(mktemp)
    jq --arg m "$m" '.completed_modules = ((.completed_modules // []) + [$m] | unique)
                     | .failed_retries[$m] = 0 | .current = null' "$F" > "$tmp" && mv "$tmp" "$F"; cat "$F" ;;
  fail)
    m="${2:?module}"; tmp=$(mktemp)
    jq --arg m "$m" '.failed_retries[$m] = ((.failed_retries[$m] // 0) + 1)' "$F" > "$tmp" && mv "$tmp" "$F"
    jq -r --arg m "$m" '.failed_retries[$m]' "$F" ;;
  block)
    m="${2:?module}"; why="${3:-retry cap reached}"; man=$(jq -r '.manifest // empty' "$F")
    tmp=$(mktemp); jq --arg m "$m" --arg w "$why" '.blocked[$m] = $w' "$F" > "$tmp" && mv "$tmp" "$F"
    # cascade: anything transitively depending on a blocked module is blocked too
    if [[ -f "$man" ]]; then
      for _ in 1 2 3 4 5 6 7 8; do
        deps=$(jq -r --slurpfile s "$F" '
          ($s[0].blocked // {}) as $bl
          | [ .modules[] | . as $m
              | select(($bl | has($m.id)) | not)
              | select(($m.depends_on // []) | any(. as $d | $bl | has($d)))
              | $m.id ] | .[]' "$man")
        [[ -z "$deps" ]] && break
        while read -r d; do [[ -z "$d" ]] && continue
          tmp=$(mktemp); jq --arg m "$d" --arg w "blocked by upstream module" '.blocked[$m]=$w' "$F" > "$tmp" && mv "$tmp" "$F"
        done <<< "$deps"
      done
    fi
    cat "$F" ;;
  finish)
    tmp=$(mktemp); jq '.status = "COMPLETE" | .finished = (now|todate)' "$F" > "$tmp" && mv "$tmp" "$F"; cat "$F" ;;
  *) echo "unknown command: $cmd" >&2; exit 1 ;;
esac
