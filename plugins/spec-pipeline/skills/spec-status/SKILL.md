---
name: spec-status
description: Show where the whole pipeline stands — product, scope, architecture, specs and the current build — plus any broken links in the traceability chain and the single next action. Use to check progress, resume after a break, or start cold in a fresh session.
when_to_use: Checking progress; resuming work; a fresh session with no conversation history; diagnosing a stalled build or a broken product-to-code link.
argument-hint: "[--full]"
allowed-tools: Read, Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(python3 ${CLAUDE_PLUGIN_ROOT}/scripts/* *)
---

# Pipeline status

## Position
```!
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/ctx.py summary --max-bytes 2000
```

## Broken links
```!
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/trace.py 2>&1 | head -30 || true
```

Read both blocks and tell the user, in a few lines:

1. **Where the pipeline is** — which layers exist, and the next action. This block is generated from files on disk, not from conversation history, so it is correct in a fresh session with no context.
2. **Broken links, by layer.** Architecture breaks before `/architect` has run are expected — say so rather than reporting them as failures.
3. **The build**, if one is in flight: next module, anything blocked, and whether a passing DoD receipt exists.
4. **One next command**, not a menu.

Route by what is missing: no product → `/discover`; product but no features → `/scope`; features but no components → `/architect`; a `pending` feature → `/master-spec --feature <id>`; a `specced` feature → `/build-spec <manifest>`; a COMPLETE build → merge or discard the worktree.

With `--full`, also run `python3 ${CLAUDE_PLUGIN_ROOT}/scripts/ctx.py queue` and show the whole build queue.

Never start a build from this skill. It is read-only by design — it does not even create the stack config.
