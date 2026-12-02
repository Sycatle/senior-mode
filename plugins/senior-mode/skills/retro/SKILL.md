---
name: retro
description: Look back at how the work went over a period - the facts first, then at most three process changes for the user to approve. Use on "rétro", "bilan de la semaine", "what went wrong", "how do we stop repeating this".
disable-model-invocation: true
---

# Retro

A team that does not look back repeats its mistakes at the same cost every time. The retro turns what
happened into one or two changes that stick. It is about the process, never about blame.

## Facts first

Gather the period (a week, unless the user says otherwise), from the record rather than from memory:

- what shipped: merged pull requests and commits; tickets done versus planned (`senior-mode ticket list all`);
- what went back: reverts, fix-ups of the period's own work, reopened tickets, review rounds that found a
  real defect;
- what slowed things down: tickets that grew past their size, checks that failed on the default branch,
  questions that blocked work, things done twice;
- what the harness measured, when it measures (cost, cycle time, interventions): use it, do not
  recompute it.

Done when each fact has a source (a commit, a pull request, a ticket, a log) and the opinions are labelled
as such.

## Then at most three changes

For each recurring problem, find the cause (why did it happen, and why was it not caught) and propose the
smallest change to the process that would have prevented it: a check in `.senior-mode/check`, a line in
the instruction file, a clearer Definition of Ready, a skill that should be used more or less. Say what
it costs and how you will know it worked.

Three at most, ranked. More than that and none get done. The user approves or rejects each; record the
approved ones where they take effect (the check, the instruction file, an ADR for a lasting rule), and
note the date so the next retro can tell whether they worked.
