---
name: docs
description: Bring the living docs in line with what was merged - README, architecture, user-facing changelog, the project's instruction file - or summarise what changed over a period. Use after a merge that changes behaviour, on "mets à jour la doc", "update the docs", "what changed this week".
disable-model-invocation: true
---

# Docs

Docs that lag behind the code are worse than none: they are believed. The fix is not more docs, it is
the few that people and agents actually read, kept true at the moment the code changes.

## What to keep true

- **README:** what the project is, how to install and run it. It changes when either changes.
- **Architecture** (`docs/architecture.md` when the project has one): the modules, what each owns, how
  they talk. It changes when a module or a boundary does, not for every feature.
- **User-facing changelog** (when the project keeps one by hand): what changed for users, in their words.
  Generated changelogs (release-please and the like) are left to their tool.
- **The instruction file agents read** (`CLAUDE.md`, `AGENTS.md`): commands, a map of the code, traps the
  code does not reveal. Short; history and decisions go elsewhere (`docs/`, ADRs).
- **Links:** a new ADR or spec is linked from where a reader would look for it.

## Steps

1. Read the merged change (`git log -p` since the docs were last touched, or the pull request). Done when
   you can say what changed for a user, for a contributor, and for the structure.
2. For each document above, decide whether that change makes it wrong or incomplete. Most changes touch
   one document or none; say so rather than editing for the sake of it.
3. Edit what is wrong, in the same voice as the rest of the document, and commit it (`commit`, type
   `docs`). Done when nothing in those documents contradicts the code.

## A summary of a period

When asked what changed: the merged work of the period from the history, grouped by what it means for
users, then for the team, in plain words. Link the pull requests.
