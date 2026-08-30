#!/usr/bin/env python3
"""Structural test validation.

Two different things get confused constantly, so this script keeps them apart:

  STRUCTURAL TEST VALIDATION  -- deterministic. Does this test file contain a test
                                 that actually asserts something, about the module it
                                 claims to cover? Cheap, runs always, and a failure
                                 is an error.

  BEHAVIORAL CONFIDENCE       -- a graded judgement, never a proof. Escalates only
                                 where the requirement warrants it: changed-line
                                 coverage, then mutation sampling. Reported as
                                 low/medium/high with the evidence that produced it.

Nothing here proves a test is correct. It catches the tests that cannot possibly be
correct, and raises the cost of writing a fake one.

  test-quality.py <file-or-dir> [...]        structural check
  test-quality.py --manifest m.json          check every module's test in a manifest
  test-quality.py --module <id> --manifest m.json
Options: --json, --module-path <src>  (cross-reference the test against its module)
Exit 0 = structurally sound, 1 = problems found, 2 = nothing to check.
"""
import json, os, re, sys

# --- assertion vocabulary per language -------------------------------------
ASSERT_RE = re.compile(
    r"\bexpect\s*\(|\bassert\b|\bassertEqual\b|\bassertTrue\b|\bassertRaises\b|"
    r"\bshould\b|\bt\.(Error|Fatal|Errorf|Fatalf)\b|\bassert_eq!|\bassert_ne!|"
    r"\bassert!|\bXCTAssert|\bchai\b|\.to(Be|Equal|Throw|Contain|Match|HaveBeen)")

TEST_DECL_RE = re.compile(
    r"(^|[^A-Za-z0-9_])(it|test|describe)\s*\(\s*[\"'`](?P<name>[^\"'`]*)[\"'`]"
    r"|def\s+(?P<py>test_\w+)"
    r"|func\s+(?P<go>Test\w+)"
    r"|#\[(?:tokio::)?test\]\s*(?:async\s+)?fn\s+(?P<rs>\w+)")

# --- tautologies: assertions that hold regardless of the code under test ----
TAUTOLOGY = [
    (re.compile(r"expect\s*\(\s*(true|1|0|''|\"\"|`[^`]*`)\s*\)\s*\.\s*to(Be|Equal)\s*\(\s*\1\s*\)"),
     "expect(X).toBe(X) on a literal asserts nothing about the code"),
    (re.compile(r"expect\s*\(\s*(true)\s*\)\s*\.\s*toBe(Truthy)?\s*\(\s*(true)?\s*\)"),
     "expect(true).toBeTruthy() is always true"),
    (re.compile(r"assert\s+True\s*$|assert\s+True\s*[,#]|assertTrue\s*\(\s*True\s*\)"),
     "assert True is always true"),
    (re.compile(r"assert\s+(\w+)\s*==\s*\1\s*$"), "assert x == x is always true"),
    (re.compile(r"assertEqual\s*\(\s*([^,()]+)\s*,\s*\1\s*\)"),
     "assertEqual(x, x) compares a value with itself"),
    (re.compile(r"assert_eq!\s*\(\s*([^,()]+)\s*,\s*\1\s*\)"),
     "assert_eq!(x, x) compares a value with itself"),
    (re.compile(r"assert!\s*\(\s*true\s*\)"), "assert!(true) is always true"),
    (re.compile(r"expect\s*\(\s*(\d+)\s*\)\s*\.\s*to(Be|Equal)\s*\(\s*\1\s*\)"),
     "comparing a literal with itself asserts nothing"),
]

# Assertions that only establish existence. A test whose ONLY assertion is one of
# these passes whenever the code returns anything at all, including a wrong answer.
WEAK_ONLY = re.compile(
    r"\.to(BeDefined|BeTruthy|BeFalsy|BeNull|BeUndefined)\s*\(\s*\)|"
    r"assertIsNotNone\s*\(|assertIsNone\s*\(|\bassert\s+\w+\s+is\s+not\s+None\b")
STRONG_ASSERT = re.compile(
    r"\.to(Be|Equal|StrictEqual|Contain|Match|HaveLength|HaveBeenCalledWith|Throw|BeCloseTo|"
    r"BeGreaterThan|BeLessThan)\s*\(\s*[^)\s]|assertEqual\s*\(|assertRaises\s*\(|"
    r"\bassert\s+[^\n]*(==|!=|<|>|\bin\b|\bis\s+(True|False))|assert_eq!|t\.(Error|Fatal)")

SKIP_RE = re.compile(r"\b(it|test|describe)\.(skip|todo)\s*\(|@(pytest\.mark\.)?skip|t\.Skip\s*\(|#\[ignore\]")


def split_tests(text):
    """Yield (name, body) per test. Brace/indent matching is approximate on purpose:
    we only need enough of the body to see whether it asserts."""
    out = []
    for m in TEST_DECL_RE.finditer(text):
        name = m.group("name") or m.group("py") or m.group("go") or m.group("rs") or "<unnamed>"
        start = m.end()
        depth, i, started = 0, start, False
        while i < len(text) and i - start < 8000:
            c = text[i]
            if c == "{":
                depth += 1; started = True
            elif c == "}":
                depth -= 1
                if started and depth <= 0:
                    break
            i += 1
        body = text[start:i]
        if not started:                      # python/go style: take the indented block
            body = text[start:start + 2000]
            nxt = TEST_DECL_RE.search(text, m.end())
            if nxt:
                body = text[start:nxt.start()]
        out.append((name, body))
    return out


def check_file(path, module_path=None):
    problems, tests_seen = [], 0
    try:
        text = open(path, encoding="utf-8", errors="ignore").read()
    except OSError:
        return [(f"{path}: unreadable", "error")], 0

    tests = split_tests(text)
    if not tests:
        if SKIP_RE.search(text):
            return [(f"{path}: every test in this file is skipped, so it proves nothing", "error")], 0
        return [(f"{path}: declares no test case", "error")], 0

    for name, body in tests:
        tests_seen += 1
        label = f"{os.path.basename(path)}::{name}"
        if SKIP_RE.search(body[:200]) or SKIP_RE.search(text[:text.find(name) + 1] if name in text else ""):
            problems.append((f"{label}: is skipped, so it proves nothing", "error")); continue
        if not ASSERT_RE.search(body):
            problems.append((f"{label}: contains no assertion", "error")); continue
        weak = False
        for rx, why in TAUTOLOGY:
            if rx.search(body):
                problems.append((f"{label}: {why}", "error")); weak = True; break
        if weak:
            continue
        # existence-only: passes whenever the code returns anything, right or wrong
        if WEAK_ONLY.search(body) and not STRONG_ASSERT.search(body):
            problems.append((f"{label}: asserts only that a value exists, never what it is — this "
                             f"passes for a wrong answer as readily as a right one", "error"))
            continue
        # The assertion must involve the module under test. Only symbols imported
        # FROM that module count -- `expect` and `it` come from the test framework and
        # would otherwise make every test look like it touches the code.
        if module_path:
            stem = os.path.splitext(os.path.basename(module_path))[0]
            names = set()
            for m2 in re.finditer(
                    r"import\s*\{([^}]*)\}\s*from\s*[\"'][^\"']*\b" + re.escape(stem) + r"[\"']", text):
                names |= {n.strip().split(" as ")[-1].strip() for n in m2.group(1).split(",") if n.strip()}
            for m2 in re.finditer(
                    r"(?:from\s+[\w.]*\b" + re.escape(stem) + r"\s+import\s+([\w, \t]+)"
                    r"|const\s*\{([^}]*)\}\s*=\s*require\([\"'][^\"']*\b" + re.escape(stem) + r")", text):
                grp = m2.group(1) or m2.group(2) or ""
                names |= {n.strip() for n in grp.split(",") if n.strip()}
            if names:
                touched = any(re.search(rf"\b{re.escape(n)}\b", body) for n in names)
                if not touched:
                    problems.append((f"{label}: imports {', '.join(sorted(names))} from {stem} but the "
                                     f"test body never uses any of them — it exercises unrelated code",
                                     "error"))

    # does the test reference the module it claims to cover?
    if module_path:
        stem = os.path.splitext(os.path.basename(module_path))[0]
        if stem and stem not in text:
            problems.append(
                (f"{os.path.basename(path)}: never references '{stem}' — it may not exercise the "
                 f"module it is supposed to cover", "warning"))
    return problems, tests_seen


def main():
    args = sys.argv[1:]
    as_json = "--json" in args; args = [a for a in args if a != "--json"]
    manifest = module = module_path = None
    for flag in ("--manifest", "--module", "--module-path"):
        if flag in args:
            i = args.index(flag); val = args[i + 1]; del args[i:i + 2]
            if flag == "--manifest": manifest = val
            elif flag == "--module": module = val
            else: module_path = val

    targets = []          # (test_path, module_path or None, label)
    if manifest:
        try: man = json.load(open(manifest, encoding="utf-8"))
        except Exception as e: print(f"FATAL: {e}", file=sys.stderr); sys.exit(2)
        repo = os.path.dirname(os.path.abspath(manifest))
        while repo != os.path.dirname(repo) and not os.path.isdir(os.path.join(repo, ".claude")):
            repo = os.path.dirname(repo)
        for mod in man.get("modules") or []:
            if module and mod.get("id") != module: continue
            tp, mp = mod.get("test_path"), mod.get("path")
            cand = None
            if tp:
                for c in (tp, os.path.join(repo, tp)):
                    if os.path.isfile(c): cand = c; break
            if not cand and mp:                       # derive it the way the hook does
                stem, ext = os.path.splitext(mp)
                for c in (f"{stem}.test{ext}", f"{stem}.spec{ext}"):
                    for full in (c, os.path.join(repo, c)):
                        if os.path.isfile(full): cand = full; break
                    if cand: break
            if cand: targets.append((cand, os.path.join(repo, mp) if mp else None, mod.get("id")))
            else: targets.append((None, mp, mod.get("id")))
    else:
        for a in args:
            if os.path.isdir(a):
                for root, _, files in os.walk(a):
                    for f in files:
                        if re.search(r"(\.test\.|\.spec\.|^test_|_test\.)", f):
                            targets.append((os.path.join(root, f), module_path, f))
            elif os.path.isfile(a):
                targets.append((a, module_path, os.path.basename(a)))

    if not targets:
        print("nothing to check", file=sys.stderr); sys.exit(2)

    all_problems, total_tests, checked = [], 0, 0
    for tpath, mpath, label in targets:
        if tpath is None:
            all_problems.append((f"{label}: no test file found for this module", "error")); continue
        probs, n = check_file(tpath, mpath)
        checked += 1; total_tests += n
        all_problems += [(f"[{label}] {m}", sev) for m, sev in probs]

    errors = [m for m, s in all_problems if s == "error"]
    warns = [m for m, s in all_problems if s == "warning"]

    if as_json:
        print(json.dumps({"ok": not errors, "files_checked": checked, "tests_found": total_tests,
                          "errors": errors, "warnings": warns}, indent=2))
    else:
        for m in errors: print(f"ERROR   {m}")
        for m in warns: print(f"warning {m}")
        print(f"\nSTRUCTURAL TEST VALIDATION: {checked} file(s), {total_tests} test(s), "
              f"{len(errors)} error(s), {len(warns)} warning(s)"
              + ("" if errors else " -- structurally sound"))
        if errors:
            print("These tests cannot prove anything. Structural soundness is necessary, not "
                  "sufficient: it does not establish that a sound test asserts the right behaviour.")
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
