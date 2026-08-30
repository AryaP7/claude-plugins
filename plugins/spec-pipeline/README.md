# spec-pipeline v5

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

---

## What is mechanically guaranteed

Each row has a test in `tests/run.sh`. If a claim is not in this table, it is not enforced.

| Guarantee | Enforced by | Test |
|---|---|---|
| An implementation file cannot be written before a test for it exists — **including inside the build worktree** | `validate-test-first.sh` | 1 |
| A file that merely *looks* like a test does not satisfy the gate; it must declare a test case | `validate-test-first.sh` | 3 |
| The agent cannot disable its own gates by writing the config or state file | `sp_is_protected` | 2 |
| Corrupt or unreadable state **arms** the gate rather than disarming it | `sp_build_active` | 5 |
| Exemptions apply to whole directory segments, never substrings | `exempt_dirs` | 4 |
| A build cannot be marked COMPLETE unless every module is done, nothing is blocked, and a passing DoD receipt exists | `spec-state.sh finish` | 6 |
| A module cannot be completed past the retry cap; the cap exits non-zero | `spec-state.sh` | 6 |
| A manifest with no MUSTs is rejected instead of passing the DoD vacuously | `validate-manifest.py` | 7 |
| The PRD and the product manifest must declare the same personas, problems and goals | `validate-product.py` | 8 |
| A metric target must be a quantity; `"better"`, `"TBD - to be determined"` are rejected | `validate-product.py` | 8 |
| An empty risk list, or fewer than three non-goals, is rejected | `validate-product.py` | 8 |
| Every goal is delivered by a P0/P1 feature; every P0 traces to a goal | `validate-scope.py`, `trace.py` | 9, 10 |
| No dependency cycles; `build_order` is genuinely topological | `sp_graph.py` | 9, 10 |
| A decision recorded as violating a constraint is a break, not a footnote | `validate-architecture.py` | 9 |
| A decision without a reopening condition is rejected | `validate-architecture.py` | 9 |
| A file path containing shell metacharacters is not executed | `run-checks.sh` | 14 |
| A fresh session reconstructs position from files, with no conversation history | `ctx.py summary` | 13 |
| Skill frontmatter parses, and no value silently becomes a list | test 16 | 16 |
| A shell write to an implementation file with no test is **detected and recorded** | `bash-guard.sh` | 17 |
| A shell command that writes the gate's own config or state is **denied** | `bash-guard.sh pre` | 17 |
| Restoring a file to its committed state is **not** a false positive | `bash-guard.sh` | 17 |
| A build cannot finish while an ungated shell mutation is unresolved | `spec-state.sh finish` | 17 |
| The ledger can only be cleared by writing the test or reverting | `clear-mutations` | 17 |
| A tautological, assertion-free, empty or skipped test is rejected before the suite runs | `test-quality.py` | 18 |
| Verification depth escalates only for requirements marked critical | `dod-verify.py` | 19 |
| An ASSUMPTION held above 0.7 confidence is rejected | `sp_claims.py` | 20 |
| EVIDENCE sourced to personal experience is rejected | `sp_claims.py` | 20 |
| An assumption with no falsifier is rejected | `sp_claims.py` | 20 |
| An opportunity with fewer than two solution options is rejected | `validate-product.py` | 20 |
| A feature contradicting an active decision is reported, with the decision named | `find_contradictions` | 21 |
| A decision resting on a contradicted claim is reported as stale | `stale_claims` | 21 |
| v4.0 product manifests still validate unchanged | version gate | 24 |

## What is model judgement

No script can check these. `trace.py` prints them at the end of every run so the split stays visible:

whether the problem is real · whether the persona is credible · whether a metric target is realistic · whether the prioritisation makes sense · whether the solution addresses the problem · whether an assumption is weak · whether the architecture choice is appropriate · **whether a test asserts the behaviour its name claims**

That last one matters most. `dod-verify.py` matches **test names** against requirements. A test named `"Reject forged session token"` that asserts `expect(true).toBe(true)` will satisfy the gate. The pipeline guarantees a passing test exists per requirement; it does not guarantee the test is honest.

## What is *not* claimed

- **Not "zero context drift".** What is prevented is drift *between artifacts*: the PRD and the manifest cannot disagree, a spec cannot reference a scenario the manifest lacks, a module cannot own a requirement nobody wrote. Drift inside a conversation, or between what you meant and what you answered, is untouched.
- **Not "optimal token usage".** The pipeline costs *more* than asking a model to build the thing. It runs `effort: high`, argues before writing, runs a subagent, and re-checks after every edit. What is bought is that the output matches the spec.

## How context persists and is retrieved

Artifacts on disk are the source of truth; conversation history is treated as disposable.

```
docs/product/PRD.md                product.manifest.json    scope.manifest.json
docs/architecture/architecture.md  decisions/ADR-*.md       architecture.manifest.json
docs/specs/<slug>.md               <slug>.manifest.json
<git-common-dir>/spec-pipeline/    active.json  dod.json    ← outlives the worktree
```

Retrieval is **targeted, never wholesale**. `ctx.py` is the only interface:

```bash
ctx.py summary                    # ≤2 KB: where the project stands, cold-start safe
ctx.py feature F3                 # F3's problem, goal, persona, constraints, ADRs — nothing about F7
ctx.py module auth-core m.json    # that module's MUSTs, scenarios, spec sections, decisions
ctx.py adr C1                     # decisions governing one component
ctx.py queue                      # the remaining commands, in order
```

Every response is capped (4 KB default) and cached at `docs/.pipeline/cache/` under a content hash of the manifests it derives from — unchanged context is not regenerated, and stale generations are pruned. Test 11 asserts a feature slice contains its own goal and **excludes another feature's**; test 12 asserts the cache regenerates only on change.

## How token usage is controlled

| Mechanism | Effect |
|---|---|
| Progressive disclosure | `SKILL.md` bodies are 875–1250 tokens; 29 KB of templates and schemas load only in the phase that needs them |
| Context slicing | `ctx.py` returns one feature or one module, capped, instead of whole manifests |
| Content-hash cache | Unchanged manifests reuse the previous slice |
| Deterministic scripts | Cycles, topological order, id resolution and field presence are checked by code, not reasoned about in-context |
| Bounded preflight | Validator output shows **errors first, capped at 20** — v3 used `tail -25`, which showed warnings and hid every error |
| Report deduplication | An identical check result for the same file is suppressed rather than re-injected on each retry |
| Debounced typecheck | At most one per 20 s across a burst of edits |
| Bounded retries | 3 per module, enforced by the script |

## Install

**Cowork** — Customize → Plugins → **+** → Add marketplace → `AryaP7/claude-plugins`, then install `spec-pipeline`. Or upload the `.plugin` file directly.

**Claude Code** — `/plugin marketplace add AryaP7/claude-plugins` then `/plugin install spec-pipeline@claude-plugins`.

**Drop-in** — copy `.claude/` into a repo, merge `settings.snippet.json` into `.claude/settings.json`, run `.claude/scripts/detect-stack.sh`.

Requires `git`, `jq`, `python3`. Nothing depends on the executable bit — every hook and skill invokes its script through `bash` or `python3`, so an API-created or Windows checkout works.

## Use

```
/discover  a habit tracker for people who have failed at habit trackers
           …answer the interrogation…
/scope
/architect
/master-spec --feature F1
/build-spec docs/specs/<slug>.manifest.json
/spec-status
```

Work in a repo **inside the session** — the gates fire on `Write`/`Edit`, which act on the session's filesystem. Editing a folder connected from your computer goes through the desktop bridge and bypasses them.

`/architect` defers to `engineering:architecture` and `engineering:system-design` when they are installed, and uses a bundled template when they are not. The plugin has no hard dependency on anything outside itself.

## Configuration

`.claude/spec-pipeline.json`, written on first use. Stack, source and test roots, exempt directories, test-name patterns, commands, timeouts, `retry_cap`, `dread_test_threshold`, and `"enabled": false` to disarm the hooks without uninstalling.

## Tests

```bash
bash tests/run.sh        # 108 assertions -- the regression gate
bash tests/run.sh -v     # name each one
bash tests/eval.sh       # detection rates, context size, latency
```

Runs against both the drop-in and packaged layouts. Every guarantee in the table above has a test; add one before adding a claim.

## Known weaknesses

1. **Structural, not semantic.** `test-quality.py` rejects tests that cannot possibly prove anything — no assertion, tautology, empty, skipped. A test that asserts the *wrong* behaviour convincingly still passes. Coverage escalation raises confidence; it does not establish correctness.
2. **Bash is detected, not prevented.** `PostToolUse` cannot block, so a shell write happens and is then recorded. The build cannot *finish* with an unresolved entry, which is the strongest guarantee this hook model allows. Residual gaps, stated plainly: a mutation to a path outside `source_roots` is not fingerprinted; a command that writes and then restores a file within one invocation leaves no trace; `run_in_background: true` may complete after the post hook samples; and an agent that edits the ledger by a path the protection regex misses could hide an entry — the regex covers redirects, `tee`, `sed -i`, `mv`/`cp`/`rm`, `truncate`, `dd`, `python -c` and `node -e`, not every conceivable form.
3. **Self-reported severity.** DREAD scores and constraint conflicts are checked for internal consistency, not truth. A threat scored 29 skips the test requirement; a threat never written down cannot be checked at all.
4. **Reporter coverage.** Machine-readable pass/fail is parsed for vitest, jest, pytest, `go test -json` and cargo. Any other runner needs `test_json_cmd`/`test_reporter` set by hand; `detect-stack.sh` warns when it cannot infer one.
5. **Concurrency.** State writes are atomic and `flock`-guarded where `flock` exists (Linux). On macOS without it, two concurrent builds in one repo can still interleave.
6. **Single-repo assumption.** One active build per git common directory. Monorepos with independent sub-builds are not modelled.
