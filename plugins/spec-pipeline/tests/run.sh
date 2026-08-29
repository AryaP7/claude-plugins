#!/usr/bin/env bash
# spec-pipeline test suite. Every enforcement claim in the README has a test here.
# Usage: bash tests/run.sh [-v]
set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERBOSE=0; [[ "${1:-}" == "-v" ]] && VERBOSE=1
PASS=0; FAIL=0; FAILED=()

ok()   { PASS=$((PASS+1)); [[ $VERBOSE -eq 1 ]] && echo "  ok    $1"; return 0; }
bad()  { FAIL=$((FAIL+1)); FAILED+=("$1"); echo "  FAIL  $1"; [[ -n "${2:-}" ]] && echo "        $2"; }
is()   { [[ "$2" == "$3" ]] && ok "$1" || bad "$1" "expected '$3', got '$2'"; }
has()  { grep -qF -- "$3" <<<"$2" && ok "$1" || bad "$1" "output did not contain '$3'"; }
hasnt(){ grep -qF -- "$3" <<<"$2" && bad "$1" "output unexpectedly contained '$3'" || ok "$1"; }
section(){ echo; echo "== $1"; }

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT

# The suite runs against either layout: the drop-in .claude/ folder, or the packaged
# plugin where skills/ agents/ hooks/ scripts/ sit at the root. Normalise to one shape.
if [[ -d "$SRC/.claude" ]]; then
  LAYOUT="$SRC/.claude"
else
  LAYOUT="$WORK/.claude-src"; mkdir -p "$LAYOUT"
  for d in skills agents hooks scripts; do [[ -d "$SRC/$d" ]] && cp -r "$SRC/$d" "$LAYOUT/$d"; done
  [[ -f "$SRC/settings.snippet.json" ]] && cp "$SRC/settings.snippet.json" "$LAYOUT/"
fi
mutate() { (cd "$R" && python3 -); }   # apply a fixture mutation inside the repo

# ---------- fixture ----------
mkrepo() {                      # mkrepo <dir>
  local R="$1"; mkdir -p "$R/src" "$R/docs/specs" "$R/docs/product/features" "$R/docs/architecture/decisions"
  git -C "$R" init -q . 2>/dev/null || git init -q "$R"
  git -C "$R" config user.email t@t; git -C "$R" config user.name t
  cp -r "$LAYOUT" "$R/.claude"
  echo '{"name":"t","devDependencies":{"vitest":"^1"}}' > "$R/package.json"
  echo '{}' > "$R/tsconfig.json"
  echo "export const a=1;" > "$R/src/a.ts"
  echo "import {it,expect} from 'vitest'; it('x',()=>{expect(1).toBe(1)});" > "$R/src/a.test.ts"
  git -C "$R" add -A >/dev/null 2>&1; git -C "$R" commit -qm init >/dev/null 2>&1
  CLAUDE_PROJECT_DIR="$R" bash "$R/.claude/scripts/detect-stack.sh" >/dev/null 2>&1
}
gate() {                        # gate <repo> <filepath> -> deny|allow
  local o; o=$(echo "{\"tool_input\":{\"file_path\":\"$2\"}}" \
      | CLAUDE_PROJECT_DIR="$1" bash "$1/.claude/hooks/validate-test-first.sh" 2>/dev/null)
  [[ -z "$o" ]] && echo allow || jq -r '.hookSpecificOutput.permissionDecision // "allow"' <<<"$o" 2>/dev/null || echo allow
}
manifest() { cat > "$1" <<'EOF'
{"spec_version":"3.0","feature":"f","spec_file":"docs/specs/f.md",
 "must_requirements":[{"id":"M1","text":"t","bdd_scenarios":["Scenario one"]}],
 "modules":[{"id":"mod-a","path":"src/a.ts","test_path":"src/a.test.ts","depends_on":[],
             "must_requirements":["M1"],"bdd_scenarios":["Scenario one"]}],
 "build_order":["mod-a"]}
EOF
}
spec_md() { cat > "$1" <<'EOF'
# SPECIFICATION: f
## 7. BDD ACCEPTANCE CRITERIA
- **Scenario:** Scenario one
## 8. RFC 2119 COMPLIANCE
- **M1** The system MUST t.
## 9. CHANGELOG
- **Scenario:** decoy in the changelog
EOF
}

# ================= 1. worktree enforcement (v3: silently allowed) =================
section "1. Test-first gate inside the worktree"
R="$WORK/wt"; mkrepo "$R"
manifest "$R/m.json"
CLAUDE_PROJECT_DIR="$R" bash "$R/.claude/scripts/spec-state.sh" init "$R/m.json" >/dev/null
WT="$WORK/wt-build"; git -C "$R" worktree add -q "$WT" -b build/x 2>/dev/null
mkdir -p "$WT/src"; echo "export const b=1;" > "$WT/src/newmod.ts"
is "impl in worktree with no test is denied" "$(gate "$R" "$WT/src/newmod.ts")" "deny"
cp "$R/src/a.test.ts" "$WT/src/newmod.test.ts"
is "same file allowed once its test exists"  "$(gate "$R" "$WT/src/newmod.ts")" "allow"

# ================= 2. self-protection =================
section "2. The gate protects what arms it"
is "cannot write .claude/spec-pipeline.json" "$(gate "$R" "$R/.claude/spec-pipeline.json")" "deny"
SD="$(cd "$R" && cd "$(git rev-parse --git-common-dir)" && pwd)/spec-pipeline"
is "cannot write the build state file"       "$(gate "$R" "$SD/active.json")" "deny"

# ================= 3. empty / fake tests =================
section "3. A test file must declare a test"
echo "// tests coming" > "$WT/src/stub.test.ts"; echo "export const c=1;" > "$WT/src/stub.ts"
is "placeholder test file does not satisfy the gate" "$(gate "$R" "$WT/src/stub.ts")" "deny"

# ================= 4. exemption abuse =================
section "4. Exemptions are whole directory segments only"
mkdir -p "$WT/src/spec" "$WT/src/test_helpers" "$WT/src/types"
for d in spec test_helpers types; do echo "export const d=1;" > "$WT/src/$d/impl.ts"; done
is "src/spec/impl.ts is gated"          "$(gate "$R" "$WT/src/spec/impl.ts")" "deny"
is "src/test_helpers/impl.ts is gated"  "$(gate "$R" "$WT/src/test_helpers/impl.ts")" "deny"
is "src/types/impl.ts stays exempt"     "$(gate "$R" "$WT/src/types/impl.ts")" "allow"

# ================= 5. fail closed =================
section "5. Ambiguity fails closed"
cp "$SD/active.json" "$WORK/save.json"; echo 'NOT JSON{{{' > "$SD/active.json"
is "corrupt state arms the gate" "$(gate "$R" "$WT/src/another.ts")" "deny"
cp "$WORK/save.json" "$SD/active.json"

# ================= 6. state gates =================
section "6. spec-state gates"
sst() { CLAUDE_PROJECT_DIR="$R" bash "$R/.claude/scripts/spec-state.sh" "$@"; }
sst init "$R/m.json" >/dev/null 2>&1; rc=$?
is "init refuses to clobber an IN_PROGRESS cursor" "$rc" "2"
for i in 1 2 3; do sst fail mod-a >/dev/null 2>&1; done
sst fail mod-a >/dev/null 2>&1; is "fail exits non-zero at the retry cap" "$?" "3"
sst done mod-a >/dev/null 2>&1; is "done refuses a module past the cap"   "$?" "3"
sst init "$R/m.json" --force >/dev/null 2>&1
sst finish >/dev/null 2>&1; is "finish refuses an incomplete build" "$?" "4"
out=$(sst finish 2>&1 >/dev/null); has "finish names the missing modules" "$out" "not completed"
has "finish requires a DoD receipt" "$out" "Definition-of-Done receipt"
sst done mod-a >/dev/null 2>&1
sst finish >/dev/null 2>&1; is "finish still refuses with no DoD receipt" "$?" "4"
echo '{"ok":false,"exit":1}' > "$SD/dod.json"
sst finish >/dev/null 2>&1; is "finish refuses a failing DoD receipt" "$?" "4"
echo '{"ok":true,"exit":0}' > "$SD/dod.json"
sst finish >/dev/null 2>&1; is "finish accepts a complete, verified build" "$?" "0"
is "gates disarm once the build is COMPLETE" "$(gate "$R" "$WT/src/after.ts")" "allow"

# ================= 7. vacuous validator passes =================
section "7. Vacuous passes are rejected"
V() { python3 "$R/.claude/scripts/$1" "${@:2}" 2>&1; }
manifest "$R/docs/specs/f.manifest.json"; spec_md "$R/docs/specs/f.md"
python3 - "$R/docs/specs/f.manifest.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["must_requirements"]=[]; json.dump(d,open(p,"w"))
PY
out=$(V validate-manifest.py "$R/docs/specs/f.manifest.json"); has "zero-MUST manifest is an error" "$out" "must_requirements is empty"
manifest "$R/docs/specs/f.manifest.json"
out=$(V validate-manifest.py "$R/docs/specs/f.manifest.json")
has "a good manifest still validates" "$out" "manifest is buildable"
hasnt "spec parsing ignores the changelog decoy" "$out" "decoy"

# ================= 8. product layer + PRD cross-check =================
section "8. PRD <-> manifest cross-check (v3 never opened the PRD)"
P="$R/docs/product"
cat > "$P/PRD.md" <<'EOF'
# T
## 1. Problem
- **PR1** People quit after a gap.
## 2. Users
- **P1** Lapsed tracker — abandoned three apps.
## 8. Goals and success metrics
- **G1** Users return after a gap.
  - Metric: week-2 return | baseline: 12% | target: 45% | measured by: cohort query
EOF
cat > "$P/product.manifest.json" <<'EOF'
{"product_version":"4.0","product":"T","slug":"t","prd_file":"docs/product/PRD.md",
 "personas":[{"id":"P1","name":"Lapsed tracker","primary":true,"description":"x"}],
 "problems":[{"id":"PR1","statement":"People quit after a gap.","personas":["P1"],"evidence":"assumption"}],
 "goals":[{"id":"G1","statement":"Users return after a gap.","problems":["PR1"],
   "metric":{"name":"week-2 return","baseline":"12%","target":"45%","measured_by":"cohort query"}}],
 "non_goals":["Social","Wearables","Paid tier"],
 "risks":[{"id":"R1","assumption":"mechanic is the cause","severity":"high",
   "invalidated_by":"5 of 8 say otherwise","mitigation":"flagged variant"}],
 "constraints":[{"id":"CN1","statement":"No server-side health data.","kind":"regulatory"}]}
EOF
out=$(V validate-product.py "$P/product.manifest.json"); is "coherent product passes" "$?" "0"
python3 - "$P/product.manifest.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p))
d["goals"].append({"id":"G2","statement":"ghost goal","problems":["PR1"],
  "metric":{"name":"x","baseline":"1","target":"2 users","measured_by":"y"}}); json.dump(d,open(p,"w"))
PY
out=$(V validate-product.py "$P/product.manifest.json")
has "a goal absent from the PRD is caught" "$out" "no matching '**G2**' line in the PRD"
python3 - "$P/product.manifest.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["goals"]=[g for g in d["goals"] if g["id"]!="G2"]
d["goals"][0]["metric"]["target"]="better"; json.dump(d,open(p,"w"))
PY
out=$(V validate-product.py "$P/product.manifest.json"); has "a non-quantity target is rejected" "$out" "is not a quantity"
python3 - "$P/product.manifest.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["goals"][0]["metric"]["target"]="45%"
d["goals"][0]["metric"]["baseline"]="TBD - to be determined"; json.dump(d,open(p,"w"))
PY
out=$(V validate-product.py "$P/product.manifest.json"); has "'TBD - to be determined' is rejected" "$out" "missing 'baseline'"
python3 - "$P/product.manifest.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["goals"][0]["metric"]["baseline"]="12%"
d["risks"]=[]; json.dump(d,open(p,"w"))
PY
out=$(V validate-product.py "$P/product.manifest.json"); has "an empty risk list is rejected" "$out" "risks is empty"
python3 - "$P/product.manifest.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p))
d["risks"]=[{"id":"R1","assumption":"a","severity":"high","invalidated_by":"5 of 8 say otherwise","mitigation":"m"}]
d["non_goals"]=["only one"]; json.dump(d,open(p,"w"))
PY
out=$(V validate-product.py "$P/product.manifest.json"); has "under three non-goals is rejected" "$out" "non-goal(s)"
python3 - "$P/product.manifest.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["non_goals"]=["Social","Wearables","Paid tier"]; json.dump(d,open(p,"w"))
PY

# ================= 9. scope + architecture layers =================
section "9. Scope and architecture gates"
echo "# F1" > "$P/features/F1.md"
cat > "$P/scope.manifest.json" <<'EOF'
{"scope_version":"4.0","product_slug":"t",
 "features":[{"id":"F1","name":"Return nudge","priority":"P0","phase":"MVP",
   "problems":["PR1"],"goals":["G1"],"personas":["P1"],"components":["C1"],"constraints":["CN1"],
   "depends_on":[],"acceptance":["a gap does not reset"],"brief":"docs/product/features/F1.md",
   "spec_slug":"return-nudge","spec_status":"pending"}],
 "build_order":["F1"],"phases":{"MVP":["F1"]}}
EOF
cat > "$R/docs/architecture/architecture.manifest.json" <<'EOF'
{"architecture_version":"4.0","architecture_file":"docs/architecture/architecture.md",
 "components":[{"id":"C1","name":"API","responsibility":"Owns check-in state.","tech":"Node"}],
 "decisions":[{"id":"ADR-001","title":"Postgres","status":"Accepted","components":["C1"],
   "constraints":["CN1"],"decision":"Use Postgres.","rationale":"cohort queries",
   "alternatives_rejected":["Dynamo"],"revisit_when":"writes exceed 5k/sec",
   "file":"docs/architecture/decisions/ADR-001.md","violates":[]}]}
EOF
echo "# ADR-001" > "$R/docs/architecture/decisions/ADR-001.md"
( cd "$R" && python3 .claude/scripts/validate-scope.py docs/product/scope.manifest.json >/dev/null 2>&1 )
is "coherent scope passes" "$?" "0"
( cd "$R" && python3 .claude/scripts/validate-architecture.py docs/architecture/architecture.manifest.json >/dev/null 2>&1 )
is "coherent architecture passes" "$?" "0"
mutate <<'PY'
import json; p="docs/architecture/architecture.manifest.json"; d=json.load(open(p))
d["decisions"][0]["violates"]=["CN1"]; json.dump(d,open(p,"w"))
PY
out=$(cd "$R" && python3 .claude/scripts/validate-architecture.py docs/architecture/architecture.manifest.json 2>&1)
has "a decision violating a constraint is a break" "$out" "violating constraint CN1"
mutate <<'PY'
import json; p="docs/architecture/architecture.manifest.json"; d=json.load(open(p))
d["decisions"][0]["violates"]=[]; d["decisions"][0]["revisit_when"]=""; json.dump(d,open(p,"w"))
PY
out=$(cd "$R" && python3 .claude/scripts/validate-architecture.py docs/architecture/architecture.manifest.json 2>&1)
has "a decision with no revisit condition is rejected" "$out" "no revisit_when"
( cd "$R" && python3 - <<'PY'
import json; p="docs/architecture/architecture.manifest.json"; d=json.load(open(p))
d["decisions"][0]["revisit_when"]="writes exceed 5k/sec"; json.dump(d,open(p,"w"))
PY
)

# ================= 10. traceability chain =================
section "10. Broken-link detection"
T() { (cd "$R" && python3 .claude/scripts/trace.py "$@" 2>&1); }
rm -f "$R/docs/specs/f.manifest.json" "$R/docs/specs/f.md"   # section 7's fixture owns no feature
out=$(T); is "intact chain exits 0" "$?" "0"
has "trace names what it cannot check" "$out" "Not mechanically checkable"
mutate <<'PY'
import json; p="docs/product/scope.manifest.json"; d=json.load(open(p))
d["features"][0]["goals"]=[]; d["features"][0]["priority"]="P1"; json.dump(d,open(p,"w"))
PY
out=$(cd "$R" && python3 .claude/scripts/trace.py 2>&1)
has "goal delivered by nothing is a break" "$out" "delivered by no P0/P1 feature"
mutate <<'PY'
import json; p="docs/product/scope.manifest.json"; d=json.load(open(p))
d["features"][0]["goals"]=["G1"]; d["features"][0]["priority"]="P0"
d["features"][0]["depends_on"]=["F99"]; json.dump(d,open(p,"w"))
PY
out=$(cd "$R" && python3 .claude/scripts/trace.py 2>&1)
has "dependency on a nonexistent feature is a break" "$out" "depends on nonexistent feature 'F99'"
mutate <<'PY'
import json; p="docs/product/scope.manifest.json"; d=json.load(open(p))
d["features"][0]["depends_on"]=[]; d["features"][0]["spec_status"]="specced"; json.dump(d,open(p,"w"))
PY
out=$(cd "$R" && python3 .claude/scripts/trace.py 2>&1)
has "specced feature with no spec manifest is a break" "$out" "does not exist"
( cd "$R" && python3 - <<'PY'
import json; p="docs/product/scope.manifest.json"; d=json.load(open(p))
d["features"][0]["spec_status"]="pending"; json.dump(d,open(p,"w"))
PY
)
manifest "$R/docs/specs/orphan.manifest.json"
out=$(T); has "a spec tracing to no feature is a break" "$out" "traces to no feature"
rm -f "$R/docs/specs/orphan.manifest.json"

# ================= 11. context slicing =================
section "11. Context retrieval is targeted and bounded"
python3 - "$P/scope.manifest.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p))
d["features"].append({"id":"F7","name":"Unrelated export","priority":"P2","phase":"v1",
 "problems":["PR1"],"goals":[],"personas":["P1"],"components":["C1"],"depends_on":[],
 "acceptance":["csv downloads"],"brief":"docs/product/features/F1.md",
 "spec_slug":"csv-export","spec_status":"pending"})
d["build_order"]=["F1","F7"]; d["phases"]={"MVP":["F1"],"v1":["F7"]}; json.dump(d,open(p,"w"))
PY
CTX() { (cd "$R" && CLAUDE_PROJECT_DIR="$R" python3 .claude/scripts/ctx.py "$@" 2>&1); }
out=$(CTX feature F1 --no-cache)
has  "feature slice contains its own goal"       "$out" "G1"
hasnt "feature slice excludes another feature"   "$out" "Unrelated export"
has  "feature slice carries binding constraints" "$out" "CN1"
has  "feature slice carries governing decisions" "$out" "ADR-001"
big=$(CTX feature F1 --max-bytes 200 --no-cache); n=$(printf '%s' "$big" | wc -c)
[[ $n -le 260 ]] && ok "byte cap is honoured (${n}b)" || bad "byte cap is honoured" "got ${n}b"
out=$(CTX summary); has "summary reports the next feature" "$out" "next feature: F1"
out=$(CTX queue);   has "queue lists the command to run"   "$out" "/master-spec --feature F1"

# ================= 12. cache behaviour =================
section "12. Cache regenerates only on change"
rm -rf "$R/docs/.pipeline/cache"; CTX feature F1 >/dev/null
c1=$(ls "$R/docs/.pipeline/cache" | head -1)
CTX feature F1 >/dev/null; c2=$(ls "$R/docs/.pipeline/cache" | head -1)
is "unchanged manifests reuse the same cache entry" "$c1" "$c2"
python3 - "$P/scope.manifest.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["features"][0]["name"]="Renamed"; json.dump(d,open(p,"w"))
PY
CTX feature F1 >/dev/null; c3=$(ls "$R/docs/.pipeline/cache" | head -1)
[[ "$c3" != "$c1" ]] && ok "changed manifests regenerate the cache" || bad "changed manifests regenerate the cache" "key unchanged"
n=$(ls "$R/docs/.pipeline/cache" | wc -l); is "stale cache generations are pruned" "$n" "1"

# ================= 13. cold start =================
section "13. Cold start from files alone"
out=$(cd "$R" && env -i PATH="$PATH" HOME="$HOME" python3 .claude/scripts/ctx.py summary 2>&1)
has "position is reconstructed with no env or history" "$out" "features:"
has "cold start names the next action"                 "$out" "next feature"

# ================= 14. path safety =================
section "14. A hostile file path does not execute"
touch "$WORK/canary"; CLAUDE_PROJECT_DIR="$R" bash "$R/.claude/scripts/spec-state.sh" init "$R/m.json" --force >/dev/null
echo "{\"tool_input\":{\"file_path\":\"$WT/src/a;rm -f $WORK/canary;.ts\"}}" \
  | CLAUDE_PROJECT_DIR="$R" bash "$R/.claude/hooks/run-checks.sh" >/dev/null 2>&1
[[ -f "$WORK/canary" ]] && ok "semicolon in a path is not executed" || bad "semicolon in a path is not executed" "canary deleted"

# ================= 15. regression: v3 manifests still validate =================
section "15. Backward compatibility"
manifest "$R/docs/specs/legacy.manifest.json"
sed -i 's/"spec_file":"docs\/specs\/f.md"/"spec_file":"docs\/specs\/legacy.md"/' "$R/docs/specs/legacy.manifest.json"
spec_md "$R/docs/specs/legacy.md"
( cd "$R" && python3 .claude/scripts/validate-manifest.py docs/specs/legacy.manifest.json >/dev/null 2>&1 )
is "a v3-shaped engineering manifest still passes" "$?" "0"
[[ -f "$R/.claude/skills/master-spec/SKILL.md" ]] && ok "/master-spec still present" || bad "/master-spec still present"
grep -q "argument-hint: <feature description" "$R/.claude/skills/master-spec/SKILL.md" \
  && ok "/master-spec interface unchanged" || bad "/master-spec interface unchanged"

# ================= 16. frontmatter =================
section "16. Skill frontmatter is loadable"
out=$(python3 - "$LAYOUT" <<'PYFM'
import glob, os, sys, yaml
root = sys.argv[1]; bad = []
for f in sorted(glob.glob(os.path.join(root, "skills/*/SKILL.md"))
              + glob.glob(os.path.join(root, "agents/*.md"))):
    t = open(f).read()
    if not t.startswith("---\n"): bad.append(f"{f}: no frontmatter"); continue
    try: d = yaml.safe_load(t.split("---\n", 2)[1])
    except Exception as e: bad.append(f"{f}: unparseable ({str(e).splitlines()[0]})"); continue
    for k in ("argument-hint", "description", "name"):
        if k in d and not isinstance(d[k], str):
            bad.append(f"{f}: '{k}' parsed as {type(d[k]).__name__}, not a string "
                       f"(quote a value starting with '[')")
    desc = (d.get("description") or "") + (d.get("when_to_use") or "")
    if len(desc) > 1536: bad.append(f"{f}: description+when_to_use is {len(desc)} chars (cap 1536)")
    if len(t.splitlines()) > 500: bad.append(f"{f}: {len(t.splitlines())} lines (keep under 500)")
print("\n".join(bad) if bad else "ALL_FRONTMATTER_OK")
PYFM
)
is "every skill and agent frontmatter parses as expected" "$out" "ALL_FRONTMATTER_OK"

echo; echo "=================================================="
echo "  $PASS passed, $FAIL failed"
[[ $FAIL -gt 0 ]] && { printf '  - %s\n' "${FAILED[@]}"; exit 1; }
echo "  all green"
