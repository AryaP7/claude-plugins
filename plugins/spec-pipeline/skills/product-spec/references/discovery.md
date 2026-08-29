# Phase 1 — the six-pillar premise critique

The purpose of this phase is to find the reason this product fails, cheaply, before anything is
written. Be specific enough that the user can disagree with you. A pillar that produces only
categories has failed.

## 1. The user, named
Who exactly? Not "small business owners" — which small business owner, doing what, at what moment
in their day. State how many of them there plausibly are and how you would reach the first ten.
If the honest answer is "me", say so — that is a legitimate product, but it changes every
downstream decision about scope and polish.

## 2. What they do today instead
Every product replaces something: a competitor, a spreadsheet, a WhatsApp group, or nothing at all.
Name it. Say what it costs them today — in money, minutes, or annoyance — and by how much this has
to beat it before anyone switches. A product that is 10% better than a free spreadsheet does not
get adopted. "Nothing at all" is the hardest case, not the easiest: it usually means the pain is
below the threshold that makes anyone act.

## 3. The riskiest assumption
Every idea rests on one belief that, if false, makes the rest pointless. Usually it is one of:
people will change a habit; people will pay; the data needed is actually obtainable; the quality
bar is reachable with available technology. Name the single riskiest one, and state **the cheapest
experiment that would tell you it is false** — days, not months. This is the most valuable output
of this phase.

## 4. Scope pressure
List everything the idea implies. Then cut it to what one person could ship in a month and say what
that MVP deliberately does not do. Be explicit that the cut features are cut, not deferred to a
phase that never arrives. If nothing can be cut, the idea is not a product yet — it is a platform,
and it needs a wedge.

## 5. Success, measured
What number moves if this works, what is it today, and how would you read it? If the metric cannot
be instrumented, the first feature is instrumenting it. Distinguish a **signal of value**
(they came back on day 7) from a **vanity number** (signups). Name the number that would tell you
to stop.

## 6. Build shape and cost
The architectural forks that are expensive to reverse: where state lives, whether it is realtime,
whether it is multi-tenant, whether an LLM is on the critical path, what happens offline, and who
holds the data. For each, give a recommended default, what it costs, and the signal that would make
you switch. Then give a rough monthly running cost at 100 and at 10,000 users — if the per-user
economics only work at a price nobody will pay, that is a finding, not a detail.

---

Present all six, then **HALT** and wait for the user's answers. Do not answer your own questions
unless `--no-interview` was passed.
