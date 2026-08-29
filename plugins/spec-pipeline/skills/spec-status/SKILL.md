---
name: spec-status
description: Show the state of the current spec-pipeline build — manifest validation, which modules are done, blocked, or next, and what is standing between here and Definition of Done. Use to check progress, decide whether to resume, or diagnose a stalled build.
argument-hint: [path to manifest]
allowed-tools: Read, Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(python3 ${CLAUDE_PLUGIN_ROOT}/scripts/* *)
---

# Build status

```!
bash ${CLAUDE_PLUGIN_ROOT}/scripts/sp-context.sh build "$ARGUMENTS"
```

Read the block above and tell the user, in a few lines:

1. Whether a build is in flight, and which module is next.
2. Any manifest errors — these block the build entirely and are fixed with `/master-spec <feature> --update`, not by hand-editing the manifest.
3. Blocked modules, with the upstream cause distinguished from the modules blocked only by cascade.
4. The single next action: resume with `/build-spec <manifest>`, fix the manifest, or — if the cursor says `COMPLETE` — merge or discard the worktree.

If a product manifest exists, lead with product-level progress — how many features are `pending`, `specced`, `built` — and name the next feature to spec, before the module-level detail.

If no build is in progress and no manifest was given, say so and point at `/product-spec` when there is no product manifest, or `/master-spec --feature <id>` when there is. Do not start a build from this skill.
