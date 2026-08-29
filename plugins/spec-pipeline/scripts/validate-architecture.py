#!/usr/bin/env python3
"""ARCHITECTURE-layer gate: components, decisions, and their agreement with the product's
declared constraints. Usage: validate-architecture.py <architecture.manifest.json> [--json]"""
import json, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sp_layers as L

E, W = [], []
def err(m): E.append(m)
def warn(m): W.append(m)
CID = re.compile(r"^C\d+$"); DID = re.compile(r"^ADR-\d+$")

def main():
    args = [a for a in sys.argv[1:]]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    if not args: sys.exit("usage: validate-architecture.py <architecture.manifest.json>")
    mpath = os.path.abspath(args[0])
    try: m = json.load(open(mpath, encoding="utf-8"))
    except FileNotFoundError: print(f"FATAL: not found: {mpath}", file=sys.stderr); sys.exit(2)
    except json.JSONDecodeError as e: print(f"FATAL: invalid JSON ({e})", file=sys.stderr); sys.exit(2)

    repo = L.find_repo(os.path.dirname(mpath))
    prod, _  = L.load("product", repo)
    scope, _ = L.load("scope", repo)
    CN = L.index((prod or {}).get("constraints"))
    feats = (scope or {}).get("features") or []

    comps = m.get("components") or []
    if not comps: err("no components — the system has no structure")
    seen = set()
    for i, c in enumerate(comps):
        cid = c.get("id")
        if not cid: err(f"components[{i}] has no id"); continue
        if not CID.match(cid): err(f"component id '{cid}' must match C<n>")
        if cid in seen: err(f"duplicate component id: {cid}")
        seen.add(cid)
        r = str(c.get("responsibility", "")).strip()
        if not r: err(f"{cid} states no responsibility")
        elif " and " in r.lower():
            warn(f"{cid} responsibility contains 'and' — two responsibilities in one component: \"{r}\"")
        if not str(c.get("tech", "")).strip(): warn(f"{cid} names no technology")

    dseen = set()
    for i, d in enumerate(m.get("decisions") or []):
        did = d.get("id")
        if not did: err(f"decisions[{i}] has no id"); continue
        if not DID.match(did): err(f"decision id '{did}' must match ADR-<nnn>")
        if did in dseen: err(f"duplicate decision id: {did}")
        dseen.add(did)
        if not str(d.get("decision", "")).strip(): err(f"{did} records no decision")
        if not str(d.get("revisit_when", "")).strip():
            err(f"{did} has no revisit_when — a decision nobody can reopen is a dogma, not a record")
        for c in d.get("components") or []:
            if c not in seen: err(f"{did} governs unknown component '{c}'")
        if not (d.get("components") or []): warn(f"{did} governs no component")
        for c in d.get("constraints") or []:
            if c not in CN: err(f"{did} cites unknown constraint '{c}'")
        for v in d.get("violates") or []:
            cc = CN.get(v)
            err(f"{did} is recorded as violating constraint {v} "
                f"({cc.get('statement','unknown') if cc else 'unknown'}) — resolve the conflict, or "
                f"take it back to /discover and withdraw the constraint")
        f = d.get("file")
        if not f: warn(f"{did} names no ADR file")
        elif not any(os.path.isfile(x) for x in (f, os.path.join(repo, f))):
            err(f"{did} ADR file not found on disk: {f}")
        if not (d.get("alternatives_rejected") or []):
            warn(f"{did} records no rejected alternative — the rejected option is the useful half")

    used = {c for f in feats for c in (f.get("components") or [])}
    for cid in seen - used:
        if feats: warn(f"{cid} is used by no feature — is it needed?")
    for cid in used - seen:
        err(f"a feature names component '{cid}' which this manifest does not define")
    return finish(as_json)

def finish(as_json):
    if as_json: print(json.dumps({"ok": not E, "errors": E, "warnings": W}, indent=2))
    else:
        for e in E: print(f"ERROR   {e}")
        for w in W: print(f"warning {w}")
        print(f"\n{len(E)} error(s), {len(W)} warning(s)" + ("" if E else " -- architecture is coherent"))
    sys.exit(1 if E else 0)

if __name__ == "__main__": main()
