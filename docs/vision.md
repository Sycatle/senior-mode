# Vision

Status: accepted (owner, 2026-12-02), from ADR 0035 and ADR 0036. It replaces the v1 vision, which
described an autonomous delivery daemon.

senior-mode is the rigor of a senior engineering team, packaged for AI coding agents: how a change is
framed, sized, specified, tested, committed, reviewed, secured and released. It does not run agents;
the harness does.

## Goals

- G1: Turn an idea into accepted decisions and ready tickets through a short interview, with a recommended
  answer to every question (`frame`, `grill`, `spec`, `adr`, `to-tickets`, `ready`).
- G2: Deliver each ticket test-first, in small Conventional Commits, verified before anyone says "done",
  reviewed in a fresh context (`tdd`, `commit`, `verify`, `review`, `debug`, `design`).
- G3: Hold three iron laws without exception: no fix without a root cause, no "done" without proof, no
  secret committed. Block mechanically only what cannot be negotiated: a secret, the commit format, a
  direct push to the default branch.
- G4: Work in any harness that reads Agent Skills, and use each one to the full: Claude Code, opencode
  and Tomorrow Code, from one source (a Codex CLI package is generated, unproven).
- G5: Trust the model: skills explain why and leave the judgment; answers are free in form.
- G6: Stay small: a core and optional modules (`senior-security` first; devops, legacy, UI and
  organizations later), each installed only when a project needs it.

## Non-goals

- Running agents: no daemon, scheduler, supervision, sandbox, budget, decision inbox or model routing.
  That is the harness's job (Tomorrow Code's ADR 0008 and 0009); senior-mode declares what needs a human
  and what proves a change, the harness enforces it.
- A tracker of its own: tickets live in `docs/backlog.md` by default or in a GitHub Project, never in a
  database of senior-mode.
- Process levers, profiles and custom roles: a project adds checks in `.senior-mode/check` and rules in
  its own instruction file.
- Lowering a guard: no flag lifts the secret scan, the commit format or the default-branch rule; a human
  can still `git push --no-verify`, an agent cannot.

## Constraints

- The core names no client, stack or regulation.
- A repository that does nothing keeps working: every guard starts with `senior-mode setup`, and every
  skill waits to be called, except `commit` and `verify`.
