# senior-mode

**English** · [Français](README.fr.md)

The rigor of a senior engineering team for AI coding agents: framing, tickets, specs and ADRs, TDD,
commits, verification, review, security and delivery plumbing. It works in any harness that reads Agent
Skills, and uses each one to the full: Claude Code, opencode and Tomorrow Code. A Codex CLI package is
generated too, but not proven in a real session.

senior-mode does not run your agents: autonomy belongs to the harness
([ADR 0035](docs/adr/0035-v2-rigor-core-and-modules.md), [vision](docs/vision.md)).

## Install

Claude Code (Tomorrow Code reads the same plugins):

```
claude plugin marketplace add Sycatle/senior-mode
claude plugin install senior-mode@senior-mode
claude plugin install senior-security@senior-mode   # optional modules
claude plugin install senior-devops@senior-mode
claude plugin install senior-legacy@senior-mode
claude plugin install senior-ui@senior-mode
claude plugin install senior-org@senior-mode
```

opencode or Codex CLI, from a clone: `bin/senior-mode install opencode` (or `codex`, `--project` for the
current repository only); it also links `senior-mode` into `~/.local/bin`. Then, in each repository:
`senior-mode setup` installs the git hooks.

## What you get

- **Core** (`senior-mode`): skills to frame (`frame`, `grill`, `spec`, `adr`, `triage`, `ready`,
  `to-tickets`), deliver (`tdd`, `commit`, `verify`, `review`, `debug`, `design`) and follow up (`status`,
  `docs`, `retro`); a fresh-context reviewer; the guards (Conventional Commits, secret scan, no direct push
  to the default branch) in git and in the harness; `senior-mode check` and `senior-mode ticket` over
  `docs/backlog.md` or a GitHub Project.
- **`senior-security`**: a security review from an attacker's view, `senior-mode audit` (dependency
  auditors), `senior-mode protected` (zones that need a human).
- **`senior-devops`**: `senior-mode devops plan|apply [--local]`: a CI that runs `senior-mode check`,
  CODEOWNERS, release-please and a ruleset requiring a pull request.
- **`senior-legacy`**: take over an existing codebase: `senior-mode hotspots`, characterization tests,
  debt as tickets, and `senior-mode ratchet` for metrics that may only get better.
- **`senior-ui`**: check a user interface the way a user meets it: journeys as end-to-end tests,
  `senior-mode shots` at three widths in light and dark, accessibility, and a browser agent.
- **`senior-org`**: a product across several repositories: `.senior-mode/product`, `senior-mode org
  tickets|check` over all of them, cross-repository framing, contracts and release order.

Every skill waits to be called except `commit` and `verify`. `senior-mode help` lists the commands.

## GitHub Free

Everything works on a free account. Two limits, which `senior-mode devops` states when it meets them:

- A **private** repository has no ruleset or branch protection: the git hooks are then the guard against
  a direct push, and `devops apply` installs them.
- Actions on a private repository spends the account's minutes; without Actions, `--local` keeps the
  guard in `senior-mode check` before each merge, and no required status blocks the pull requests.

v1 (the autonomous daemon) stays at the tag `senior-mode--v0.9.0`.

## License

MIT. See [LICENSE](LICENSE). Changes: [CHANGELOG.md](CHANGELOG.md).
