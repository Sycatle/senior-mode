# Contributing

senior-mode v2 is being rebuilt; the plan is the top section of [docs/backlog.md](docs/backlog.md) and the
decisions are [ADR 0035](docs/adr/0035-v2-rigor-core-and-modules.md) and
[ADR 0036](docs/adr/0036-how-this-repository-delivers-v2.md).

- Report a bug or propose an idea in an issue. Security issues: see [SECURITY.md](SECURITY.md).
- A pull request is one change, made of atomic [Conventional Commits](https://www.conventionalcommits.org/).
- `bin/senior-mode check` must be green: ShellCheck (installed, or through `uvx`) and the tests in `tests/`.
- Behaviour changes come with a test; a bug fix with a regression test.
- A decision that outlives the pull request is an ADR in `docs/adr/`.

Be kind: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
