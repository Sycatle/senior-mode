#!/usr/bin/env bash
# Tests for autonomy.mergeProtected (#642): a protected pull request merges on a green security pass when the owner opts in, in `run` and in
# `serve` (both decide in run_blocker), never for the files that govern the agents. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

export SENIOR_MODE_RUN_CHECK='true'
PROTECTED='auth/**,.claude/**,.githooks/**,.github/workflows/**'
LOCAL='.github.protection = "local" | .github.requiredChecks = true'

# cfg <autonomy json> [<jq filter on the config>]: the config of the repository, on the base branch.
cfg() { PROT=$PROTECTED config "$1"; [ -z "${2:-}" ] || gd_config "$2"; }
# runx: one `run`, whose single ticket (#<n>) is delivered with a pull request #<n>+100 and the files and statuses of the fixtures.
runx() { : >"$GH_LOG"; [ -f "$FIX/open-prs.json" ] || echo "[]" >"$FIX/open-prs.json"; : >"$CLAUDE_LOG"; (cd "$repo" && "$cli" run) >"$work/out" 2>&1; }
# deliver <n> <files, one per line> [<statuses>]: ticket <n> is Ready, its session opens a pull request of those files.
deliver() {
  board "$1"
  session "$1-sonnet" delivered pr
  printf '%s\n' "$2" >"$FIX/files-$((100 + $1))"
  if [ -n "${3:-}" ]; then printf '%s\n' "$3" >"$FIX/status-sha$1"; else green "sha$1"; fi
}
merged_pr() { grep -q "^pr merge $1 " "$GH_LOG"; }

# A: opted in, protection local, auth/session.ts, three statuses success: `run` merges and says why.
cfg '{"merge": true, "mergeProtected": true}' "$LOCAL"
deliver 1 'auth/session.ts'
runx || fail "A: run failed: $(cat "$work/out")"
merged_pr 101 || fail "A: a protected pull request on a green security pass was not merged: $(cat "$work/out")"
grep -q 'Merged: #1 .*merged a protected zone (auth/\*\*) on a green security pass' "$work/out" ||
  fail "A: the report does not name the zone and the security pass: $(cat "$work/out")"

# B: the key absent, then false: `run` does not merge, as before.
cfg '{"merge": true}' "$LOCAL"
deliver 2 'auth/session.ts'
runx || fail "B: run failed: $(cat "$work/out")"
merged_pr 102 && fail "B: merged a protected zone without the key"
grep -q 'Waiting for a human.*#2.*it touches a protected zone (auth/session.ts)' "$work/out" || fail "B: the protected zone is not said: $(cat "$work/out")"
cfg '{"merge": true, "mergeProtected": false}' "$LOCAL"
deliver 3 'auth/session.ts'
runx || fail "B: run failed: $(cat "$work/out")"
merged_pr 103 && fail "B: merged a protected zone with the key false"
grep -q 'Waiting for a human.*#3.*it touches a protected zone (auth/session.ts)' "$work/out" || fail "B: the protected zone is not said (false): $(cat "$work/out")"

# C: opted in, the security status pending, then missing: no merge, even with github.requiredChecks false (ruleset: no status is read otherwise).
cfg '{"merge": true, "mergeProtected": true}' '.github.requiredChecks = false'
deliver 4 'auth/session.ts' $'senior-mode/ci success\nsenior-mode/review success\nsenior-mode/security pending'
runx || fail "C: run failed: $(cat "$work/out")"
merged_pr 104 && fail "C: merged a protected zone with the security pass pending"
grep -q 'Waiting for a human.*#4.*senior-mode/security not green' "$work/out" || fail "C: the pending pass is not said: $(cat "$work/out")"
deliver 5 'auth/session.ts' $'senior-mode/ci success\nsenior-mode/review success'
runx || fail "C: run failed: $(cat "$work/out")"
merged_pr 105 && fail "C: merged a protected zone with no security pass"
grep -q 'Waiting for a human.*#5.*senior-mode/security not green' "$work/out" || fail "C: the missing pass is not said: $(cat "$work/out")"

# D: opted in, a file that governs the agents: no merge, human-only, with the other bounds all green.
cfg '{"merge": true, "mergeProtected": true}' "$LOCAL"
n=6
for f in .claude/senior-mode.json .githooks/pre-push .github/workflows/ci.yml; do
  deliver "$n" "$(printf 'auth/session.ts\n%s' "$f")"
  runx || fail "D: run failed ($f): $(cat "$work/out")"
  merged_pr $((100 + n)) && fail "D: merged a pull request that touches $f"
  grep -q "Waiting for a human.*#$n.*it touches a human-only file ($f)" "$work/out" || fail "D: $f is not said human-only: $(cat "$work/out")"
  n=$((n + 1))
done

# E: serve decides in the same place: it merges the pull request of A's kind, and keeps the other three waiting.
cfg '{"mergeProtected": true}' "$LOCAL"
boardx "70:In review:S:P1 next"
prs_reset
sha70=$(mkbranch feat/70-x f70.txt)
pr 170 feat/70-x "$sha70" clean
green "$sha70"
echo 'auth/session.ts' >"$FIX/files-170"
fresh
once || fail "E: serve failed: $(cat "$work/out")"
grep -q "^pr merge 170 --rebase --match-head-commit $sha70 -R acme/app$" "$GH_LOG" || fail "E: serve did not merge a protected pull request on a green security pass: $(cat "$work/out")"
grep -q 'Merged: #70 .*merged a protected zone (auth/\*\*) on a green security pass' "$work/out" || fail "E: the report does not name the zone: $(cat "$work/out")"
prs_reset
pr 170 feat/70-x "$sha70" clean
green "$sha70"
echo '.githooks/pre-push' >"$FIX/files-170"
once || fail "E: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "E: serve merged a human-only file"
grep -q 'Waiting for a human.*#70.*human-only file (.githooks/pre-push)' "$work/out" || fail "E: serve does not say human-only: $(cat "$work/out")"
echo 'auth/session.ts' >"$FIX/files-170"
st "$sha70" "senior-mode/ci success" "senior-mode/review success" "senior-mode/security pending"
once || fail "E: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "E: serve merged with the security pass pending"
grep -q 'senior-mode/security not green' "$work/out" || fail "E: serve does not say the security pass: $(cat "$work/out")"
green "$sha70"
cfg '{}' "$LOCAL"
once || fail "E: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "E: serve merged a protected zone without the key"
grep -q 'it touches a protected zone (auth/session.ts)' "$work/out" || fail "E: serve does not say the protected zone: $(cat "$work/out")"

# F: a value that is not a boolean fails `config validate`, naming the key; the key has its default and its line in the guide.
printf '%s\n' '{"autonomy": {"mergeProtected": "yes"}}' >"$work/bad.json"
mkdir -p "$work/vrepo/.claude" && git -C "$work/vrepo" init -q -b main && cp "$work/bad.json" "$work/vrepo/.claude/senior-mode.json"
(cd "$work/vrepo" && "$cli" config validate) >"$work/out" 2>&1 && fail "F: a string passes for autonomy.mergeProtected"
grep -q 'autonomy.mergeProtected' "$work/out" || fail "F: the key is not named: $(cat "$work/out")"
[ "$(bash -c '. "$1"; jq -r ".autonomy.mergeProtected" <<<"$DEFAULTS"' _ "$(dirname "$cli")/lib/common.sh")" = false ] || fail "F: the default is not false"
grep -q '^| `autonomy.mergeProtected` | `false` |' "$(dirname "$cli")/../../../docs/guide/configuration.md" || fail "F: the key is not in docs/guide/configuration.md"

[ "$failures" -eq 0 ] && echo "merge protected: all cases pass"
exit "$((failures > 0))"
