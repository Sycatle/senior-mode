---
name: status
description: Say where the project stands in plain words - done, in progress, blocked, waiting for someone, next. Use on "état", "où on en est", "point d'avancement", "status", "what's the state", or for a digest to someone non-technical.
disable-model-invocation: true
---

# Status

A status is for someone deciding what to do next, not a dump of the tracker. Lead with what needs them,
then what moved, then what comes. Plain words: a manager or a client should follow it without opening
the repository.

## Gather

1. The tickets: `senior-mode ticket list all`. Done, doing and the head of the todo list.
2. What actually changed: `git log` since the last status or over the period asked (merged pull requests
   with `gh pr list --state merged` when the forge is GitHub). The tracker says what was planned; the
   history says what shipped. When they disagree, say so.
3. What is open: pull requests waiting for review or a decision, failing checks on the default branch
   (`senior-mode check` when in doubt), tickets marked doing with no commit for days.

Done when every item you report is backed by a ticket, a commit or a pull request you looked at.

## Say it

- **Needs you:** decisions, reviews, anything blocked on a person, each with what you recommend.
- **Done** since last time, as outcomes ("users can reset their password"), not ticket titles.
- **In progress**, and anything stuck, with why.
- **Next**, in order.

Keep it short; drop any section that is empty. For a non-technical reader, translate every term a
non-developer would not know, or leave it out.
