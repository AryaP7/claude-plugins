---
name: product-check
description: Assess whether a product definition is worth building yet — evidence base, unfalsifiable beliefs, the most dangerous unknown, MVP shape, contradictions — and recommend BUILD, VALIDATE, PIVOT or KILL with the reasoning attached. Use before committing to implementation, or whenever the plan feels shakier than the documents look.
when_to_use: Deciding whether to start building; sanity-checking a PRD before implementation; the scope keeps growing; you suspect the plan rests on assumptions; you want an honest read on whether to build, test, change direction, or stop.
argument-hint: "[--json]"
allowed-tools: Read, Bash(bash ${CLAUDE_PLUGIN_ROOT}/scripts/* *), Bash(python3 ${CLAUDE_PLUGIN_ROOT}/scripts/* *)
---

# Product check — the decision gate

## Computed signals
```!
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/product-check.py 2>&1 | head -45
```

## Contradictions and broken links
```!
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/trace.py 2>&1 | head -20 || true
```

The blocks above are **computed from the recorded definition**, not judged. Your job is the half a script cannot do.

## What to produce

1. **State the recommendation and own it.** BUILD, VALIDATE, PIVOT or KILL, in the first line. If the computed posture is BUILD but your reading of the substance disagrees, say so and explain why — the script sees structure, you see meaning.

2. **Answer the question that actually decides it:** *what is the most dangerous thing we believe and haven't checked?* The riskiest unknown above is ranked by confidence and blast radius. Say whether you agree with that ranking and what the cheapest experiment would be — days, not months.

3. **Judge what the script cannot.** For each, give a verdict and a reason, not a hedge:
   - Is the problem real, or a restatement of the solution?
   - Is the persona a person, or a market segment with a name?
   - Is the metric target reachable from the stated baseline, or aspirational?
   - Does the chosen solution actually address the problem, or an adjacent one?
   - Is the differentiation something a competitor could copy in a week?
   - Does the prioritisation reflect risk, or preference?

4. **Be willing to say don't build this yet.** A VALIDATE recommendation that saves a month is worth more than a PRD that flatters the idea. If the honest answer is KILL, say it plainly and say what would change your mind.

## Reading the postures

| Posture | Means |
|---|---|
| **BUILD** | Problem, evidence, scope and goals hold together. Remaining gaps are fixable while building. |
| **VALIDATE** | The riskiest assumption is load-bearing and untested. Run the experiment before writing code. |
| **PIVOT** | The plan contradicts a decision already made, or the evidence points somewhere other than the current solution. |
| **KILL** | The problem is not real, or not worth solving at this cost. Rare, and worth saying when true. |

No score is produced, deliberately. A number out of 100 would imply a precision that does not exist, and invites optimising the number instead of the product.

## Standing rules

- Do not soften the recommendation to be agreeable. The user asked for a check, not a blessing.
- Every claim you make about the product must trace to a recorded claim id, or be marked as your own inference.
- If the definition is too thin to assess, say that rather than assessing it anyway.
