# senior-mode

**English** · [Français](README.fr.md)

The rigor of a senior engineering team for AI coding agents: framing, tickets, specs and ADRs, TDD,
commits, verification, review and security. It works in any harness that reads Agent Skills, and uses
each one to the full: Claude Code, opencode and Tomorrow Code. A Codex CLI package is generated too,
but not proven in a real session.

senior-mode does not run your agents: autonomy belongs to the harness.

## Status

v2 is being rebuilt from a small core ([ADR 0035](docs/adr/0035-v2-rigor-core-and-modules.md)); progress
is in [docs/backlog.md](docs/backlog.md). 1.0.0 ships the core and `senior-security`.

Until then, v1 (the autonomous daemon included) stays available at the tag `senior-mode--v0.9.0`:

```
git clone --branch senior-mode--v0.9.0 https://github.com/Sycatle/senior-mode
claude --plugin-dir senior-mode/plugins/senior-mode
```

## License

MIT. See [LICENSE](LICENSE). Changes: [CHANGELOG.md](CHANGELOG.md).
