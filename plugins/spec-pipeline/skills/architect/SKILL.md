---
name: architect
description: Turn a scoped feature set into a system design — components with single responsibilities, data ownership, key flows, and decision records that name what would reopen them — checked against the product's declared constraints. Use after /scope, before per-feature engineering specs.
when_to_use: Features exist and you need the system design; you need components and boundaries, a datastore or tenancy or sync decision recorded, ADRs, or a check that the design does not violate a stated constraint.
argument-hint: "[--update] [--decision <topic>]"
allowed-tools: Read, Grep, Glob, Write, Edit, Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(python3 ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(mkdir *)
effort: high
---

# Architecture — layer 3 of 5

## Position
```!
bash ${CLAUDE_PLUGIN_ROOT}/scripts/ctx.py summary --max-bytes 1500
```

Writes `docs/architecture/architecture.md`, `docs/architecture/decisions/ADR-<nnn>-<slug>.md`, and `docs/architecture/architecture.manifest.json`. Then updates each feature's `components` in the scope manifest, which is what closes the planning→architecture link.

**Requires a validated scope layer.** If features are not defined, stop and say to run `/scope`.

## Reuse before you write

If `engineering:architecture` or `engineering:system-design` are available in this session, **use them** for the design reasoning and the ADR bodies rather than duplicating that work here — this skill's job is then to record their output in the manifest so it becomes traceable. If they are not available, use [references/architecture-templates.md](references/architecture-templates.md), which is self-contained. Say which path you took.

---

## PHASE 1 — Components

One component, one responsibility, stated in a sentence with no "and". If you need "and", split it. For each: what it owns, what it explicitly does not own, and the technology.

Then assign every feature to its owning component. A feature with no component, or a component with no feature, is a break `trace.py` will report.

## PHASE 2 — Decisions

Write an ADR only for choices that are **expensive to reverse**: datastore, sync model, tenancy, auth approach, whether an LLM sits on the critical path, where data lives. Three to five per product is normal; twenty means preferences are being recorded, not decisions.

Every decision must carry:

- the constraints it is **bound by** (`constraints: ["CN1"]`), referencing the product manifest by id
- a `revisit_when` condition. A decision nobody can reopen is a dogma.
- if it genuinely conflicts with a declared constraint, record it in `violates`. `trace.py` reports that as a break — which is the point: an unresolved conflict should be visible, not buried in prose.

## PHASE 3 — Write and gate

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/validate-architecture.py docs/architecture/architecture.manifest.json
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/trace.py
```

Fix until the first exits 0 and `trace.py` reports no `architecture` breaks. Then the chain from goal to component is intact and the next command is:

```
/master-spec --feature <id>
```

## Standing rules

- Constraints come from the product layer. You do not get to invent or relax one here — if a constraint makes the design impossible, that is a finding to take back to `/discover`, not something to quietly drop.
- Record the alternatives you rejected and why. The rejected option is the part future-you will want.
- Cross-cutting concerns (auth, errors, observability, migrations) get one line each naming the mechanism, not the intent.
