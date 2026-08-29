---
name: product-spec
description: Deprecated router. The product stage split into /discover (problem, users, goals, PRD) and /scope (features, MVP, ordering). Use those instead.
argument-hint: <product idea>
---

# Moved

`/product-spec` split into three narrower stages so each can be re-run without redoing the others:

- **`/discover <idea>`** — the interrogation, the PRD, goals and metrics
- **`/scope`** — features, priorities, MVP boundary, build order
- **`/architect`** — components and decision records

Tell the user this, then run `/discover $ARGUMENTS` for them.
