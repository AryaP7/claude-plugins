#!/usr/bin/env python3
"""Definition-of-Done gate: proves every MUST has a PASSING test.

v2 told the model to "grep for the actual passing test names" and trust the
result. This runs the suite with a machine-readable reporter, extracts the names
of tests that actually passed, and matches them against the manifest's
bdd_scenarios. When it cannot parse the runner's output it says so and fails --
a verifier that silently passes is worse than no verifier.

Usage: dod-verify.py <manifest.json> [--config .claude/spec-pipeline.json] [--json]
Exit 0 = every MUST covered by a passing test. 1 = gaps. 2 = could not verify.
"""
import json, os, re, subprocess, sys

def norm(s):
    return re.sub(r"[^a-z0-9]+", " ", (s or "").lower()).strip()

def run(cmd, timeout):
    try:
        p = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired:
        return 124, "", f"test command timed out after {timeout}s"

def passed_vitest_jest(out):
    start = out.find("{")
    if start < 0: return None
    try: data = json.loads(out[start:])
    except json.JSONDecodeError: return None
    names = set()
    for res in data.get("testResults", []):
        for a in res.get("assertionResults", []):
            if a.get("status") == "passed":
                names.add(" ".join((a.get("ancestorTitles") or []) + [a.get("title") or ""]))
    return names or None

def passed_pytest(out):
    names = set()
    for line in out.splitlines():
        m = re.match(r"^PASSED\s+(\S+)", line.strip())
        if m: names.add(m.group(1).replace("::", " "))
    if not names:
        for line in out.splitlines():
            m = re.match(r"^(\S+::\S+)\s+PASSED", line.strip())
            if m: names.add(m.group(1).replace("::", " "))
    return names or None

def passed_gotest(out):
    names = set()
    for line in out.splitlines():
        line = line.strip()
        if not line.startswith("{"): continue
        try: ev = json.loads(line)
        except json.JSONDecodeError: continue
        if ev.get("Action") == "pass" and ev.get("Test"):
            names.add(ev["Test"])
    return names or None

def passed_cargo(out):
    names = set(re.findall(r"^test\s+(\S+)\s+\.\.\.\s+ok$", out, re.M))
    return names or None

PARSERS = {"vitest": passed_vitest_jest, "jest": passed_vitest_jest,
           "pytest": passed_pytest, "gotest": passed_gotest, "cargo": passed_cargo}

def main():
    args = sys.argv[1:]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    cfg_path = ".claude/spec-pipeline.json"
    if "--config" in args:
        i = args.index("--config"); cfg_path = args[i+1]; del args[i:i+2]
    if not args:
        print("usage: dod-verify.py <manifest.json>", file=sys.stderr); sys.exit(2)

    manifest = json.load(open(args[0], encoding="utf-8"))
    cfg = json.load(open(cfg_path, encoding="utf-8")) if os.path.isfile(cfg_path) else {}
    reporter = cfg.get("test_reporter", "none")
    cmd = cfg.get("test_json_cmd") or cfg.get("test_all_cmd")
    if not cmd:
        emit(as_json, 2, [], [], "no test command configured in .claude/spec-pipeline.json")
    code, out, errout = run(cmd, cfg.get("test_timeout", 180) * 3)
    blob = out + "\n" + errout

    parser = PARSERS.get(reporter)
    names = parser(blob) if parser else None
    if names is None:
        emit(as_json, 2, [], [],
             f"could not parse passing test names from '{reporter}' output "
             f"(exit {code}). NOT verified -- do not report the build complete. "
             f"First 40 lines:\n" + "\n".join(blob.splitlines()[:40]))
    nnames = [norm(n) for n in names]

    covered, gaps = [], []
    modmap = {m.get("id"): m for m in manifest.get("modules", [])}
    for req in manifest.get("must_requirements", []):
        rid = req.get("id")
        scens = req.get("bdd_scenarios") or []
        if not scens:
            scens = [s for m in modmap.values() if rid in (m.get("must_requirements") or [])
                     for s in (m.get("bdd_scenarios") or [])]
        hit = [s for s in scens if any(norm(s) and norm(s) in n for n in nnames)]
        miss = [s for s in scens if s not in hit]
        if scens and not miss: covered.append(rid)
        else: gaps.append({"must": rid, "missing_scenarios": miss or ["<no scenario declared>"]})

    emit(as_json, 1 if (gaps or code != 0) else 0, covered, gaps,
         "" if code == 0 else f"test command exited {code}; some tests are failing.")

def emit(as_json, code, covered, gaps, note):
    if as_json:
        print(json.dumps({"ok": code == 0, "covered": covered, "gaps": gaps, "note": note}, indent=2))
    else:
        if note: print(note)
        print(f"MUSTs covered by a passing test: {len(covered)}")
        for g in gaps:
            print(f"GAP  {g['must']}: no passing test matched " + ", ".join(f"'{s}'" for s in g["missing_scenarios"]))
        print("DEFINITION OF DONE: " + ("MET" if code == 0 else "NOT MET" if code == 1 else "UNVERIFIABLE"))
    sys.exit(code)

if __name__ == "__main__":
    main()
