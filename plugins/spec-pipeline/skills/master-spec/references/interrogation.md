# Phase 1 — the 6-pillar critique

Each pillar must land on a number, a named mechanism, or a specific failure. Findings the user cannot argue with are the point; a pillar that produces only categories has failed.

## 1. Architectural blind spots
Name the specific contention point, not the category: which table takes the lock, which query goes N+1, which two writers race, which read goes stale and for how long. State the concurrency level at which each one starts to hurt.

## 2. Failure modes
Walk the unhappy paths the design currently has no answer for: network partition mid-write, partial write with no compensating action, duplicate delivery, clock skew, a dependency that returns 200 with a garbage body, retry storms, cold start under load. For each, state what the system does today and what it should do.

## 3. STRIDE + DREAD threat model
For each applicable STRIDE category — Spoofing, Tampering, Repudiation, Information disclosure, Denial of service, Elevation of privilege — describe the concrete attack against *this* design, then score it:

| Letter | Question | 1 | 10 |
|---|---|---|---|
| **D**amage | how bad if exploited | cosmetic | full data loss / takeover |
| **R**eproducibility | how reliably it works | needs a race won once | works every time |
| **E**xploitability | skill and access needed | insider + custom tooling | curl from anywhere |
| **A**ffected users | blast radius | one account | every tenant |
| **D**iscoverability | how findable | deep source audit | visible in the UI |

Total 5–50. Rank descending; the ranking drives mitigation order in Phase 2. **Any threat ≥30 needs its own BDD scenario** — the Phase 4 validator enforces this, so decide the test now.

## 4. Non-functional budgets
Numbers, not adjectives: p50/p95/p99 latency targets, availability target and the error budget it implies, throughput at expected and peak load, payload size ceiling, and the single most expensive operation in the system (LLM tokens, DB writes, egress, WebSocket fan-out). State the load level every number assumes.

## 5. Cost and scale projections
Unit economics at 1x, 10x, 100x assumed load. Name what breaks first at each step and whether it breaks on cost, latency, or a hard limit. A design that is fine at 1x and bankrupt at 10x is a finding.

## 6. Trade-off forcing functions
Exactly three sharp either/ors this design cannot dodge — consistency vs. availability, simplicity vs. granular RBAC, sync vs. queued, monolith vs. split. For each: your recommended default, the concrete thing it costs, and the signal that would make you switch.

---

Present all six, then **HALT** and wait. Do not answer your own questions unless `--no-interview` was passed.
