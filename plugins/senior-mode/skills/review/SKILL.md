---
name: review
description: Review a change in a fresh context on two axes - does it do what the spec says, and does it meet the project's standards - then brief the merger. Use on "revue", "relis cette PR", "review this", "explique cette PR", before merging an M or L change.
disable-model-invocation: true
---

# Review

The author of a change is the worst placed to review it: they read what they meant, not what they wrote.
So the review runs in a fresh context that never saw the reasoning, only the diff, the spec and the
standards. A review in the same context as the code is a re-read, and should not be called independent.

## Steps

1. **Pin the change.** The base is what the user names, else the merge-base with the default branch.
   Check that `git diff <base>...HEAD` is not empty. Done when you have the base and the list of commits.
2. **Find the spec**: the ticket named in the commits or the branch name, its spec in `docs/specs/`, the ADRs it
   links. No spec: the spec axis checks the ticket's expected behaviour, or says there was none.
3. **Find the standards**: `CLAUDE.md`, `AGENTS.md`, `CONTRIBUTING.md`, a coding standards file, the
   accepted ADRs whose `paths` the diff touches.
4. **Hand it to the reviewer** in a fresh context: the `reviewer` subagent where the harness has subagents,
   otherwise `senior-mode review <base>`, which runs the same reviewer in a new headless session. Give it
   the base, the spec and the standards you found, not your opinion of the change.
5. **Read the evidence, then brief.** Check each blocking finding against the code before passing it on:
   a reviewer can be confidently wrong. Then tell the merger, in plain words, what the change does, what
   blocks and why, what is worth a look, and your verdict. Done when someone who has not read the diff
   could decide to merge or not.

## What blocks

A defect (wrong behaviour, a broken criterion, a security hole, data loss, a test that cannot fail), a
spec or ADR the change contradicts, or a missing test for behaviour it adds. Style the tools do not
enforce and design smells are worth saying, not worth blocking on, unless the project's standards say
otherwise.
