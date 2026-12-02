---
id: 0035
title: v2 - a rigor core and optional modules, autonomy left to the harness
status: accepted
supersedes: 0003, 0007, 0012, 0014, 0017, 0018 (the merge mechanics; the gates stay), 0021, 0023, 0025, 0027, 0031, 0032 (the local merge gate), 0033, 0034; 0002 and 0004 in part
---

## Context

senior-mode grew to 18 skills, 9 agents and about 27,000 lines of shell. About 11,000 of them run the
autonomy (`serve*`, `run`, `prompts`, `watchdog`, `lease`, `ledger`, `sandbox`, `egress`, `broker`,
`decide`, `telegram`, `schedule`, `demo`): workarounds for what a harness lacks. Tomorrow Code (`tmrw`)
makes that mechanics a runtime primitive (its ADR 0008 and 0009). Several skills fire on almost every
request (`triage`, `tdd`, `frame`, `brief`), which makes the plugin slower than editing directly. The
owner judged on 2026-12-02 that senior-mode went too far past the essential.

## Decision (owner, 2026-12-02)

1. **senior-mode is the rigor of a senior engineering team, not a runner.** Framing, tickets, specs,
   ADRs, TDD, commits, verification, review, security, CI and release. The autonomy (daemon, sessions,
   supervision, sandbox, decision inbox, channels, budgets, model routing) leaves now, with no frozen
   period. It lives in `tmrw`.
2. **Framing stays in senior-mode.** `triage`, `frame`, `grill`, `spec`, `adr`, `ready`. Under `tmrw` the
   plugin declares its method through `tomorrow.*` and replaces the runtime's built-in method.
3. **Decision boundary: senior-mode declares, the harness applies.** The plugin states what needs a
   human (size L, high and critical security, protected zones, the irreversible). `tmrw` enforces it
   (inbox, delay, recommendation applied when reversible).
4. **Proof.** The plugin declares `senior-mode check` in `tomorrow.proofs`: exit code 0 is the proof.
5. **Any harness, each one used to the full.** Everything but autonomy works in any harness that reads
   Agent Skills.
   - **One source:** skills as standard `SKILL.md` and rules as `AGENTS.md`. A build step generates one
     package per harness: Claude Code (plugin, hooks, agents, commands), opencode (agents, commands, JS
     plugin), Codex CLI (AGENTS.md, skills, config) and `tmrw` (`tomorrow.*` fields). A capability a
     harness lacks falls back to the common base. These four are the first targets.
   - **Guards:** git hooks (`commit-msg`, `pre-commit`, `pre-push`) call the CLI in every harness and for
     a human. A harness with hooks blocks earlier as well, before the tool runs.
   - **Fresh context** (review, security): the harness's native subagents. Without them, the CLI starts a
     new headless session with the same agent (`claude -p`, `opencode run`, `codex exec`).
6. **Tracker is swappable.** Skills speak of tickets, states and sizes, not of a tool. The default is
   `docs/backlog.md`. GitHub Projects is an optional adapter. Pull requests stay on the forge.
7. **Shape: skills and agents in Markdown, plus a thin CLI.** The CLI keeps only what a model cannot
   guarantee: `check` (lint, tests, secret scan, dependency audit) and `setup`. Target under 2,000
   lines for the core.
8. **One core, five modules, one marketplace.** Each module is a plugin installed on its own:

   | Plugin | Holds |
   |---|---|
   | `senior-mode` | triage, frame, grill, spec, adr, ready, tdd, commit, verify, review, status, docs, retro; tracker adapters; `check` |
   | `senior-security` | secret scan, dependency audit, security agent, protected zones |
   | `senior-devops` | CI, ruleset, release; deploy, rollback and infra framed later |
   | `senior-legacy` | survey, debt, ratchet, characterize |
   | `senior-ui` | shots, journeys, browser agent |
   | `senior-org` | multi-repository products, organization layer |

9. **Explicit triggers, except the guards.** Framing, spec, ADR, triage and review run only on request
   ("cadrons", a command). Only `commit` and `verify` trigger on their own.
10. **Removed:** `brief`, `go`, `next`, `run`, the process profiles, levers, custom roles, model routing
    and the layered config schema.
11. **Built as a new core (v2) in this repository**, porting only what is kept, rewritten as short as
    it can be. v1 stays in git history. Existing projects: their `serve` daemons and crons stop now;
    their GitHub Projects boards are picked up by the v2 Projects adapter.
12. **Skills trust the model.** Written in the manner of Matt Pocock's skills: principles explained
    with their why, steps that end on a checkable completion criterion, detail pushed to sibling files,
    judgment left to the model, no MUST or ALWAYS. A few iron laws in the manner of Superpowers, only
    where rigor is not negotiable: root cause before a fix, proof before "done", no secret committed.
    Answers are free in form; a format is fixed only when a program reads it (the commit message).
    Hooks block only the non-negotiable: a secret in a commit, a direct push to the default branch, the
    commit format. The core gains `debug`, `design` and `to-tickets`. Inspired by, not copied from,
    both projects.
13. **devops and infra** (IaC review, runbooks, rollback, post-deploy check) are framed after the core
    is in daily use.

## Alternatives considered

- **Freeze `serve`, remove it at the `tmrw` switch-over:** no gap in autonomy. Rejected: it keeps the
  weight and the maintenance until then.
- **Cut v1 in place:** keeps working code. Rejected: the remaining 16,000 lines carry the v1 couplings
  (config walker, profiles, serve state).
- **`tmrw`'s journal as source of truth:** one store. Rejected: it ties the plugin to one harness.

## Consequences

- No autonomous delivery between now and `tmrw`'s daemon (its slice 6).
- `tmrw`'s ADR 0008 (name `tomorrow-dev`) and ADR 0009 (GitHub sync only) are amended in its
  `docs/decisions.md`.
- `docs/vision.md` (G3, G6, G9 and the "GitHub only" non-goal) is rewritten with the v2 core.
