---
name: adr
description: Record a hard-to-reverse decision as an ADR in docs/adr, one decision each, never rewritten once accepted. Use when a choice between real alternatives has lasting consequences, when a previous decision changes, and on "note cette décision", "on change d'avis sur", "write an ADR".
disable-model-invocation: true
---

# ADR

Code shows what was built, never what was rejected or why. An ADR keeps the reason, so the next person
neither undoes a decision by accident nor re-litigates it from scratch.

## When

A choice that is costly to reverse: a framework, a datastore, a public interface, a data model, an
authentication scheme, a hosting or CI model, a convention every file follows. Every L has at least one.
A reversible, local choice (a helper's name, a library swapped in an hour) needs none: the commit message
is enough.

## Write it

1. Number it from the default branch, not the working tree: `docs/adr/NNNN-<slug>.md`, the highest number
   there plus one, checked again before pushing (parallel branches collide). Start from `template.md`.
2. One decision per ADR. At least two real alternatives with their trade-offs, "do nothing" included when
   it is credible. Consequences include the bad ones: an ADR with only upsides was not thought through.
3. The Decision section reads well to someone who is not a developer.
4. Link both ways: the spec lists the ADR, the ADR names its spec.

Done when someone who missed the discussion could explain the choice and its cost from the file alone.

## Status

`proposed` until a human accepts it; the work that depends on it waits. An accepted ADR is never edited
beyond its status: to change the decision, write a new ADR that supersedes it and set `superseded-by` on
the old one.
