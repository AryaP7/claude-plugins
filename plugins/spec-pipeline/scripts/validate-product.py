#!/usr/bin/env python3
"""Deterministic gate between a product idea and the engineering pipeline.

Catches the failure modes that make PRDs useless: goals nothing delivers, P0
features serving no goal, metrics with no baseline, risks nobody could disprove,
and an MVP that never had a cut made. Same contract as validate-manifest.py.

Usage: validate-product.py <product.manifest.json> [--json]
Exit 0 = clean (warnings allowed), 1 = errors, 2 = unreadable manifest.
"""
import json, os, re, sys

ERRORS, WARNINGS = [], []
def err(m): ERRORS.append(m)
def warn(m): WARNINGS.append(m)

ID_PATTERNS = {"personas": r"P\d+", "problems": r"PR\d+", "goals": r"G\d+",
               "risks": r"R\d+", "components": r"C\d+", "features": r"F\d+"}
HAS_NUMBER = re.compile(r"\d")
VAGUE_METRIC = re.compile(r"\b(engagement|satisfaction|better|improve[ds]?|more|quality|experience)\b", re.I)
PLACEHOLDER = re.compile(r"^\s*(tbd|todo|n/?a|\?+|-)\s*$", re.I)

def load(path):
    try:
        with open(path, encoding="utf-8") as f: return json.load(f)
    except FileNotFoundError:
        print(f"FATAL: product manifest not found: {path}", file=sys.stderr); sys.exit(2)
    except json.JSONDecodeError as e:
        print(f"FATAL: not valid JSON ({e}); rewrite it before continuing.", file=sys.stderr); sys.exit(2)

def collect(m, key):
    out, seen = {}, set()
    pat = re.compile(f"^{ID_PATTERNS[key]}$")
    for i, item in enumerate(m.get(key) or []):
        iid = item.get("id")
        if not iid: err(f"{key}[{i}] has no id"); continue
        if not pat.match(iid): err(f"{key} id '{iid}' must match {ID_PATTERNS[key]}")
        if iid in seen: err(f"duplicate {key} id: {iid}")
        seen.add(iid); out[iid] = item
    return out

def refs(container, cid, field, target, label, required=True):
    vals = container.get(field) or []
    if required and not vals:
        err(f"{cid} lists no {field} — {label}")
    for v in vals:
        if v not in target: err(f"{cid} references unknown {field[:-1] if field.endswith('s') else field} '{v}'")
    return vals

def main():
    args = [a for a in sys.argv[1:]]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    if not args:
        print("usage: validate-product.py <product.manifest.json>", file=sys.stderr); sys.exit(2)
    mpath = args[0]; m = load(mpath)
    root = os.path.dirname(os.path.abspath(mpath))
    repo = os.path.dirname(os.path.dirname(root)) if root.endswith(os.sep+"product") or os.path.basename(root)=="product" else os.getcwd()

    for k in ("product_version", "product", "features", "goals", "problems", "build_order"):
        if k not in m: err(f"missing required top-level key: {k}")

    personas   = collect(m, "personas")
    problems   = collect(m, "problems")
    goals      = collect(m, "goals")
    risks      = collect(m, "risks")
    components = collect(m, "components")
    features   = collect(m, "features")

    if not features: err("no features — nothing to build"); return finish(as_json)
    if not goals:    err("no goals — there is no way to tell whether this worked")

    # ---- goals: metric quality ----
    for gid, g in goals.items():
        refs(g, gid, "problems", problems, "a goal that serves no stated problem is decoration")
        mt = g.get("metric") or {}
        for field in ("name", "baseline", "target", "measured_by"):
            v = str(mt.get(field, "")).strip()
            if not v or PLACEHOLDER.match(v):
                err(f"{gid} metric is missing '{field}' — a goal without one is not measurable")
        target = str(mt.get("target", ""))
        if target and not HAS_NUMBER.search(target):
            err(f"{gid} target '{target}' contains no number — it cannot be hit or missed")
        name = str(mt.get("name", ""))
        if name and VAGUE_METRIC.search(name) and not HAS_NUMBER.search(name):
            warn(f"{gid} metric name '{name}' is vague; name the observable event you will count")
        base = str(mt.get("baseline", "")).lower()
        if "unknown" in base and not any("instrument" in str(f.get("name","")).lower()
                                         or "instrument" in " ".join(f.get("acceptance") or []).lower()
                                         for f in features.values()):
            warn(f"{gid} baseline is unknown but no feature instruments it — add one or you cannot "
                 f"tell whether you hit the target")

    # ---- problems ----
    for pid, p in problems.items():
        refs(p, pid, "personas", personas, "a problem with no user is a guess", required=False)
        if not str(p.get("statement", "")).strip(): err(f"{pid} has no statement")

    # ---- risks: must be falsifiable ----
    for rid, r in risks.items():
        sig = str(r.get("invalidated_by", "")).strip()
        if not sig or PLACEHOLDER.match(sig):
            err(f"{rid} has no 'invalidated_by' — an assumption you cannot disprove is a belief, "
                f"not a risk")
        if not str(r.get("assumption", "")).strip(): err(f"{rid} states no assumption")

    # ---- features: traceability ----
    slugs = {}
    for fid, f in features.items():
        prio = str(f.get("priority", "")).upper()
        if prio not in {"P0", "P1", "P2", "P3"}:
            err(f"{fid} priority '{f.get('priority')}' must be P0-P3")
        refs(f, fid, "problems", problems, "a feature serving no problem is scope creep")
        refs(f, fid, "components", components, "name the component that owns it")
        refs(f, fid, "personas", personas, "", required=False)
        gs = refs(f, fid, "goals", goals, "", required=False)
        if prio == "P0" and not gs:
            err(f"{fid} is P0 but serves no goal — either it is not P0, or a goal is missing")
        if not (f.get("acceptance") or []):
            err(f"{fid} has no acceptance signals — /master-spec would have nothing to turn into scenarios")
        sl = f.get("spec_slug")
        if not sl: warn(f"{fid} has no spec_slug; /master-spec --feature will have to invent one")
        elif sl in slugs: err(f"{fid} and {slugs[sl]} share spec_slug '{sl}'")
        else: slugs[sl] = fid
        st = f.get("spec_status", "pending")
        if st not in {"pending", "specced", "built"}:
            warn(f"{fid} spec_status '{st}' is not pending/specced/built")
        brief = f.get("brief")
        if not brief: err(f"{fid} names no brief file")
        else:
            for cand in (brief, os.path.join(repo, brief), os.path.join(root, os.path.basename(brief)),
                         os.path.join(root, "features", os.path.basename(brief))):
                if os.path.isfile(cand): break
            else: err(f"{fid} brief not found on disk: {brief}")

    # ---- every goal delivered ----
    for gid in goals:
        servers = [fid for fid, f in features.items()
                   if gid in (f.get("goals") or []) and str(f.get("priority","")).upper() in {"P0","P1"}]
        if not servers:
            err(f"{gid} is not served by any P0 or P1 feature — nothing you are building delivers it")

    # ---- orphans ----
    for pid in problems:
        if not any(pid in (f.get("problems") or []) for f in features.values()):
            warn(f"{pid} is not addressed by any feature — solve it or move it to non-goals")
    for pid in personas:
        if not any(pid in (f.get("personas") or []) for f in features.values()):
            warn(f"{pid} is not served by any feature")
    for cid in components:
        if not any(cid in (f.get("components") or []) for f in features.values()):
            warn(f"{cid} is not used by any feature — is it needed for the MVP?")

    # ---- dependency graph ----
    graph = {}
    for fid, f in features.items():
        deps = f.get("depends_on") or []
        for d in deps:
            if d == fid: err(f"{fid} depends on itself")
            elif d not in features: err(f"{fid} depends on unknown feature '{d}'")
        graph[fid] = [d for d in deps if d in features and d != fid]

    WHITE, GREY, BLACK = 0, 1, 2
    color = {n: WHITE for n in graph}
    for start in graph:
        if color[start] != WHITE: continue
        stack = [(start, iter(graph[start]))]; color[start] = GREY; path = [start]
        while stack:
            node, it = stack[-1]; nxt = next(it, None)
            if nxt is None: color[node] = BLACK; stack.pop(); path.pop()
            elif color.get(nxt) == GREY:
                err("feature dependency cycle: " + " -> ".join(path[path.index(nxt):] + [nxt]))
                color[node] = BLACK; stack.pop(); path.pop()
            elif color.get(nxt) == WHITE:
                color[nxt] = GREY; path.append(nxt); stack.append((nxt, iter(graph[nxt])))

    order = m.get("build_order") or []
    if sorted(order) != sorted(features):
        missing = set(features) - set(order); extra = set(order) - set(features)
        if missing: err(f"build_order omits feature(s): {', '.join(sorted(missing))}")
        if extra:   err(f"build_order names unknown feature(s): {', '.join(sorted(extra))}")
        if len(order) != len(set(order)): err("build_order contains duplicates")
    else:
        pos = {f: i for i, f in enumerate(order)}
        for fid, deps in graph.items():
            for d in deps:
                if pos[d] > pos[fid]:
                    err(f"build_order is not topological: '{fid}' (position {pos[fid]}) comes before "
                        f"its dependency '{d}' (position {pos[d]})")

    # ---- scope discipline ----
    ngs = m.get("non_goals") or []
    if len(ngs) < 3:
        warn(f"only {len(ngs)} non-goal(s) — under three usually means the scope is not bounded yet")
    phases = m.get("phases") or {}
    if phases:
        placed = [f for lst in phases.values() for f in lst]
        for fid in features:
            if fid not in placed: warn(f"{fid} is in no phase")
        for f in placed:
            if f not in features: err(f"phases reference unknown feature '{f}'")
        dupes = {f for f in placed if placed.count(f) > 1}
        for f in sorted(dupes): warn(f"{f} appears in more than one phase")
        for pname, lst in phases.items():
            if pname.lower() in {"mvp", "v0", "phase 1", "phase1"} and len(lst) > 7:
                warn(f"phase '{pname}' has {len(lst)} features — over seven means no cut has been "
                     f"made yet; move the rest to a later phase")
    else:
        warn("no phases declared — everything is implicitly MVP")

    return finish(as_json)

def finish(as_json):
    if as_json:
        print(json.dumps({"ok": not ERRORS, "errors": ERRORS, "warnings": WARNINGS}, indent=2))
    else:
        for e in ERRORS: print(f"ERROR   {e}")
        for w in WARNINGS: print(f"warning {w}")
        print(f"\n{len(ERRORS)} error(s), {len(WARNINGS)} warning(s)"
              + ("" if ERRORS else " -- product definition is coherent"))
    sys.exit(1 if ERRORS else 0)

if __name__ == "__main__":
    main()
