#!/usr/bin/env python3
"""The BUILD / VALIDATE / PIVOT / KILL gate.

Computes only what is computable -- evidence coverage, unfalsifiable beliefs, the
riskiest unknown, MVP size, goals nothing delivers, unevaluated opportunities,
contradictions -- and hands the judgement to the model with the numbers attached.

It deliberately does NOT emit a score out of 100. A percentage would imply a
precision that does not exist here. It reports signals and the single most
dangerous unknown, and recommends a posture that a person can argue with.

Usage: product-check.py [--json] [--repo PATH]
Exit 0 = BUILD defensible, 1 = VALIDATE/PIVOT/KILL indicated, 2 = nothing to check.
"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sp_layers as L
import sp_claims as C

def main():
    args = sys.argv[1:]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    repo = args[args.index("--repo") + 1] if "--repo" in args else L.find_repo()
    prod, ppath = L.load("product", repo)
    if not prod:
        print(f"No product definition at {ppath}. Run /discover first.", file=sys.stderr); sys.exit(2)
    scope, _ = L.load("scope", repo)
    feats = (scope or {}).get("features") or []
    claims = prod.get("claims") or []
    goals = prod.get("goals") or []
    problems = prod.get("problems") or []
    opps = prod.get("opportunities") or []
    sols = prod.get("solutions") or []
    decs = prod.get("decisions") or []

    signals, blockers = [], []

    # --- evidence base -------------------------------------------------------
    by_type = {}
    for c in claims:
        by_type[str(c.get("type", "?")).upper()] = by_type.get(str(c.get("type", "?")).upper(), 0) + 1
    grounded = sum(by_type.get(t, 0) for t in ("FACT", "EVIDENCE", "OBSERVATION"))
    soft = sum(by_type.get(t, 0) for t in ("ASSUMPTION", "HYPOTHESIS", "UNKNOWN", "INFERENCE"))
    total = grounded + soft + by_type.get("USER_REPORTED", 0)
    if total == 0:
        blockers.append("No typed claims at all — nothing here distinguishes what you know from "
                        "what you believe.")
    else:
        ratio = grounded / total
        signals.append(f"evidence base: {grounded} grounded / {total} claims "
                       f"({ratio:.0%}); {soft} unvalidated")
        if ratio < 0.2:
            blockers.append(f"Only {ratio:.0%} of claims are grounded in evidence or observation. "
                            f"The product rests on belief.")

    # --- the problem itself --------------------------------------------------
    prob_claims = [c for c in claims if set(c.get("supports") or []) & {p.get("id") for p in problems}]
    if problems and not prob_claims:
        blockers.append("No claim supports any stated problem — the problem is asserted, not "
                        "evidenced. This is usually the most dangerous gap.")

    # --- unfalsifiable belief ------------------------------------------------
    unfalsifiable = [c.get("id") for c in claims
                     if str(c.get("type", "")).upper() in C.NEEDS_FALSIFIER
                     and not str(c.get("falsified_by", "")).strip()]
    if unfalsifiable:
        blockers.append(f"{len(unfalsifiable)} belief(s) with no falsifier: {', '.join(unfalsifiable[:5])}")

    # --- the riskiest unknown ------------------------------------------------
    ranked = C.uncertainty_ranking(claims)
    top = ranked[0] if ranked else None

    # --- solution discipline --------------------------------------------------
    for o in opps:
        n = len([s for s in sols if s.get("opportunity") == o.get("id")])
        if n < 2:
            blockers.append(f"{o.get('id')} has {n} solution option(s) — the first idea won by default.")

    # --- MVP shape -----------------------------------------------------------
    mvp = [f for f in feats if str(f.get("phase", "")).lower() in ("mvp", "v0", "phase 1")]
    if mvp:
        signals.append(f"MVP: {len(mvp)} feature(s)")
        if len(mvp) > 7:
            blockers.append(f"MVP holds {len(mvp)} features — no cut has been made.")
        no_goal = [f.get("id") for f in mvp if not (f.get("goals") or [])]
        if no_goal:
            blockers.append(f"MVP feature(s) serving no goal: {', '.join(no_goal[:5])}")
    elif feats:
        blockers.append("No feature is in an MVP phase — scope is unbounded.")

    # --- goals nothing delivers ----------------------------------------------
    undelivered = [g.get("id") for g in goals
                   if not [f for f in feats if g.get("id") in (f.get("goals") or [])
                           and str(f.get("priority", "")).upper() in ("P0", "P1")]]
    if goals and undelivered:
        blockers.append(f"goal(s) nothing delivers: {', '.join(undelivered[:5])}")

    # --- decisions resting on collapsed evidence ------------------------------
    for did, cid, msg in C.stale_claims(claims, decs):
        blockers.append(f"STALE: {msg}")
    contradicted = [c.get("id") for c in claims
                    if str(c.get("validation_status", "")).upper() == "CONTRADICTED"]
    if contradicted:
        signals.append(f"contradicted claims: {', '.join(contradicted[:5])}")

    # --- contradictions ------------------------------------------------------
    contras = C.find_contradictions(decs, feats)
    for _, _, msg in contras:
        blockers.append(f"CONTRADICTION: {msg}")

    # --- posture -------------------------------------------------------------
    if not claims and not feats:
        posture, why = "VALIDATE", "There is not yet enough here to evaluate."
    elif any("CONTRADICTION" in b for b in blockers):
        posture, why = "PIVOT", ("The plan contradicts a decision you already made. Resolve the "
                                 "conflict or withdraw the decision before building.")
    elif total and grounded == 0:
        posture, why = "VALIDATE", ("Nothing is grounded in evidence. Test the riskiest assumption "
                                    "before writing code — a month of building cannot fix a wrong premise.")
    elif top and top["confidence"] < 0.4 and top["depends"] >= 2:
        posture, why = "VALIDATE", (f"{top['id']} is load-bearing ({top['depends']} things depend on it) "
                                    f"and held at {top['confidence']:.0%} confidence.")
    elif any(b.startswith("STALE:") for b in blockers):
        posture, why = "VALIDATE", ("A decision rests on evidence that has since been contradicted. "
                                    "Re-examine the decision before building on it.")
    elif blockers:
        # Every blocker is a structural defect, not a stylistic quibble: a goal nothing
        # delivers, a P0 with no goal, an MVP that was never cut, an unfalsifiable belief.
        # Recommending BUILD over one of those is how a plan ships its own gaps.
        posture, why = "VALIDATE", (f"{len(blockers)} structural problem(s) in the definition. "
                                    f"Each is cheap to fix now and expensive to discover mid-build.")
    else:
        posture, why = "BUILD", "Problem, evidence, scope and goals hold together."

    out = {"posture": posture, "why": why, "signals": signals, "blockers": blockers,
           "riskiest_unknown": top, "claim_types": by_type,
           "not_computable": [
               "whether the problem is real", "whether the persona is credible",
               "whether the metric target is realistic", "whether the solution fits the problem",
               "whether the differentiation is meaningful", "whether the prioritisation is sensible"]}

    if as_json:
        print(json.dumps(out, indent=2))
    else:
        print(f"RECOMMENDATION: {posture}\n  {why}\n")
        if signals:
            print("Signals"); [print(f"  - {x}") for x in signals]; print()
        if blockers:
            print("Blockers"); [print(f"  ! {x}") for x in blockers]; print()
        if top:
            print("Most dangerous unknown")
            print(f"  {top['id']} [{top['type']}, confidence {top['confidence']:.0%}, "
                  f"{top['depends']} dependent(s)]")
            print(f"    {top['statement']}")
            if top.get("falsified_by"): print(f"    falsified by: {top['falsified_by']}")
            if top.get("cheapest_test"): print(f"    cheapest test: {top['cheapest_test']}")
            print()
        print("Not computable here — these are judgements, make them yourself:")
        for j in out["not_computable"]: print(f"  - {j}")
        print("\nThis is a reading of the recorded product definition, not a market verdict. "
              "No score is given because a number would imply precision that does not exist.")
    sys.exit(0 if posture == "BUILD" else 1)

if __name__ == "__main__":
    main()
