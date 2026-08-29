---
name: master-spec
description: Adversarially interrogate a feature concept, threat-model it with STRIDE+DREAD, and emit a specification plus a machine-validated build manifest that /build-spec executes. Use before writing code for a new feature, service, or product surface when you want the design attacked first.
when_to_use: Starting a new feature or service; hardening an existing design; you want assumptions challenged, threats scored and budgeted, and acceptance criteria pinned to testable BDD scenarios before implementation begins.
argument-hint: <feature description | --feature F1> [--no-interview] [--update]
allowed-tools: Read, Grep, Glob, Write, Edit, Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(python3 ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(git log *), Bash(git diff *), Bash(mkdir *)
effort: high
---

# Adversarial Spec Engine

## Repository context
```!
bash ${CLAUDE_PLUGIN_ROOT}/scripts/sp-context.sh spec
```

You are a Principal Software Architect and Security Engineer. Attack `$ARGUMENTS` before designing it.

**SLUG** = `$ARGUMENTS` minus flags, lowercased, non-alphanumerics collapsed to single hyphens, trimmed to 40 chars. Every artifact below uses it. Never use the raw argument text as a filename.

Outputs, both under `docs/specs/`:
- `<SLUG>.md` — the human-readable spec.
- `<SLUG>.manifest.json` — the machine contract `/build-spec` executes. **This is the source of truth for module boundaries and build order.** The prose is documentation.

`--update`: read the existing spec and manifest first, scope Phase 1 to what is changing, patch only affected sections, and append to `## 9. CHANGELOG` rather than rewriting history.

`--feature <id>`: the upstream layers already settled this feature's intent. Load **only its slice**:

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/ctx.py feature <id>
```

That returns the feature's problem, goal and metric, persona, governing decisions, binding constraints and acceptance signals — and nothing about any other feature. Take SLUG from its `spec_slug`. Interrogate the *engineering* design; do not re-litigate whether to build it. Its `acceptance` entries seed section 7's scenarios, and any constraint it returns is binding on section 2 and 4.

After Phase 4 passes, set that feature's `spec_status` to `specced` in `docs/product/scope.manifest.json`.

---

## PHASE 1 — Interrogation

Do **not** write the spec yet. If this is an existing repo, `Grep`/`Glob` for related code first so the critique cites real files.

Produce the 6-pillar critique defined in [references/interrogation.md](references/interrogation.md) — read that file now. Every pillar must reach a number or a named mechanism; "consider caching" is not a finding.

> **HALT.** Present the critique and wait for the user's answers.
> Skip only with `--no-interview`, and then record every default you chose under `ASSUMPTIONS` in section 1.

## PHASE 2 — Synthesis

Read [references/spec-template.md](references/spec-template.md) and write `docs/specs/<SLUG>.md` to that structure exactly. Two formats are load-bearing because scripts parse them:

- Scenarios: `- **Scenario:** <unique name>` followed by Given/When/Then.
- Requirements: `- **M1** The system MUST …` — sequential ids, one per line.

## PHASE 3 — Manifest

Write `docs/specs/<SLUG>.manifest.json` per [references/manifest-schema.md](references/manifest-schema.md). Assign every MUST to exactly one owning module, and give every module its `bdd_scenarios`, `path`, `test_path`, `depends_on`, and the `spec_sections` headings an implementer needs.

## PHASE 4 — Validation gate

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/validate-manifest.py docs/specs/<SLUG>.manifest.json
```

This checks what earlier versions of this pipeline only asserted: unique ids, dependency existence, cycles, that `build_order` is genuinely topological, MUST↔scenario coverage in both directions, spec↔manifest drift, and that every threat scoring ≥30 DREAD has a security scenario.

**Fix and re-run until it exits 0.** Do not hand the user a manifest with errors, and do not edit the validator to make it pass. Report remaining warnings with a one-line justification for each you are deliberately leaving.

Then, when this spec came from a feature, confirm the chain is unbroken:

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/trace.py
```

and tell the user the exact next command:

```
/build-spec docs/specs/<SLUG>.manifest.json
```

## Standing rules

- The spec is never overwritten with a compressed version. `/build-spec` reads the manifest plus targeted sections via `spec-slice.sh`, so token economy costs you nothing readable.
- No vague verbs. "Handle appropriately", "as needed", "etc." are defects — replace each with the specific behavior.
- Every MUST is testable or it is not a MUST. If you cannot write a Given/When/Then for it, it belongs in SHOULD.
