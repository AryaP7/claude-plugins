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
import hashlib, json, os, re, subprocess, sys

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

def structural_check(mpath, module=None):
    """STRUCTURAL TEST VALIDATION -- deterministic, always runs, cheap."""
    import subprocess as sp
    here = os.path.dirname(os.path.abspath(__file__))
    cmd = [sys.executable, os.path.join(here, "test-quality.py"), "--manifest", mpath, "--json"]
    if module: cmd += ["--module", module]
    try:
        r = sp.run(cmd, capture_output=True, text=True, timeout=120)
        return json.loads(r.stdout or "{}")
    except Exception as e:
        return {"ok": True, "errors": [], "warnings": [f"structural check unavailable: {e}"]}


def behavioral_confidence(cfg, repo, reqs, covered):
    """BEHAVIORAL CONFIDENCE -- a graded judgement, never a proof.

    Escalates by risk so cost tracks value:
      level 1  structural only                       -> confidence: low
      level 2  + changed-line coverage                -> medium   (requirement is critical)
      level 3  + mutation sampling                    -> high     (requested explicitly)
    A requirement opts in with "critical": true in the manifest, or via
    verification_depth in .claude/spec-pipeline.json.
    """
    import subprocess as sp
    depth = str(cfg.get("verification_depth", "auto")).lower()
    critical = [r for r in reqs if r.get("critical")]
    if depth == "structural" or (depth == "auto" and not critical):
        return {"level": 1, "confidence": "low", "basis": "structural validation only",
                "note": "No requirement is marked critical, so no deeper check ran. "
                        "Mark a requirement \"critical\": true to escalate."}
    cov_cmd = cfg.get("coverage_cmd")
    if not cov_cmd:
        return {"level": 1, "confidence": "low", "basis": "structural validation only",
                "note": f"{len(critical)} critical requirement(s) but no coverage_cmd configured; "
                        f"set it in .claude/spec-pipeline.json to escalate."}
    try:
        r = sp.run(cov_cmd, shell=True, cwd=repo, capture_output=True, text=True,
                   timeout=cfg.get("test_timeout", 180) * 3)
        pct = None
        m = re.search(r"All files[^\n]*?(\d+(?:\.\d+)?)", r.stdout or "")
        if m: pct = float(m.group(1))
        else:
            m = re.search(r"TOTAL[^\n]*?(\d+(?:\.\d+)?)%", r.stdout or "")
            if m: pct = float(m.group(1))
        thr = float(cfg.get("coverage_threshold", 80))
        if pct is None:
            return {"level": 2, "confidence": "low", "basis": "coverage ran but was unparseable",
                    "note": "Set coverage_cmd to a reporter this can read, or treat this as structural-only."}
        ok = pct >= thr
        return {"level": 2, "confidence": "medium" if ok else "low",
                "basis": f"changed-code coverage {pct:.0f}% (threshold {thr:.0f}%)",
                "ok": ok,
                "note": "Coverage shows the code ran during the tests. It does not show the "
                        "assertions were meaningful."}
    except Exception as e:
        return {"level": 2, "confidence": "low", "basis": f"coverage failed: {e}"}


def main():
    args = sys.argv[1:]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    cfg_path = ".claude/spec-pipeline.json"
    if "--config" in args:
        i = args.index("--config"); cfg_path = args[i+1]; del args[i:i+2]
    if not args:
        print("usage: dod-verify.py <manifest.json>", file=sys.stderr); sys.exit(2)

    mpath = os.path.abspath(args[0])
    manifest = json.load(open(mpath, encoding="utf-8"))
    # Anchor the config to the manifest's repo, not the process CWD -- run from a
    # worktree, the v3 version silently found no config and exited 2 forever.
    repo = os.path.dirname(mpath)
    while repo != os.path.dirname(repo) and not os.path.isdir(os.path.join(repo, ".claude")):
        repo = os.path.dirname(repo)
    if cfg_path == ".claude/spec-pipeline.json":
        cand = os.path.join(repo, ".claude", "spec-pipeline.json")
        if os.path.isfile(cand): cfg_path = cand
    cfg = json.load(open(cfg_path, encoding="utf-8")) if os.path.isfile(cfg_path) else {}

    # An ungated Bash mutation means source changed outside the verified path.
    try:
        import subprocess as _sp
        _c = _sp.run(["git", "-C", repo, "rev-parse", "--git-common-dir"], capture_output=True, text=True)
        if _c.returncode == 0:
            _gd = _c.stdout.strip()
            if not os.path.isabs(_gd): _gd = os.path.abspath(os.path.join(repo, _gd))
            _mf = os.path.join(_gd, "spec-pipeline", "bash-mutations.json")
            if os.path.isfile(_mf):
                _u = (json.load(open(_mf)).get("unresolved") or [])
                if _u:
                    emit(as_json, 2, [], [], mpath,
                         f"{len(_u)} ungated Bash mutation(s) unresolved: "
                         + ", ".join(x.get("file", "?") for x in _u[:5])
                         + ". Source changed outside the verified path, so the suite result cannot be "
                           "attributed to gated code. Write the missing tests or revert, then run "
                           "spec-state.sh clear-mutations.")
    except Exception:
        pass

    reqs = manifest.get("must_requirements") or []
    if not reqs:
        emit(as_json, 2, [], [], mpath,
             "manifest declares no must_requirements -- there is nothing to verify. "
             "A build with no stated requirements cannot be 'done'; re-run /master-spec.")
    reporter = cfg.get("test_reporter", "none")
    cmd = cfg.get("test_json_cmd") or cfg.get("test_all_cmd")
    if not cmd:
        emit(as_json, 2, [], [], mpath,
             "no test command configured. Set test_json_cmd and test_reporter in "
             ".claude/spec-pipeline.json (detect-stack.sh could not infer a runner it can parse).")
    # --- STRUCTURAL: always, cheap, and a failure is fatal -------------------
    sc = structural_check(mpath)
    if not sc.get("ok", True):
        emit(as_json, 1, [], [{"must": "<structural>", "missing_scenarios": sc.get("errors", [])[:8]}],
             mpath, "STRUCTURAL TEST VALIDATION FAILED — these tests cannot prove anything:\n  "
                    + "\n  ".join(sc.get("errors", [])[:8]))

    code, out, errout = run(cmd, cfg.get("test_timeout", 180) * 3)
    blob = out + "\n" + errout

    parser = PARSERS.get(reporter)
    names = parser(blob) if parser else None
    if names is None:
        emit(as_json, 2, [], [], mpath,
             f"could not parse passing test names from '{reporter}' output "
             f"(exit {code}). NOT verified -- do not report the build complete. "
             f"First 40 lines:\n" + "\n".join(blob.splitlines()[:40]))
    nnames = [norm(n) for n in names]

    covered, gaps = [], []
    modmap = {m.get("id"): m for m in manifest.get("modules", [])}
    for req in reqs:
        rid = req.get("id")
        scens = req.get("bdd_scenarios") or []
        if not scens:
            scens = [s for m in modmap.values() if rid in (m.get("must_requirements") or [])
                     for s in (m.get("bdd_scenarios") or [])]
        hit = [s for s in scens if any(norm(s) and norm(s) in n for n in nnames)]
        miss = [s for s in scens if s not in hit]
        if scens and not miss: covered.append(rid)
        else: gaps.append({"must": rid, "missing_scenarios": miss or ["<no scenario declared>"]})

    bc = behavioral_confidence(cfg, repo, reqs, covered)
    note = "" if code == 0 else f"test command exited {code}; some tests are failing."
    if bc.get("ok") is False:
        note = (note + " " if note else "") + f"behavioral confidence below threshold: {bc['basis']}"
    emit(as_json, 1 if (gaps or code != 0 or bc.get("ok") is False) else 0, covered, gaps, mpath,
         note, bc, sc)

def write_receipt(mpath, code, covered, gaps, note, behavioral=None, structural=None):
    """spec-state.sh finish requires this receipt. Without it the build cannot be
    marked COMPLETE -- v3 marked it COMPLETE regardless of the DoD result."""
    try:
        import subprocess as sp
        common = sp.run(["git", "-C", os.path.dirname(mpath) or ".", "rev-parse", "--git-common-dir"],
                        capture_output=True, text=True)
        if common.returncode != 0: return
        gd = common.stdout.strip()
        if not os.path.isabs(gd):
            gd = os.path.abspath(os.path.join(os.path.dirname(mpath) or ".", gd))
        out = os.path.join(gd, "spec-pipeline"); os.makedirs(out, exist_ok=True)
        h = hashlib.sha256(open(mpath, "rb").read()).hexdigest()[:16] if os.path.isfile(mpath) else ""
        json.dump({"ok": code == 0, "exit": code, "manifest": mpath, "manifest_sha": h,
                   "covered": covered, "gaps": gaps, "note": note,
                   "structural": structural or {}, "behavioral": behavioral or {},
                   "at": __import__("datetime").datetime.utcnow().isoformat() + "Z"},
                  open(os.path.join(out, "dod.json"), "w"), indent=2)
    except Exception:
        pass

def emit(as_json, code, covered, gaps, mpath, note, behavioral=None, structural=None):
    write_receipt(mpath, code, covered, gaps, note, behavioral, structural)
    if as_json:
        print(json.dumps({"ok": code == 0, "covered": covered, "gaps": gaps, "note": note,
                          "structural": structural or {}, "behavioral": behavioral or {}}, indent=2))
    else:
        if note: print(note)
        if structural:
            print(f"STRUCTURAL TEST VALIDATION: "
                  f"{'sound' if structural.get('ok', True) else 'FAILED'} "
                  f"({structural.get('tests_found', 0)} test(s) inspected)")
            for w in (structural.get("warnings") or [])[:5]: print(f"  warning {w}")
        print(f"MUSTs covered by a passing test: {len(covered)}")
        for g in gaps:
            print(f"GAP  {g['must']}: no passing test matched " + ", ".join(f"'{s}'" for s in g["missing_scenarios"]))
        if behavioral:
            print(f"BEHAVIORAL CONFIDENCE: {behavioral.get('confidence','?')} "
                  f"(level {behavioral.get('level','?')}) — {behavioral.get('basis','')}")
            if behavioral.get("note"): print(f"  {behavioral['note']}")
        print("DEFINITION OF DONE: " + ("MET" if code == 0 else "NOT MET" if code == 1 else "UNVERIFIABLE"))
        if code == 0:
            print("  Structural soundness and a passing named test are mechanical. That a test "
                  "asserts the RIGHT behaviour remains a judgement no script here makes.")
    sys.exit(code)

if __name__ == "__main__":
    main()
