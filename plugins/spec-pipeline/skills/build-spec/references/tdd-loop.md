# The per-module loop in full

## Phase 1 — Ground

Read the module's manifest entry. Then load *only* its spec sections:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/spec-slice.sh docs/specs/<slug>.md "## 2. DATA CONTRACTS & SCHEMAS" "## 4. API CONTRACTS"
```

Confirm every `depends_on` id is already in `completed_modules`. If one is not, you are out of order — stop and rebuild the order from `build_order`.

## Phase 2 — Types first

Write types, schemas, and persistence models to a path matched by
`exempt_path_patterns` in `.claude/spec-pipeline.json` (`types/`, `schemas/`,
`models/` by default). These are exempt from the test-first gate because they
express structure, not behavior. Typecheck must be clean before you continue —
downstream type errors are the single largest source of wasted retries.

## Phase 3 — Test first, for real

One test per `bdd_scenarios` entry. The test name must contain the scenario
string **verbatim**, because `dod-verify.py` matches on it:

```ts
it("Reject forged session token", async () => {
  // Given a session cookie signed with an unknown key
  // When the client calls GET /api/me
  // Then the response is 401 and no session row is created
});
```

Assert the Then clause's observable outcome *and* its state change. A test that
only checks a status code while the spec also promises "no session row is
created" leaves half the requirement unverified — and `dod-verify.py` will
happily pass it, so the discipline has to be yours here.

Run the test and watch it fail for the right reason before implementing. A test
that passes against no implementation is testing nothing.

## Phase 4 — Implement

Complete code only. Forbidden, and treated as build failures:

- `// TODO`, `# TODO`, `panic!("todo")`
- `throw new Error("Not implemented")`, `raise NotImplementedError`
- returning a hardcoded value that happens to satisfy the test
- commenting out an assertion to get to green

The `PostToolUse` hook runs the typecheck and this module's test after every
write and hands you the result. Read it. Do not re-run the same commands — that
is duplicated latency on every single edit.

Typecheck errors in *other* files are expected mid-build when their modules
aren't written yet; the hook separates errors in your file from the rest for
exactly this reason. Only act on errors in the file you just touched, unless
this module depends on the file that is erroring.

## Phase 5 — Green, commit, advance

```bash
git add -A && git commit -m "feat(<module-id>): <scenario names> passing"
bash ${CLAUDE_PLUGIN_ROOT}/scripts/spec-state.sh done <module-id>
```

The commit log is the rollback mechanism. The cursor file is only a resume
pointer — it lives in the shared git directory so it outlives this worktree.

## Phase 6 — Failure handling

```bash
bash ${CLAUDE_PLUGIN_ROOT}/scripts/spec-state.sh fail <module-id>   # prints the new count
```

Analyze the actual error before editing. Three failed fixes is the cap:

```bash
git reset --hard HEAD              # back to the last green commit
bash ${CLAUDE_PLUGIN_ROOT}/scripts/spec-state.sh block <module-id> "3 failed attempts: <one-line reason>"
```

`block` cascades to every module transitively depending on this one, so the
report names the whole blocked subgraph rather than one symptom. Halt there.
Building a dependent on top of a broken dependency is how a manifest-driven
build turns into an afternoon of debugging generated code.

## What "done" means

`dod-verify.py <manifest>` runs the suite with a machine-readable reporter,
collects the names of tests that *passed*, and checks each MUST against them.

| Exit | Meaning | What to do |
|---|---|---|
| 0 | every MUST has a passing test | report complete, quote the output |
| 1 | gaps, or tests failing | go back to Phase 3 for the named MUSTs |
| 2 | could not parse the runner's output | **not a pass.** Say so plainly and fix `test_json_cmd` / `test_reporter` in `.claude/spec-pipeline.json` |
