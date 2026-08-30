#!/usr/bin/env bash
# Detects the repo's stack and writes .claude/spec-pipeline.json.
# Idempotent: an existing config is printed, never overwritten (use --force).
#   --print   print the effective config (creating it if absent)
#   --force   re-detect and overwrite
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=sp-common.sh
source "$DIR/sp-common.sh"

FORCE=0
for a in "$@"; do [[ "$a" == "--force" ]] && FORCE=1; done

ROOT="$(sp_project_dir)"
CFG="$ROOT/.claude/spec-pipeline.json"
cd "$ROOT" || exit 0

if [[ -f "$CFG" && $FORCE -eq 0 ]]; then cat "$CFG"; exit 0; fi

has() { [[ -e "$ROOT/$1" ]]; }
pkg_has() { [[ -f "$ROOT/package.json" ]] && jq -e --arg k "$1" \
  '((.devDependencies // {}) + (.dependencies // {})) | has($k)' "$ROOT/package.json" >/dev/null 2>&1; }

stack=unknown; exts='[]'; typecheck=""; test_file=""; test_all=""; test_json=""; reporter=""; tc_requires=""
src='["src","lib","app"]'; tests='["tests","test","__tests__"]'
exempt='["types","schemas","models","interfaces"]'
patterns='["{dir}/{stem}.test.{ext}","{dir}/{stem}.spec.{ext}","{dir}/__tests__/{stem}.test.{ext}","{dir}/__tests__/{stem}.spec.{ext}","tests/{stem}.test.{ext}","test/{stem}.test.{ext}"]'

if has tsconfig.json || pkg_has typescript; then
  stack=typescript; exts='["ts","tsx","mts","cts"]'
  typecheck='npx --no-install tsc --noEmit --pretty false'; tc_requires='tsconfig.json'
elif has package.json; then
  stack=javascript; exts='["js","jsx","mjs","cjs"]'
  typecheck='node --check {file}'
fi

if [[ "$stack" == "typescript" || "$stack" == "javascript" ]]; then
  if pkg_has vitest; then
    test_file='npx --no-install vitest run --silent {file}'; test_all='npx --no-install vitest run --silent'
    test_json='npx --no-install vitest run --reporter=json --silent'; reporter=vitest
  elif pkg_has jest; then
    test_file='npx --no-install jest --silent {file}'; test_all='npx --no-install jest --silent'
    test_json='npx --no-install jest --json'; reporter=jest
  else
    test_all='npm test --silent'; reporter=none
    echo "spec-pipeline: neither vitest nor jest found. dod-verify cannot read pass/fail from 'npm test'; set test_json_cmd and test_reporter in .claude/spec-pipeline.json before building." >&2
  fi
elif has pyproject.toml || has setup.py || has requirements.txt || has setup.cfg; then
  stack=python; exts='["py"]'
  src='["src","app","lib"]'; tests='["tests","test"]'
  exempt='["types","schemas","models"]'
  patterns='["{dir}/test_{stem}.{ext}","tests/test_{stem}.{ext}","test/test_{stem}.{ext}","{dir}/{stem}_test.{ext}","tests/{stem}_test.{ext}"]'
  command -v mypy >/dev/null 2>&1 && typecheck='mypy --no-error-summary .' || typecheck='python -m compileall -q {file}'
  test_file='python -m pytest -q --no-header {file}'; test_all='python -m pytest -q --no-header'
  test_json='python -m pytest -q --no-header -rA'; reporter=pytest
elif has go.mod; then
  stack=go; exts='["go"]'
  src='["."]'; tests='["."]'; exempt='["types","models"]'
  patterns='["{dir}/{stem}_test.{ext}"]'
  typecheck='go build ./...'; tc_requires='go.mod'; test_file='go test ./$(dirname {file})/...'
  test_all='go test ./...'; test_json='go test -json ./...'; reporter=gotest
elif has Cargo.toml; then
  stack=rust; exts='["rs"]'
  src='["src"]'; tests='["tests"]'; exempt='["types","models"]'
  patterns='["tests/{stem}.{ext}","{dir}/{stem}_test.{ext}"]'
  typecheck='cargo check --quiet'; tc_requires='Cargo.toml'; test_file='cargo test --quiet'
  test_all='cargo test --quiet'; test_json='cargo test -- --format json -Z unstable-options'; reporter=cargo
fi

# Default roots miss common layouts (server/, api/, handlers/, pages/, cmd/), and a
# root that is not listed gets ZERO enforcement with no warning. Infer from what is
# actually on disk and union it with the defaults.
if [[ -n "$exts" && "$exts" != "[]" ]]; then
  inferred=$(python3 - "$ROOT" "$exts" "$src" <<'PYD'
import json, os, sys
root, exts, defaults = sys.argv[1], set(json.loads(sys.argv[2])), json.loads(sys.argv[3])
SKIP = {".git", "node_modules", "dist", "build", "out", "target", "vendor", "coverage",
        "docs", "doc", "examples", "example", "scripts", "tests", "test", "__tests__",
        ".claude", ".venv", "venv", "__pycache__", ".next", ".cache"}
found = set(defaults)
try:
    for entry in sorted(os.listdir(root)):
        full = os.path.join(root, entry)
        if not os.path.isdir(full) or entry.startswith(".") or entry in SKIP:
            continue
        for dirpath, dirnames, files in os.walk(full):
            dirnames[:] = [d for d in dirnames if d not in SKIP]
            if any(f.rsplit(".", 1)[-1] in exts for f in files
                   if "." in f and not any(m in f for m in (".test.", ".spec."))):
                found.add(entry); break
except OSError:
    pass
print(json.dumps(sorted(found)))
PYD
) || inferred="$src"
  [[ -n "$inferred" ]] && src="$inferred"
fi

mkdir -p "$ROOT/.claude"
jq -n \
  --arg version "3.0" --arg stack "$stack" --arg reporter "$reporter" \
  --arg typecheck "$typecheck" --arg tc_requires "$tc_requires" --arg test_file "$test_file" \
  --arg test_all "$test_all" --arg test_json "$test_json" \
  --argjson source_exts "$exts" --argjson source_roots "$src" \
  --argjson test_roots "$tests" --argjson exempt_dirs "$exempt" --argjson patterns "$patterns" '{
    version: $version,
    stack: $stack,
    enabled: true,
    source_roots: $source_roots,
    source_exts: $source_exts,
    test_roots: $test_roots,
    exempt_dirs: $exempt_dirs,
    test_name_patterns: $patterns,
    typecheck_cmd: $typecheck,
    typecheck_requires: $tc_requires,
    test_file_cmd: $test_file,
    test_all_cmd: $test_all,
    test_json_cmd: $test_json,
    test_reporter: $reporter,
    typecheck_timeout: 120,
    test_timeout: 180,
    max_report_lines: 40,
    retry_cap: 3,
    verification_depth: "auto",
    coverage_cmd: "",
    coverage_threshold: 80,
    dread_test_threshold: 30
  }' > "$CFG"

cat "$CFG"
