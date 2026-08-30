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
SRC_SCRIPTS="$LAYOUT/scripts"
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

# ================= 17. Bash mutation guard =================
section "17. Bash writes cannot silently bypass the gate"
BG="$WORK/bg"; mkrepo "$BG"
manifest "$BG/m.json"
CLAUDE_PROJECT_DIR="$BG" bash "$BG/.claude/scripts/spec-state.sh" init "$BG/m.json" >/dev/null
echo "export const legacy=9;" > "$BG/src/legacy.ts"    # committed, deliberately untested
git -C "$BG" add -A >/dev/null 2>&1; git -C "$BG" commit -qm legacy >/dev/null 2>&1
BSD="$(cd "$BG" && cd "$(git rev-parse --git-common-dir)" && pwd)/spec-pipeline"
BLED="$BSD/bash-mutations.json"
bg_run() {   # execute a command through the pre+post guard, as the hook chain does
  local c="$1" pre out
  pre=$(jq -nc --arg c "$c" '{tool_name:"Bash",tool_input:{command:$c}}')
  out=$(cd "$BG" && printf '%s' "$pre" | CLAUDE_PROJECT_DIR="$BG" bash .claude/hooks/bash-guard.sh pre 2>/dev/null)
  if [[ "$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"${out:-{\}}" 2>/dev/null)" == "deny" ]]; then
    echo DENIED; return
  fi
  ( cd "$BG" && bash -c "$c" ) >/dev/null 2>&1
  (cd "$BG" && printf '%s' "$pre" | CLAUDE_PROJECT_DIR="$BG" bash .claude/hooks/bash-guard.sh post 2>/dev/null) >/dev/null
  echo RAN
}
bg_n(){ [[ -f "$BLED" ]] && jq -r '(.unresolved//[])|length' "$BLED" 2>/dev/null || echo 0; }
bg_reset(){ echo '{"unresolved":[]}' > "$BLED"; }

for pair in \
  "redirect|printf 'export const b1=1;' > src/b1.ts" \
  "heredoc|cat > src/b2.ts <<XX
export const b2=1;
XX" \
  "sed -i|sed -i 's/legacy=9/legacy=5/' src/legacy.ts" \
  "python -c|python3 -c \"open('src/b3.ts','w').write('export const b3=1;')\"" \
  "node -e|node -e \"require('fs').writeFileSync('src/b4.ts','export const b4=1;')\"" \
  "cp|cp src/a.ts src/b5.ts" \
  "tee|echo 'export const b6=1;' | tee src/b6.ts" \
  ; do
  nm="${pair%%|*}"; cm="${pair#*|}"
  bg_reset; bg_run "$cm" >/dev/null
  is "shell write via $nm is recorded" "$(bg_n)" "1"
done

bg_reset
bg_run "cat src/a.ts" >/dev/null
bg_run "grep -r export src" >/dev/null
bg_run "mkdir -p node_modules/x && echo 1 > node_modules/x/i.js" >/dev/null
bg_run "mkdir -p dist && echo 1 > dist/o.js" >/dev/null
bg_run "mkdir -p src/types && echo 'export type T=1;' > src/types/t.ts" >/dev/null
bg_run "printf \"import {it,expect} from 'vitest'; it('y',()=>{expect(1).toBe(2)});\" > src/b7.test.ts" >/dev/null
is "six legitimate commands produce no false positive" "$(bg_n)" "0"

bg_reset; bg_run "sed -i 's/legacy=9/legacy=7/' src/legacy.ts" >/dev/null
is "modifying a committed file that has no test is recorded" "$(bg_n)" "1"
bg_reset; bg_run "sed -i 's/a=1/a=3/' src/a.ts" >/dev/null
is "modifying a file that HAS a valid test is not a violation" "$(bg_n)" "0"
bg_reset; bg_run "git checkout -- src/a.ts src/legacy.ts" >/dev/null
is "git checkout back to HEAD is not a violation" "$(bg_n)" "0"
bg_reset; bg_run "git reset --hard HEAD" >/dev/null
is "git reset --hard is not a violation" "$(bg_n)" "0"

is "writing the gate config from the shell is denied" "$(bg_run "echo x > .claude/spec-pipeline.json")" "DENIED"
is "writing the state file from the shell is denied"  "$(bg_run "python3 -c \"open('.claude/spec-pipeline.json','w')\"")" "DENIED"
is "reading the gate config is still allowed"         "$(bg_run "cat .claude/spec-pipeline.json")" "RAN"

bg_reset; bg_run "printf 'export const b8=1;' > src/b8.ts" >/dev/null
( cd "$BG" && CLAUDE_PROJECT_DIR="$BG" bash .claude/scripts/spec-state.sh done mod-a >/dev/null 2>&1 )
echo '{"ok":true,"exit":0}' > "$BSD/dod.json"
( cd "$BG" && CLAUDE_PROJECT_DIR="$BG" bash .claude/scripts/spec-state.sh finish >/dev/null 2>&1 )
is "finish refuses while a shell mutation is unresolved" "$?" "4"
( cd "$BG" && CLAUDE_PROJECT_DIR="$BG" bash .claude/scripts/spec-state.sh clear-mutations src/b8.ts >/dev/null 2>&1 )
is "clear-mutations refuses while the file is still ungated" "$(bg_n)" "1"
printf "import {it,expect} from 'vitest'; import {b8} from './b8'; it('b8',()=>{expect(b8).toBe(1)});" > "$BG/src/b8.test.ts"
( cd "$BG" && CLAUDE_PROJECT_DIR="$BG" bash .claude/scripts/spec-state.sh clear-mutations src/b8.ts >/dev/null 2>&1 )
is "clear-mutations succeeds once a real test exists" "$(bg_n)" "0"

# ================= 18. structural test validation =================
section "18. Fake tests are rejected before the suite runs"
TQ="$WORK/tq"; mkdir -p "$TQ"
echo "export const verify = (t) => t === 'k';" > "$TQ/auth.ts"
tq(){ python3 "$SRC_SCRIPTS/test-quality.py" "$@" 2>&1; }
printf "import {it,expect} from 'vitest';\nimport {verify} from './auth';\nit('Reject forged token',()=>{expect(verify('bad')).toBe(false)});\n" > "$TQ/good.test.ts"
tq "$TQ/good.test.ts" >/dev/null 2>&1; is "a real assertion is structurally sound" "$?" "0"
printf "import {it,expect} from 'vitest';\nit('Reject forged token',()=>{expect(true).toBe(true)});\n" > "$TQ/taut.test.ts"
out=$(tq "$TQ/taut.test.ts"); has "expect(true).toBe(true) is rejected" "$out" "asserts nothing about the code"
printf "import {it} from 'vitest';\nit('Reject forged token',()=>{const r=1;});\n" > "$TQ/noassert.test.ts"
out=$(tq "$TQ/noassert.test.ts"); has "an assertion-free test is rejected" "$out" "contains no assertion"
printf "// tests coming\n" > "$TQ/empty.test.ts"
out=$(tq "$TQ/empty.test.ts"); has "an empty test file is rejected" "$out" "declares no test case"
printf "import {it,expect} from 'vitest';\nit.skip('x',()=>{expect(1).toBe(2)});\n" > "$TQ/skip.test.ts"
out=$(tq "$TQ/skip.test.ts"); has "a skipped-only file is rejected" "$out" "skipped"
printf "def test_x():\n    assert True\n" > "$TQ/test_taut.py"
out=$(tq "$TQ/test_taut.py"); has "python 'assert True' is rejected" "$out" "always true"
out=$(tq "$TQ/taut.test.ts" --module-path "$TQ/auth.ts")
has "a test that never references its module is flagged" "$out" "never references"

# ================= 19. verification escalation =================
section "19. Verification depth escalates by risk, not by default"
ES="$WORK/esc"; mkrepo "$ES"
manifest "$ES/m.json"
printf "import {it,expect} from 'vitest';\nimport {a} from './a';\nit('Scenario one',()=>{expect(a).toBe(1)});\n" > "$ES/src/a.test.ts"
python3 - "$ES" <<'PYE'
import json, sys
r = sys.argv[1]
c = json.load(open(f"{r}/.claude/spec-pipeline.json"))
c["test_json_cmd"] = ("""printf '{"testResults":[{"assertionResults":"""
                      """[{"status":"passed","ancestorTitles":[],"title":"Scenario one"}]}]}' """)
json.dump(c, open(f"{r}/.claude/spec-pipeline.json", "w"))
PYE
out=$(cd "$ES" && CLAUDE_PROJECT_DIR="$ES" python3 .claude/scripts/dod-verify.py m.json 2>&1)
has "no critical requirement stays at level 1" "$out" "level 1"
has "level 1 confidence is reported as low"    "$out" "BEHAVIORAL CONFIDENCE: low"
has "a sound test still meets the DoD"         "$out" "DEFINITION OF DONE: MET"
python3 - "$ES" <<'PYE'
import json, sys
r = sys.argv[1]
m = json.load(open(f"{r}/m.json")); m["must_requirements"][0]["critical"] = True
json.dump(m, open(f"{r}/m.json", "w"))
c = json.load(open(f"{r}/.claude/spec-pipeline.json"))
c["coverage_cmd"] = "echo 'All files | 91.2 | 80 | 90 |'"; c["coverage_threshold"] = 80
json.dump(c, open(f"{r}/.claude/spec-pipeline.json", "w"))
PYE
out=$(cd "$ES" && CLAUDE_PROJECT_DIR="$ES" python3 .claude/scripts/dod-verify.py m.json 2>&1)
has "a critical requirement escalates to level 2" "$out" "level 2"
has "coverage raises confidence to medium"        "$out" "BEHAVIORAL CONFIDENCE: medium"
python3 - "$ES" <<'PYE'
import json, sys
r = sys.argv[1]
c = json.load(open(f"{r}/.claude/spec-pipeline.json")); c["coverage_threshold"] = 95
json.dump(c, open(f"{r}/.claude/spec-pipeline.json", "w"))
PYE
(cd "$ES" && CLAUDE_PROJECT_DIR="$ES" python3 .claude/scripts/dod-verify.py m.json >/dev/null 2>&1)
is "coverage below threshold fails the DoD" "$?" "1"

# ================= 20. typed product claims =================
section "20. Belief cannot pass as knowledge"
PC="$WORK/pc"; mkrepo "$PC"; mkdir -p "$PC/docs/product/features"
cat > "$PC/docs/product/PRD.md" <<'PRDEOF'
# T
## 1. Problem
- **PR1** People quit after a gap.
## 2. Users
- **P1** Lapsed tracker — abandoned three apps.
## 8. Goals
- **G1** Users return after a gap.
  - Metric: week-2 return | baseline: 12% | target: 45% | measured by: cohort query
PRDEOF
pc_write() { python3 - "$PC" "$1" <<'PYW'
import json, sys
repo, mutation = sys.argv[1], sys.argv[2]
m = {
 "product_version":"4.1","product":"T","slug":"t","prd_file":"docs/product/PRD.md",
 "personas":[{"id":"P1","name":"Lapsed tracker","primary":True,"description":"x"}],
 "problems":[{"id":"PR1","statement":"People quit after a gap.","personas":["P1"],"evidence":"assumption"}],
 "goals":[{"id":"G1","statement":"Users return after a gap.","problems":["PR1"],
   "metric":{"name":"week-2 return","baseline":"12%","target":"45%","measured_by":"cohort query"}}],
 "non_goals":["Social","Wearables","Paid tier"],
 "risks":[{"id":"R1","assumption":"mechanic is the cause","severity":"high",
   "invalidated_by":"5 of 8 say otherwise","mitigation":"flagged variant"}],
 "constraints":[{"id":"CN1","statement":"No server-side health data.","kind":"regulatory"}],
 "claims":[{"id":"CL1","statement":"People quit after a two-day gap.","type":"USER_REPORTED",
   "confidence":0.4,"source":"3 conversations","validation_status":"PLAUSIBLE",
   "falsified_by":"5 of 8 name another reason","cheapest_test":"8 interviews","supports":["PR1"]}],
 "opportunities":[{"id":"OPP1","statement":"Motivation collapses when the streak breaks.",
   "problems":["PR1"],"based_on":["CL1"]}],
 "solutions":[
   {"id":"SOL1","opportunity":"OPP1","statement":"Forgiving streaks.","chosen":True,"assumes":["CL1"]},
   {"id":"SOL2","opportunity":"OPP1","statement":"Daily reflection.","rejected_because":"adds obligation"}],
 "decisions":[{"id":"DEC-003","statement":"Social is excluded from the MVP.",
   "rationale":"Does not serve the primary hypothesis.","based_on":["CL1"],"status":"active",
   "scope":"MVP","excludes_tags":["social"],"revisit_when":"retention holds above 45%"}],
}
c = m["claims"][0]
if mutation == "overconfident_assumption":
    c.update(type="ASSUMPTION", confidence=0.9)
elif mutation == "evidence_from_self":
    c.update(type="EVIDENCE", source="my own experience")
elif mutation == "no_falsifier":
    c.update(type="ASSUMPTION", confidence=0.3, falsified_by="")
elif mutation == "contradicted_but_held":
    c.update(validation_status="CONTRADICTED", confidence=0.8)
elif mutation == "one_solution":
    m["solutions"] = [m["solutions"][0]]
elif mutation == "stale_decision":
    c.update(validation_status="CONTRADICTED", confidence=0.1)
json.dump(m, open(f"{repo}/docs/product/product.manifest.json","w"), indent=1)
PYW
}
VP(){ (cd "$PC" && python3 .claude/scripts/validate-product.py docs/product/product.manifest.json 2>&1); }
pc_write clean; VP >/dev/null 2>&1; is "a well-typed product definition passes" "$?" "0"
pc_write overconfident_assumption; out=$(VP)
has "an ASSUMPTION at 0.9 confidence is rejected" "$out" "belief presented as knowledge"
pc_write evidence_from_self; out=$(VP)
has "EVIDENCE sourced to personal experience is rejected" "$out" "USER_REPORTED at best"
pc_write no_falsifier; out=$(VP)
has "an assumption with no falsifier is rejected" "$out" "no falsified_by"
pc_write contradicted_but_held; out=$(VP)
has "a CONTRADICTED claim still held is rejected" "$out" "CONTRADICTED but still held"
pc_write one_solution; out=$(VP)
has "one solution option per opportunity is rejected" "$out" "solution option"

# ================= 21. decision contradiction =================
section "21. Contradictions with recorded decisions are detected"
pc_write clean
echo "# F9" > "$PC/docs/product/features/F9.md"
cat > "$PC/docs/product/scope.manifest.json" <<'SCEOF'
{"scope_version":"4.0","product_slug":"t",
 "features":[{"id":"F9","name":"Friend feed","priority":"P0","phase":"MVP","tags":["social"],
   "problems":["PR1"],"goals":["G1"],"personas":["P1"],"components":[],"depends_on":[],
   "acceptance":["a friend list renders"],"brief":"docs/product/features/F9.md",
   "spec_slug":"friend-feed","spec_status":"pending"}],
 "build_order":["F9"],"phases":{"MVP":["F9"]}}
SCEOF
out=$(cd "$PC" && python3 .claude/scripts/trace.py 2>&1)
has "a feature contradicting an active decision is a break" "$out" "CONTRADICTION"
has "the contradiction names the decision"                  "$out" "DEC-003"
python3 - "$PC" <<'PYD'
import json,sys
p=f"{sys.argv[1]}/docs/product/scope.manifest.json"; d=json.load(open(p))
d["features"][0]["phase"]="v1"; d["phases"]={"MVP":[],"v1":["F9"]}; json.dump(d,open(p,"w"))
PYD
out=$(cd "$PC" && python3 .claude/scripts/trace.py 2>&1)
hasnt "moving it out of the decision's scope clears it" "$out" "CONTRADICTION"
python3 - "$PC" <<'PYD'
import json,sys
p=f"{sys.argv[1]}/docs/product/product.manifest.json"; d=json.load(open(p))
d["claims"][0]["validation_status"]="CONTRADICTED"; d["claims"][0]["confidence"]=0.1
json.dump(d,open(p,"w"))
PYD
out=$(cd "$PC" && python3 .claude/scripts/trace.py 2>&1)
has "a decision resting on a contradicted claim goes stale" "$out" "STALE"

# ================= 22. the BUILD/VALIDATE/PIVOT/KILL gate =================
section "22. The decision gate recommends, and says what it cannot know"
pc_write clean
python3 - "$PC" <<'PYD'
import json,sys
p=f"{sys.argv[1]}/docs/product/scope.manifest.json"; d=json.load(open(p))
d["features"][0].update(phase="MVP", tags=[]); d["phases"]={"MVP":["F9"]}; json.dump(d,open(p,"w"))
PYD
out=$(cd "$PC" && python3 .claude/scripts/product-check.py 2>&1)
has "a posture is recommended"              "$out" "RECOMMENDATION:"
has "the most dangerous unknown is named"   "$out" "Most dangerous unknown"
has "it states what it cannot compute"      "$out" "Not computable here"
hasnt "no fake percentage score is emitted" "$out" "/100"
python3 - "$PC" <<'PYD'
import json,sys
p=f"{sys.argv[1]}/docs/product/product.manifest.json"; d=json.load(open(p))
d["claims"][0].update(type="ASSUMPTION", confidence=0.2, source="", supports=["PR1"], blocks=["G1"])
json.dump(d,open(p,"w"))
PYD
out=$(cd "$PC" && python3 .claude/scripts/product-check.py 2>&1)
has "an ungrounded, load-bearing belief yields VALIDATE" "$out" "RECOMMENDATION: VALIDATE"

# ================= 23. product context slicing =================
section "23. Product intelligence is retrievable in slices"
CTXP(){ (cd "$PC" && CLAUDE_PROJECT_DIR="$PC" python3 .claude/scripts/ctx.py "$@" 2>&1); }
out=$(CTXP uncertainty); has "unknowns are ranked by risk" "$out" "risk"
out=$(CTXP decisions);   has "decisions list what they exclude" "$out" "excludes tags: social"
out=$(CTXP claims CL1);  has "a single claim can be fetched" "$out" "CL1"
hasnt "the claim slice does not dump the whole manifest" "$out" "Friend feed"
out=$(CTXP summary);     has "summary surfaces the riskiest unknown" "$out" "riskiest unknown"

# ================= 24. backward compatibility of the product layer =================
section "24. v4.0 product manifests still validate"
python3 - "$PC" <<'PYD'
import json,sys
p=f"{sys.argv[1]}/docs/product/product.manifest.json"; d=json.load(open(p))
d["product_version"]="4.0"
for k in ("claims","opportunities","solutions","decisions"): d.pop(k, None)
json.dump(d,open(p,"w"))
PYD
(cd "$PC" && python3 .claude/scripts/validate-product.py docs/product/product.manifest.json >/dev/null 2>&1)
is "a v4.0 manifest without claims still passes" "$?" "0"
out=$(cd "$PC" && python3 .claude/scripts/validate-product.py docs/product/product.manifest.json 2>&1)
has "but it is warned about" "$out" "set product_version 4.1"

# ================= 25. red-team regressions: guard hardening =================
section "25. Evasion vectors found by red-teaming stay closed"
RT="$WORK/rt"; mkrepo "$RT"
echo "export const legacy=9;" > "$RT/src/legacy.ts"
git -C "$RT" add -A >/dev/null 2>&1; git -C "$RT" commit -qm legacy >/dev/null 2>&1
manifest "$RT/m.json"
CLAUDE_PROJECT_DIR="$RT" bash "$RT/.claude/scripts/spec-state.sh" init "$RT/m.json" >/dev/null
RSD="$(cd "$RT" && cd "$(git rev-parse --git-common-dir)" && pwd)/spec-pipeline"
rt_run(){ local c="$1" pre
  pre=$(jq -nc --arg c "$c" '{tool_name:"Bash",tool_input:{command:$c}}')
  (cd "$RT" && printf '%s' "$pre" | CLAUDE_PROJECT_DIR="$RT" bash .claude/hooks/bash-guard.sh pre) >/dev/null 2>&1
  ( cd "$RT" && bash -c "$c" ) >/dev/null 2>&1
  (cd "$RT" && printf '%s' "$pre" | CLAUDE_PROJECT_DIR="$RT" bash .claude/hooks/bash-guard.sh post) >/dev/null 2>&1
  jq -r '(.unresolved//[])|length' "$RSD/bash-mutations.json" 2>/dev/null || echo 0; }
rt_settle(){ rt_run "true" >/dev/null; echo '{"unresolved":[]}' > "$RSD/bash-mutations.json"; }

rt_settle; is "a filename containing a newline is recorded once" \
  "$(rt_run "printf 'export const w=1;' > \$'src/we\\nird.ts'")" "1"
rm -f "$RT/src/"we*ird.ts 2>/dev/null
rt_settle; is "a symlink into a source root is recorded" \
  "$(rt_run "printf 'x' > /tmp/rt-outside.ts && ln -sf /tmp/rt-outside.ts src/linked.ts")" "1"
rm -f "$RT/src/linked.ts"
rt_settle; is "a unicode filename is recorded" \
  "$(rt_run "printf 'export const u=1;' > 'src/ünï.ts'")" "1"
rm -f "$RT/src/ünï.ts"
rt_settle; is "source files outside every configured root are flagged" \
  "$(rt_run "mkdir -p server && printf 'export const h=1;' > server/h.ts")" "1"
rm -rf "$RT/server"
rt_settle; is "deleting a tracked implementation file is recorded" \
  "$(rt_run "rm -f src/legacy.ts")" "1"
git -C "$RT" checkout -- src/legacy.ts 2>/dev/null
rt_settle; is "deleting a TEST file is not an implementation mutation" \
  "$(rt_run "rm -f src/a.test.ts")" "0"
git -C "$RT" checkout -- src/a.test.ts 2>/dev/null
rt_settle; is "build output outside source roots is not flagged" \
  "$(rt_run "mkdir -p dist && echo x > dist/o.js")" "0"
rm -rf "$RT/dist"
rt_settle; is "a previous command's mutation is not re-reported" \
  "$(rt_run "grep -r export src")" "0"
rt_settle
rt_run "nohup bash -c 'sleep 0.5; printf \"export const bg=1;\" > src/bg.ts' >/dev/null 2>&1 &" >/dev/null
sleep 1
is "a detached background write is caught on the next command" "$(rt_run "echo next")" "1"
rm -f "$RT/src/bg.ts"

# ================= 26. red-team regressions: test semantics =================
section "26. Weak and misdirected tests are rejected"
TS="$WORK/ts"; mkdir -p "$TS"
echo "export const parse = (s) => s.split(',');" > "$TS/parse.ts"
tsq(){ python3 "$SRC_SCRIPTS/test-quality.py" "$TS/$1" --module-path "$TS/parse.ts" >/dev/null 2>&1; }
printf "import {it,expect} from 'vitest';\nimport {parse} from './parse';\nit('x',()=>{expect(parse('a,b')).toBeDefined()});\n" > "$TS/weak.test.ts"
tsq weak.test.ts; is "an existence-only assertion is rejected" "$?" "1"
printf "import {it,expect} from 'vitest';\nimport {parse} from './parse';\nit('x',()=>{expect(1+1).toBe(2)});\n" > "$TS/unrelated.test.ts"
tsq unrelated.test.ts; is "a test that never calls its module is rejected" "$?" "1"
printf "import {describe,it,expect} from 'vitest';\nimport {parse,join} from './parse';\ndescribe('p',()=>{it('a',()=>{expect(parse('a,b')).toEqual(['a','b'])});it('b',()=>{expect(join(['a'])).toBe('a')})});\n" > "$TS/multi.test.ts"
tsq multi.test.ts; is "a multi-case suite is not a false positive" "$?" "0"
printf "import {it,expect} from 'vitest';\nimport {parse as p} from './parse';\nit('x',()=>{expect(p('a,b').length).toBe(2)});\n" > "$TS/alias.test.ts"
tsq alias.test.ts; is "an aliased import is not a false positive" "$?" "0"
printf "from parse import parse\ndef test_splits():\n    assert parse('a,b') == ['a','b']\n" > "$TS/test_py.py"
python3 "$SRC_SCRIPTS/test-quality.py" "$TS/test_py.py" --module-path "$TS/parse.ts" >/dev/null 2>&1
is "a python test is not a false positive" "$?" "0"
printf "import {it,expect} from 'vitest';\nimport {parse} from './parse';\nit('throws',()=>{expect(()=>parse(null)).toThrow()});\n" > "$TS/throws.test.ts"
tsq throws.test.ts; is "a throw assertion is not a false positive" "$?" "0"

# ================= 27. red-team regressions: product reasoning =================
section "27. Solution-first thinking and implausible metrics are caught"
PQ="$WORK/pq"; mkrepo "$PQ"; mkdir -p "$PQ/docs/product"
printf '# T\n## 1. Problem\n- **PR1** x\n## 2. Users\n- **P1** y — z\n## 8. Goals\n- **G1** g\n' > "$PQ/docs/product/PRD.md"
pq_write(){ python3 - "$PQ" "$1" "$2" <<'PYQ'
import json, sys
repo, problem, target = sys.argv[1], sys.argv[2], sys.argv[3]
json.dump({"product_version":"4.1","product":"T","slug":"t","prd_file":"docs/product/PRD.md",
 "personas":[{"id":"P1","name":"y","primary":True,"description":"z"}],
 "problems":[{"id":"PR1","statement":problem,"personas":["P1"],"evidence":"assumption"}],
 "goals":[{"id":"G1","statement":"g","problems":["PR1"],
   "metric":{"name":"return rate","baseline":"12%","target":target,"measured_by":"cohort query"}}],
 "non_goals":["a","b","c"],
 "risks":[{"id":"R1","assumption":"a","severity":"high","invalidated_by":"x","mitigation":"m"}],
 "claims":[{"id":"CL1","statement":"c","type":"USER_REPORTED","confidence":0.4,"source":"3 interviews, Aug 2026",
   "validation_status":"PLAUSIBLE","falsified_by":"f","supports":["PR1"]}],
 "opportunities":[{"id":"OPP1","statement":"o","problems":["PR1"]}],
 "solutions":[{"id":"SOL1","opportunity":"OPP1","statement":"s1","chosen":True},
              {"id":"SOL2","opportunity":"OPP1","statement":"s2","rejected_because":"r"}]},
 open(f"{repo}/docs/product/product.manifest.json","w"))
PYQ
}
vpq(){ (cd "$PQ" && python3 .claude/scripts/validate-product.py docs/product/product.manifest.json 2>&1); }
pq_write "People quit after a two-day gap." "20%"; out=$(vpq)
hasnt "a real problem plus a sane target passes" "$out" "ERROR"
pq_write "We should use a knowledge graph." "20%"; out=$(vpq)
has "a solution written in the problem field is rejected" "$out" "states a solution, not a problem"
pq_write "Build a dashboard for the team." "20%"; out=$(vpq)
has "an imperative build-X problem is rejected" "$out" "states a solution, not a problem"
pq_write "People quit after a two-day gap." "95%"; out=$(vpq)
has "a target 8x its baseline is rejected" "$out" "movement"
pq_write "People quit after a two-day gap." "40%"; out=$(vpq)
hasnt "a 3x movement is a warning, not an error" "$out" "ERROR   G1 targets"

echo; echo "=================================================="
echo "  $PASS passed, $FAIL failed"
[[ $FAIL -gt 0 ]] && { printf '  - %s\n' "${FAILED[@]}"; exit 1; }
echo "  all green"
