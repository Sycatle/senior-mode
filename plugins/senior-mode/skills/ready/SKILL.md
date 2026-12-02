---
name: ready
description: Check a ticket against the Definition of Ready, then mark it ready or say what is missing. Use before a ticket is picked, after framing creates tickets, and on "est-ce prêt ?", "is this ready?".
disable-model-invocation: true
---

# Ready

A ticket is ready when someone who was not in the conversation could deliver it without asking anything.
An agent that picks an unready ticket either stops to ask, or worse, guesses.

## The bar

1. **Behaviour:** the expected behaviour is written down. An S says it in the ticket; an M or L links an
   accepted spec whose acceptance criteria cover this ticket.
2. **Size:** S or M. An L is split; its tickets can be ready, never the L itself.
3. **No open question** it depends on, in the ticket or the spec.
4. **Unblocked:** what it depends on is done.
5. **Test seams:** it says where the tests hook in.
6. **Decisions accepted:** the ADRs it relies on are accepted, not proposed.

## Steps

1. Read the ticket (`senior-mode ticket list`), its spec and its ADRs. Done when each point of the bar is
   checked against what is written, not against what you assume.
2. A missing fact the repository can answer: find it and add it, rather than asking.
3. Everything holds: say so, and leave it at the head of the todo list. Something is missing: say exactly
   what, with a recommended answer for each open question that the user can accept in one word.
