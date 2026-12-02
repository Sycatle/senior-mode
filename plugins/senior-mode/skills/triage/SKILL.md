---
name: triage
description: Size a request S, M or L by its risk, and say what ceremony that size earns. Use when asked "c'est gros ?", "quelle taille ?", "how big is this?", at the start of frame, and when a ticket turns out bigger than its size.
disable-model-invocation: true
---

# Triage

Size sets the ceremony. Too little on a risky change and it ships a mistake nobody wrote down; too much
on a small one and the team learns to route around the process. Size by risk, not by effort.

## Sizes

Any one criterion is enough for the larger size.

- **S**: one module, small, no new dependency, no changed interface, trivially reversible.
- **M**: a bounded feature or refactor; may add a dependency or change an internal interface.
- **L**: a new subsystem, a data migration or model change, authentication, money, a public interface
  (API, schema, file format, CLI flags), anything irreversible or cross-cutting.

Risk decides, not labels: a read-only health endpoint is public but S. Generated code and lockfiles do not
count. Between two sizes, take the larger and say why.

## What each size earns

- **S**: a branch, a pull request, a test when it changes behaviour. No spec, no ticket ceremony.
- **M**: a ticket with acceptance criteria, a light spec, test-first delivery.
- **L**: framing with real alternatives, an ADR per hard-to-reverse choice, a full spec, split into
  tickets of size M or less. A human accepts the spec and the ADRs before work starts.

## Steps

1. Read enough of the code to see what the change touches. Done when you can name the modules and the
   interfaces involved.
2. State the size and the one criterion that decided it, in a line ("M: adds a dependency"). A smaller size
   than the criteria allow is refused, with the criterion; a larger one is fine.

## A ticket that grows

When the work reveals more (a migration, a new interface, twice the lines), stop before going further:
say what you found, propose a split into tickets of the right size, and update the size on the tracker
(`senior-mode ticket`). Finishing an L inside an M ticket skips the decisions an L needs.
