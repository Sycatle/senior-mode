---
name: to-tickets
description: Break a spec, a plan or the conversation into tracer-bullet tickets, each a thin end-to-end slice with its blocking edges, published to the tracker. Use after a spec is accepted, and on "découpe en tickets", "break this into tickets".
disable-model-invocation: true
---

# To tickets

A ticket is a promise someone else can keep. Vertical slices keep it: each one cuts through every layer
it needs (data, logic, interface, tests), so it can be shown working on its own and reviewed in one
sitting. Horizontal slices ("all the models first") deliver nothing until the last one lands, and hide
integration problems until then.

## Steps

1. Read the spec, its ADRs and the code it touches. Look for a prefactor that makes the rest easy: "make
   the change easy, then make the easy change". Done when you know the order the code wants.
2. Draft the slices:
   - each is S or M, fits one fresh session, and can be demonstrated or verified on its own;
   - each names the acceptance criteria it delivers and its test seams;
   - each lists the slices that block it, and only those that truly gate it;
   - a wide mechanical change (a rename across the codebase) is the exception: one ticket, done first.
3. Show the list (title, size, what it delivers, blocked by) and ask whether the granularity and the edges
   are right. Iterate until the user agrees. Done when every acceptance criterion of the spec belongs to a
   slice.
4. Publish in delivery order, blockers first: `senior-mode ticket add <S|M> "<title>"` for each, then
   write the body (criteria, seams, blocked by, the spec's path) where the tracker keeps it: indented
   under the line in `docs/backlog.md`, the issue body on a GitHub Project.
