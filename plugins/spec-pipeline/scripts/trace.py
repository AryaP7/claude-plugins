#!/usr/bin/env python3
"""Whole-chain traceability checker.

Walks  goal -> requirement -> feature -> ADR -> spec MUST -> module -> test -> commit
and reports every broken link, tagged with the layer it breaks in. This is the
mechanical half of the context contract; what it cannot check is listed at the end
of its own output, so the split between guaranteed and judged stays visible.

Usage: trace.py [--json] [--repo PATH]
Exit 0 = chain intact (warnings allowed), 1 = broken links, 2 = nothing to trace.
"""
import json, os, re, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sp_layers as L
import sp_claims as SC

BREAKS, WARNS = [], []
def brk(layer, msg): BREAKS.append((layer, msg))
def wrn(layer, msg): WARNS.append((layer, msg))

JUDGEMENT = [
    "whether the problem is real",
    "whether the persona is credible",
    "whether a metric target is realistic",
    "whether the prioritisation makes sense",
    "whether the solution actually addresses the problem",
    "whether an assumption is weak",
    "whether the architecture choice is appropriate",
    "whether a test asserts the behaviour its name claims",
]

def git(repo, *a):
    r = subprocess.run(["git", "-C", repo, *a], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else ""

def main():
    args = sys.argv[1:]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    repo = args[args.index("--repo")+1] if "--repo" in args else L.find_repo()

    prod, _  = L.load("product", repo)
    scope, _ = L.load("scope", repo)
    arch, _  = L.load("architecture", repo)
    specs    = L.spec_manifests(repo)
    state    = L.load_state(repo)

    if prod and (prod.get("claims") or prod.get("decisions")):
        pass
    if not any([prod, scope, arch, specs]):
        print("Nothing to trace: no product, scope, architecture or spec manifests found.\n"
              "Start with /discover.", file=sys.stderr)
        sys.exit(2)

    G  = L.index((prod or {}).get("goals"));       PR = L.index((prod or {}).get("problems"))
    P  = L.index((prod or {}).get("personas"));    CN = L.index((prod or {}).get("constraints"))
    RK = L.index((prod or {}).get("risks"))
    F  = L.index((scope or {}).get("features"))
    C  = L.index((arch or {}).get("components"));  D  = L.index((arch or {}).get("decisions"))

    # ---------- PRODUCT -> PLANNING ----------
    if prod and not scope:
        brk("planning", "a product is defined but nothing is scoped — no features exist. Run /scope.")
    for gid, g in G.items():
        if not (g.get("problems") or []):
            brk("product", f"goal {gid} serves no problem — it traces to no stated user need")
        servers = [f for f in F.values() if gid in (f.get("goals") or [])
                   and str(f.get("priority", "")).upper() in {"P0", "P1"}]
        if F and not servers:
            brk("planning", f"goal {gid} is delivered by no P0/P1 feature — nothing being built achieves it")
    for pid in PR:
        if F and not any(pid in (f.get("problems") or []) for f in F.values()):
            wrn("planning", f"problem {pid} is addressed by no feature — solve it or move it to non-goals")
    for pid in P:
        if F and not any(pid in (f.get("personas") or []) for f in F.values()):
            wrn("planning", f"persona {pid} is served by no feature")
    for rid, r in RK.items():
        if not str(r.get("invalidated_by", "")).strip():
            brk("product", f"risk {rid} has no invalidation signal — it cannot be disproved, so it is a belief")

    # ---------- DECISIONS vs SCOPE: mechanical contradiction detection ----------
    P_CLAIMS = (prod or {}).get("claims") or []
    P_DECS   = (prod or {}).get("decisions") or []
    for did, fid, msg in SC.find_contradictions(P_DECS, (scope or {}).get("features")):
        brk("planning", f"CONTRADICTION: {msg}")
    for did, cid, msg in SC.stale_claims(P_CLAIMS, P_DECS):
        brk("product", f"STALE: {msg}")
    cl_index = {c.get("id"): c for c in P_CLAIMS if c.get("id")}
    for d in P_DECS:
        if str(d.get("status", "active")).lower() != "active":
            continue
        for cid in d.get("based_on") or []:
            if cid not in cl_index:
                brk("product", f"{d.get('id')} is based on unknown claim '{cid}'")

    # ---------- PLANNING -> ARCHITECTURE ----------
    for fid, f in F.items():
        for g in f.get("goals") or []:
            if g not in G: brk("planning", f"feature {fid} references unknown goal '{g}'")
        for p in f.get("problems") or []:
            if p not in PR: brk("planning", f"feature {fid} references unknown problem '{p}'")
        if not (f.get("problems") or []):
            brk("planning", f"feature {fid} traces to no problem — it is scope creep until it does")
        comps = f.get("components") or []
        if arch and not comps:
            brk("architecture", f"feature {fid} has no owning component — no part of the system owns it")
        for c in comps:
            if c not in C: brk("architecture", f"feature {fid} names unknown component '{c}'")
        for d in f.get("depends_on") or []:
            if d not in F: brk("planning", f"feature {fid} depends on nonexistent feature '{d}'")
        for c in f.get("constraints") or []:
            if c not in CN: brk("product", f"feature {fid} cites unknown constraint '{c}'")

    # ---------- ARCHITECTURE: decisions vs declared constraints ----------
    for did, d in D.items():
        for c in d.get("components") or []:
            if c not in C: brk("architecture", f"decision {did} governs unknown component '{c}'")
        for c in d.get("constraints") or []:
            if c not in CN: brk("architecture", f"decision {did} cites unknown constraint '{c}'")
        for c in d.get("violates") or []:
            cc = CN.get(c)
            brk("architecture", f"decision {did} is recorded as violating constraint {c}"
                                f" ({cc.get('statement','?') if cc else 'unknown'}) — resolve it or "
                                f"withdraw the constraint")
        if not str(d.get("revisit_when", "")).strip():
            wrn("architecture", f"decision {did} has no revisit condition — nobody can reopen it")

    # ---------- PLANNING -> ENGINEERING SPEC ----------
    slug_to_feature = {}
    for fid, f in F.items():
        sl = f.get("spec_slug")
        if sl: slug_to_feature.setdefault(sl, []).append(fid)
        st = f.get("spec_status", "pending")
        if st in ("specced", "built") and sl not in specs:
            brk("spec", f"feature {fid} is marked '{st}' but docs/specs/{sl}.manifest.json does not exist")
    for sl, fids in slug_to_feature.items():
        if len(fids) > 1: brk("planning", f"features {', '.join(fids)} share spec_slug '{sl}'")

    for slug, man in specs.items():
        if man.get("_corrupt"):
            brk("spec", f"docs/specs/{slug}.manifest.json is not valid JSON"); continue
        owner = slug_to_feature.get(slug)
        if F and not owner:
            brk("spec", f"engineering spec '{slug}' traces to no feature — it exists outside product intent")
        reqs = L.index(man.get("must_requirements"))
        if not reqs:
            brk("spec", f"spec '{slug}' declares no MUST requirements — its build cannot be verified")
        mods = man.get("modules") or []
        claimed = {}
        for m in mods:
            mid = m.get("id")
            for r in m.get("must_requirements") or []:
                if r not in reqs: brk("spec", f"{slug}/{mid} claims unknown requirement '{r}'")
                claimed.setdefault(r, []).append(mid)
            if not (m.get("must_requirements") or []):
                brk("spec", f"module {slug}/{mid} implements no requirement — it traces to nothing")
            if not (m.get("bdd_scenarios") or []):
                brk("spec", f"module {slug}/{mid} has no scenario — no test can be traced to it")
        for r in reqs:
            if r not in claimed:
                brk("spec", f"requirement {slug}/{r} is owned by no module — it will never be built")

    # ---------- EXECUTION ----------
    act = state.get("active") or {}
    dod = state.get("dod") or {}
    if act.get("_corrupt"):
        brk("execution", "the build state file is corrupt — gates are armed (fail-closed), but the "
                         "cursor is unusable; re-run /build-spec with --force to restart")
    elif act:
        man_path = act.get("manifest", "")
        slug = os.path.basename(man_path).replace(".manifest.json", "")
        if act.get("status") == "COMPLETE":
            if not dod:
                brk("execution", f"build of '{slug}' is COMPLETE with no Definition-of-Done receipt")
            elif not dod.get("ok"):
                brk("execution", f"build of '{slug}' is COMPLETE but the DoD receipt records a failure "
                                 f"(exit {dod.get('exit')})")
            for fid, f in F.items():
                if f.get("spec_slug") == slug and f.get("spec_status") != "built":
                    wrn("execution", f"build of '{slug}' completed but feature {fid} is still "
                                     f"'{f.get('spec_status')}' — update it to 'built'")
        for m in (act.get("blocked") or {}):
            wrn("execution", f"module '{m}' is blocked: {(act.get('blocked') or {})[m]}")
    for fid, f in F.items():
        if f.get("spec_status") == "built":
            sl = f.get("spec_slug")
            if not dod or dod.get("manifest", "").find(sl or "\0") < 0:
                if not (dod and dod.get("ok")):
                    wrn("execution", f"feature {fid} is marked 'built' but no passing DoD receipt "
                                     f"references its spec")

    # ---------- commits ----------
    if act and act.get("completed_modules"):
        log = git(repo, "log", "--oneline", "-80")
        for mod in act["completed_modules"]:
            if log and mod not in log:
                wrn("execution", f"module '{mod}' is marked complete but no recent commit message "
                                 f"mentions it — the commit trail is the rollback mechanism")

    if as_json:
        print(json.dumps({"ok": not BREAKS,
                          "breaks": [{"layer": l, "message": m} for l, m in BREAKS],
                          "warnings": [{"layer": l, "message": m} for l, m in WARNS],
                          "not_checkable": JUDGEMENT}, indent=2))
    else:
        order = ["product", "planning", "architecture", "spec", "execution"]
        for layer in order:
            items = [m for l, m in BREAKS if l == layer]
            if items:
                print(f"\n[{layer.upper()}] {len(items)} broken link(s)")
                for m in items: print(f"  BREAK   {m}")
        for layer in order:
            items = [m for l, m in WARNS if l == layer]
            if items:
                for m in items: print(f"  warning [{layer}] {m}")
        print(f"\n{len(BREAKS)} broken link(s), {len(WARNS)} warning(s)"
              + ("" if BREAKS else " -- traceability chain is intact"))
        print("\nNot mechanically checkable (model judgement, review these yourself):")
        for j in JUDGEMENT: print(f"  - {j}")
    sys.exit(1 if BREAKS else 0)

if __name__ == "__main__":
    main()
