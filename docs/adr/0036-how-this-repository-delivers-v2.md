---
id: 0036
title: How this repository delivers v2 - backlog file, one pull request per batch, proof before release
status: accepted
supersedes: 0002, 0011, 0016, 0033
---

## Context

ADR 0035 reduces senior-mode to a rigor core and modules, built anew. The v1 way of working (a GitHub
Project of 567 items, 97 open issues, a daemon delivering this repository, a dogfood session per batch)
served the autonomy that leaves. The owner framed the v2 delivery on 2026-12-02.

## Decision (owner, 2026-12-02)

1. **Tracker:** `docs/backlog.md` is the only tracker of this repository. Issues are for external
   reports only (the repository is public). The 97 open issues are closed as not planned, citing ADR
   0035. Project 3 is closed (archived, readable); Projects 5 and 6 are deleted.
2. **Hygiene:** every branch and worktree but `main` is deleted. v1 stays reachable through the tag
   `senior-mode--v0.9.0`.
3. **Delivery:** one branch and one pull request per backlog batch, merged when `senior-mode check` is
   green, with no independent review. The backlog line is ticked in the same pull request.
4. **v1 code leaves in the first batch**, which lays the v2 skeleton. No two codebases at once.
5. **Stack:** Bash and jq for the CLI and the build; ShellCheck as lint.
6. **Generated packages are committed** (`plugins/` for the Claude marketplace, `dist/opencode`,
   `dist/codex`); `check` fails on drift from the source. `senior-mode install <harness>` links them.
7. **Proof:** each pull request runs `check` locally (CLI tests, package drift, ShellCheck). Before each release,
   one real session per harness (`claude -p`, `opencode run`, `tmrw -p` when available) on
   `senior-mode-sandbox`, recorded in the release pull request. Codex CLI is not installed on the owner's
   machines (decision of 2026-12-02): its package is generated and covered by the build tests, and stated
   as unproven. The sandbox is reset for v2: v1
   config removed, a `docs/backlog.md` of three toy tickets.
8. **No GitHub CI** (decision of 2026-12-02: Actions is locked on the account). `senior-mode check`, run
   locally, is the merge guard. release-please keeps its config and runs locally
   (`npx release-please release-pr` then `github-release`) when a release is cut.
9. **Versions:** v2 ships as 1.0.0 (core and `senior-security`). `senior-devops`, `senior-legacy`,
   `senior-ui` and `senior-org` follow in 1.x, one module per release.

## Consequences

- Until the core lands, a project that wants v1 pins `senior-mode--v0.9.0`.
- The closed issues stay searchable; a v1 idea worth keeping comes back as a backlog line.
