#!/usr/bin/env bash
# Tests for `senior-mode rules --paths <globs>` (#483, spec 474 §10): the digest of the bar before the first line.
# Offline: a git fixture repository with a configuration and a CLAUDE.md.
# shellcheck disable=SC2016 # backquotes in patterns are Markdown, not shell
set -u
cli=$(cd "$(dirname "$0")/.." && pwd)/senior-mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }
run() { (cd "$repo" && "$cli" "$@") >"$work/out" 2>&1; }
out() { cat "$work/out"; }
# config <json>: the project configuration.
config() { printf '%s\n' "$1" >"$repo/.claude/senior-mode.json"; }
has() { grep -qF -- "$1" "$work/out" || fail "$2: '$1' not in: $(out)"; }
lacks() { ! grep -qF -- "$1" "$work/out" || fail "$2: '$1' in: $(out)"; }

repo=$work/repo
git init -q -b main "$repo"
mkdir -p "$repo/.claude"
config '{"checks": [
  {"name": "lint", "run": "true", "fix": "npm run lint -- --fix", "inputs": ["src/**"]},
  {"name": "migrations", "run": "true", "fix": "regenerate the migration", "inputs": ["db/**"]},
  {"name": "typecheck", "run": "true", "tier": 3},
  {"name": "e2e", "run": "true", "tier": 3, "fix": "npm run e2e -- -u", "inputs": ["src/ui/**", "e2e/**"]}],
  "architecture": {"rules": [
    {"id": "ui-no-db", "forbidImport": {"from": "src/ui/**", "to": "src/db/**"}, "why": "the UI reads through the API"},
    {"id": "db-size", "maxLines": 300, "paths": ["db/**"], "why": "split big migrations"},
    {"id": "no-console", "banned": "console\\.log", "paths": ["src/**"]}]},
  "review": {"sections": ["Design", "Security"]}}'
printf '# app\n\n## Commands\n\n- npm test\n\n## Shared code\n\n- src/lib/http.ts: fetch with timeout and retries\n- src/ui/Button.tsx: the one button\n\n## Pitfalls\n\n- never edit dist/\n' >"$repo/CLAUDE.md"

# The checks whose inputs match the Paths are listed with their tier and fix; one on other inputs is not.
run rules --paths 'src/ui/**' || fail "rules --paths failed: $(out)"
has 'lint (tier 2) fix: npm run lint -- --fix' "the lint check, its tier and fix"
has 'e2e (tier 3) fix: npm run e2e -- -u' "a check with one matching input"
lacks 'migrations' "a check on db/** for Paths src/ui/**"
lacks 'regenerate the migration' "the fix of a check on db/**"
# A check with no inputs reads everything: listed, with its default tier and no fix.
has '- typecheck (tier 3)' "a check without inputs"

# The architecture rules that match, the review sections.
has '`ui-no-db`: the UI reads through the API' "a forbidImport rule on src/ui/**"
has '`no-console`' "a banned rule on src/**, no why"
lacks 'db-size' "a rule on db/**"
has 'review sections: Design, Security' "the review sections"

# The shared-code map of CLAUDE.md is quoted, up to the next heading.
has 'src/lib/http.ts: fetch with timeout and retries' "the shared code map"
has 'src/ui/Button.tsx: the one button' "the second line of the map"
lacks 'never edit dist' "a line of the next section"
lacks 'npm test' "a line of an earlier section"
lacks 'not mapped' "a mapped project"

# Several globs, separated by commas or spaces: the union.
run rules --paths 'db/**,src/lib/**' || fail "two globs failed: $(out)"
has 'migrations (tier 2)' "the first glob"
has 'lint (tier 2)' "the second glob"
lacks 'e2e' "a check on neither glob"
has '`db-size`' "the rule of the first glob"
run rules --paths 'db/**' 'e2e/**' || fail "two arguments failed: $(out)"
has 'migrations (tier 2)' "the first argument"
has 'e2e (tier 3)' "the second argument"

# Without Paths, no check is excluded.
run rules --paths '' || fail "empty Paths failed: $(out)"
has 'migrations' "a check with no Paths"
has 'lint' "a check with no Paths"

# Without a `## Shared code` section the digest says so.
printf '# app\n\n## Commands\n\n- npm test\n' >"$repo/CLAUDE.md"
run rules --paths 'src/**' || fail "no section failed: $(out)"
has 'shared code: not mapped' "a CLAUDE.md without the section"
rm "$repo/CLAUDE.md"
run rules --paths 'src/**' || fail "no CLAUDE.md failed: $(out)"
has 'shared code: not mapped' "no CLAUDE.md"
printf '# app\n\n## Shared code\n\n## Pitfalls\n\n- x\n' >"$repo/CLAUDE.md"
run rules --paths 'src/**' || fail "empty section failed: $(out)"
has 'shared code: not mapped' "an empty section"

# A digest over 40 lines is cut at 40 and says how many lines it left out.
checks=$(jq -nc '[range(0; 60) | {name: "check\(.)", run: "true", inputs: ["src/**"]}]')
config "{\"checks\": $checks}"
printf '# app\n\n## Shared code\n\n- a.ts: a\n' >"$repo/CLAUDE.md"
run rules --paths 'src/**' || fail "a long digest failed: $(out)"
[ "$(wc -l <"$work/out")" -eq 40 ] || fail "the long digest has $(wc -l <"$work/out") lines, not 40"
# 1 header + 1 "checks:" + 60 checks + 1 "shared code:" + 1 line = 64; 39 kept, 25 left out.
has '25 more lines left out' "the number of lines left out"
lacks 'check59' "a line past the cut"
# A digest of exactly 40 lines is not cut.
config "{\"checks\": $(jq -nc '[range(0; 36) | {name: "check\(.)", run: "true"}]')}"
run rules --paths 'src/**' || fail "a 40-line digest failed: $(out)"
[ "$(wc -l <"$work/out")" -eq 40 ] || fail "the 40-line digest has $(wc -l <"$work/out") lines"
lacks 'left out' "a digest that fits"
has 'check35' "its last line"

# Usage: --paths is required.
run rules && fail "rules without --paths succeeded"
has 'usage' "rules without --paths"
run rules --paths && fail "--paths without a value succeeded"

[ "$failures" -eq 0 ] && echo "digest: all cases pass"
exit "$((failures > 0))"
