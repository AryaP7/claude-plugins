"""Typed product claims, decisions, and the contradiction check.

Shared by validate-product.py, trace.py, ctx.py and product-check.py so there is
one definition of what a claim is and when two statements conflict.

The point of typing claims is that "college students struggle to maintain habits"
must not silently become a fact. It stays a claim with a type, a confidence, a
source, and — if it is not already known — the observation that would falsify it.
"""
import re

# What kind of statement this is. Ordered weakest-to-strongest epistemically.
CLAIM_TYPES = [
    "UNKNOWN",        # named gap: we know we don't know
    "ASSUMPTION",     # believed without support
    "HYPOTHESIS",     # assumption we intend to test
    "INFERENCE",      # derived from other claims, not observed directly
    "USER_REPORTED",  # someone told us; self-report, not measurement
    "OBSERVATION",    # we watched it happen
    "EVIDENCE",       # measured, with a source
    "FACT",           # externally verifiable, not in dispute
    "DECISION",       # a choice we made (true by construction, not by evidence)
]

# How much support the claim currently has.
VALIDATION_STATES = ["KNOWN", "SUPPORTED", "PLAUSIBLE", "UNVALIDATED", "CONTRADICTED"]

# Types that cannot stand without a falsifier: if it isn't established, we must be
# able to say what would prove it wrong.
NEEDS_FALSIFIER = {"ASSUMPTION", "HYPOTHESIS", "INFERENCE"}

# Types that cannot stand without a source.
NEEDS_SOURCE = {"EVIDENCE", "OBSERVATION", "USER_REPORTED", "FACT"}

# Language that usually signals an assumption dressed as evidence.
WEASEL = re.compile(
    r"\b(everyone|nobody|obviously|clearly|of course|studies show|research shows|"
    r"it'?s well known|people (?:just )?(?:want|need|hate|love)|most (?:people|users)"
    r"(?! (?:who|that) )|all (?:people|users)|always|never)\b", re.I)

CLAIM_ID = re.compile(r"^CL\d+$")
DEC_ID = re.compile(r"^DEC-\d+$")


def claim_problems(c):
    """Deterministic checks on one claim. Returns [(message, severity)]."""
    out = []
    cid = c.get("id", "<no id>")
    if not CLAIM_ID.match(str(cid)):
        out.append((f"claim id '{cid}' must match CL<n>", "error"))
    stmt = str(c.get("statement", "")).strip()
    if not stmt:
        out.append((f"{cid} has no statement", "error"))
    t = str(c.get("type", "")).upper()
    if t not in CLAIM_TYPES:
        out.append((f"{cid} type '{c.get('type')}' must be one of {', '.join(CLAIM_TYPES)}", "error"))
    vs = str(c.get("validation_status", "")).upper()
    if vs and vs not in VALIDATION_STATES:
        out.append((f"{cid} validation_status '{vs}' must be one of {', '.join(VALIDATION_STATES)}", "error"))

    conf = c.get("confidence")
    if conf is None:
        out.append((f"{cid} has no confidence", "error"))
    else:
        try:
            cf = float(conf)
            if not 0 <= cf <= 1:
                out.append((f"{cid} confidence {conf} must be between 0 and 1", "error"))
            elif t in ("ASSUMPTION", "HYPOTHESIS", "UNKNOWN") and cf > 0.7:
                out.append((f"{cid} is an {t} held at confidence {cf} — that is belief presented as "
                            f"knowledge. Lower it, or supply evidence and change the type.", "error"))
            elif t in ("FACT", "EVIDENCE") and cf < 0.5:
                out.append((f"{cid} is typed {t} but held at confidence {cf}; if it is that uncertain "
                            f"it is an INFERENCE or ASSUMPTION", "warning"))
        except (TypeError, ValueError):
            out.append((f"{cid} confidence '{conf}' is not a number", "error"))

    if t in NEEDS_FALSIFIER and not str(c.get("falsified_by", "")).strip():
        out.append((f"{cid} is an {t} with no falsified_by — an untestable belief cannot be "
                    f"validated or removed later", "error"))
    if t in NEEDS_SOURCE and not str(c.get("source", "")).strip():
        out.append((f"{cid} is typed {t} but names no source. If the source is the founder's own "
                    f"experience, the honest type is USER_REPORTED or ASSUMPTION.", "error"))
    src_l = str(c.get("source", "")).strip().lower()
    if t in ("EVIDENCE", "FACT") and (
            src_l in {"me", "myself", "founder"} or
            re.search(r"\b(my|our|personal|own)\b[^.]{0,20}\bexperience\b|\bgut\b|\bi (?:think|feel|reckon)\b", src_l)):
        out.append((f"{cid} is typed EVIDENCE but sourced to personal experience — that is "
                    f"USER_REPORTED at best", "error"))
    if stmt and WEASEL.search(stmt) and t in ("FACT", "EVIDENCE"):
        out.append((f"{cid} states '{stmt[:60]}…' as {t}, but the wording generalises without a "
                    f"measurement behind it", "warning"))
    if vs == "CONTRADICTED" and float(c.get("confidence") or 0) > 0.3:
        out.append((f"{cid} is CONTRADICTED but still held at confidence {c.get('confidence')}", "error"))
    return out


def decision_problems(d, feature_ids=None, claim_ids=None):
    out = []
    did = d.get("id", "<no id>")
    if not DEC_ID.match(str(did)):
        out.append((f"decision id '{did}' must match DEC-<nnn>", "error"))
    if not str(d.get("statement", "")).strip():
        out.append((f"{did} has no statement", "error"))
    if not str(d.get("rationale", "")).strip():
        out.append((f"{did} records no rationale — a decision no one can re-examine is a rule, "
                    f"not a decision", "error"))
    if not str(d.get("revisit_when", "")).strip():
        out.append((f"{did} has no revisit_when condition", "warning"))
    st = str(d.get("status", "active")).lower()
    if st not in {"active", "superseded", "withdrawn"}:
        out.append((f"{did} status '{st}' must be active, superseded or withdrawn", "error"))
    for c in d.get("based_on") or []:
        if claim_ids is not None and c not in claim_ids:
            out.append((f"{did} is based on unknown claim '{c}'", "error"))
    for f in d.get("affects_features") or []:
        if feature_ids is not None and f not in feature_ids:
            out.append((f"{did} affects unknown feature '{f}'", "error"))
    return out


def find_contradictions(decisions, features):
    """Mechanical contradiction detection between active product decisions and scope.

    A decision says what it forbids, in machine-readable terms:
        "excludes_tags": ["social"], "excludes_features": ["F9"],
        "scope": "MVP"          (only applies to that phase; omit for all phases)
    Anything in scope carrying a forbidden tag, or explicitly excluded, is a conflict.
    Prose is never parsed for intent -- if a decision wants to be enforced, it says so.
    """
    out = []
    fmap = {f.get("id"): f for f in (features or []) if f.get("id")}
    for d in decisions or []:
        if str(d.get("status", "active")).lower() != "active":
            continue
        did = d.get("id", "?")
        scope = d.get("scope")
        tags = {str(t).lower() for t in (d.get("excludes_tags") or [])}
        excl = set(d.get("excludes_features") or [])
        for fid, f in fmap.items():
            if scope and str(f.get("phase", "")).lower() != str(scope).lower():
                continue
            if fid in excl:
                out.append((did, fid, f"{fid} is in {f.get('phase', 'scope')} but {did} explicitly "
                                       f"excludes it: \"{d.get('statement', '')}\""))
                continue
            ftags = {str(t).lower() for t in (f.get("tags") or [])}
            hit = ftags & tags
            if hit:
                out.append((did, fid, f"{fid} ({f.get('name', '')}) is tagged {', '.join(sorted(hit))} "
                                      f"and sits in {f.get('phase', 'scope')}, but {did} excludes "
                                      f"{', '.join(sorted(tags))}: \"{d.get('statement', '')}\""))
    return out


def stale_claims(claims, decisions):
    """A decision resting on a claim that has since been contradicted or withdrawn."""
    cmap = {c.get("id"): c for c in (claims or []) if c.get("id")}
    out = []
    for d in decisions or []:
        if str(d.get("status", "active")).lower() != "active":
            continue
        for cid in d.get("based_on") or []:
            c = cmap.get(cid)
            if not c:
                continue
            if str(c.get("validation_status", "")).upper() == "CONTRADICTED":
                out.append((d.get("id"), cid, f"{d.get('id')} rests on {cid}, which is now "
                                              f"CONTRADICTED — the decision needs revisiting"))
    return out


def uncertainty_ranking(claims):
    """Which unknowns are most dangerous: low confidence x how much depends on it.
    Deterministic ordering; the judgement of what to do about it stays with the model."""
    ranked = []
    for c in claims or []:
        t = str(c.get("type", "")).upper()
        # USER_REPORTED belongs here: a self-report is uncertain, and treating it as
        # settled is exactly the failure this ranking exists to surface.
        if t not in ("ASSUMPTION", "HYPOTHESIS", "UNKNOWN", "INFERENCE", "USER_REPORTED"):
            continue
        try:
            conf = float(c.get("confidence", 0.5))
        except (TypeError, ValueError):
            conf = 0.5
        blast = len(c.get("blocks") or []) + len(c.get("supports") or [])
        risk = (1.0 - conf) * (1 + blast)
        ranked.append({"id": c.get("id"), "statement": c.get("statement", ""), "type": t,
                       "confidence": conf, "depends": blast, "risk": round(risk, 2),
                       "falsified_by": c.get("falsified_by", ""),
                       "cheapest_test": c.get("cheapest_test", "")})
    return sorted(ranked, key=lambda x: -x["risk"])


# --- solution-first detection ----------------------------------------------
# The classic product failure: a solution written in the problem field. "We should
# use a knowledge graph" is a decision about implementation, not a statement of what
# hurts. Narrow on purpose -- it fires on imperative solution language, not on a
# problem that happens to mention a technology.
SOLUTION_AS_PROBLEM = re.compile(
    r"^\s*(we (should|need to|must|will)\s+(use|build|adopt|implement|create|add|migrate|switch)"
    r"|use\s+(a|an|the)\s+\w+|build\s+(a|an|the)\s+\w+|implement\s+(a|an|the)?\s*\w+"
    r"|add\s+(a|an|the)\s+\w+|there is no\s+\w+\s+(yet|for)"
    r"|(users?|people|they)\s+(need|want)s?\s+(a|an|the)\s+\w+)", re.I)

def problem_problems(pr):
    """Deterministic checks on a problem statement."""
    out = []
    pid = pr.get("id", "?")
    stmt = str(pr.get("statement", "")).strip()
    if stmt and SOLUTION_AS_PROBLEM.match(stmt):
        out.append((f"{pid} states a solution, not a problem: \"{stmt[:70]}\". A problem says what "
                    f"hurts and for whom; the solution belongs in a SOL option so alternatives can "
                    f"be compared against it.", "error"))
    return out


# --- implausible metric movement -------------------------------------------
PCT = re.compile(r"(\d+(?:\.\d+)?)\s*%")

def metric_plausibility(gid, metric):
    """A target far above its baseline is not wrong, but it is a claim, and one that
    should carry a reason. Ratios only: no opinion about what number is achievable."""
    out = []
    base_s, tgt_s = str(metric.get("baseline", "")), str(metric.get("target", ""))
    if "unknown" in base_s.lower():
        return out
    b, t = PCT.search(base_s), PCT.search(tgt_s)
    if not (b and t):
        return out
    bv, tv = float(b.group(1)), float(t.group(1))
    if bv <= 0:
        return out
    ratio = tv / bv
    if ratio >= 5:
        out.append((f"{gid} targets {tgt_s} from a baseline of {base_s} — a {ratio:.0f}x movement. "
                    f"State what makes that reachable, or set a target you would actually bet on.",
                    "error"))
    elif ratio >= 3:
        out.append((f"{gid} targets a {ratio:.0f}x movement ({base_s} to {tgt_s}); large jumps need "
                    f"a stated mechanism", "warning"))
    return out


# --- evidence specificity ---------------------------------------------------
SPECIFIC = re.compile(r"\d|\b(n\s*=|interview|survey|ticket|log|cohort|analytics|dashboard|"
                      r"experiment|a/b|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|20\d\d)\b", re.I)

def evidence_specificity(c):
    out = []
    if str(c.get("type", "")).upper() != "EVIDENCE":
        return out
    src = str(c.get("source", "")).strip()
    if src and not SPECIFIC.search(src):
        out.append((f"{c.get('id')} is typed EVIDENCE but its source \"{src}\" carries no specifics "
                    f"(a count, a date, a named artifact). Unspecific evidence is not checkable "
                    f"later by anyone, including you.", "warning"))
    return out
