---
name: grill
description: Interview the user until every open product, design or architecture decision is settled, in short rounds with a recommended answer each. Use on "cadrons", "pose-moi tes questions", "grill me", and inside frame.
disable-model-invocation: true
---

# Grill

A decision left open does not stay open: someone makes it silently, usually the agent halfway through the
code, and nobody can review a choice they never saw. The grill surfaces those decisions while they are
cheap.

## What to ask, and what not to

Ask only what the user alone can settle: product intent, priorities, taste, trade-offs they own, risk
they accept. Never ask what the code, the docs, the history or the web can answer: find it, then state it
as a fact in the next round. A question the user cannot answer better than you is a burden, not
diligence.

## Rounds

1. Gather the facts first. Read the code, the docs (`docs/vision.md`, specs, ADRs) and the conversation.
   Done when every remaining unknown is a decision, not a fact.
2. Ask in rounds of three or four questions, through the harness's question tool when it has one. Each
   question stands on its own (the user may only see the dialog), names what it is about, and offers two
   to four real options with their consequence. Put your recommendation first and say why.
3. Act on the answers before the next round: anything that no longer depends on an open question gets
   done. Then ask only what is still open, including what the answers opened. Done when nothing that
   changes the plan is open.
4. Record what was decided where it will be found: the spec, an ADR for a hard-to-reverse choice, or the
   ticket. A decision that lives only in the chat is lost at the next session.

## When nobody can answer

In a session with no human (a headless run), apply your recommended option, mark it "decided by the
agent" where you record it, and keep going. The decisions that need a human (size L, high security,
protected zones, the irreversible) wait for one instead.
