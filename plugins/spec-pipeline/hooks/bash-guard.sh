#!/usr/bin/env bash
# Bash mutation guard.
#
# The Write/Edit gate covers one write path. An agent holding Bash can write an
# implementation file through a redirect, a heredoc, sed -i, python -c, or a git
# checkout, and PreToolUse on Write|Edit never fires. This closes that hole as far
# as the hook model allows:
#
#   pre   PreToolUse(Bash)   -- DENY commands that target the files arming the gates,
#                               then fingerprint every source file.
#   post  PostToolUse(Bash)  -- re-fingerprint, diff, and record any source file that
#                               was created or modified without a valid test.
#
# PostToolUse cannot block (the command already ran), so detection alone would be
# advisory. The teeth are downstream: `spec-state.sh finish` and `dod-verify.py`
# REFUSE while the mutation ledger holds unresolved entries. A Bash bypass therefore
# cannot reach a COMPLETE build or a passing Definition of Done -- it is converted
# from an undetectable bypass into one that blocks at the commit gate.
#
# A file whose content matches HEAD is never a violation: it was already gated before
# it was committed. That is what keeps `git reset --hard`, `git checkout --`, `git
# stash pop` and branch switches from firing falsely during the normal retry path.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if ! source "$DIR/../scripts/sp-common.sh" 2>/dev/null; then exit 0; fi
command -v jq >/dev/null 2>&1 || exit 0

MODE="${1:-post}"
input=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
[[ -n "$cmd" ]] || exit 0

[[ "$(sp_cfg '.enabled' 'true')" == "true" ]] || exit 0

# Resolve the tree this command will act in. cd inside the command wins over cwd,
# so a command that cds into the worktree is checked against the worktree.
target_dir="$(pwd)"
if [[ "$cmd" =~ cd[[:space:]]+\"?\'?([^\;\&\|\"\']+) ]]; then
  cand="${BASH_REMATCH[1]}"; cand="${cand%\"}"; cand="${cand%\'}"
  [[ -d "$cand" ]] && target_dir="$cand"
fi
ROOT="$(sp_tree_for "$target_dir/.")"
sp_build_active "$ROOT" || exit 0

STATE="$(sp_state_dir "$ROOT")"; mkdir -p "$STATE" 2>/dev/null || exit 0
SNAP="$STATE/.bash-snapshot"
LEDGER="$(sp_mutations_file "$ROOT")"

# --------------------------------------------------------------------------
# PRE: deny commands aimed at the files that arm the gates
# --------------------------------------------------------------------------
if [[ "$MODE" == "pre" ]]; then
  # Only flag a protected path when the command plausibly WRITES it. Reading the
  # config (cat/jq/grep) stays allowed -- the skills legitimately do that.
  if grep -Eq '(spec-pipeline\.json|spec-pipeline/(active|dod|bash-mutations)\.json)' <<<"$cmd"; then
    if grep -Eq '(>|>>|\btee\b|\bsed\b[^|]*-i|\bmv\b|\bcp\b|\brm\b|\btruncate\b|\bdd\b|python[0-9]*[[:space:]]+-c|node[[:space:]]+-e|\bjq\b[^|]*>)' <<<"$cmd"; then
      sp_deny "PROTECTED FILE: this command writes a file that arms the spec-pipeline gates (.claude/spec-pipeline.json or the build state). Those cannot be modified from inside a build. If the stack configuration is genuinely wrong, stop and tell the user what needs to change."
    fi
  fi
  # Rolling baseline: before overwriting the snapshot, sweep for anything that
  # landed since the last post ran -- a backgrounded or detached write completes
  # after PostToolUse samples, so it is caught on the NEXT command instead of never.
  if [[ -f "$SNAP" ]]; then
    LATE=$(mktemp); sp_source_state "$ROOT" > "$LATE" 2>/dev/null || true
    comm -13 <(sort "$SNAP") <(sort "$LATE") | cut -f1 > "$STATE/.late-arrivals" 2>/dev/null || true
    rm -f "$LATE"
  fi
  sp_source_state "$ROOT" > "$SNAP" 2>/dev/null || true
  exit 0
fi

# --------------------------------------------------------------------------
# POST: diff the fingerprint and record ungated mutations
# --------------------------------------------------------------------------
[[ -f "$SNAP" ]] || exit 0
NOW=$(mktemp); sp_source_state "$ROOT" > "$NOW" 2>/dev/null || { rm -f "$NOW"; exit 0; }

changed=$(comm -13 <(sort "$SNAP") <(sort "$NOW") | cut -f1 | sort -u)
# files that disappeared: deleting an implementation is a mutation too
gone=$(comm -23 <(sort "$SNAP") <(sort "$NOW") | cut -f1 | sort -u)
# Advance the baseline to the post-command state. Without this, whatever this command
# created is still "new" relative to the stale snapshot and gets re-reported on the
# NEXT command -- which flagged unrelated build output as a source mutation.
cp -f "$NOW" "$SNAP" 2>/dev/null || true
rm -f "$NOW"
# fold in anything that landed after the previous command's post hook
if [[ -s "$STATE/.late-arrivals" ]]; then
  changed=$(printf '%s\n%s' "$changed" "$(cat "$STATE/.late-arrivals")" | sed '/^$/d' | sort -u)
  : > "$STATE/.late-arrivals"
fi
# a pure deletion adds nothing, so this must consider both directions
[[ -n "$changed" || -n "$gone" ]] || exit 0

violations=""; checked=0; seen_outside=""
while IFS= read -r rel_esc; do
  [[ -z "$rel_esc" ]] && continue
  # paths are escaped in the fingerprint; decode before touching the filesystem
  # a source file living outside every configured root: not gated at all
  if [[ "$rel_esc" == OUTSIDE:* ]]; then
    od=$(printf '%b' "${rel_esc#OUTSIDE:}"); od="${od%%/*}"
    case "$seen_outside" in *"|$od|"*) continue ;; esac
    seen_outside="${seen_outside}|$od|"
    violations+="$od/"$'\t'"source files live in '$od/', which is not a configured source root, so the test-first gate never sees them. Add '$od' to source_roots in .claude/spec-pipeline.json (or re-run detect-stack.sh --force)."$'\n'
    continue
  fi
  rel=$(printf '%b' "${rel_esc//\\\\/\\}")
  checked=$((checked+1))
  # a symlink appearing inside a source root is always worth recording: it can
  # point an implementation in from outside the gated tree
  if [[ -L "$ROOT/$rel" ]]; then
    violations+="$rel_esc"$'\t'"a symlink was created inside a source root; the file it points at is not gated by the test-first hook"$'\n'
    continue
  fi
  [[ -f "$ROOT/$rel" ]] || continue
  # A file identical to its committed state was already gated before it was
  # committed, so restoring it is not a violation -- this is what keeps
  # git reset/checkout/stash on the retry path from firing falsely.
  #
  # `git diff HEAD -- <path>` reports NO difference for an UNTRACKED file, so it
  # must not be used alone: a newly created file would look already-verified.
  if git -C "$ROOT" rev-parse --verify HEAD >/dev/null 2>&1; then
    if git -C "$ROOT" ls-files --error-unmatch -- "$rel" >/dev/null 2>&1; then
      git -C "$ROOT" diff --quiet HEAD -- "$rel" 2>/dev/null && continue
    fi
  fi
  reason=$(sp_gate_reason "$ROOT" "$rel") || continue
  reason=${reason//$'\n'/ }          # the reason embeds the path; keep the record one line
  violations+="$rel_esc"$'\t'"$reason"$'\n'
done <<< "$changed"

# deletions of gated implementation files
while IFS= read -r g_esc; do
  [[ -z "$g_esc" || "$g_esc" == OUTSIDE:* ]] && continue
  g=$(printf '%b' "${g_esc//\\\\/\\}")
  [[ -f "$ROOT/$g" ]] && continue
  # only implementation files: deleting a test, a type file or a fixture is not this
  sp_is_gated_path "$g" || continue
  if git -C "$ROOT" rev-parse --verify HEAD >/dev/null 2>&1 && \
     git -C "$ROOT" ls-files --error-unmatch -- "$g" >/dev/null 2>&1; then
    violations+="$g_esc"$'\t'"a tracked implementation file was deleted from the shell; if that is intended, remove its test and its module entry from the manifest too"$'\n'
  fi
done <<< "$gone"

[[ -n "$violations" ]] || exit 0

# Append to the ledger that spec-state.sh finish and dod-verify.py read.
tmp=$(mktemp "$STATE/.mut.XXXXXX")
[[ -f "$LEDGER" ]] || echo '{"unresolved":[]}' > "$LEDGER"
jq --arg cmd "$cmd" --arg at "$(date -u +%FT%TZ)" --arg v "$violations" '
  .unresolved = ((.unresolved // []) + (
     $v | rtrimstr("\n") | split("\n") | map(select(length>0) | split("\t") |
       {file: .[0], reason: .[1], command: $cmd, at: $at})
  )) | .unresolved |= (group_by(.file) | map(.[0]))
' "$LEDGER" > "$tmp" 2>/dev/null && mv -f "$tmp" "$LEDGER"
rm -f "$tmp" 2>/dev/null || true

n=$(jq -r '(.unresolved // []) | length' "$LEDGER" 2>/dev/null || echo "?")
list=$(printf '%s' "$violations" | head -10 | awk -F'\t' '{print "  - " $1 ": " $2}')

jq -n --arg list "$list" --arg n "$n" '{
  hookSpecificOutput: {
    hookEventName: "PostToolUse",
    additionalContext: ("UNGATED MUTATION DETECTED. This Bash command modified implementation " +
      "file(s) that have no valid test. The test-first gate covers Write and Edit; writing through " +
      "the shell bypasses it, so the change was recorded instead of blocked:\n" + $list +
      "\n\nThis is now recorded in the build ledger (" + $n + " unresolved). `spec-state.sh finish` " +
      "and `dod-verify.py` will REFUSE until it is cleared. Resolve it by writing the missing test " +
      "and re-running the module, or by reverting the file with `git checkout -- <path>`. Do not " +
      "edit the ledger."),
    systemMessage: ("spec-pipeline: " + $n + " ungated Bash mutation(s)")
  }
}'
exit 0
