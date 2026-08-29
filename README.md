# claude-plugins

A Claude plugin marketplace. Works in **Cowork** and **Claude Code**.

## Install

**Cowork** — Customize → Plugins → **+** → Add marketplace → `AryaP7/claude-plugins`, then install `spec-pipeline`.

**Claude Code**
```
/plugin marketplace add AryaP7/claude-plugins
/plugin install spec-pipeline@claude-plugins
```

---

## spec-pipeline v4

Five layers, each with a deterministic gate, from a rough idea to committed code.

```
ROUGH IDEA
  /discover     PRODUCT       why, who, goals with measurable targets      → PRD.md + product.manifest.json
  /scope        PLANNING      features, MVP cut, dependency order          → scope.manifest.json + feature briefs
  /architect    ARCHITECTURE  components, ADRs, constraint conflicts       → architecture.md + decisions/ + manifest
  /master-spec  ENG SPEC      contracts, states, threats, MUSTs, scenarios → docs/specs/<slug>.{md,manifest.json}
  /build-spec   EXECUTION     test-first build in an isolated worktree     → commits + a DoD receipt
  /spec-status  —             where you are, what is broken, what is next
```

Each layer references the one above it by id, so one chain runs the whole way down:

```
goal → problem → feature → component → ADR → spec MUST → module → test → commit
```

`trace.py` walks that chain and reports every break. `bash tests/run.sh` proves it does.

### What is mechanically guaranteed

Every row has a test. If a claim is not in this list, it is not enforced.

- An implementation file cannot be written before a test for it exists — **including inside the build worktree**
- A file that merely *looks* like a test does not satisfy the gate; it must declare a test case
- The agent cannot disable its own gates by writing the config or state file
- Corrupt or unreadable state **arms** the gate rather than disarming it
- A build cannot be marked COMPLETE unless every module is done, nothing is blocked, and a passing DoD receipt exists
- A manifest with no MUSTs is rejected instead of passing the Definition of Done vacuously
- The PRD and the product manifest must declare the same personas, problems and goals
- A metric target must be a quantity — `"better"` and `"TBD - to be determined"` are rejected
- Every goal is delivered by a P0/P1 feature; every P0 traces to a goal
- No dependency cycles; `build_order` is genuinely topological
- A decision recorded as violating a constraint is a break, not a footnote
- A fresh session reconstructs position from files, with no conversation history

### What is model judgement

Whether the problem is real · the persona credible · the metric realistic · the prioritisation sensible · the solution a fit · the assumption sound · the architecture appropriate · **whether a test asserts the behaviour its name claims**.

`dod-verify.py` matches test *names*. A test named for a requirement that asserts nothing will pass the gate.

### Not claimed

Not "zero context drift" — what is prevented is drift *between artifacts*. Not "optimal token usage" — the pipeline costs more than asking a model to build the thing; what it buys is that the output matches the spec.

Full detail, configuration and known weaknesses: [`plugins/spec-pipeline/README.md`](plugins/spec-pipeline/README.md)

## Licence

MIT
