# claude-plugins

A Claude plugin marketplace. Works in **Cowork** and **Claude Code**.

## Install

**Cowork** — Customize → Plugins → **+** → Add marketplace → paste `AryaP7/claude-plugins`,
then install `spec-pipeline` from the list.

**Claude Code**
```
/plugin marketplace add AryaP7/claude-plugins
/plugin install spec-pipeline@claude-plugins
```

## Plugins

### spec-pipeline

Turns a feature idea into specified, threat-modelled, test-first code.

| Command | Does |
|---|---|
| `/product-spec <idea>` | Attacks the premise, then writes a PRD, an architecture doc, ADRs, per-feature briefs, and a validated feature graph |
| `/master-spec <feature>` | Interrogates the design, scores threats with STRIDE+DREAD, writes a spec and a validated build manifest |
| `/build-spec <manifest>` | Builds it module by module, test-first, in an isolated git worktree |
| `/spec-status` | Where the product and the build stand, what's blocked, what's next |

Rough idea → shipped code, with a script-enforced gate at every handoff. `/product-spec` emits a
queue of `/master-spec --feature <id>` commands; each one inherits that feature's problem, persona,
goal and acceptance signals, so the engineering spec starts from product intent.

Three gates are scripts rather than instructions, so the model cannot talk its way past them:

- **`validate-product.py`** — traceability both ways, feature dependency cycles, goals with no
  metric baseline or target, P0 features serving no goal, goals no feature delivers, risks with no
  falsifiable invalidation signal, and an MVP that never had a cut made.
- **`validate-manifest.py`** — dependency cycles, genuine topological build order, MUST↔scenario
  coverage in both directions, spec↔manifest drift, and any threat scoring ≥30 DREAD with no
  security test. `/build-spec` refuses to start against a manifest that fails.
- **`validate-test-first.sh`** (PreToolUse) — denies writing an implementation file before its
  test exists.
- **`dod-verify.py`** — runs the suite, reads which tests actually *passed*, matches them to
  every MUST. Exits 2 when it can't parse the runner, and that is treated as "not verified".

Stack-agnostic: TypeScript, JavaScript, Python, Go, and Rust are auto-detected into
`.claude/spec-pipeline.json`, which is the whole tuning surface.

Requires `git`, `jq`, `python3`. Nothing depends on the executable bit — every hook and skill
invokes its script through `bash` or `python3`, so an API-created or Windows checkout still works.

See [`plugins/spec-pipeline/README.md`](plugins/spec-pipeline/README.md) for details.

## Licence

MIT
