# senior-mode

v2 is being rebuilt: framing and plan in `docs/adr/0035-*.md`, `docs/adr/0036-*.md`, work in `docs/backlog.md`
(top section). v1 lives at the tag `senior-mode--v0.9.0`; ADR 0001-0034 and `docs/specs/` are its history.

## Commands

- Verify everything: `bin/senior-mode check` (runs `.senior-mode/check`: ShellCheck, then `tests/test-*.sh`).
- One test: `tests/test-<name>.sh`.
- No GitHub CI (Actions is locked on the account): a green local `check` is the merge guard.

## Code map

- `bin/senior-mode`: the entry point: usage, `source` lines, command dispatch. Nothing else.
- `bin/lib/<domain>.sh`: definitions only (functions, constants). `common.sh`: `VERSION`, `die`,
  `repo_root`. `check.sh`: `check` (the project's checks: `.senior-mode/check`, else detection).
- `tests/lib.sh`: `sandbox` (a throwaway git repository), `expect`, `contains`.
- `plugins/senior-mode/`: the Claude Code plugin listed by `.claude-plugin/marketplace.json`.

## Pitfalls

- A module cannot rely on `BASH_SOURCE`: use `$SELF` (the entry's real path) and `$LIB`.
- A new module needs a `# shellcheck source=lib/<name>.sh` line and its `.` line in the entry point.
- `.shellcheckrc` resolves `source=` paths from the script's directory.
- `VERSION` in `common.sh` and the plugin's `version` are bumped by release-please: never by hand.
