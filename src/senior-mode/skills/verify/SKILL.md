---
name: verify
description: Prove a change works before saying it does. Use before claiming a task is done or fixed, before committing, pushing or opening a pull request, and when asked "ça passe ?", "c'est bon ?", "does it work?".
invocation: auto
---

# Verify

**No "done" without proof.** The checks ran in this session and their output says they pass.

A claim of success costs nothing to make and a lot to retract: the next person builds on it, merges it,
or ships it. The proof is cheap by comparison, so produce it every time, even for the one-line change
that obviously works. Those are the ones that break the build.

## What counts as proof

- **The project's checks:** `senior-mode check` runs them (the project's own `.senior-mode/check`, or
  what it detects: package scripts, Cargo, Go, `make check`). Exit 0 is the bar.
- **The behaviour itself**, when the checks cannot see it: run the command, call the endpoint, open the
  page, and look at the result. A test suite that passes while the feature is broken proves the tests,
  not the feature.
- **Fresh output.** A run from before your last edit proves the code that no longer exists.

What does not count: "it should work", a type check alone for a behaviour change, a passing run of a
test you did not see fail first, or a subagent's report you did not read the evidence of.

## Steps

1. Run `senior-mode check` after your last edit. Done when it exits 0, or when you have its failure in
   front of you.
2. If it fails, read the failure before touching anything: the first error, not the last line. Fix the
   cause (no fix without a root cause), then run it again. Done when it exits 0.
3. If the change has behaviour the checks do not exercise, exercise it yourself. Done when you have seen
   the result you claim.
4. Say what you ran and what it showed, in a sentence. If something could not be verified (no checks
   found, an environment you cannot reach), say so plainly instead of implying it passed.

## When there is no check

`senior-mode check` fails when it finds nothing to run, on purpose. Do not work around it: tell the user
the project has no way to prove a change, and propose the smallest check that would (a test command, a
build, a lint) as `.senior-mode/check`.
