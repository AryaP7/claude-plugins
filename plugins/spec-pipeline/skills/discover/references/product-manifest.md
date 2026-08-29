# `docs/product/product.manifest.json`

The PRODUCT layer's graph. Owns problems, personas, goals, constraints, assumptions,
risks, non-goals. **Does not own features** — those belong to `/scope`.

```json
{
  "product_version": "4.0",
  "product": "Habit tracker for people who have failed at habit trackers",
  "slug": "habit-tracker",
  "prd_file": "docs/product/PRD.md",
  "generated": "2026-08-29",

  "personas": [
    { "id": "P1", "name": "Lapsed tracker", "primary": true,
      "description": "Abandoned three habit apps; wants one that survives a missed week.",
      "reachable_via": "r/getdisciplined, 3 existing users" }
  ],
  "problems": [
    { "id": "PR1", "statement": "Missing two days makes the streak worthless, so people quit.",
      "personas": ["P1"], "evidence": "assumption — unvalidated",
      "frequency": "~1 in 3 users per month", "cost": "churn at day 9 median" }
  ],
  "jobs": [
    { "id": "J1", "situation": "I miss two days", "motivation": "keep my progress visible",
      "outcome": "I come back instead of deleting the app", "problems": ["PR1"] }
  ],
  "value_proposition": "For lapsed trackers who quit after a gap, this is a habit tracker that treats a gap as a dip rather than a reset, unlike Streaks, because the streak mechanic is the thing being fixed.",
  "alternatives": [
    { "problem": "PR1", "today": "Streaks, or nothing", "cost": "£3.99 + the guilt",
      "switch_margin": "must survive a 2-day gap without punishing the user" }
  ],
  "constraints": [
    { "id": "CN1", "statement": "No server-side storage of health data.", "kind": "regulatory" },
    { "id": "CN2", "statement": "One developer, four weeks to first release.", "kind": "resource" }
  ],
  "assumptions": [
    { "id": "A1", "statement": "People blame the streak mechanic, not themselves.",
      "riskiest": true, "invalidated_by": "5 of 8 interviewees name a different reason",
      "cheapest_test": "8 user interviews, 3 days", "unvalidated": true }
  ],
  "goals": [
    { "id": "G1", "statement": "Users who miss two days still return in week two.",
      "problems": ["PR1"],
      "metric": { "name": "week-2 return rate after a 2-day gap",
                  "baseline": "unknown — instrument first", "target": "45%",
                  "measured_by": "cohort query on session events" },
      "stop_signal": "below 15% after two cohorts" }
  ],
  "non_goals": ["Social feeds", "Wearable sync", "A paid tier at launch"],
  "risks": [
    { "id": "R1", "assumption": "A2", "severity": "high",
      "invalidated_by": "cohort shows no difference at 4 weeks",
      "mitigation": "ship the forgiving variant behind a flag and compare" }
  ],
  "open_questions": [
    { "id": "Q1", "question": "Does a gap need to be user-visible at all?",
      "owner": "Aarya", "needed_by": "before /scope" }
  ]
}
```

## What the validator enforces

| Rule | Severity |
|---|---|
| Required keys present: `product_version`, `product`, `problems`, `goals`, `risks`, `non_goals`, `personas` | error |
| Ids well-formed and unique (`P1`, `PR1`, `G1`, `CN1`, `A1`, `R1`) | error |
| **Every persona/problem/goal in the PRD exists in the manifest, and vice versa** | error |
| Every goal has a metric with name, baseline, target and measurement | error |
| A target states a quantity with a unit — `"better"`, `"phase 2"` rejected | error |
| Every goal traces to at least one problem | error |
| Every risk and assumption has a non-empty `invalidated_by` | error |
| `risks` non-empty; at least three `non_goals` | error |
| A `baseline: unknown` with no instrumenting feature downstream | warning |
| Vague metric names with no observable event | warning |

`"TBD"`, `"to be determined"`, `"TODO"` and `"N/A"` are rejected anywhere in a metric field —
not only when they are the whole string.
