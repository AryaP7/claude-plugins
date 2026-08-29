# PRD.md and architecture.md

Line formats marked **parsed** are read by `validate-product.py`. Deviating breaks the gate.

## `docs/product/PRD.md`

````markdown
# <Product Name>

One paragraph: what it is, who it is for, and why it is worth building. No adjectives you cannot defend.

## 1. Problem

- **PR1** <a problem statement, from the user's point of view>          <!-- parsed -->
- **PR2** ...

Each problem gets a line under it naming the evidence: an interview, a support ticket, a metric,
or honestly `assumption — unvalidated`.

## 2. Users

- **P1** <persona name> — <one line: their situation and what they are trying to get done>   <!-- parsed -->
- **P2** ...

Mark exactly one persona primary. A product with three primary personas has none.

## 3. What they do today

Per problem: the current alternative, what it costs them, and the margin by which this must beat it.

## 4. Goals and success metrics

- **G1** <the outcome, not the feature>                                  <!-- parsed -->
  - Metric: <name> | baseline: <number or "unknown — instrument first"> | target: <number> | measured by: <how>

Outcomes, not outputs. "Ship a passkey flow" is a feature; "cut login-abandon from 22% to under 8%"
is a goal. Every goal needs all four metric fields.

## 5. Non-goals

Minimum three. What this deliberately will not do, and why. Cut, not deferred.

## 6. Scope and phasing

A table of features by phase with priority. MVP is seven features or fewer.

| ID | Feature | Priority | Phase | Serves |
|----|---------|----------|-------|--------|
| F1 | ...     | P0       | MVP   | PR1, G1 |

## 7. Risks and assumptions

- **R1** <the assumption being made> — invalidated by: <the observation that would prove it false>
  - Severity: high / medium / low. Mitigation: <what you would do>

The invalidation signal is required. An assumption you cannot disprove is a belief, and the
validator rejects it.

## 8. Open questions

Numbered, each with who can answer it and by when it must be answered.

## 9. Changelog

- <date> — initial PRD
````

## `docs/product/architecture.md`

````markdown
# Architecture — <Product Name>

## 1. Shape

One paragraph, then a diagram. Prefer mermaid so it renders anywhere:

```mermaid
graph TD
  Client[Web client] --> API[API service]
  API --> DB[(Postgres)]
```

## 2. Components

- **C1 <name>** — responsibility, the technology, and what it explicitly does not own.   <!-- parsed -->

One responsibility per component. If you cannot state it in one sentence without "and", split it.

## 3. Data

Where state lives, what is authoritative, retention, and what happens to it on delete. Name the
personal data and who can read it.

## 4. Key flows

The two or three flows that define the system, as sequences. Include the failure path, not only
the happy one.

## 5. Decisions

A one-line index. Each row links to its own record under `docs/product/decisions/`.

| ID | Decision | Status |
|----|----------|--------|
| ADR-001 | Postgres over DynamoDB for check-in state | Accepted |

## 6. Cross-cutting

Auth, error handling, observability, rate limiting, migrations, environments. One line each,
naming the mechanism rather than the intent.

## 7. Running cost

Rough monthly cost at 100 and 10,000 users, and which line item grows fastest.
````

## Per-feature brief — `docs/product/features/<feature-id>.md`

````markdown
# F1 — <Feature name>

**Priority** P0 · **Phase** MVP · **Serves** PR1, G1 · **For** P1 · **Components** C1, C2
**Depends on** — none

## Why
The problem, in the user's words. Two or three sentences.

## What working looks like
- Observable signals a person could check. These become the seed for the engineering spec's
  BDD scenarios when this feature reaches `/master-spec`.

## Out of scope for this feature
Explicit, so it does not creep during implementation.

## Open questions
What is still undecided, and who decides it.
````

## Decision records — `docs/product/decisions/ADR-<nnn>-<slug>.md`

Write one for any choice that is expensive to reverse: datastore, sync model, tenancy, auth
approach, whether an LLM sits on the critical path. Skip it for choices you could change in an
afternoon. Three to five per product is normal; twenty means you are recording preferences, not
decisions.

````markdown
# ADR-001 — Postgres over DynamoDB for check-in state

**Status** Accepted · **Date** 2026-08-29 · **Affects** C1

## Context
What forced a choice here. The constraint, the load, the thing that made the default insufficient.
Facts only — no preference yet.

## Options

**A. Postgres** — relational check-ins, one row per event.
*For:* ad-hoc cohort queries are the core analytics need; one fewer service to run.
*Against:* write throughput ceiling at roughly 10k check-ins/sec on a single primary.

**B. DynamoDB** — partition by user.
*For:* scales writes without thought.
*Against:* the week-2 cohort query becomes an export job.

## Decision
A. The metric behind G1 is a cohort query, so making that query hard is a direct cost to knowing
whether the product works.

## Consequences
What this makes easy, what it makes hard, and what it forecloses.

## Revisit when
The falsifiable trigger: "sustained writes exceed 5k/sec" or "cohort analysis moves to a warehouse".
An ADR with no revisit condition is a decision nobody can ever reopen.
````
