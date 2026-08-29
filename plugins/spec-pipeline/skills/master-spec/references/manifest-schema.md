# Manifest schema — `docs/specs/<SLUG>.manifest.json`

The contract `/build-spec` executes. Validated by
`.claude/scripts/validate-manifest.py`, which must exit 0 before you hand it over.

```json
{
  "spec_version": "3.0",
  "feature": "User authentication",
  "slug": "user-authentication",
  "spec_file": "docs/specs/user-authentication.md",
  "generated": "2026-08-29",
  "stack": "typescript",

  "must_requirements": [
    {
      "id": "M1",
      "text": "The system MUST reject session tokens whose signature does not verify.",
      "bdd_scenarios": ["Reject forged session token"]
    }
  ],

  "threats": [
    {
      "id": "T1",
      "stride": "Spoofing",
      "dread": { "damage": 8, "reproducibility": 7, "exploitability": 6, "affected": 9, "discoverability": 5 },
      "dread_total": 35,
      "mitigation": "HMAC-verify the session cookie against a rotating key set before any DB read.",
      "module": "auth-core",
      "bdd_scenarios": ["Reject forged session token"]
    }
  ],

  "modules": [
    {
      "id": "auth-core",
      "path": "src/auth/core.ts",
      "test_path": "src/auth/core.test.ts",
      "depends_on": [],
      "must_requirements": ["M1"],
      "bdd_scenarios": ["Reject forged session token"],
      "spec_sections": ["## 2. DATA CONTRACTS & SCHEMAS", "## 4. API CONTRACTS"]
    }
  ],

  "build_order": ["auth-core"]
}
```

## Rules the validator enforces

| Rule | Severity |
|---|---|
| Module ids unique and kebab-case | error |
| `path` repo-relative, no `..`, no two modules on one path | error |
| Every `depends_on` names a real module; no self-dependency | error |
| No dependency cycles (the cycle path is printed) | error |
| `build_order` is an exact permutation of module ids **and** every module appears after all of its dependencies | error |
| Every module has at least one `bdd_scenarios` entry | error |
| Every MUST is owned by exactly one module | error (unowned) / warning (multi-owned) |
| Every MUST has at least one scenario | error |
| Every manifest scenario appears verbatim in spec section 7 | error |
| Every `**M<n>**` in spec section 8 exists in `must_requirements` | error |
| Threat with `dread_total >= 30` has `bdd_scenarios` | error |
| `dread_total` equals the sum of its components | warning |
| Scenario names unique across modules; `test_path` present | warning |

## Design notes

- `spec_sections` lets `/build-spec` load only the headings a module needs via
  `spec-slice.sh`, instead of the whole spec. That is why the spec is never
  compressed over itself — economy comes from slicing, not from destroying prose.
- Keep modules small enough that one module is one test file. If a module owns
  more than ~4 MUSTs, split it.
- `build_order` is what the builder follows. Emit it as a real topological sort;
  the validator will catch you if the order and the graph disagree.
