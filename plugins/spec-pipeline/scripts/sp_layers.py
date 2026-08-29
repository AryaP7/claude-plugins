"""Locate and load the pipeline's layer manifests. One resolution path, shared by
ctx.py, trace.py and the validators, so they cannot disagree about where things live.

Layers:
  PRODUCT      docs/product/product.manifest.json   personas, problems, goals, constraints,
                                                    assumptions, risks, non_goals
  PLANNING     docs/product/scope.manifest.json     features, phases, build_order
  ARCHITECTURE docs/architecture/architecture.manifest.json  components, ADRs
  SPEC         docs/specs/<slug>.manifest.json      per feature (unchanged from v3)
  EXECUTION    <git-common-dir>/spec-pipeline/{active,dod}.json
"""
import json, os, subprocess

LAYER_FILES = {
    "product":      "docs/product/product.manifest.json",
    "scope":        "docs/product/scope.manifest.json",
    "architecture": "docs/architecture/architecture.manifest.json",
}

def find_repo(start=None):
    p = os.path.abspath(start or os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd())
    while p != os.path.dirname(p):
        if os.path.isdir(os.path.join(p, ".git")) or os.path.isfile(os.path.join(p, ".git")) \
           or os.path.isdir(os.path.join(p, ".claude")):
            return p
        p = os.path.dirname(p)
    return os.path.abspath(start or os.getcwd())

def load(layer, repo=None):
    repo = repo or find_repo()
    path = os.path.join(repo, LAYER_FILES[layer])
    if not os.path.isfile(path):
        return None, path
    try:
        return json.load(open(path, encoding="utf-8")), path
    except json.JSONDecodeError as e:
        raise SystemExit(f"FATAL: {LAYER_FILES[layer]} is not valid JSON ({e})")

def state_dir(repo=None):
    repo = repo or find_repo()
    try:
        r = subprocess.run(["git", "-C", repo, "rev-parse", "--git-common-dir"],
                           capture_output=True, text=True)
        if r.returncode != 0:
            return os.path.join(repo, ".spec-pipeline")
        gd = r.stdout.strip()
        if not os.path.isabs(gd):
            gd = os.path.abspath(os.path.join(repo, gd))
        return os.path.join(gd, "spec-pipeline")
    except Exception:
        return os.path.join(repo, ".spec-pipeline")

def load_state(repo=None):
    d = state_dir(repo)
    out = {}
    for name in ("active", "dod"):
        f = os.path.join(d, f"{name}.json")
        if os.path.isfile(f):
            try: out[name] = json.load(open(f, encoding="utf-8"))
            except Exception: out[name] = {"_corrupt": True}
    return out

def spec_manifests(repo=None):
    """All per-feature engineering manifests, keyed by slug."""
    repo = repo or find_repo()
    d = os.path.join(repo, "docs", "specs")
    out = {}
    if not os.path.isdir(d): return out
    for f in sorted(os.listdir(d)):
        if f.endswith(".manifest.json"):
            try: out[f[:-len(".manifest.json")]] = json.load(open(os.path.join(d, f), encoding="utf-8"))
            except Exception: out[f[:-len(".manifest.json")]] = {"_corrupt": True}
    return out

def index(items, key="id"):
    return {i[key]: i for i in (items or []) if isinstance(i, dict) and i.get(key)}
