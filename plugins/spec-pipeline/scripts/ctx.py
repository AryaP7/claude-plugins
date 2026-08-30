#!/usr/bin/env python3
"""Targeted context retrieval. The alternative to pasting the project into every prompt.

Every query returns only the slice asked for, hard-capped in bytes, and cached by a
content hash of the manifests it derives from -- so unchanged context is not
regenerated, and a fresh session reconstructs position from files rather than history.

  ctx.py summary              project position for a cold start
  ctx.py feature <F-id>       one feature: its problem, goal, persona, constraints, ADRs
  ctx.py module <id> <man>    one module: its MUSTs, scenarios, spec sections, ADRs
  ctx.py adr <C-id>           decisions governing one component
  ctx.py queue                the next commands to run
  ctx.py claims [ID|--type T] typed claims with confidence and falsifier
  ctx.py decisions [DEC-id]   product decisions, what they exclude, what rests on them
  ctx.py uncertainty          unknowns ranked by (1-confidence) x blast radius
Options: --max-bytes N (default 4000), --no-cache
"""
import hashlib, json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sp_layers as L
import sp_claims as SC

MAX = 4000

def cap(text, limit):
    b = text.encode("utf-8")
    if len(b) <= limit: return text
    return b[:limit].decode("utf-8", "ignore").rstrip() + f"\n… [truncated at {limit} bytes]"

def cache_key(parts, sources):
    h = hashlib.sha256()
    for s in sources:
        h.update(s.encode() if isinstance(s, str) else json.dumps(s, sort_keys=True).encode())
    return f"{'-'.join(parts)}-{h.hexdigest()[:12]}"

def cached(repo, key, produce, use_cache=True):
    d = os.path.join(repo, "docs", ".pipeline", "cache")
    f = os.path.join(d, key + ".md")
    if use_cache and os.path.isfile(f):
        return open(f, encoding="utf-8").read(), True
    text = produce()
    if use_cache:
        try:
            os.makedirs(d, exist_ok=True)
            # prune other generations of the same query so the cache cannot grow unbounded
            stem = key.rsplit("-", 1)[0]
            for old in os.listdir(d):
                if old.startswith(stem + "-") and old != key + ".md":
                    os.remove(os.path.join(d, old))
            open(f, "w", encoding="utf-8").write(text)
        except Exception:
            pass
    return text, False

def line(k, v):
    return f"{k}: {v}" if v else ""

def q_summary(repo, prod, scope, arch, state, specs):
    out = ["# Project position (generated -- do not edit)"]
    if prod:
        out.append(f"product: {prod.get('product','?')}")
        gs = prod.get("goals") or []
        out.append(f"goals: {len(gs)}" + ("  " + "; ".join(
            f"{g['id']} {str(g.get('statement',''))[:60]}" for g in gs[:3]) if gs else ""))
        ngs = prod.get("non_goals") or []
        if ngs: out.append("non-goals: " + "; ".join(str(n)[:40] for n in ngs[:4]))
        cl = prod.get("claims") or []
        if cl:
            grounded = sum(1 for c in cl if str(c.get("type","")).upper() in ("FACT","EVIDENCE","OBSERVATION"))
            out.append(f"claims: {len(cl)} ({grounded} grounded)")
            rk = SC.uncertainty_ranking(cl)
            if rk: out.append(f"riskiest unknown: {rk[0]['id']} ({rk[0]['confidence']:.0%} confidence) "
                              f"{rk[0]['statement'][:60]}")
        ds = prod.get("decisions") or []
        if ds: out.append(f"decisions: {len([d for d in ds if str(d.get('status','active')).lower()=='active'])} active")
    else:
        out.append("product: NOT DEFINED -- run /discover")
    if scope:
        fs = scope.get("features") or []
        by = {}
        for f in fs: by[f.get("spec_status", "pending")] = by.get(f.get("spec_status", "pending"), 0) + 1
        out.append(f"features: {len(fs)} (" + ", ".join(f"{k}: {v}" for k, v in sorted(by.items())) + ")")
        nxt = [f for f in fs if f.get("spec_status", "pending") == "pending"]
        order = scope.get("build_order") or [f.get("id") for f in fs]
        nxt.sort(key=lambda f: order.index(f["id"]) if f.get("id") in order else 999)
        if nxt:
            f = nxt[0]
            out.append(f"next feature: {f['id']} {f.get('name','')} [{f.get('priority','?')}] "
                       f"-> /master-spec --feature {f['id']}")
    else:
        out.append("features: NOT SCOPED -- run /scope")
    out.append(f"architecture: {len((arch or {}).get('components') or [])} components, "
               f"{len((arch or {}).get('decisions') or [])} ADRs" if arch else
               "architecture: NOT DEFINED -- run /architect")
    out.append(f"engineering specs on disk: {len(specs)}")
    act = state.get("active") or {}
    if act.get("_corrupt"): out.append("build: state file CORRUPT -- gates are armed (fail-closed)")
    elif act:
        out.append(f"build: {act.get('status','?')} on {os.path.basename(act.get('manifest',''))}, "
                   f"{len(act.get('completed_modules') or [])} module(s) done, "
                   f"{len(act.get('blocked') or {})} blocked")
    else: out.append("build: none in progress")
    dod = state.get("dod")
    if dod: out.append(f"last DoD: {'PASS' if dod.get('ok') else 'FAIL'} (exit {dod.get('exit')})")
    return "\n".join(x for x in out if x)

def q_feature(repo, fid, prod, scope, arch, specs):
    if not scope: raise SystemExit("no scope manifest -- run /scope first")
    feats = L.index(scope.get("features"))
    f = feats.get(fid)
    if not f: raise SystemExit(f"unknown feature '{fid}'. Known: {', '.join(sorted(feats)) or 'none'}")
    P = L.index((prod or {}).get("personas")); PR = L.index((prod or {}).get("problems"))
    G = L.index((prod or {}).get("goals"));    CN = L.index((prod or {}).get("constraints"))
    C  = L.index((arch or {}).get("components")); D = L.index((arch or {}).get("decisions"))
    out = [f"# {fid} — {f.get('name','')}",
           line("priority", f.get("priority")), line("phase", f.get("phase")),
           line("depends on", ", ".join(f.get("depends_on") or []) or "nothing")]
    out.append("\n## Why this exists")
    for p in f.get("problems") or []:
        pr = PR.get(p)
        out.append(f"- {p}: {pr.get('statement','?') if pr else 'UNKNOWN PROBLEM'}"
                   + (f"  [evidence: {pr.get('evidence')}]" if pr and pr.get("evidence") else ""))
    for g in f.get("goals") or []:
        go = G.get(g)
        if go:
            mt = go.get("metric") or {}
            out.append(f"- {g}: {go.get('statement','')} — {mt.get('name','?')} "
                       f"{mt.get('baseline','?')} → {mt.get('target','?')} ({mt.get('measured_by','?')})")
        else: out.append(f"- {g}: UNKNOWN GOAL")
    for p in f.get("personas") or []:
        pe = P.get(p)
        if pe: out.append(f"- for {p} {pe.get('name','')}: {pe.get('description','')}")
    if f.get("acceptance"):
        out.append("\n## Acceptance signals (seed the spec's BDD scenarios)")
        out += [f"- {a}" for a in f["acceptance"]]
    govern = []
    for c in f.get("components") or []:
        comp = C.get(c)
        out.append(f"\n## Component {c} {comp.get('name','') if comp else '(UNKNOWN)'}")
        if comp: out.append(f"- {comp.get('responsibility','')} [{comp.get('tech','')}]")
        govern += [d for d in D.values() if c in (d.get("components") or [])]
    cons = set(f.get("constraints") or [])
    for d in govern: cons |= set(d.get("constraints") or [])
    if govern:
        out.append("\n## Governing decisions")
        for d in govern:
            out.append(f"- {d.get('id')} {d.get('title','')}: {d.get('decision','')}"
                       + (f" (revisit when: {d.get('revisit_when')})" if d.get("revisit_when") else ""))
    if cons:
        out.append("\n## Constraints that bind this feature")
        for c in sorted(cons):
            cc = CN.get(c)
            out.append(f"- {c}: {cc.get('statement','UNKNOWN CONSTRAINT') if cc else 'UNKNOWN CONSTRAINT'}")
    sl = f.get("spec_slug")
    out.append(f"\nspec: {sl or '(none)'} — status {f.get('spec_status','pending')}"
               + ("  [manifest exists]" if sl in specs else ""))
    return "\n".join(x for x in out if x)

def q_module(repo, mid, manpath, arch):
    if not os.path.isfile(manpath): raise SystemExit(f"manifest not found: {manpath}")
    man = json.load(open(manpath, encoding="utf-8"))
    mod = next((m for m in man.get("modules") or [] if m.get("id") == mid), None)
    if not mod: raise SystemExit(f"unknown module '{mid}'")
    R = L.index(man.get("must_requirements"))
    D = L.index((arch or {}).get("decisions"))
    out = [f"# module {mid}", line("path", mod.get("path")), line("test", mod.get("test_path")),
           line("depends on", ", ".join(mod.get("depends_on") or []) or "nothing")]
    out.append("\n## Requirements this module owns")
    for r in mod.get("must_requirements") or []:
        rq = R.get(r)
        out.append(f"- {r}: {rq.get('text','UNKNOWN') if rq else 'UNKNOWN REQUIREMENT'}")
    out.append("\n## Scenarios (one test each, named verbatim)")
    out += [f"- {s}" for s in mod.get("bdd_scenarios") or []]
    if mod.get("spec_sections"):
        out.append("\n## Read these spec sections only")
        out += [f"- {s}" for s in mod["spec_sections"]]
    govern = [d for d in D.values() if set(d.get("components") or []) & set(mod.get("components") or [])]
    if govern:
        out.append("\n## Governing decisions")
        out += [f"- {d.get('id')} {d.get('title','')}: {d.get('decision','')}" for d in govern]
    return "\n".join(x for x in out if x)

def q_adr(repo, cid, arch):
    if not arch: raise SystemExit("no architecture manifest -- run /architect first")
    D = [d for d in (arch.get("decisions") or []) if cid in (d.get("components") or [])]
    if not D: return f"no decisions govern component {cid}"
    out = [f"# Decisions governing {cid}"]
    for d in D:
        out += [f"\n## {d.get('id')} {d.get('title','')}", line("status", d.get("status")),
                line("decision", d.get("decision")), line("because", d.get("rationale")),
                line("revisit when", d.get("revisit_when"))]
    return "\n".join(x for x in out if x)

def q_claims(repo, prod, arg=None):
    claims = (prod or {}).get("claims") or []
    if not claims: return "no typed claims yet — run /discover"
    if arg and not arg.startswith("--"):
        c = next((x for x in claims if x.get("id") == arg), None)
        if not c: raise SystemExit(f"unknown claim '{arg}'")
        claims = [c]
    elif arg and arg.startswith("--type"):
        want = arg.split("=", 1)[1].upper() if "=" in arg else None
        if want: claims = [c for c in claims if str(c.get("type", "")).upper() == want]
    out = ["# Claims"]
    for c in claims:
        out.append(f"\n{c.get('id')} [{c.get('type')}, {c.get('validation_status','?')}, "
                   f"confidence {c.get('confidence','?')}]")
        out.append(f"  {c.get('statement','')}")
        if c.get("source"): out.append(f"  source: {c['source']}")
        if c.get("falsified_by"): out.append(f"  falsified by: {c['falsified_by']}")
        if c.get("supports"): out.append(f"  supports: {', '.join(c['supports'])}")
    return "\n".join(out)


def q_decisions(repo, prod, arg=None):
    decs = (prod or {}).get("decisions") or []
    if not decs: return "no product decisions recorded yet"
    if arg: decs = [d for d in decs if d.get("id") == arg] or decs
    out = ["# Product decisions"]
    for d in decs:
        out.append(f"\n{d.get('id')} [{d.get('status','active')}] {d.get('statement','')}")
        if d.get("rationale"): out.append(f"  because: {d['rationale']}")
        if d.get("excludes_tags"): out.append(f"  excludes tags: {', '.join(d['excludes_tags'])}"
                                              + (f" (in {d['scope']})" if d.get("scope") else ""))
        if d.get("excludes_features"): out.append(f"  excludes features: {', '.join(d['excludes_features'])}")
        if d.get("based_on"): out.append(f"  rests on: {', '.join(d['based_on'])}")
        if d.get("revisit_when"): out.append(f"  revisit when: {d['revisit_when']}")
        if d.get("supersedes"): out.append(f"  supersedes: {d['supersedes']}")
    return "\n".join(out)


def q_uncertainty(repo, prod):
    ranked = SC.uncertainty_ranking((prod or {}).get("claims") or [])
    if not ranked: return "no unvalidated claims recorded"
    out = ["# Unknowns, most dangerous first",
           "# risk = (1 - confidence) x (1 + how many things depend on it)"]
    for r in ranked[:10]:
        out.append(f"\n{r['id']} risk {r['risk']} [{r['type']}, confidence {r['confidence']:.0%}, "
                   f"{r['depends']} dependent(s)]")
        out.append(f"  {r['statement']}")
        if r["falsified_by"]: out.append(f"  falsified by: {r['falsified_by']}")
        if r["cheapest_test"]: out.append(f"  cheapest test: {r['cheapest_test']}")
    return "\n".join(out)


def q_queue(repo, scope):
    if not scope: return "no scope manifest -- run /discover then /scope"
    feats = L.index(scope.get("features"))
    order = scope.get("build_order") or list(feats)
    out = ["# Build queue"]
    for fid in order:
        f = feats.get(fid)
        if not f: continue
        st = f.get("spec_status", "pending")
        mark = {"pending": "->", "specced": "  ", "built": "ok"}.get(st, "  ")
        cmd = f"/master-spec --feature {fid}" if st == "pending" else \
              (f"/build-spec docs/specs/{f.get('spec_slug')}.manifest.json" if st == "specced" else "")
        out.append(f"{mark} {fid} {f.get('name','')} [{f.get('priority','?')}/{f.get('phase','?')}] {st} {cmd}".rstrip())
    return "\n".join(out)

def main():
    args = sys.argv[1:]
    use_cache = "--no-cache" not in args; args = [a for a in args if a != "--no-cache"]
    limit = MAX
    if "--max-bytes" in args:
        i = args.index("--max-bytes"); limit = int(args[i+1]); del args[i:i+2]
    if not args: raise SystemExit(__doc__)
    cmd, rest = args[0], args[1:]
    repo = L.find_repo()
    prod, pp   = L.load("product", repo)
    scope, sp_ = L.load("scope", repo)
    arch, ap   = L.load("architecture", repo)

    def srcs():
        return [json.dumps(x, sort_keys=True) if x else "" for x in (prod, scope, arch)]

    if cmd == "summary":
        state = L.load_state(repo); specs = L.spec_manifests(repo)
        # state changes constantly -- never cached
        print(cap(q_summary(repo, prod, scope, arch, state, specs), limit)); return
    if cmd == "queue":
        print(cap(q_queue(repo, scope), limit)); return
    if cmd == "claims":
        print(cap(q_claims(repo, prod, rest[0] if rest else None), limit)); return
    if cmd == "decisions":
        print(cap(q_decisions(repo, prod, rest[0] if rest else None), limit)); return
    if cmd == "uncertainty":
        print(cap(q_uncertainty(repo, prod), limit)); return
    if cmd == "feature":
        fid = rest[0] if rest else sys.exit("usage: ctx.py feature <F-id>")
        specs = L.spec_manifests(repo)
        text, hit = cached(repo, cache_key(["feature", fid], srcs()),
                           lambda: q_feature(repo, fid, prod, scope, arch, specs), use_cache)
        print(cap(text, limit)); return
    if cmd == "module":
        if len(rest) < 2: sys.exit("usage: ctx.py module <module-id> <manifest-path>")
        mid, manpath = rest[0], os.path.abspath(rest[1])
        text, hit = cached(repo, cache_key(["module", mid, os.path.basename(manpath)],
                                           srcs() + [open(manpath, encoding="utf-8").read()
                                                     if os.path.isfile(manpath) else ""]),
                           lambda: q_module(repo, mid, manpath, arch), use_cache)
        print(cap(text, limit)); return
    if cmd == "adr":
        cid = rest[0] if rest else sys.exit("usage: ctx.py adr <C-id>")
        text, hit = cached(repo, cache_key(["adr", cid], srcs()),
                           lambda: q_adr(repo, cid, arch), use_cache)
        print(cap(text, limit)); return
    raise SystemExit(f"unknown query '{cmd}'\n{__doc__}")

if __name__ == "__main__":
    main()
