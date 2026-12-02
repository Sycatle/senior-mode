---
name: frame
description: Take an idea from a sentence to accepted decisions and ready tickets - size it, settle the open questions, write the spec and ADRs, slice it. Use on "cadrons", "frame this", "je veux", "on devrait", or a feature request of size M or more.
disable-model-invocation: true
---

# Frame

Framing is cheap thinking that saves expensive rework. The point is not documents: it is that every
decision with consequences is made on purpose, by the right person, and written where the next session
finds it.

## Steps

1. **Size it** with `triage`. An S needs no framing: say so and deliver it. Done when the size and its
   reason are stated.
2. **Settle the decisions** with `grill`: facts first, then rounds of questions with recommendations,
   acting on each answer before the next round. Check the idea against `docs/vision.md` when it exists;
   a conflict is a question, not a silent choice. Done when nothing open would change the plan.
3. **Write the what** with `spec` (light for M, full for L), and an ADR with `adr` for each
   hard-to-reverse choice. Use the `design` skill when the shape of the modules or interfaces is itself
   the question.
4. **Get acceptance.** Show the problem, the acceptance criteria and each ADR's decision in a few lines.
   An L needs an explicit yes from a human; an M can go on the recommendation when nobody is there.
   Done when the spec and ADRs are accepted, or the user said what to change.
5. **Slice it** with `to-tickets`, then check each slice with `ready`.
6. **Record it**: commit the spec and ADRs on a branch and open a pull request (`commit`), so the decisions
   are reviewed like code.

## End

A few lines: what was decided, the files written, the tickets in delivery order, and what waits for the
user. Then offer to start the first ticket.
