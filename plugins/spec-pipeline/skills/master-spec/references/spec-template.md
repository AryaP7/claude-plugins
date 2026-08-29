# Spec structure — `docs/specs/<SLUG>.md`

Write these nine sections in this order. Section 7 and 8 line formats are parsed by
`validate-manifest.py` and `dod-verify.py`; deviating from them breaks the gates.

````markdown
# SPECIFICATION: <Feature Name>

## 1. BOUNDARIES & NON-GOALS
- IN-SCOPE: atomic, individually verifiable items
- OUT-OF-SCOPE: minimum 3 explicit non-goals
- ASSUMPTIONS: only when --no-interview was used; one line per default chosen

## 2. DATA CONTRACTS & SCHEMAS
Types, validation schemas, and persistence models in the repo's own language.
Every field: type, nullability, and the invariant that makes it valid.

## 3. STATE MACHINES & DATA FLOW
```mermaid
stateDiagram-v2
  ...
```
Every state, every legal transition, and what is illegal. Name the terminal states.

## 4. API CONTRACTS
Per endpoint: method, path, request schema, success payload, and the explicit
error codes (400 / 401 / 403 / 404 / 409 / 429 / 500) with the condition that
produces each. Rate limit per endpoint. Idempotency behavior for every mutation.

## 5. THREAT MODEL (STRIDE + DREAD)
| ID | Threat | STRIDE | D | R | E | A | D | Total | Mitigation | Owning module | Scenario |
|----|--------|--------|---|---|---|---|---|-------|------------|---------------|----------|
| T1 | ...    | Spoofing | 8 | 7 | 6 | 9 | 5 | 35 | ... | auth-core | Reject forged session token |

Ranked by Total, descending. Every row scoring >= 30 MUST name a scenario from
section 7 — the manifest validator rejects the build otherwise. Every mitigation
must be visible as a real constraint in section 2 or 4, not only asserted here.

## 6. NON-FUNCTIONAL REQUIREMENTS
Latency budgets (p50/p95/p99), availability target, throughput at expected and
peak load, and the load level these numbers assume. Numbers only.

## 7. BDD ACCEPTANCE CRITERIA
- **Scenario:** Reject forged session token
  - **Given** a session cookie signed with an unknown key
  - **When** the client calls GET /api/me
  - **Then** the response is 401 and no session row is created

Scenario names must be unique across the whole spec and are used verbatim as
test names, so write them as sentences a test runner can display.

## 8. RFC 2119 COMPLIANCE
- **M1** The system MUST reject session tokens whose signature does not verify.
- **M2** The system MUST rate-limit /api/login to 10 requests per minute per IP.
- **S1** The system SHOULD cache the public key set for 300 seconds.

Ids are sequential: M<n> for MUST, S<n> for SHOULD. Exactly one requirement per
line, id in bold, id immediately after the bullet. Every M<n> needs at least one
section 7 scenario and exactly one owning module in the manifest.

## 9. CHANGELOG
- 2026-08-29 — initial spec
````

## Quality bar

- A vague verb is a defect. Replace "handle appropriately", "as needed", "etc.",
  "robustly", "gracefully" with the observable behavior.
- An untestable MUST is a SHOULD. If no Given/When/Then can express it, demote it.
- A mitigation that appears only in section 5 is a promise, not a control. Push it
  into a schema constraint, an endpoint rule, or a state transition.
