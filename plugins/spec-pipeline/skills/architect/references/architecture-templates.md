# Architecture documents (self-contained fallback)

Use these only when `engineering:architecture` / `engineering:system-design` are not
available in the session. When they are, defer to them and record the result in the manifest.

## `docs/architecture/architecture.md`

````markdown
# Architecture — <Product>

## 1. Shape
One paragraph, then a diagram:
```mermaid
graph TD
  Client[Web client] --> API[API service]
  API --> DB[(Postgres)]
```

## 2. Components
- **C1 <name>** — owns <responsibility>. Does not own <boundary>. Tech: <stack>.

## 3. Data
Where state lives, what is authoritative, retention, deletion behaviour, which fields are
personal data and who can read them.

## 4. Key flows
The two or three that define the system, as sequences — including the failure path.

## 5. Decisions
| ID | Decision | Status | Bound by |
|----|----------|--------|----------|
| ADR-001 | Postgres over DynamoDB for check-in state | Accepted | CN1 |

## 6. Cross-cutting
Auth, errors, observability, rate limiting, migrations, environments — one line each, naming
the mechanism.

## 7. Running cost
Rough monthly cost at 100 and 10,000 users, and which line grows fastest.
````

## `docs/architecture/decisions/ADR-<nnn>-<slug>.md`

````markdown
# ADR-001 — Postgres over DynamoDB for check-in state

**Status** Accepted · **Date** 2026-08-29 · **Components** C1 · **Bound by** CN1

## Context
What forced a choice. The constraint, the load, the thing that made the default insufficient.
Facts only.

## Options
**A. Postgres** — *for:* cohort queries are the core analytics need; one fewer service.
*against:* write ceiling ~10k/sec on one primary.
**B. DynamoDB** — *for:* scales writes without thought. *against:* the cohort query becomes an
export job.

## Decision
A. G1's metric is a cohort query, so making that query hard is a direct cost to knowing whether
the product works.

## Consequences
What this makes easy, what it makes hard, what it forecloses.

## Revisit when
"Sustained writes exceed 5k/sec" or "cohort analysis moves to a warehouse."
Required — a decision with no reopening condition cannot be revisited by anyone but its author.
````

## `docs/architecture/architecture.manifest.json`

```json
{
  "architecture_version": "4.0",
  "architecture_file": "docs/architecture/architecture.md",
  "components": [
    { "id": "C1", "name": "API service",
      "responsibility": "Owns habit and check-in state.",
      "not_responsible_for": "Rendering, notification delivery.",
      "tech": "Node + Postgres" }
  ],
  "decisions": [
    { "id": "ADR-001", "title": "Postgres over DynamoDB for check-in state",
      "status": "Accepted", "components": ["C1"], "constraints": ["CN1"],
      "decision": "Use Postgres, one row per check-in event.",
      "rationale": "G1's metric is a cohort query.",
      "alternatives_rejected": ["DynamoDB — cohort query becomes an export job"],
      "revisit_when": "sustained writes exceed 5k/sec",
      "file": "docs/architecture/decisions/ADR-001-postgres-checkin-state.md",
      "violates": [] }
  ]
}
```

### What the validator enforces

| Rule | Severity |
|---|---|
| Component ids unique, matching `C\d+`; each has a responsibility and tech | error |
| A responsibility containing " and " (two responsibilities in one component) | warning |
| Decision ids unique, matching `ADR-\d+`; each has a decision and a `revisit_when` | error |
| Every `components` / `constraints` reference resolves | error |
| Every decision's `file` exists on disk | error |
| A non-empty `violates` list | error — surfaced as an unresolved constraint conflict |
| A component no feature uses, or a feature with no component | warning |
