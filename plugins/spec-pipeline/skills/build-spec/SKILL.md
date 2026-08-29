---
name: build-spec
description: Executes a master-spec manifest test-first inside an isolated git worktree, with the test-first order and per-edit checks enforced by hooks rather than by memory, and a Definition-of-Done gate that runs the suite instead of trusting a summary.
argument-hint: <path to manifest, e.g. docs/specs/user-authentication.manifest.json>
context: fork
agent: build-engineer
background: false
disable-model-invocation: true
allowed-tools: Read, Write, Edit, Glob, Grep, Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(python3 ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(npm *), Bash(npx *), Bash(pnpm *), Bash(yarn *), Bash(python *), Bash(python3 *), Bash(pytest *), Bash(go *), Bash(cargo *), Bash(git *)
---

# TDD Execution Engine

## Preflight
```!
bash ${CLAUDE_PLUGIN_ROOT}/scripts/sp-context.sh build "$ARGUMENTS"
```

Manifest: `$ARGUMENTS`. You run as `build-engineer` in an isolated git worktree — nothing here touches the caller's branch until they merge it.

**If the preflight above reports manifest errors, stop.** Report them and tell the user to re-run `/master-spec <feature> --update`. Do not build against a manifest that fails validation, and do not fix the manifest yourself — it is the spec's output, not yours.

## Start
```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/spec-state.sh init "$ARGUMENTS"
```

This arms the hooks and writes the build cursor into the shared git directory, so it survives deleting this worktree.

**If it exits 2, a build is already in progress — that is not an error to route around.** Resume it: build the module printed by `spec-state.sh current`. Pass `--force` only when the user has explicitly said to discard the previous cursor.

## Loop

Build strictly in the manifest's `build_order`, one module at a time. Full procedure: [references/tdd-loop.md](references/tdd-loop.md) — read it before the first module.

Per module, in order:

1. **Ground** — `python3 ${CLAUDE_PLUGIN_ROOT}/scripts/ctx.py module <module-id> $ARGUMENTS` returns that module's requirements, scenarios, governing decisions and the spec sections to read — cached, capped, and scoped to this module alone. Use `spec-slice.sh` only if you need a section's full prose. Never load the whole spec.
2. **Types** — write types/schemas to an exempt path. Typecheck clean before continuing.
3. **Test** — one test per `bdd_scenarios` entry, named with the scenario string verbatim, asserting its Given/When/Then. The `PreToolUse` hook denies the implementation write until this file exists.
4. **Implement** — complete code. `TODO`, `NotImplemented`, and stub returns are build failures, not progress.
5. **Read the hook output** — `PostToolUse` already ran the typecheck and this module's test after your edit. Use its result; do not re-run those commands yourself.
6. **Commit** — on green: `git add -A && git commit -m "feat(<module>): <scenarios> passing"`, then `spec-state.sh done <module>`.

## Finish

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/dod-verify.py "$ARGUMENTS" && \
bash ${CLAUDE_PLUGIN_ROOT}/scripts/spec-state.sh finish
```

`dod-verify.py` runs the suite, matches actually-passing test names against every MUST, and writes a receipt. `spec-state.sh finish` **refuses** unless every module in `build_order` is complete, nothing is blocked, and that receipt records a pass — so a failed DoD cannot produce a COMPLETE build. Exit 2 means it could not parse the runner: **not** a pass.

Quote the output rather than summarising it. Then mark the feature built in `docs/product/scope.manifest.json` (`spec_status: "built"`) if this spec came from one, and run `trace.py` to confirm the chain closes.

Then tell the user how to land the work: the worktree path, the commits in it, and that deleting the worktree discards everything if they would rather start over.

## Standing rules

- **Retry cap: 3 per module.** `spec-state.sh fail <module>` after each failed fix. On the third, `spec-state.sh block <module> "<reason>"`, which cascades the block to every dependent module, then halt and report all blocked modules together — not just the one that broke.
- **Never evade a hook.** If the test-first gate denies a write, write the test. Renaming the file to dodge the pattern is the one unrecoverable failure mode of this pipeline.
- **No phantom imports.** Check the dependency manifest before importing; install explicitly.
- **Nothing is done until `dod-verify.py` says so.** Your own end-of-build summary is not evidence.
