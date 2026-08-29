#!/usr/bin/env bash
# Prints only the named spec sections. build-spec reads slices instead of the
# whole spec, which is what makes v2's destructive "compress the spec over
# itself" step unnecessary -- the readable document survives.
#   spec-slice.sh <spec.md> "## 2. DATA CONTRACTS" "## 4. API CONTRACTS"
set -uo pipefail
spec="${1:?spec file required}"; shift
[[ -f "$spec" ]] || { echo "spec not found: $spec" >&2; exit 1; }
for want in "$@"; do
  awk -v want="$want" '
    index($0, want) == 1 { p = 1; print; next }
    p && /^## / { p = 0 }
    p { print }
  ' "$spec"
  echo
done
