#!/usr/bin/env python3
"""PRODUCT-layer gate: problems, personas, jobs, constraints, assumptions, goals,
metrics, non-goals, risks -- and their agreement with the PRD a human reads.

Features are NOT this layer's concern; they belong to scope.manifest.json and
validate-scope.py. Keeping the layers separate is what lets you re-scope without
re-interviewing.

Usage: validate-product.py <product.manifest.json> [--json]
Exit 0 = clean (warnings allowed), 1 = errors, 2 = unreadable.
"""
import json, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sp_layers as L
import sp_claims as C

E, W = [], []
def err(m): E.append(m)
def warn(m): W.append(m)

ID = {"personas": r"P\d+", "problems": r"PR\d+", "goals": r"G\d+", "risks": r"R\d+",
      "constraints": r"CN\d+", "assumptions": r"A\d+", "jobs": r"J\d+",
      "open_questions": r"Q\d+", "claims": r"CL\d+", "opportunities": r"OPP\d+",
      "solutions": r"SOL\d+", "decisions": r"DEC-\d+"}
# "TBD" anywhere, not only as the entire value -- v3 accepted "TBD - to be determined".
PLACEHOLDER = re.compile(r"\b(tbd|to be determined|todo|n/?a|figure out|decide later)\b|^\s*[-?]+\s*$", re.I)
# A target must carry a quantity with meaning, not merely contain a digit.
QUANTITY = re.compile(r"\d+(\.\d+)?\s*(%|percent|x\b|/|per\b|ms\b|s\b|m\b|h\b|d\b|days?\b|weeks?\b|"
                      r"users?\b|customers?\b|k\b|rps\b)|\bfrom\s+\d|\bunder\s+\d|\bover\s+\d|"
                      r"\bat least\s+\d|\bbelow\s+\d|\babove\s+\d|^\s*\d+(\.\d+)?\s*$", re.I)
VAGUE = re.compile(r"\b(engagement|satisfaction|better|improve[ds]?|more|quality|experience|"
                   r"usage|adoption|growth|success)\b", re.I)

def collect(m, key, required=True):
    out, seen = {}, set()
    pat = re.compile(f"^{ID[key]}$")
    items = m.get(key)
    if items is None:
        if required: err(f"missing required top-level key: {key}")
        return out
    for i, item in enumerate(items):
        if not isinstance(item, dict): err(f"{key}[{i}] is not an object"); continue
        iid = item.get("id")
        if not iid: err(f"{key}[{i}] has no id"); continue
        if not pat.match(iid): err(f"{key} id '{iid}' must match {ID[key]}")
        if iid in seen: err(f"duplicate {key} id: {iid}")
        seen.add(iid); out[iid] = item
    return out

def blank(v): return not str(v or "").strip() or bool(PLACEHOLDER.search(str(v)))

def main():
    args = [a for a in sys.argv[1:]]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    if not args: sys.exit("usage: validate-product.py <product.manifest.json>")
    mpath = os.path.abspath(args[0])
    try: m = json.load(open(mpath, encoding="utf-8"))
    except FileNotFoundError: print(f"FATAL: not found: {mpath}", file=sys.stderr); sys.exit(2)
    except json.JSONDecodeError as e: print(f"FATAL: invalid JSON ({e})", file=sys.stderr); sys.exit(2)

    root = os.path.dirname(mpath)
    repo = L.find_repo(root)

    for k in ("product_version", "product"):
        if not str(m.get(k, "")).strip(): err(f"missing required top-level key: {k}")

    personas    = collect(m, "personas")
    problems    = collect(m, "problems")
    goals       = collect(m, "goals")
    risks       = collect(m, "risks")
    constraints = collect(m, "constraints", required=False)
    assumptions = collect(m, "assumptions", required=False)
    jobs        = collect(m, "jobs", required=False)
    collect(m, "open_questions", required=False)
    claims      = collect(m, "claims", required=False)
    opportunities = collect(m, "opportunities", required=False)
    solutions   = collect(m, "solutions", required=False)
    decisions   = collect(m, "decisions", required=False)

    # Version gate keeps existing v4.0 product manifests valid while requiring the
    # richer model for anything authored from 4.1 onward.
    try:
        ver = float(str(m.get("product_version", "4.0"))[:3])
    except ValueError:
        ver = 4.0
    strict = ver >= 4.1

    # ---- typed claims -------------------------------------------------------
    for cid, c in claims.items():
        for msg, sev in C.claim_problems(c) + C.evidence_specificity(c):
            (err if sev == "error" else warn)(msg)
        for ref in (c.get("supports") or []) + (c.get("blocks") or []):
            if ref not in goals and ref not in problems and ref not in opportunities:
                warn(f"{cid} references '{ref}', which is not a goal, problem or opportunity")
    if strict and not claims:
        err("no claims — from product_version 4.1 the important statements must be typed "
            "(FACT / EVIDENCE / OBSERVATION / USER_REPORTED / INFERENCE / ASSUMPTION / "
            "HYPOTHESIS / DECISION / UNKNOWN) so belief cannot pass as knowledge")
    elif not claims:
        warn("no claims recorded; set product_version 4.1 and type the important statements "
             "so evidence and assumption stay distinguishable")

    # ---- opportunity -> solution options -> feature --------------------------
    for oid, o in opportunities.items():
        if not (o.get("problems") or []):
            err(f"{oid} addresses no problem")
        for x in o.get("problems") or []:
            if x not in problems: err(f"{oid} references unknown problem '{x}'")
        opts = [sl for sl in solutions.values() if sl.get("opportunity") == oid]
        if len(opts) < 2:
            err(f"{oid} has {len(opts)} solution option(s). Evaluate at least two before "
                f"committing to one, or the first idea wins by default.")
        chosen = [sl for sl in opts if sl.get("chosen")]
        if len(chosen) > 1:
            err(f"{oid} has {len(chosen)} solutions marked chosen; exactly one may be")
    for sid, sl in solutions.items():
        if sl.get("opportunity") and sl["opportunity"] not in opportunities:
            err(f"{sid} references unknown opportunity '{sl['opportunity']}'")
        if not str(sl.get("rejected_because", "")).strip() and not sl.get("chosen"):
            warn(f"{sid} was not chosen but records no reason; the rejected option is the half "
                 f"future-you will want")

    # ---- product decisions ---------------------------------------------------
    for did, d in decisions.items():
        for msg, sev in C.decision_problems(d, claim_ids=set(claims)):
            (err if sev == "error" else warn)(msg)
        sup = d.get("supersedes")
        if sup and sup not in decisions:
            err(f"{did} supersedes unknown decision '{sup}'")
        if sup and str(decisions.get(sup, {}).get("status", "active")).lower() == "active":
            err(f"{did} supersedes {sup}, but {sup} is still marked active")

    if not problems: err("no problems stated — there is nothing to solve")
    if not goals:    err("no goals — there is no way to tell whether this worked")
    if not risks:    err("risks is empty — every product rests on assumptions; an empty risk list "
                         "means they were not written down, not that there are none")
    ngs = m.get("non_goals") or []
    if len(ngs) < 3:
        err(f"only {len(ngs)} non-goal(s) — under three means the scope is not bounded yet")
    if not str(m.get("value_proposition", "")).strip():
        warn("no value_proposition — the one sentence that says why this wins is missing")

    # ---- personas ----
    prim = [p for p in personas.values() if p.get("primary")]
    if personas and not prim: warn("no persona is marked primary")
    elif len(prim) > 1: warn(f"{len(prim)} personas marked primary — a product with three primaries has none")
    for pid, p in personas.items():
        if blank(p.get("description")): err(f"{pid} has no description")

    # ---- problems ----
    for pid, p in problems.items():
        if blank(p.get("statement")): err(f"{pid} has no statement")
        for msg, sev in C.problem_problems(p):
            (err if sev == "error" else warn)(msg)
        for x in p.get("personas") or []:
            if x not in personas: err(f"{pid} references unknown persona '{x}'")
        if not (p.get("personas") or []): warn(f"{pid} names no persona — whose problem is it?")
        if blank(p.get("evidence")):
            warn(f"{pid} cites no evidence; say 'assumption — unvalidated' rather than leaving it blank")

    # ---- jobs ----
    for jid, j in jobs.items():
        for f in ("situation", "motivation", "outcome"):
            if blank(j.get(f)): err(f"{jid} is missing '{f}' (when <situation>, I want to <motivation>, so I can <outcome>)")
        for x in j.get("problems") or []:
            if x not in problems: err(f"{jid} references unknown problem '{x}'")

    # ---- constraints ----
    for cid, c in constraints.items():
        if blank(c.get("statement")): err(f"{cid} has no statement")

    # ---- assumptions ----
    for aid, a in assumptions.items():
        if blank(a.get("statement")): err(f"{aid} states no assumption")
        if blank(a.get("invalidated_by")):
            err(f"{aid} has no invalidation signal — an assumption you cannot disprove is a belief")
    if assumptions and not any(a.get("riskiest") for a in assumptions.values()):
        warn("no assumption is marked riskiest — rank them, the top one drives what to test first")

    # ---- goals and metrics ----
    for gid, g in goals.items():
        if blank(g.get("statement")): err(f"{gid} has no statement")
        probs = g.get("problems") or []
        if not probs: err(f"{gid} serves no problem — a goal that traces to no user need is decoration")
        for x in probs:
            if x not in problems: err(f"{gid} references unknown problem '{x}'")
        mt = g.get("metric") or {}
        for f in ("name", "baseline", "target", "measured_by"):
            v = str(mt.get(f, ""))
            if not v.strip() or (PLACEHOLDER.search(v) and not (f == "baseline" and "unknown" in v.lower())):
                err(f"{gid} metric is missing '{f}' — a goal without it cannot be hit or missed")
        tgt = str(mt.get("target", ""))
        if tgt.strip() and not QUANTITY.search(tgt):
            err(f"{gid} target '{tgt}' is not a quantity — state a number with its unit "
                f"(e.g. '45%', 'under 8%', '500 users')")
        for msg, sev in C.metric_plausibility(gid, mt):
            (err if sev == "error" else warn)(msg)
        nm = str(mt.get("name", ""))
        if nm and VAGUE.search(nm) and not re.search(r"\d", nm):
            warn(f"{gid} metric name '{nm}' is vague — name the observable event you will count")
        if blank(g.get("stop_signal")):
            warn(f"{gid} has no stop_signal — the number that would say abandon this")

    # ---- risks ----
    for rid, r in risks.items():
        if blank(r.get("invalidated_by")):
            err(f"{rid} has no invalidation signal — it cannot be disproved, so it is a belief, not a risk")
        if not (str(r.get("assumption", "")).strip()):
            err(f"{rid} states no assumption")
        elif r.get("assumption") in assumptions:
            pass
        if str(r.get("severity", "")).lower() not in {"high", "medium", "low"}:
            warn(f"{rid} severity '{r.get('severity')}' should be high, medium or low")

    # ---- PRD <-> manifest cross-check (v3 claimed this and never opened the file) ----
    prd = m.get("prd_file") or "docs/product/PRD.md"
    cands = [prd, os.path.join(repo, prd), os.path.join(root, os.path.basename(prd))]
    path = next((c for c in cands if os.path.isfile(c)), None)
    if not path:
        err(f"PRD not readable (tried {prd}) — the manifest cannot be checked against the document "
            f"a human reads. Set prd_file to its path.")
    else:
        text = open(path, encoding="utf-8").read()
        doc = {k: set(re.findall(rf"^\s*[-*]\s*\*\*({ID[k]})\*\*", text, re.M))
               for k in ("personas", "problems", "goals")}
        for key, mani, label in (("personas", personas, "persona"),
                                 ("problems", problems, "problem"),
                                 ("goals", goals, "goal")):
            for i in sorted(doc[key] - set(mani)):
                err(f"the PRD declares {label} {i} but the manifest does not — downstream layers read "
                    f"the manifest, so it would never be built")
            for i in sorted(set(mani) - doc[key]):
                err(f"the manifest declares {label} {i} with no matching '**{i}**' line in the PRD — "
                    f"the document a human reads and the graph a machine reads disagree")
        for gid, g in goals.items():
            tgt = str((g.get("metric") or {}).get("target", "")).strip()
            if tgt and tgt not in text:
                warn(f"{gid} target '{tgt}' does not appear in the PRD; the two may state different targets")

    # ---- baseline that nothing instruments ----
    scope, _ = L.load("scope", repo)
    for gid, g in goals.items():
        base = str((g.get("metric") or {}).get("baseline", "")).lower()
        if "unknown" in base:
            feats = (scope or {}).get("features") or []
            if feats and not any("instrument" in json.dumps(f).lower() for f in feats):
                warn(f"{gid} baseline is unknown and no feature instruments it — you will not be able "
                     f"to tell whether the target was hit")
            elif not feats:
                warn(f"{gid} baseline is unknown — /scope must include a feature that instruments it")
    return finish(as_json)

def finish(as_json):
    if as_json: print(json.dumps({"ok": not E, "errors": E, "warnings": W}, indent=2))
    else:
        for e in E: print(f"ERROR   {e}")
        for w in W: print(f"warning {w}")
        print(f"\n{len(E)} error(s), {len(W)} warning(s)"
              + ("" if E else " -- product definition is coherent"))
    sys.exit(1 if E else 0)

if __name__ == "__main__": main()
