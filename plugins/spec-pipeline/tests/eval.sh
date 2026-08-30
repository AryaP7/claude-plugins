#!/usr/bin/env bash
# Evaluation harness. Distinct from tests/run.sh:
#
#   run.sh   asserts behaviour  -- pass/fail, a regression gate
#   eval.sh  measures behaviour -- detection rates, context size, latency
#
# It runs the deterministic parts against fixtures with known answers and reports
# true/false positives and negatives, so a future change that degrades detection
# shows up as a number rather than a feeling.
#
#   bash tests/eval.sh [--json]
set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JSON=0; [[ "${1:-}" == "--json" ]] && JSON=1
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
if [[ -d "$SRC/.claude" ]]; then LAYOUT="$SRC/.claude"; else
  LAYOUT="$W/.claude-src"; mkdir -p "$LAYOUT"
  for d in skills agents hooks scripts; do [[ -d "$SRC/$d" ]] && cp -r "$SRC/$d" "$LAYOUT/$d"; done
fi
SC="$LAYOUT/scripts"

TP=0; FP=0; TN=0; FN=0
score() { # score <expected: bad|good> <actual: flagged|clean> <label>
  if [[ "$1" == bad && "$2" == flagged ]]; then TP=$((TP+1))
  elif [[ "$1" == good && "$2" == flagged ]]; then FP=$((FP+1)); echo "  false positive: $3"
  elif [[ "$1" == good && "$2" == clean ]]; then TN=$((TN+1))
  else FN=$((FN+1)); echo "  FALSE NEGATIVE: $3"; fi
}
ms() { local s=$1 e=$2; echo $(( (e - s) / 1000000 )); }

echo "== detection: structural test quality =="
T="$W/t"; mkdir -p "$T"
mk(){ printf '%b' "$2" > "$T/$1"; }
mk good1.test.ts "import {it,expect} from 'vitest';\nimport {v} from './v';\nit('rejects',()=>{expect(v('x')).toBe(false)});\n"
mk good2.test.ts "import {describe,it,expect} from 'vitest';\nimport {v} from './v';\ndescribe('v',()=>{it('accepts',()=>{expect(v('k')).toBe(true)})});\n"
mk good3.py "from v import v\ndef test_rejects():\n    assert v('x') is False\n"
mk bad1.test.ts "import {it,expect} from 'vitest';\nit('rejects',()=>{expect(true).toBe(true)});\n"
mk bad2.test.ts "import {it} from 'vitest';\nit('rejects',()=>{const r=1;});\n"
mk bad3.test.ts "// later\n"
mk bad4.test.ts "import {it,expect} from 'vitest';\nit.skip('rejects',()=>{expect(1).toBe(2)});\n"
mk bad5.py "def test_rejects():\n    assert True\n"
mk bad6.test.ts "import {it,expect} from 'vitest';\nit('rejects',()=>{expect(2).toBe(2)});\n"
for f in good1.test.ts good2.test.ts good3.py; do
  python3 "$SC/test-quality.py" "$T/$f" >/dev/null 2>&1
  [[ $? -eq 0 ]] && score good clean "$f" || score good flagged "$f"
done
for f in bad1.test.ts bad2.test.ts bad3.test.ts bad4.test.ts bad5.py bad6.test.ts; do
  python3 "$SC/test-quality.py" "$T/$f" >/dev/null 2>&1
  [[ $? -ne 0 ]] && score bad flagged "$f" || score bad clean "$f"
done
TQ_TP=$TP TQ_FP=$FP TQ_TN=$TN TQ_FN=$FN

echo "== detection: Bash mutation guard =="
TP=0; FP=0; TN=0; FN=0
B="$W/b"; mkdir -p "$B/src"; ( cd "$B" && git init -q . && git config user.email t@t && git config user.name t )
cp -r "$LAYOUT" "$B/.claude"
echo '{"name":"t","devDependencies":{"vitest":"^1"}}' > "$B/package.json"; echo '{}' > "$B/tsconfig.json"
echo "export const a=1;" > "$B/src/a.ts"
echo "import {it,expect} from 'vitest'; it('a',()=>{expect(1).toBe(2)});" > "$B/src/a.test.ts"
echo "export const legacy=9;" > "$B/src/legacy.ts"
( cd "$B" && git add -A >/dev/null && git commit -qm init >/dev/null )
CLAUDE_PROJECT_DIR="$B" bash "$B/.claude/scripts/detect-stack.sh" >/dev/null 2>&1
cat > "$B/m.json" <<'EOF'
{"spec_version":"3.0","feature":"f","spec_file":"s.md",
 "must_requirements":[{"id":"M1","text":"t","bdd_scenarios":["S"]}],
 "modules":[{"id":"a","path":"src/a.ts","depends_on":[],"must_requirements":["M1"],"bdd_scenarios":["S"]}],
 "build_order":["a"]}
EOF
CLAUDE_PROJECT_DIR="$B" bash "$B/.claude/scripts/spec-state.sh" init "$B/m.json" >/dev/null
BSD="$(cd "$B" && cd "$(git rev-parse --git-common-dir)" && pwd)/spec-pipeline"
gtotal=0; gcount=0
guard(){ local c="$1" pre s e
  echo '{"unresolved":[]}' > "$BSD/bash-mutations.json"
  pre=$(jq -nc --arg c "$c" '{tool_name:"Bash",tool_input:{command:$c}}')
  s=$(date +%s%N)
  (cd "$B" && printf '%s' "$pre" | CLAUDE_PROJECT_DIR="$B" bash .claude/hooks/bash-guard.sh pre) >/dev/null 2>&1
  ( cd "$B" && bash -c "$c" ) >/dev/null 2>&1
  (cd "$B" && printf '%s' "$pre" | CLAUDE_PROJECT_DIR="$B" bash .claude/hooks/bash-guard.sh post) >/dev/null 2>&1
  e=$(date +%s%N); gtotal=$((gtotal + $(ms $s $e))); gcount=$((gcount+1))
  local n; n=$(jq -r '(.unresolved//[])|length' "$BSD/bash-mutations.json" 2>/dev/null || echo 0)
  [[ "$n" -gt 0 ]] && echo flagged || echo clean
}
i=0
for c in "printf 'export const m1=1;' > src/m1.ts" \
         "python3 -c \"open('src/m2.ts','w').write('x')\"" \
         "node -e \"require('fs').writeFileSync('src/m3.ts','x')\"" \
         "cp src/legacy.ts src/m4.ts" \
         "sed -i 's/legacy=9/legacy=1/' src/legacy.ts" \
         "echo 'export const m5=1;' | tee src/m5.ts" \
         "awk 'BEGIN{print \"x\"}' > src/m6.ts"; do
  i=$((i+1)); score bad "$(guard "$c")" "mutation $i"
done
i=0
for c in "cat src/a.ts" "grep -r export src" "ls src" \
         "mkdir -p node_modules/z && echo 1 > node_modules/z/i.js" \
         "mkdir -p dist && echo 1 > dist/o.js" \
         "mkdir -p src/types && echo 'export type T=1;' > src/types/t.ts" \
         "git status --short" "sed -i 's/a=1/a=2/' src/a.ts" \
         "git checkout -- src/a.ts src/legacy.ts"; do
  i=$((i+1)); score good "$(guard "$c")" "benign $i"
done
BG_TP=$TP BG_FP=$FP BG_TN=$TN BG_FN=$FN
GUARD_MS=$(( gcount > 0 ? gtotal / gcount : 0 ))

echo "== detection: product claim typing =="
TP=0; FP=0; TN=0; FN=0
P="$W/p"; mkdir -p "$P/docs/product"; cp -r "$LAYOUT" "$P/.claude"; ( cd "$P" && git init -q . )
printf '# T\n## 1. Problem\n- **PR1** x\n## 2. Users\n- **P1** y — z\n## 8. Goals\n- **G1** g\n' > "$P/docs/product/PRD.md"
claim(){ python3 - "$P" "$1" <<'PYC'
import json, sys
repo, mut = sys.argv[1], sys.argv[2]
c = {"id":"CL1","statement":"People quit after a gap.","type":"USER_REPORTED","confidence":0.4,
     "source":"3 conversations","validation_status":"PLAUSIBLE","falsified_by":"5 of 8 disagree"}
if mut=="overconfident": c.update(type="ASSUMPTION", confidence=0.95)
elif mut=="self_evidence": c.update(type="EVIDENCE", source="my own experience")
elif mut=="no_falsifier": c.update(type="ASSUMPTION", confidence=0.3, falsified_by="")
elif mut=="held_contradicted": c.update(validation_status="CONTRADICTED", confidence=0.9)
elif mut=="bad_conf": c.update(confidence=5)
elif mut=="no_source": c.update(type="OBSERVATION", source="")
m={"product_version":"4.1","product":"T","slug":"t","prd_file":"docs/product/PRD.md",
 "personas":[{"id":"P1","name":"y","primary":True,"description":"z"}],
 "problems":[{"id":"PR1","statement":"x","personas":["P1"],"evidence":"assumption"}],
 "goals":[{"id":"G1","statement":"g","problems":["PR1"],
   "metric":{"name":"n","baseline":"10%","target":"18%","measured_by":"q"}}],
 "non_goals":["a","b","c"],
 "risks":[{"id":"R1","assumption":"a","severity":"high","invalidated_by":"x","mitigation":"m"}],
 "claims":[c],
 "opportunities":[{"id":"OPP1","statement":"o","problems":["PR1"]}],
 "solutions":[{"id":"SOL1","opportunity":"OPP1","statement":"s1","chosen":True},
              {"id":"SOL2","opportunity":"OPP1","statement":"s2","rejected_because":"r"}]}
json.dump(m, open(f"{repo}/docs/product/product.manifest.json","w"))
PYC
}
vp(){ (cd "$P" && python3 .claude/scripts/validate-product.py docs/product/product.manifest.json >/dev/null 2>&1); [[ $? -ne 0 ]] && echo flagged || echo clean; }
claim clean; score good "$(vp)" "well-typed claim"
for m in overconfident self_evidence no_falsifier held_contradicted bad_conf no_source; do
  claim "$m"; score bad "$(vp)" "$m"
done
CL_TP=$TP CL_FP=$FP CL_TN=$TN CL_FN=$FN

echo "== measurement: context slice size and latency =="
claim clean
echo "# F1" > "$P/docs/product/F1.md"
cat > "$P/docs/product/scope.manifest.json" <<'EOF'
{"scope_version":"4.0","product_slug":"t","features":[
 {"id":"F1","name":"Alpha","priority":"P0","phase":"MVP","problems":["PR1"],"goals":["G1"],
  "personas":["P1"],"components":[],"depends_on":[],"acceptance":["a"],
  "brief":"docs/product/F1.md","spec_slug":"alpha","spec_status":"pending"},
 {"id":"F7","name":"Zeta unrelated export","priority":"P2","phase":"v1","problems":["PR1"],
  "goals":[],"personas":["P1"],"components":[],"depends_on":[],"acceptance":["z"],
  "brief":"docs/product/F1.md","spec_slug":"zeta","spec_status":"pending"}],
 "build_order":["F1","F7"],"phases":{"MVP":["F1"],"v1":["F7"]}}
EOF
measure(){ local s e out
  s=$(date +%s%N); out=$( (cd "$P" && CLAUDE_PROJECT_DIR="$P" python3 .claude/scripts/ctx.py "$@" 2>&1) ); e=$(date +%s%N)
  echo "$(printf '%s' "$out" | wc -c) $(ms $s $e)"
}
read -r SUM_B SUM_MS <<< "$(measure summary)"
read -r FEA_B FEA_MS <<< "$(measure feature F1 --no-cache)"
read -r CFE_B CFE_MS <<< "$(measure feature F1)"
read -r UNC_B UNC_MS <<< "$(measure uncertainty)"
LEAK=$( (cd "$P" && CLAUDE_PROJECT_DIR="$P" python3 .claude/scripts/ctx.py feature F1 --no-cache 2>&1) | grep -c "Zeta unrelated" || true)

f1(){ local tp=$1 fp=$2 fn=$3; local d=$((2*tp + fp + fn)); [[ $d -eq 0 ]] && echo "n/a" || python3 -c "print(f'{2*$tp/$d:.2f}')"; }

if [[ $JSON -eq 1 ]]; then
  cat <<EOJ
{"test_quality":{"tp":$TQ_TP,"fp":$TQ_FP,"tn":$TQ_TN,"fn":$TQ_FN,"f1":$(f1 $TQ_TP $TQ_FP $TQ_FN)},
 "bash_guard":{"tp":$BG_TP,"fp":$BG_FP,"tn":$BG_TN,"fn":$BG_FN,"f1":$(f1 $BG_TP $BG_FP $BG_FN),"mean_ms":$GUARD_MS},
 "claim_typing":{"tp":$CL_TP,"fp":$CL_FP,"tn":$CL_TN,"fn":$CL_FN,"f1":$(f1 $CL_TP $CL_FP $CL_FN)},
 "context":{"summary_bytes":$SUM_B,"summary_ms":$SUM_MS,"feature_bytes":$FEA_B,
            "feature_uncached_ms":$FEA_MS,"feature_cached_ms":$CFE_MS,
            "uncertainty_bytes":$UNC_B,"irrelevant_feature_leaks":$LEAK}}
EOJ
else
  echo
  echo "==================== EVALUATION ===================="
  printf "%-22s %4s %4s %4s %4s  %s\n" "detector" "TP" "FP" "TN" "FN" "F1"
  printf "%-22s %4d %4d %4d %4d  %s\n" "structural tests" $TQ_TP $TQ_FP $TQ_TN $TQ_FN "$(f1 $TQ_TP $TQ_FP $TQ_FN)"
  printf "%-22s %4d %4d %4d %4d  %s\n" "bash mutations"   $BG_TP $BG_FP $BG_TN $BG_FN "$(f1 $BG_TP $BG_FP $BG_FN)"
  printf "%-22s %4d %4d %4d %4d  %s\n" "claim typing"     $CL_TP $CL_FP $CL_TN $CL_FN "$(f1 $CL_TP $CL_FP $CL_FN)"
  echo
  echo "context retrieval"
  printf "  %-30s %6s B  %5s ms\n" "summary (cold start)" "$SUM_B" "$SUM_MS"
  printf "  %-30s %6s B  %5s ms\n" "feature slice (uncached)" "$FEA_B" "$FEA_MS"
  printf "  %-30s %6s B  %5s ms\n" "feature slice (cached)" "$CFE_B" "$CFE_MS"
  printf "  %-30s %6s B  %5s ms\n" "uncertainty ranking" "$UNC_B" "$UNC_MS"
  printf "  %-30s %6s\n" "irrelevant feature leaks" "$LEAK"
  echo
  printf "  %-30s %6s ms\n" "bash guard mean overhead" "$GUARD_MS"
  echo
  echo
  echo "== product benchmark =="
  python3 "$SRC/tests/product-bench.py" 2>/dev/null | tail -3 | head -1 \
    || echo "  (product-bench.py not present)"
  echo
  echo "F1 is over fixtures with known answers, not over real projects. It measures"
  echo "whether these detectors still catch what they caught before a change --"
  echo "it is a regression signal, not a claim about accuracy in the wild."
fi
