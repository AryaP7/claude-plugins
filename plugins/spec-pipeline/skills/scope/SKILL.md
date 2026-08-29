---
name: scope
description: Decompose a validated product into features, assign each to the problems and goals it serves, set priorities, draw the MVP boundary, and produce a dependency-ordered build queue. Use after /discover, before any engineering spec exists.
when_to_use: A PRD exists and you need the feature list; you need to cut an MVP, prioritise, sequence work by dependency, or decide what ships in which phase.
argument-hint: "[--update] [--phase <name>]"
allowed-tools: Read, Grep, Glob, Write, Edit, Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(python3 ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(mkdir *)
effort: high
---

# Planning — layer 2 of 5

## Position
```!
bash ${CLAUDE_PLUGIN_ROOT}/scripts/ctx.py summary --max-bytes 1500
```

Decompose the product into features. Writes `docs/product/scope.manifest.json` and one brief per feature at `docs/product/features/<id>.md`.

**Requires a validated product layer.** If the position above says the product is not defined, stop and tell the user to run `/discover`. Do not invent goals to hang features on — that inverts the whole pipeline.

`--update`: read the existing scope manifest, add or change only what the user asked for, never renumber existing feature ids.

---

## PHASE 1 — Decompose

Read `docs/product/product.manifest.json`. For each goal, ask what capability would actually move that metric — that is a feature. Work goal-first, not idea-first: a feature that arrives without a goal behind it is the thing this layer exists to catch.

Then challenge your own list before showing it:

- Which feature could be cut with the goal still reached? Cut it.
- Which two are really one? Merge them.
- Which is a P0 only because it is interesting? Demote it.
- Which depends on something nobody has built or bought yet? Say so now.

## PHASE 2 — Prioritise and cut

Assign P0–P3 and a phase. The MVP phase is **seven features or fewer** — if it is bigger, no cut has been made, and saying so is more useful than agreeing.

Rules the validator enforces, so decide them deliberately:

- Every feature traces to ≥1 problem, and every P0 traces to ≥1 goal.
- Every goal is delivered by ≥1 P0 or P1 feature. A goal nothing delivers is decoration.
- `depends_on` is real build sequencing. `build_order` must be a topological sort of it.
- Each feature carries `acceptance` — observable signals, which seed the BDD scenarios when it reaches `/master-spec`.

## PHASE 3 — Write

`docs/product/scope.manifest.json` and the per-feature briefs, per [references/scope-manifest.md](references/scope-manifest.md).

## PHASE 4 — Gate

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/validate-scope.py docs/product/scope.manifest.json
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/trace.py
```

The first checks this layer; the second checks it against the product layer above it. Fix and re-run both until `validate-scope.py` exits 0 and `trace.py` reports no breaks in the `planning` layer. Architecture breaks are expected at this point — `/architect` has not run yet.

Then tell the user: `/architect` next, or `/master-spec --feature <id>` if the system design is already settled.

## Standing rules

- Features are capabilities, not tasks. "Add a database index" is a task inside a feature.
- One feature, one owning component, one spec. If a feature needs three specs, it is three features.
- Ordering is by dependency and risk, not by what is fun. Put the riskiest assumption's test first.
