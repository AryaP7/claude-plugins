# `docs/product/PRD.md`

Line formats marked **parsed** are read by `validate-product.py` and cross-checked against
the manifest in both directions. A mismatch is an error, not a nuance.

````markdown
# <Product Name>

One paragraph: what it is, who it is for, why it is worth building. No adjective you cannot defend.

## 1. Problem
- **PR1** <the problem, from the user's side>                                   <!-- parsed -->
  - Evidence: <interview / ticket / metric>, or `assumption — unvalidated`
  - Costs: <how often, to how many, what one occurrence costs>

## 2. Users
- **P1** <persona name> — <their situation and what they are trying to get done>  <!-- parsed -->
  - Reachable via: <how you find the first ten>
Mark exactly one persona primary. Three primary personas means none.

## 3. Jobs to be done
When <situation>, I want to <motivation>, so I can <outcome>. Functional and emotional job both.

## 4. Current alternatives
Per problem: what they do today, what it costs, and the margin this must beat to cause a switch.

## 5. Value proposition
For <user> who <problem>, this is a <category> that <benefit>, unlike <alternative>, because <wedge>.

## 6. Assumptions
- **A1** <belief> — invalidated by: <the observation that would disprove it>
  - Riskiest? <yes/no>. Cheapest test: <days, not months>

## 7. Constraints
- **CN1** <a real limit: budget, deadline, team, regulation, platform, data residency>
Constraints bind the architecture layer. State each precisely enough to check a design against.

## 8. Goals and success metrics
- **G1** <the outcome, not the feature>                                          <!-- parsed -->
  - Metric: <name> | baseline: <number, or "unknown — instrument first"> | target: <number+unit> | measured by: <how>
  - Stop signal: <the number that would say abandon this>

## 9. Non-goals
Minimum three. Cut, not deferred, and why.

## 10. MVP boundary
What ships first, and explicitly what the MVP does not do.

## 11. Future phases
What comes after, and the signal that would pull it forward.

## 12. Risks
- **R1** <assumption being made> — invalidated by: <falsifiable observation>
  - Severity: high/medium/low. Mitigation: <what you would do>

## 13. Open questions
Numbered; who can answer, and by when it must be answered.

## 14. Changelog
- <date> — initial PRD
````

## Quality bar

- A vague verb is a defect: "handle appropriately", "seamless", "robust", "better".
- A metric without a baseline cannot be hit or missed. Say `unknown — instrument first` and
  make instrumenting it a feature.
- Never invent evidence. An unvalidated belief is an assumption with an invalidation signal,
  and the validator requires that signal.
