# Typed claims, opportunities, solutions and decisions

Recorded in `docs/product/product.manifest.json`. Set `"product_version": "4.1"` to
have the validator require them.

## Claims

```json
"claims": [
  { "id": "CL1",
    "statement": "People abandon habit apps after a two-day gap rather than after a bad week.",
    "type": "USER_REPORTED",
    "confidence": 0.4,
    "source": "3 informal conversations, Aug 2026",
    "validation_status": "PLAUSIBLE",
    "falsified_by": "5 of 8 interviewees name a different reason for quitting",
    "cheapest_test": "8 user interviews, 3 days",
    "supports": ["PR1"],
    "blocks": ["G1"] }
]
```

| Type | Means | Needs |
|---|---|---|
| `FACT` | externally verifiable, not in dispute | source |
| `EVIDENCE` | measured, with a source | source |
| `OBSERVATION` | we watched it happen | source |
| `USER_REPORTED` | someone told us — self-report, not measurement | source |
| `INFERENCE` | derived from other claims, not observed | falsifier |
| `ASSUMPTION` | believed without support | falsifier |
| `HYPOTHESIS` | an assumption we intend to test | falsifier |
| `DECISION` | a choice we made — true by construction | — |
| `UNKNOWN` | a named gap | — |

`validation_status`: `KNOWN` · `SUPPORTED` · `PLAUSIBLE` · `UNVALIDATED` · `CONTRADICTED`

**What the validator rejects, mechanically:**

- an `ASSUMPTION`/`HYPOTHESIS`/`UNKNOWN` held above 0.7 confidence — that is belief presented as knowledge
- `EVIDENCE` or `FACT` whose source is "me" / "my experience" — that is `USER_REPORTED` at best
- any `ASSUMPTION`, `HYPOTHESIS` or `INFERENCE` with no `falsified_by`
- a `CONTRADICTED` claim still held above 0.3 confidence
- confidence outside 0–1, or missing

`supports` / `blocks` give the blast radius. `ctx.py uncertainty` ranks unknowns by
`(1 − confidence) × (1 + dependants)`, which is how the riskiest one is identified.

## Opportunities and solution options

```json
"opportunities": [
  { "id": "OPP1", "statement": "Motivation collapses at the moment the streak breaks.",
    "problems": ["PR1"], "based_on": ["CL1"] }
],
"solutions": [
  { "id": "SOL1", "opportunity": "OPP1", "statement": "Forgiving streaks — a gap dips, never resets.",
    "cost": "S", "assumes": ["CL1"], "chosen": true },
  { "id": "SOL2", "opportunity": "OPP1", "statement": "Daily reflection prompt.",
    "cost": "M", "assumes": ["CL4"], "rejected_because": "adds a daily obligation to a product whose problem is obligation fatigue" }
]
```

At least two options per opportunity, exactly one `chosen`. Rejected options record why.

## Decisions

```json
"decisions": [
  { "id": "DEC-003",
    "statement": "Social functionality is excluded from the MVP.",
    "rationale": "It does not contribute to the primary validation hypothesis (CL1).",
    "based_on": ["CL1"],
    "status": "active",
    "scope": "MVP",
    "excludes_tags": ["social"],
    "excludes_features": [],
    "revisit_when": "retention holds above 45% and growth becomes the constraint" }
]
```

`excludes_tags` and `excludes_features` are what make a decision **enforceable**. Tag a
feature `"tags": ["social"]` and put it in the MVP phase, and `trace.py` reports:

> CONTRADICTION: F9 (Friend feed) is tagged social and sits in MVP, but DEC-003 excludes
> social: "Social functionality is excluded from the MVP."

A decision with only prose cannot be checked. If it is meant to hold, give it tags.

`supersedes` retires an earlier decision — the superseded one must be marked
`status: "superseded"`, or the validator flags both as active. A decision resting on a
claim later marked `CONTRADICTED` is reported as stale by `trace.py`.
