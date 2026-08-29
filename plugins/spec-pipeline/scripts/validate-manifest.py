#!/usr/bin/env python3
"""Deterministic gate between master-spec and build-spec.

v2 asserted in prose that build_order was "a valid topological sort" and that
every MUST had a scenario. Nothing checked it -- the model graded its own
homework. This does the checking: schema, unique ids, dependency existence,
cycle detection, real topological-order verification, MUST/scenario coverage in
both directions, and DREAD-ranked threats without a security test.

Usage: validate-manifest.py <manifest.json> [--json] [--dread-threshold N]
Exit 0 = clean (warnings allowed), 1 = errors, 2 = unreadable manifest.
"""
import json, os, re, sys

ERRORS, WARNINGS = [], []
def err(m): ERRORS.append(m)
def warn(m): WARNINGS.append(m)

KEBAB = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")

def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        print(f"FATAL: manifest not found: {path}", file=sys.stderr); sys.exit(2)
    except json.JSONDecodeError as e:
        print(f"FATAL: manifest is not valid JSON ({e}); rewrite it before building.", file=sys.stderr); sys.exit(2)

def parse_spec(path):
    """Pull scenario names (section 7) and MUST ids (section 8) out of the spec."""
    if not path or not os.path.isfile(path):
        return None, None
    text = open(path, encoding="utf-8").read()
    scen = set(m.group(1).strip() for m in
               re.finditer(r"^\s*[-*]?\s*\*\*Scenario:\*\*\s*(.+?)\s*$", text, re.M))
    musts = set(m.group(1).strip() for m in
                re.finditer(r"^\s*[-*]\s*\*\*(M\d+)\*\*", text, re.M))
    return scen, musts

def main():
    args = [a for a in sys.argv[1:]]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    thr = 30
    if "--dread-threshold" in args:
        i = args.index("--dread-threshold"); thr = int(args[i+1]); del args[i:i+2]
    if not args:
        print("usage: validate-manifest.py <manifest.json>", file=sys.stderr); sys.exit(2)
    mpath = args[0]
    m = load(mpath)
    root = os.path.dirname(os.path.abspath(mpath))

    for k in ("spec_version", "feature", "modules", "build_order"):
        if k not in m: err(f"missing required top-level key: {k}")
    modules = m.get("modules") or []
    if not isinstance(modules, list) or not modules:
        err("modules must be a non-empty array")
        return finish(as_json)

    # --- modules ---
    ids, paths = [], {}
    for i, mod in enumerate(modules):
        mid = mod.get("id", "")
        if not mid: err(f"modules[{i}] has no id"); continue
        if not KEBAB.match(mid): err(f"module id '{mid}' is not kebab-case")
        if mid in ids: err(f"duplicate module id: {mid}")
        ids.append(mid)
        p = mod.get("path", "")
        if not p: err(f"module '{mid}' has no path")
        elif p.startswith("/") or ".." in p.split("/"):
            err(f"module '{mid}' path must be repo-relative with no '..': {p}")
        elif p in paths: err(f"modules '{paths[p]}' and '{mid}' claim the same path: {p}")
        else: paths[p] = mid
        if not mod.get("bdd_scenarios"):
            err(f"module '{mid}' has no bdd_scenarios -- build-spec would have no test to write")
        if not mod.get("must_requirements"):
            warn(f"module '{mid}' claims no must_requirements")
        if not mod.get("test_path"):
            warn(f"module '{mid}' has no test_path; the test-first hook will guess it")

    idset = set(ids)

    # --- dependency graph ---
    graph = {}
    for mod in modules:
        mid = mod.get("id");  deps = mod.get("depends_on") or []
        if not mid: continue
        for d in deps:
            if d == mid: err(f"module '{mid}' depends on itself")
            elif d not in idset: err(f"module '{mid}' depends on unknown module '{d}'")
        graph[mid] = [d for d in deps if d in idset and d != mid]

    # cycle detection (iterative DFS, reports the actual cycle)
    WHITE, GREY, BLACK = 0, 1, 2
    color = {n: WHITE for n in graph}
    for start in graph:
        if color[start] != WHITE: continue
        stack = [(start, iter(graph[start]))]; color[start] = GREY; path = [start]
        while stack:
            node, it = stack[-1]
            nxt = next(it, None)
            if nxt is None:
                color[node] = BLACK; stack.pop(); path.pop()
            elif color.get(nxt) == GREY:
                cyc = path[path.index(nxt):] + [nxt]
                err("dependency cycle: " + " -> ".join(cyc)); color[node] = BLACK; stack.pop(); path.pop()
            elif color.get(nxt) == WHITE:
                color[nxt] = GREY; path.append(nxt); stack.append((nxt, iter(graph[nxt])))

    # --- build_order is genuinely topological ---
    order = m.get("build_order") or []
    if sorted(order) != sorted(ids):
        missing = idset - set(order); extra = set(order) - idset
        if missing: err(f"build_order omits module(s): {', '.join(sorted(missing))}")
        if extra: err(f"build_order names unknown module(s): {', '.join(sorted(extra))}")
        if len(order) != len(set(order)): err("build_order contains duplicates")
    else:
        pos = {mid: i for i, mid in enumerate(order)}
        for mid, deps in graph.items():
            for d in deps:
                if pos[d] > pos[mid]:
                    err(f"build_order is not topological: '{mid}' (position {pos[mid]}) "
                        f"is built before its dependency '{d}' (position {pos[d]})")

    # --- MUST coverage, both directions ---
    must_defs = m.get("must_requirements") or []
    declared = {}
    for r in must_defs:
        rid = r.get("id")
        if not rid: err("must_requirements entry has no id"); continue
        if rid in declared: err(f"duplicate MUST id: {rid}")
        declared[rid] = r
        if not r.get("bdd_scenarios"):
            err(f"{rid} has no bdd_scenarios -- an untestable MUST is a wish, not a requirement")
    claimed = {}
    for mod in modules:
        for rid in (mod.get("must_requirements") or []):
            if rid not in declared:
                err(f"module '{mod.get('id')}' claims unknown MUST '{rid}'")
            claimed.setdefault(rid, []).append(mod.get("id"))
    for rid in declared:
        if rid not in claimed: err(f"{rid} is not owned by any module -- it will never be built")
        elif len(claimed[rid]) > 1:
            warn(f"{rid} is claimed by multiple modules ({', '.join(claimed[rid])}); ownership should be singular")

    # --- scenario names unique and grounded in the spec ---
    all_scen = []
    for mod in modules: all_scen += (mod.get("bdd_scenarios") or [])
    dupes = {s for s in all_scen if all_scen.count(s) > 1}
    for s in sorted(dupes):
        warn(f"scenario '{s}' is listed by more than one module; test names must stay unique")

    spec_file = m.get("spec_file") or os.path.join(root, f"{m.get('slug') or m.get('feature')}.md")
    if not os.path.isabs(spec_file) and not os.path.isfile(spec_file):
        spec_file = os.path.join(root, os.path.basename(spec_file))
    spec_scen, spec_musts = parse_spec(spec_file)
    if spec_scen is None:
        warn(f"spec file not readable ({spec_file}); skipped spec<->manifest cross-checks")
    else:
        for s in sorted(set(all_scen)):
            if s not in spec_scen:
                err(f"manifest scenario '{s}' does not appear in the spec's section 7 -- drift")
        orphan_scen = spec_scen - set(all_scen)
        for s in sorted(orphan_scen):
            warn(f"spec scenario '{s}' is not assigned to any module")
        for rid in sorted(spec_musts - set(declared)):
            err(f"spec declares {rid} but the manifest does not -- build-spec would never build it")
        for rid in sorted(set(declared) - spec_musts):
            warn(f"manifest declares {rid} with no matching '**{rid}**' line in the spec")

    # --- threats: a high-DREAD threat must have a test ---
    for t in (m.get("threats") or []):
        tid = t.get("id", "?"); total = t.get("dread_total")
        d = t.get("dread") or {}
        if isinstance(d, dict) and len(d) >= 5:
            s = sum(v for v in d.values() if isinstance(v, (int, float)))
            if total is not None and abs(s - total) > 0.01:
                warn(f"threat {tid}: dread_total {total} != sum of components {s}")
            total = total if total is not None else s
        if total is None: warn(f"threat {tid} has no dread_total"); continue
        if total >= thr and not t.get("bdd_scenarios"):
            err(f"threat {tid} scores {total} (>= {thr}) but has no bdd_scenarios -- "
                f"high-severity threats need a test, not just a mitigation sentence")
        if not t.get("module"): warn(f"threat {tid} names no owning module")

    return finish(as_json)

def finish(as_json):
    if as_json:
        print(json.dumps({"ok": not ERRORS, "errors": ERRORS, "warnings": WARNINGS}, indent=2))
    else:
        for e in ERRORS: print(f"ERROR   {e}")
        for w in WARNINGS: print(f"warning {w}")
        print(f"\n{len(ERRORS)} error(s), {len(WARNINGS)} warning(s)"
              + ("" if ERRORS else " -- manifest is buildable"))
    sys.exit(1 if ERRORS else 0)

if __name__ == "__main__":
    main()
