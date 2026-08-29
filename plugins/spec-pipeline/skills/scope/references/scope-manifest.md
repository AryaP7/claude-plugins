# `docs/product/scope.manifest.json` and the feature briefs

The PLANNING layer. Owns features, priorities, phases, dependencies and build order.
References the product layer by id; never restates it.

```json
{
  "scope_version": "4.0",
  "product_slug": "habit-tracker",
  "generated": "2026-08-29",
  "features": [
    { "id": "F1", "name": "Check-in event instrumentation",
      "priority": "P0", "phase": "MVP",
      "problems": ["PR1"], "goals": ["G1"], "personas": ["P1"],
      "components": ["C1"], "constraints": ["CN1"],
      "depends_on": [],
      "acceptance": ["Every check-in writes a timestamped event",
                     "The week-2 return cohort query returns a number"],
      "brief": "docs/product/features/F1.md",
      "spec_slug": "checkin-instrumentation",
      "spec_status": "pending" }
  ],
  "build_order": ["F1"],
  "phases": { "MVP": ["F1"], "v1": [] }
}
```

`components` and `constraints` may be empty until `/architect` runs; `trace.py` reports them
as architecture-layer breaks until then, which is expected at this stage.

`spec_status`: `pending` → `specced` (a `/master-spec` manifest exists) → `built` (its build
reached a passing Definition of Done). `/master-spec` sets `specced`; `/build-spec` sets `built`.

## Per-feature brief — `docs/product/features/<id>.md`

````markdown
# F1 — Check-in event instrumentation

**Priority** P0 · **Phase** MVP · **Serves** PR1, G1 · **For** P1 · **Components** C1
**Depends on** — none

## Why
The problem in the user's words, and which goal's metric this moves.

## What working looks like
Observable signals a person could check. These seed the engineering spec's BDD scenarios.

## Out of scope for this feature
Explicit, so it does not creep during implementation.

## Open questions
What is undecided, and who decides it.
````

## What the validator enforces

| Rule | Severity |
|---|---|
| Feature ids unique and matching `F\d+` | error |
| Every `problems` / `goals` / `personas` / `constraints` id resolves in the product manifest | error |
| Every feature traces to ≥1 problem; every P0 traces to ≥1 goal | error |
| Every goal in the product manifest is delivered by ≥1 P0/P1 feature | error |
| Priority is P0–P3; `spec_status` is pending/specced/built | error |
| No self-dependency, no dependency cycles, `depends_on` resolves | error |
| `build_order` is an exact permutation of feature ids and topologically valid | error |
| Every feature has ≥1 `acceptance` signal and a `brief` file that exists | error |
| `spec_slug` unique across features | error |
| MVP phase ≤ 7 features; every feature in exactly one phase | warning |
| A feature with no component (before `/architect` has run) | warning |
