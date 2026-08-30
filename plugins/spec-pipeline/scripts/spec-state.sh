#!/usr/bin/env bash
# Durable build cursor and the gates around it.
#
# v3 bugs fixed: `init` wiped the cursor it existed to protect; `finish` set
# COMPLETE unconditionally (a failed DoD still produced a COMPLETE build, which
# then disarmed both hooks); the retry cap was prose only; writes were unlocked
# and crossed filesystems; the cascade was capped at 8 hops.
#
#   init <manifest> [--force]   start a build (refuses to clobber one in progress)
#   resume                      print the in-flight manifest, or empty
#   show | current              state / next buildable module
#   done <m> | fail <m>         advance; `fail` exits 3 at the retry cap
#   block <m> <why>             mark blocked and cascade to dependents
#   finish                      GATE: refuses unless complete, unblocked, DoD passed
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/sp-common.sh"
command -v jq >/dev/null 2>&1 || { echo "spec-state: jq is required" >&2; exit 1; }

S="$(sp_state_dir)"; mkdir -p "$S"
F="$S/active.json"; DODF="$S/dod.json"
CAP=$(sp_cfg '.retry_cap' '3')
cmd="${1:-show}"

# Atomic, locked write. tmp lives in the state dir so mv is a rename, not a copy.
write_state() { # write_state <jq-filter> [jq args...]
  local filter="$1"; shift
  local tmp; tmp=$(mktemp "$S/.active.XXXXXX")
  if command -v flock >/dev/null 2>&1; then
    ( flock 9
      jq "$@" "$filter" "$F" > "$tmp" && mv -f "$tmp" "$F"
    ) 9>"$S/.lock"
  else
    jq "$@" "$filter" "$F" > "$tmp" && mv -f "$tmp" "$F"
  fi
  rm -f "$tmp" 2>/dev/null || true
}
need_state() { [[ -f "$F" ]] || { echo "spec-state: no build in progress (run init)" >&2; exit 1; }; }

case "$cmd" in
  init)
    man="${2:?manifest path required}"; force="${3:-}"
    if [[ -f "$F" && "$(jq -r '.status // empty' "$F" 2>/dev/null)" == "IN_PROGRESS" && "$force" != "--force" ]]; then
      echo "spec-state: a build is already IN_PROGRESS for $(jq -r '.manifest' "$F")." >&2
      echo "Resume it (build the module printed by 'current'), or pass --force to discard its cursor." >&2
      jq -c '{status,manifest,completed:(.completed_modules//[]|length),blocked:(.blocked//{}|keys)}' "$F" >&2
      exit 2
    fi
    rm -f "$DODF" "$(sp_mutations_file)"
    jq -n --arg m "$man" --arg t "$(date -u +%FT%TZ)" \
      '{status:"IN_PROGRESS", manifest:$m, started:$t, completed_modules:[],
        failed_retries:{}, blocked:{}, current:null}' > "$F"
    cat "$F" ;;

  resume) [[ -f "$F" ]] && jq -r 'select(.status=="IN_PROGRESS").manifest // empty' "$F" || true ;;
  show)   [[ -f "$F" ]] && cat "$F" || echo '{}' ;;

  current)
    [[ -f "$F" ]] || { echo ""; exit 0; }
    man=$(jq -r '.manifest // empty' "$F" 2>/dev/null)
    [[ -f "$man" ]] || { echo ""; exit 0; }
    jq -r --slurpfile s "$F" '
      ($s[0].completed_modules // []) as $done | ($s[0].blocked // {}) as $bl
      | .build_order[] | select(($done | index(.)) | not) | select(($bl | has(.)) | not)' "$man" | head -1 ;;

  done)
    need_state; m="${2:?module}"
    n=$(jq -r --arg m "$m" '.failed_retries[$m] // 0' "$F")
    if (( n >= CAP )); then
      echo "spec-state: '$m' has $n failed attempts (cap $CAP) and must be blocked, not completed." >&2
      exit 3
    fi
    write_state '.completed_modules = ((.completed_modules // []) + [$m] | unique)
                 | .failed_retries[$m] = 0 | .current = null' --arg m "$m"
    cat "$F" ;;

  fail)
    need_state; m="${2:?module}"
    write_state '.failed_retries[$m] = ((.failed_retries[$m] // 0) + 1)' --arg m "$m"
    n=$(jq -r --arg m "$m" '.failed_retries[$m]' "$F")
    echo "$n"
    if (( n >= CAP )); then
      echo "spec-state: '$m' has reached the retry cap ($CAP). Reset to the last green commit and run: spec-state.sh block $m \"<reason>\"" >&2
      exit 3
    fi ;;

  block)
    need_state; m="${2:?module}"; why="${3:-retry cap reached}"
    man=$(jq -r '.manifest // empty' "$F")
    write_state '.blocked[$m] = $w' --arg m "$m" --arg w "$why"
    if [[ -f "$man" ]]; then
      total=$(jq -r '.modules | length' "$man" 2>/dev/null || echo 0)
      for ((i=0; i<total+1; i++)); do
        deps=$(jq -r --slurpfile s "$F" '
          ($s[0].blocked // {}) as $bl
          | [ .modules[] | . as $m | select(($bl | has($m.id)) | not)
              | select(($m.depends_on // []) | any(. as $d | $bl | has($d))) | $m.id ] | .[]' "$man")
        [[ -z "$deps" ]] && break
        while read -r d; do
          [[ -z "$d" ]] && continue
          write_state '.blocked[$m] = $w' --arg m "$d" --arg w "blocked by upstream module"
        done <<< "$deps"
      done
    fi
    cat "$F" ;;

  finish)
    need_state
    man=$(jq -r '.manifest // empty' "$F"); fail=0
    nblocked=$(jq -r '(.blocked // {}) | length' "$F")
    if (( nblocked > 0 )); then
      echo "REFUSED: $nblocked module(s) blocked: $(jq -r '(.blocked//{})|keys|join(", ")' "$F")" >&2; fail=1
    fi
    if [[ -f "$man" ]]; then
      missing=$(jq -r --slurpfile s "$F" '
        ($s[0].completed_modules // []) as $done
        | [ .build_order[] | select(($done | index(.)) | not) ] | join(", ")' "$man")
      if [[ -n "$missing" ]]; then echo "REFUSED: module(s) not completed: $missing" >&2; fail=1; fi
    else
      echo "REFUSED: manifest not readable at '$man'" >&2; fail=1
    fi
    MUT="$(sp_mutations_file)"
    if [[ -f "$MUT" ]]; then
      nmut=$(jq -r '(.unresolved // []) | length' "$MUT" 2>/dev/null || echo 0)
      if [[ "$nmut" =~ ^[0-9]+$ ]] && (( nmut > 0 )); then
        echo "REFUSED: $nmut ungated Bash mutation(s) unresolved:" >&2
        jq -r '(.unresolved // [])[] | "  - \(.file): \(.reason)"' "$MUT" >&2 2>/dev/null | head -10
        echo "  Write the missing test(s), or revert with 'git checkout -- <path>', then run: spec-state.sh clear-mutations <file>" >&2
        fail=1
      fi
    fi
    if [[ ! -f "$DODF" ]]; then
      echo "REFUSED: no Definition-of-Done receipt. Run dod-verify.py against the manifest first." >&2; fail=1
    elif [[ "$(jq -r '.ok // false' "$DODF" 2>/dev/null)" != "true" ]]; then
      echo "REFUSED: the DoD receipt records a failure (exit $(jq -r '.exit // "?"' "$DODF")). The build is not done." >&2; fail=1
    fi
    if (( fail )); then
      echo "Build remains IN_PROGRESS. The gates stay armed." >&2; exit 4
    fi
    write_state '.status = "COMPLETE" | .finished = $t' --arg t "$(date -u +%FT%TZ)"
    cat "$F" ;;

  mutations)
    MUT="$(sp_mutations_file)"
    [[ -f "$MUT" ]] && cat "$MUT" || echo '{"unresolved":[]}' ;;

  clear-mutations)
    # Only clears an entry that is now genuinely gated -- either the file has a
    # valid test, or it matches HEAD. It cannot be used to wave a violation through.
    MUT="$(sp_mutations_file)"; f="${2:-}"
    [[ -f "$MUT" ]] || { echo '{"unresolved":[]}'; exit 0; }
    ROOT="$(sp_project_dir)"
    keep=$(jq -c '(.unresolved // [])[]' "$MUT")
    out="[]"
    while IFS= read -r e; do
      [[ -z "$e" ]] && continue
      rel=$(jq -r '.file' <<<"$e")
      if [[ -n "$f" && "$rel" != "$f" ]]; then out=$(jq -c --argjson x "$e" '. + [$x]' <<<"$out"); continue; fi
      resolved=0
      if [[ ! -f "$ROOT/$rel" ]]; then resolved=1                       # reverted/deleted
      elif git -C "$ROOT" rev-parse --verify HEAD >/dev/null 2>&1 && \
           git -C "$ROOT" ls-files --error-unmatch -- "$rel" >/dev/null 2>&1 && \
           git -C "$ROOT" diff --quiet HEAD -- "$rel" 2>/dev/null; then resolved=1   # back to committed state
      elif ! sp_gate_reason "$ROOT" "$rel" >/dev/null; then resolved=1; fi           # now has a real test
      if (( resolved == 0 )); then
        echo "still unresolved: $rel ($(sp_gate_reason "$ROOT" "$rel"))" >&2
        out=$(jq -c --argjson x "$e" '. + [$x]' <<<"$out")
      fi
    done <<< "$keep"
    tmp=$(mktemp "$S/.mut.XXXXXX"); jq --argjson u "$out" '.unresolved = $u' "$MUT" > "$tmp" && mv -f "$tmp" "$MUT"
    cat "$MUT" ;;

  *) echo "unknown command: $cmd" >&2; exit 1 ;;
esac
