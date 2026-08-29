# Phase 1 — the discovery interrogation

Eight areas. Each must reach a specific person, a number, or a falsifiable claim. Present all eight, then halt.

Throughout: tag every claim **[fact: source]** or **[assumption: what would disprove it]**. This is not decoration — the manifest stores them as separate arrays and the validator checks that assumptions carry an invalidation signal.

## 1. Problem
State it from the user's side, in their words, as something that costs them time, money or standing. Then ask: how often does it happen, to how many people, and what does one occurrence cost? A problem nobody can price is a problem nobody will pay to fix.

## 2. Target user
Not a segment — a person at a moment. "Ops lead at a 20-50 person SaaS, Monday morning, reconciling last week's incidents." Then: how many of them exist, and how would you reach the first ten this month? If the honest answer is "me", say so; it is a legitimate product and it changes every scope decision downstream.

## 3. Jobs to be done
What is the user hiring this to accomplish? Phrase as *when [situation], I want to [motivation], so I can [outcome]*. Distinguish the functional job from the emotional one — people adopt tools that make them feel competent, and abandon ones that make them feel behind.

## 4. Pain and current alternatives
Everything replaces something: a competitor, a spreadsheet, a group chat, or doing nothing. Name it. What does it cost today, and by what margin must this beat it before someone switches? A 10% improvement over a free spreadsheet does not get adopted. "Nothing at all" is the hardest case — it usually means the pain sits below the threshold that makes anyone act.

## 5. Value proposition
One sentence: for [user] who [problem], this is a [category] that [key benefit], unlike [alternative], because [the thing only you can say]. If the last clause is generic, there is no wedge yet.

## 6. Assumptions and constraints
- **Assumptions**: the beliefs this rests on. Rank them, and for the riskiest give the cheapest experiment that would prove it false — days, not months. This is usually the most valuable output of the whole phase.
- **Constraints**: real limits — budget, deadline, team size, regulation, a platform you must live on, data you cannot hold. These bind the architecture layer later, so name them precisely enough to check a design against.

## 7. Goals, metrics and non-goals
Per goal: the outcome, the metric's name, its baseline today, the target with a unit, and how it is measured. Distinguish a signal of value (returned on day 7) from a vanity number (signups). Name the number that would tell you to **stop**.

Non-goals: minimum three, phrased as cut, not deferred.

## 8. MVP boundary and phases
Everything the idea implies, then the cut to what one person could ship in a month. State what the MVP deliberately does not do. If nothing can be cut, this is a platform, not a product, and it needs a wedge before it needs a plan.

---

## Pushing back well

- **Contradiction:** name both halves and ask which gives. "Privacy-first" and "personalised from day one" cannot both be P0 without a mechanism — which is it?
- **Unfalsifiable claim:** ask what observation would change their mind. If none would, it is an identity, not a plan.
- **Borrowed evidence:** "studies show" and "everyone I've talked to" are assumptions until sourced. Mark them.
- **Premature solution:** when the idea arrives as a feature list, work backwards to the problem each one serves. The ones that trace to nothing are the ones to cut.
- **Scope that never shrinks:** if every feature is P0, none is. Force the ranking.

Be direct, not harsh. The user asked for this because agreement is cheap and they want the version that survives contact with reality.
