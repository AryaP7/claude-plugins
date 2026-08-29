#!/usr/bin/env python3
"""PLANNING-layer gate: features, priorities, phases, dependencies, build order.
Cross-checks every id against the PRODUCT layer. Usage: validate-scope.py <scope.manifest.json> [--json]
Exit 0 = clean, 1 = errors, 2 = unreadable."""
import json, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sp_graph import find_cycles, check_order, build_graph
import sp_layers as L

E, W = [], []
def err(m): E.append(m)
def warn(m): W.append(m)
FID = re.compile(r"^F\d+$")

def main():
    args = [a for a in sys.argv[1:]]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    if not args: sys.exit("usage: validate-scope.py <scope.manifest.json>")
    mpath = os.path.abspath(args[0])
    try: m = json.load(open(mpath, encoding="utf-8"))
    except FileNotFoundError: print(f"FATAL: not found: {mpath}", file=sys.stderr); sys.exit(2)
    except json.JSONDecodeError as e: print(f"FATAL: invalid JSON ({e})", file=sys.stderr); sys.exit(2)

    repo = L.find_repo(os.path.dirname(mpath))
    prod, ppath = L.load("product", repo)
    if prod is None:
        err(f"no product manifest at {ppath} — /scope requires a validated product layer. Run /discover.")
        prod = {}
    P  = L.index(prod.get("personas")); PR = L.index(prod.get("problems"))
    G  = L.index(prod.get("goals"));    CN = L.index(prod.get("constraints"))

    feats = m.get("features") or []
    if not feats: err("no features — nothing to plan"); return finish(as_json)

    seen, slugs = set(), {}
    for i, f in enumerate(feats):
        fid = f.get("id")
        if not fid: err(f"features[{i}] has no id"); continue
        if not FID.match(fid): err(f"feature id '{fid}' must match F<n>")
        if fid in seen: err(f"duplicate feature id: {fid}")
        seen.add(fid)
        prio = str(f.get("priority", "")).upper()
        if prio not in {"P0", "P1", "P2", "P3"}:
            err(f"{fid} priority '{f.get('priority')}' must be P0-P3")
        st = f.get("spec_status", "pending")
        if st not in {"pending", "specced", "built"}:
            err(f"{fid} spec_status '{st}' must be pending, specced or built")
        if not (f.get("problems") or []):
            err(f"{fid} traces to no problem — it is scope creep until it does")
        for p in f.get("problems") or []:
            if p not in PR: err(f"{fid} references unknown problem '{p}'")
        gs = f.get("goals") or []
        for g in gs:
            if g not in G: err(f"{fid} references unknown goal '{g}'")
        if prio == "P0" and not gs:
            err(f"{fid} is P0 but serves no goal — either it is not P0, or a goal is missing")
        for p in f.get("personas") or []:
            if p not in P: err(f"{fid} references unknown persona '{p}'")
        for c in f.get("constraints") or []:
            if c not in CN: err(f"{fid} cites unknown constraint '{c}'")
        if not (f.get("acceptance") or []):
            err(f"{fid} has no acceptance signals — /master-spec would have nothing to turn into scenarios")
        if not (f.get("components") or []):
            warn(f"{fid} has no owning component (expected until /architect has run)")
        sl = f.get("spec_slug")
        if not sl: warn(f"{fid} has no spec_slug")
        elif sl in slugs: err(f"{fid} and {slugs[sl]} share spec_slug '{sl}'")
        else: slugs[sl] = fid
        b = f.get("brief")
        if not b: err(f"{fid} names no brief file")
        else:
            if not any(os.path.isfile(c) for c in
                       (b, os.path.join(repo, b), os.path.join(os.path.dirname(mpath), os.path.basename(b)),
                        os.path.join(os.path.dirname(mpath), "features", os.path.basename(b)))):
                err(f"{fid} brief not found on disk: {b}")

    # every goal delivered
    for gid in G:
        if not [f for f in feats if gid in (f.get("goals") or [])
                and str(f.get("priority", "")).upper() in {"P0", "P1"}]:
            err(f"goal {gid} is delivered by no P0 or P1 feature — nothing being built achieves it")
    for pid in PR:
        if not any(pid in (f.get("problems") or []) for f in feats):
            warn(f"problem {pid} is addressed by no feature")

    graph = build_graph(feats, on_error=err)
    for cyc in find_cycles(graph): err("feature dependency cycle: " + " -> ".join(cyc))
    for e in check_order(m.get("build_order") or [], graph): err(e)

    phases = m.get("phases") or {}
    if not phases: warn("no phases declared — everything is implicitly MVP")
    else:
        placed = [x for lst in phases.values() for x in lst]
        for fid in seen:
            if fid not in placed: warn(f"{fid} is in no phase")
        for x in placed:
            if x not in seen: err(f"phases reference unknown feature '{x}'")
        for x in sorted({x for x in placed if placed.count(x) > 1}):
            warn(f"{x} appears in more than one phase")
        for name, lst in phases.items():
            if re.match(r"^(mvp|v0|phase\s*1|launch|first)", name.strip(), re.I) and len(lst) > 7:
                warn(f"phase '{name}' has {len(lst)} features — over seven means no cut has been made")
        # feature.phase must agree with the phases map
        for f in feats:
            fp = f.get("phase")
            if fp and fp in phases and f.get("id") not in phases[fp]:
                err(f"{f.get('id')} declares phase '{fp}' but is not listed under it in `phases`")
    return finish(as_json)

def finish(as_json):
    if as_json: print(json.dumps({"ok": not E, "errors": E, "warnings": W}, indent=2))
    else:
        for e in E: print(f"ERROR   {e}")
        for w in W: print(f"warning {w}")
        print(f"\n{len(E)} error(s), {len(W)} warning(s)" + ("" if E else " -- scope is coherent"))
    sys.exit(1 if E else 0)

if __name__ == "__main__": main()
