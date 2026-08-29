# `docs/product/product.manifest.json`

The traceability graph. Validated by `.claude/scripts/validate-product.py`, which must exit 0.

```json
{
  "product_version": "3.1",
  "product": "Habit tracker for people who have failed at habit trackers",
  "slug": "habit-tracker",
  "generated": "2026-08-29",
  "prd_file": "docs/product/PRD.md",
  "architecture_file": "docs/product/architecture.md",

  "personas": [
    { "id": "P1", "name": "Lapsed tracker", "primary": true,
      "description": "Has abandoned three habit apps; wants one that survives a missed week." }
  ],

  "problems": [
    { "id": "PR1", "statement": "Missing two days makes the streak worthless, so people quit entirely.",
      "personas": ["P1"], "evidence": "assumption — unvalidated" }
  ],

  "goals": [
    { "id": "G1", "statement": "Users who miss two days still return in week two.",
      "problems": ["PR1"],
      "metric": { "name": "week-2 return rate after a 2-day gap",
                  "baseline": "unknown — instrument first",
                  "target": "45%",
                  "measured_by": "cohort query on session events" } }
  ],

  "non_goals": ["Social feeds", "Wearable sync", "Anything with a paid tier at launch"],

  "risks": [
    { "id": "R1", "assumption": "People blame the streak mechanic, not themselves.",
      "severity": "high",
      "invalidated_by": "5 of 8 interviewees say they quit for a different reason",
      "mitigation": "Ship the forgiving-streak variant behind a flag and compare cohorts." }
  ],

  "components": [
    { "id": "C1", "name": "API service", "responsibility": "Owns habit and check-in state.",
      "tech": "Node + Postgres" }
  ],

  "features": [
    { "id": "F1", "name": "Forgiving streaks", "priority": "P0", "phase": "MVP",
      "problems": ["PR1"], "goals": ["G1"], "personas": ["P1"], "components": ["C1"],
      "depends_on": [],
      "acceptance": ["A 2-day gap reduces the streak rather than resetting it"],
      "brief": "docs/product/features/F1.md",
      "spec_slug": "forgiving-streaks",
      "spec_status": "pending" }
  ],

  "build_order": ["F1"],
  "phases": { "MVP": ["F1"], "v1": [] }
}
```

## Rules the validator enforces

| Rule | Severity |
|---|---|
| Ids unique and well-formed (`P1`, `PR1`, `G1`, `R1`, `C1`, `F1`) | error |
| Every reference resolves — a feature's problems, goals, personas, components; a goal's problems | error |
| No feature depends on itself; no dependency cycles (the cycle path is printed) | error |
| `build_order` is an exact permutation of feature ids **and** respects `depends_on` | error |
| Every goal has a metric with all four fields, and a target containing a number or percentage | error |
| Every goal is served by at least one P0 or P1 feature | error |
| Every P0 feature traces to at least one goal | error |
| Every feature traces to at least one problem | error |
| Every risk has a non-empty `invalidated_by` | error |
| Every feature's `brief` file exists on disk | error |
| Every persona, problem and component is referenced by something | warning |
| At least three non-goals | warning |
| MVP phase has seven features or fewer | warning |
| `phases` covers every feature exactly once | warning |
| Vague metric names (`engagement`, `satisfaction`, `better`, `improve`) with no number | warning |
| `spec_slug` unique across features | error |

## `spec_status`

`pending` → `specced` (a `/master-spec` manifest exists for it) → `built` (its build reached Definition
of Done). `/spec-status` reads this to report product-level progress, so keep it current rather than
treating it as decoration.
