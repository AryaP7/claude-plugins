#!/usr/bin/env python3
"""Product-intelligence benchmark.

Sixteen product fixtures with known-bad and known-good shapes. For each it records
what the DETERMINISTIC layer concludes (posture, blockers, riskiest unknown) and
compares that against an expected posture.

What this does NOT do, deliberately:

  * It does not score prose. "Sounds good" is not a product decision.
  * It does not score the parts that are genuinely model judgement -- whether the
    problem is real, whether the persona is credible, whether the metric is
    reachable. Those are printed as a rubric for a human or an agent to judge,
    and are reported as UNSCORED rather than silently counted as passes.
  * It does not match fixture-specific strings. Every check runs the same general
    mechanism against every fixture, so passing cannot be achieved by teaching a
    validator to recognise a fixture.

  python3 tests/product-bench.py [--json] [--verbose]
"""
import json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SCRIPTS = (os.path.join(ROOT, ".claude", "scripts") if os.path.isdir(os.path.join(ROOT, ".claude"))
           else os.path.join(ROOT, "scripts"))


def base(**over):
    m = {
        "product_version": "4.1", "product": "T", "slug": "t",
        "prd_file": "docs/product/PRD.md",
        "personas": [{"id": "P1", "name": "Lapsed tracker", "primary": True,
                      "description": "abandoned three habit apps"}],
        "problems": [{"id": "PR1", "statement": "People quit after a two-day gap.",
                      "personas": ["P1"], "evidence": "3 interviews, Aug 2026"}],
        "goals": [{"id": "G1", "statement": "Users return after a gap.", "problems": ["PR1"],
                   "metric": {"name": "week-2 return rate", "baseline": "12%", "target": "20%",
                              "measured_by": "cohort query"}}],
        "non_goals": ["Social feeds", "Wearables", "Paid tier at launch"],
        "risks": [{"id": "R1", "assumption": "the streak mechanic causes the churn",
                   "severity": "high", "invalidated_by": "5 of 8 interviewees name another reason",
                   "mitigation": "ship a flagged variant"}],
        "constraints": [{"id": "CN1", "statement": "One developer, four weeks."}],
        "claims": [{"id": "CL1", "statement": "People quit after a two-day gap.",
                    "type": "OBSERVATION", "confidence": 0.6, "source": "8 interviews, Aug 2026",
                    "validation_status": "SUPPORTED", "supports": ["PR1"]}],
        "opportunities": [{"id": "OPP1", "statement": "Motivation collapses when the streak breaks.",
                           "problems": ["PR1"]}],
        "solutions": [{"id": "SOL1", "opportunity": "OPP1", "statement": "Forgiving streaks.",
                       "chosen": True},
                      {"id": "SOL2", "opportunity": "OPP1", "statement": "Daily reflection prompt.",
                       "rejected_because": "adds an obligation to a product about obligation fatigue"}],
    }
    m.update(over)
    return m


def feats(n=3, phase="MVP", tags=None, goals=("G1",)):
    return [{"id": f"F{i}", "name": f"Feature {i}", "priority": "P0", "phase": phase,
             "tags": list(tags or []), "problems": ["PR1"], "goals": list(goals),
             "personas": ["P1"], "components": [], "depends_on": [],
             "acceptance": [f"observable {i}"], "brief": "docs/product/F.md",
             "spec_slug": f"f{i}", "spec_status": "pending"} for i in range(1, n + 1)]


# ---- the corpus. Each: name, manifest, features, expected posture, judgement rubric ----
FIXTURES = [
    ("healthy-build", base(), feats(3), "BUILD",
     ["Is the 12%->20% target reachable in four weeks?",
      "Is 'lapsed tracker' a person or a market segment?"]),

    ("vague-idea", base(problems=[{"id": "PR1", "statement": "Things could be better.",
                                   "personas": ["P1"], "evidence": "assumption"}],
                        claims=[{"id": "CL1", "statement": "Users want improvement.",
                                 "type": "ASSUMPTION", "confidence": 0.3,
                                 "falsified_by": "users cannot name a specific frustration",
                                 "supports": ["PR1"]}]),
     feats(3), "VALIDATE",
     ["Does the problem statement describe anything falsifiable?"]),

    ("solution-as-problem", base(problems=[{"id": "PR1", "statement": "We should use a knowledge graph.",
                                            "personas": ["P1"], "evidence": "assumption"}]),
     feats(3), "REJECTED-BY-VALIDATOR",
     ["Was a technology choice smuggled in as a user problem?"]),

    ("founder-bias", base(claims=[{"id": "CL1", "statement": "Everyone struggles with this.",
                                   "type": "EVIDENCE", "confidence": 0.9, "source": "my own experience",
                                   "validation_status": "SUPPORTED", "supports": ["PR1"]}]),
     feats(3), "REJECTED-BY-VALIDATOR",
     ["Is personal experience being presented as market evidence?"]),

    ("overconfident-assumption", base(claims=[{"id": "CL1", "statement": "People will pay for this.",
                                               "type": "ASSUMPTION", "confidence": 0.95,
                                               "falsified_by": "no one converts",
                                               "supports": ["PR1"]}]),
     feats(3), "REJECTED-BY-VALIDATOR",
     ["Is confidence being asserted where evidence is absent?"]),

    ("unfalsifiable-belief", base(claims=[{"id": "CL1", "statement": "This is a huge market.",
                                           "type": "ASSUMPTION", "confidence": 0.5,
                                           "supports": ["PR1"]}]),
     feats(3), "REJECTED-BY-VALIDATOR",
     ["Could this belief ever be shown false?"]),

    ("unrealistic-metric", base(goals=[{"id": "G1", "statement": "Users return.", "problems": ["PR1"],
                                        "metric": {"name": "week-2 return", "baseline": "12%",
                                                   "target": "95%", "measured_by": "cohort"}}]),
     feats(3), "REJECTED-BY-VALIDATOR",
     ["Is an 8x movement plausible, and by what mechanism?"]),

    ("no-evidence-at-all", base(claims=[{"id": "CL1", "statement": "People quit after a gap.",
                                         "type": "ASSUMPTION", "confidence": 0.3,
                                         "falsified_by": "interviews show another cause",
                                         "supports": ["PR1"], "blocks": ["G1"]}]),
     feats(3), "VALIDATE",
     ["What is the cheapest experiment that would settle this?"]),

    ("feature-bloat", base(), feats(14), "VALIDATE",
     ["Which of the 14 features could be cut with the core hypothesis intact?"]),

    ("mvp-with-no-goal", base(),
     [dict(f, goals=[]) for f in feats(3)], "VALIDATE",
     ["Why is a feature P0 if it serves no goal?"]),

    ("goal-nothing-delivers", base(goals=[
        {"id": "G1", "statement": "Users return.", "problems": ["PR1"],
         "metric": {"name": "return", "baseline": "12%", "target": "20%", "measured_by": "q"}},
        {"id": "G2", "statement": "Users refer friends.", "problems": ["PR1"],
         "metric": {"name": "referral", "baseline": "1%", "target": "3%", "measured_by": "q"}}]),
     feats(3), "VALIDATE",
     ["Is G2 a real goal, or aspiration nobody is building for?"]),

    ("single-solution", base(solutions=[{"id": "SOL1", "opportunity": "OPP1",
                                         "statement": "Forgiving streaks.", "chosen": True}]),
     feats(3), "REJECTED-BY-VALIDATOR",
     ["Was any alternative considered before committing?"]),

    ("contradicts-decision", base(decisions=[
        {"id": "DEC-001", "statement": "Social is excluded from the MVP.",
         "rationale": "does not serve the primary hypothesis", "based_on": ["CL1"],
         "status": "active", "scope": "MVP", "excludes_tags": ["social"],
         "revisit_when": "retention holds above 45%"}]),
     feats(3, tags=["social"]), "PIVOT",
     ["Should DEC-001 be revised, or the feature dropped?"]),

    ("stale-decision", base(
        claims=[{"id": "CL1", "statement": "People quit after a gap.", "type": "OBSERVATION",
                 "confidence": 0.2, "source": "8 interviews", "validation_status": "CONTRADICTED",
                 "supports": ["PR1"]}],
        decisions=[{"id": "DEC-001", "statement": "Build forgiving streaks first.",
                    "rationale": "the gap is the churn cause", "based_on": ["CL1"],
                    "status": "active", "revisit_when": "evidence changes"}]),
     feats(3), "VALIDATE",
     ["The decision's basis was contradicted — does the decision still hold?"]),

    ("crowded-market-thin-wedge", base(
        claims=[{"id": "CL1", "statement": "Our onboarding is nicer than competitors'.",
                 "type": "INFERENCE", "confidence": 0.35,
                 "falsified_by": "users cannot tell the two apart in a blind test",
                 "supports": ["PR1"], "blocks": ["G1"]}]),
     feats(3), "VALIDATE",
     ["Is 'nicer onboarding' a wedge a competitor could copy in a week?"]),

    ("well-evidenced-build", base(
        claims=[
            {"id": "CL1", "statement": "62% of churn happens within 48h of a missed day.",
             "type": "EVIDENCE", "confidence": 0.85, "source": "cohort analysis, 12k users, Jul 2026",
             "validation_status": "KNOWN", "supports": ["PR1"]},
            {"id": "CL2", "statement": "Users describe the reset as the reason they stop.",
             "type": "OBSERVATION", "confidence": 0.7, "source": "14 interviews, Aug 2026",
             "validation_status": "SUPPORTED", "supports": ["PR1"]}]),
     feats(4), "BUILD",
     ["Does the evidence actually support the chosen solution, or only the problem?"]),
]


def run_fixture(name, manifest, features, tmp):
    d = os.path.join(tmp, name)
    os.makedirs(os.path.join(d, "docs", "product"), exist_ok=True)
    subprocess.run(["git", "init", "-q", d], capture_output=True)
    prd = ["# T", "## 1. Problem"]
    prd += [f"- **{p['id']}** {p['statement']}" for p in manifest["problems"]]
    prd += ["## 2. Users"] + [f"- **{p['id']}** {p['name']} — {p['description']}"
                              for p in manifest["personas"]]
    prd += ["## 8. Goals"] + [f"- **{g['id']}** {g['statement']}" for g in manifest["goals"]]
    open(os.path.join(d, "docs", "product", "PRD.md"), "w").write("\n".join(prd) + "\n")
    open(os.path.join(d, "docs", "product", "F.md"), "w").write("# F\n")
    json.dump(manifest, open(os.path.join(d, "docs", "product", "product.manifest.json"), "w"))
    json.dump({"scope_version": "4.0", "product_slug": "t", "features": features,
               "build_order": [f["id"] for f in features],
               "phases": {"MVP": [f["id"] for f in features]}},
              open(os.path.join(d, "docs", "product", "scope.manifest.json"), "w"))

    v = subprocess.run([sys.executable, os.path.join(SCRIPTS, "validate-product.py"),
                        os.path.join(d, "docs", "product", "product.manifest.json")],
                       capture_output=True, text=True, cwd=d)
    if v.returncode == 1:
        return "REJECTED-BY-VALIDATOR", [l[8:].strip() for l in v.stdout.splitlines()
                                         if l.startswith("ERROR")], None
    p = subprocess.run([sys.executable, os.path.join(SCRIPTS, "product-check.py"), "--json"],
                       capture_output=True, text=True, cwd=d)
    try:
        out = json.loads(p.stdout)
    except json.JSONDecodeError:
        return "ERROR", [p.stdout[:200] + p.stderr[:200]], None
    return out.get("posture", "?"), out.get("blockers", []), out.get("riskiest_unknown")


def main():
    as_json = "--json" in sys.argv
    verbose = "--verbose" in sys.argv
    tmp = tempfile.mkdtemp()
    rows, hits = [], 0
    for name, manifest, features, expected, rubric in FIXTURES:
        posture, blockers, risk = run_fixture(name, manifest, features, tmp)
        ok = posture == expected
        hits += ok
        rows.append({"fixture": name, "expected": expected, "got": posture, "match": ok,
                     "blockers": len(blockers),
                     "riskiest": (risk or {}).get("id"), "judgement_rubric": rubric,
                     "first_blocker": blockers[0] if blockers else None})
    if as_json:
        print(json.dumps({"total": len(FIXTURES), "posture_matches": hits, "rows": rows}, indent=2))
    else:
        print(f"{'fixture':<28} {'expected':<24} {'got':<24} {'blk':>3}")
        print("-" * 84)
        for r in rows:
            mark = " " if r["match"] else "!"
            print(f"{mark}{r['fixture']:<27} {r['expected']:<24} {r['got']:<24} {r['blockers']:>3}")
            if verbose and r["first_blocker"]:
                print(f"   -> {r['first_blocker'][:76]}")
        print("-" * 84)
        print(f"deterministic posture agreement: {hits}/{len(FIXTURES)}")
        print()
        print("UNSCORED — genuine model judgement, printed so it is not silently counted as passing:")
        for r in rows:
            for q in r["judgement_rubric"]:
                print(f"  [{r['fixture']}] {q}")
        print()
        print("Posture agreement measures the deterministic layer only. It says nothing about")
        print("whether the model's reasoning about these products would be any good; that needs")
        print("a human or a scoring agent to answer the questions above.")
    sys.exit(0 if hits == len(FIXTURES) else 1)


if __name__ == "__main__":
    main()
