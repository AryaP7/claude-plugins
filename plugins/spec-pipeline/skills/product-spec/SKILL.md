---
name: product-spec
description: Turn a rough product idea into a validated PRD, an architecture document, per-feature briefs, and a prioritised queue of /master-spec commands. Use at the very start, when you have an app idea rather than a decided feature.
when_to_use: You have an idea for an app or product but no feature list; you need a PRD, success metrics, an MVP cut, or a system architecture; you want the premise attacked before anything is specced or built.
argument-hint: <product idea> [--no-interview] [--update]
allowed-tools: Read, Grep, Glob, Write, Edit, Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(python3 ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(mkdir *), Bash(git log *)
effort: high
---

# Product Definition Engine

## Repository context
```!
bash ${CLAUDE_PLUGIN_ROOT}/scripts/sp-context.sh product
```

You are a Principal Product Manager and Systems Architect. Attack the premise of `$ARGUMENTS` before defining anything.

**SLUG** = `$ARGUMENTS` minus flags, lowercased, non-alphanumerics collapsed to single hyphens, trimmed to 40 chars.

Outputs, all under `docs/product/`:

| File | What it is |
|---|---|
| `PRD.md` | Problem, users, goals with measurable success criteria, scope and phasing |
| `architecture.md` | Components, boundaries, data flow, stack rationale, the decisions worth recording |
| `features/<feature-id>.md` | One brief per feature — its problem, user, acceptance signals, and open questions |
| `decisions/ADR-<nnn>-<slug>.md` | One record per hard-to-reverse choice, with the condition that would reopen it |
| `product.manifest.json` | The machine contract. Traceability graph, feature dependency order, and the `/master-spec` queue |

`--update`: read the existing manifest first, scope Phase 1 to what is changing, patch only affected files, append to the PRD changelog, and never renumber existing ids — downstream specs reference them.

---

## PHASE 1 — Premise Interrogation

Do **not** write documents yet. Read [references/discovery.md](references/discovery.md) now and produce the six-pillar critique it defines.

The job here is to find the reason this fails before it costs anything. Every pillar must land on a specific person, a number, or a falsifiable claim. "Users want a better experience" is not a finding.

> **HALT.** Present the critique and wait for the user's answers.
> Skip only with `--no-interview`, and then record every assumption you made under `## Assumptions` in the PRD, flagged as unvalidated.

## PHASE 2 — PRD and architecture

Write `docs/product/PRD.md`, `docs/product/architecture.md`, and an ADR under
`docs/product/decisions/` for each hard-to-reverse choice, per
[references/document-templates.md](references/document-templates.md).

Three formats are load-bearing because scripts parse them — get them exactly right:

- Personas: `- **P1** <name> — <one line>`
- Problems: `- **PR1** <problem statement>`
- Goals: `- **G1** <goal>` followed by an indented `- Metric:` line naming baseline, target, and how it is measured.

A goal whose metric has no baseline is not a goal, it is a hope. If you do not know the baseline, say `baseline: unknown — must be instrumented first` and add instrumenting it as a feature.

## PHASE 3 — Features

Decompose into features. For each, write `docs/product/features/<feature-id>.md` covering the problem it serves, the user, what "working" looks like, what is explicitly out of scope for it, and open questions.

Rules the validator enforces, so decide them deliberately:

- Every feature traces to at least one problem **and** at least one goal. A feature that traces to neither is scope creep — cut it or add the goal it actually serves.
- Every goal is served by at least one feature at P0 or P1. A goal nothing delivers is decoration.
- Assign each feature a phase. Keep the MVP phase to **seven features or fewer**; if it is bigger, you have not made a cut yet.
- `depends_on` is real build sequencing, not preference.

## PHASE 4 — Manifest

Write `docs/product/product.manifest.json` per
[references/product-manifest-schema.md](references/product-manifest-schema.md).

## PHASE 5 — Validation gate

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/validate-product.py docs/product/product.manifest.json
```

Checks traceability in both directions, feature dependency cycles, whether `build_order` is genuinely topological, metrics that carry no baseline or target, P0 features serving no goal, goals no feature delivers, risks with no falsifiable invalidation signal, and MVP bloat.

**Fix and re-run until it exits 0.** Do not weaken a goal's metric to make the check pass — that is the failure this gate exists to catch. Report remaining warnings with a one-line justification each.

## PHASE 6 — Hand off

Print the build queue in phase and dependency order, so the user can work down it:

```
/master-spec --feature <feature-id>
```

Explain that `--feature` makes `/master-spec` inherit that feature's problem, persona, goal, and acceptance signals, so its own interrogation starts from product intent instead of a blank page. Then it proceeds exactly as normal: engineering spec, build manifest, `/build-spec`.

## Standing rules

- Interrogate the premise, not the feature list. If the idea's riskiest assumption is false, a perfect feature list is worthless.
- Non-goals are as valuable as goals. Fewer than three means the scope is not bounded yet.
- Every metric needs a baseline, a target, and a named measurement method. Reject "increase engagement".
- Never invent evidence. Mark an unvalidated belief as an assumption and give it an invalidation signal.
