#!/usr/bin/env bash
# Tests for the heavy status as a gate (#718, spec 474 section 4): `senior-mode/heavy` is required for the merge in run_blocker when the head has one,
# and a failure sends the pull request back to a fix session with the lines of the heavy comment, in `run` and in `serve`. Offline, with the stubs
# of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

export SENIOR_MODE_RUN_CHECK='true'
PROTECTED='auth/**'
G3=$'senior-mode/ci success\nsenior-mode/review success\nsenior-mode/security success'

cfg() { PROT=$PROTECTED config "$1"; [ -z "${2:-}" ] || gd_config "$2"; }
runx() { : >"$GH_LOG"; [ -f "$FIX/open-prs.json" ] || echo "[]" >"$FIX/open-prs.json"; : >"$CLAUDE_LOG"; (cd "$repo" && "$cli" run) >"$work/out" 2>&1; }
# deliver <n> <heavy state, or empty for none> [<files>]: ticket <n> is Ready, its session opens a pull request, the three statuses are success.
deliver() {
  board "$1"
  session "$1-sonnet" delivered pr
  printf '%s\n' "${3:-src/app.ts}" >"$FIX/files-$((100 + $1))"
  printf '%s\n' "$G3" ${2:+"senior-mode/heavy $2"} >"$FIX/status-sha$1"
}
merged_pr() { grep -q "^pr merge $1 " "$GH_LOG"; }
# heavy_comment <pr> <sha>: the comment the heavy run leaves on a pull request that failed, and its lines.
heavy_comment() {
  jq -nc --arg b "<!-- senior-mode:heavy -->
Tier 3 checks failed on \`${2:0:7}\`: slow

\`\`\`
FAIL  src/a.test.ts
      src/a.ts:12 expected 2, got 3
\`\`\`
Log: \`/tmp/heavy/$2.log\`" '[{body: "an older comment"}, {body: $b}]' >"$FIX/comments-$1.json"
}

# A (criterion 1): senior-mode/heavy pending or failed, every other status green: `run` names it and nothing merges.
cfg '{"merge": true}'
deliver 1 pending
runx || fail "A: run failed: $(cat "$work/out")"
merged_pr 101 && fail "A: merged with the heavy status pending"
grep -q 'Waiting for a human.*#1.*senior-mode/heavy not green' "$work/out" || fail "A: the pending heavy status is not said: $(cat "$work/out")"
deliver 2 failure
runx || fail "A: run failed: $(cat "$work/out")"
merged_pr 102 && fail "A: merged with the heavy status failed"
grep -q 'Waiting for a human.*#2.*senior-mode/heavy not green' "$work/out" || fail "A: the failed heavy status is not said: $(cat "$work/out")"
# The same with github.protection local, and with a protected zone opted in (the same bounds, read in run_protected_blocker).
cfg '{"merge": true}' '.github.protection = "local" | .github.requiredChecks = true'
deliver 3 pending
runx || fail "A: run failed: $(cat "$work/out")"
merged_pr 103 && fail "A: merged with the heavy status pending (protection local)"
grep -q 'Waiting for a human.*#3.*senior-mode/heavy not green' "$work/out" || fail "A: not said under protection local: $(cat "$work/out")"
cfg '{"merge": true, "mergeProtected": true}' '.github.protection = "local" | .github.requiredChecks = true'
deliver 4 failure 'auth/session.ts'
runx || fail "A: run failed: $(cat "$work/out")"
merged_pr 104 && fail "A: merged a protected zone with the heavy status failed"
grep -q 'Waiting for a human.*#4.*senior-mode/heavy not green' "$work/out" || fail "A: not said for a protected zone: $(cat "$work/out")"
# An error state is not green either.
cfg '{"merge": true}'
deliver 5 error
runx || fail "A: run failed: $(cat "$work/out")"
merged_pr 105 && fail "A: merged with the heavy status in error"

# B (criterion 2): senior-mode/heavy success, every other status green: it merges and the heavy status is not named.
deliver 6 success
runx || fail "B: run failed: $(cat "$work/out")"
merged_pr 106 || fail "B: not merged with the heavy status success: $(cat "$work/out")"
grep -q 'heavy' "$work/out" && fail "B: the heavy status is named: $(cat "$work/out")"

# C (criterion 4): no heavy status on the head: none is required.
deliver 7 ""
runx || fail "C: run failed: $(cat "$work/out")"
merged_pr 107 || fail "C: not merged with no heavy status: $(cat "$work/out")"
grep -q 'heavy' "$work/out" && fail "C: a heavy status is waited for: $(cat "$work/out")"
# The security status is still named when it is the one missing, and alone.
board 8
session 8-sonnet delivered pr
printf '%s\n' $'senior-mode/ci success\nsenior-mode/review success\nsenior-mode/heavy success' >"$FIX/status-sha8"
runx || fail "C: run failed: $(cat "$work/out")"
grep -q 'Waiting for a human.*#8.*senior-mode/security not green' "$work/out" || fail "C: the missing security status is not named alone: $(cat "$work/out")"
grep -q 'security not green' "$work/out" && grep -q 'heavy not green' "$work/out" && fail "C: heavy named while it is green"

# D (criterion 3): `serve` drives a pull request whose heavy run failed: the ticket session resumes with the lines of the heavy comment, nothing merges.
config '{}'
boardx "70:In review:S:P1 next"
prs_reset
sha70=$(mkbranch feat/70-x f70.txt)
pr 170 feat/70-x "$sha70" clean
st "$sha70" $'senior-mode/ci success' 'senior-mode/review success' 'senior-mode/security success' 'senior-mode/heavy failure'
heavy_comment 170 "$sha70"
session 70-sonnet-ticket delivered pr
fresh
once || fail "D: serve failed: $(cat "$work/out")"
grep -q '^app-70 sonnet run=1 role=ticket$' "$CLAUDE_LOG" || fail "D: the ticket session did not resume: $(cat "$CLAUDE_LOG") $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "D: merged with the heavy status failed"
grep -q 'round 1 of 2' "$state/70.prompt" || fail "D: the prompt does not say the round: $(cat "$state/70.prompt")"
grep -q 'src/a.ts:12 expected 2, got 3' "$state/70.prompt" || fail "D: the lines of the heavy comment are not in the prompt: $(cat "$state/70.prompt")"
grep -q 'senior-mode publish' "$state/70.prompt" || fail "D: the prompt does not publish the new head, which starts its heavy run: $(cat "$state/70.prompt")"
grep -q 'heavy checks (tier 3) failed on pull request #170' "$work/out" || fail "D: the fix session is not said: $(cat "$work/out")"
[ "$(cat "$state/rounds-70")" = 1 ] || fail "D: the round is not counted against the fix rounds"
# The new head, with its heavy run pending, waits: no merge and no second round; success merges it.
newsha=$(mkbranch feat/70-x f70b.txt)
pr 170 feat/70-x "$newsha" clean
st "$newsha" $'senior-mode/ci success' 'senior-mode/review success' 'senior-mode/security success' 'senior-mode/heavy pending'
once || fail "D: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "D: a session started with the new heavy run pending: $(cat "$CLAUDE_LOG")"
grep -q '^pr merge' "$GH_LOG" && fail "D: merged with the new heavy run pending"
grep -q 'senior-mode/heavy not green' "$work/out" || fail "D: the pending heavy run is not said: $(cat "$work/out")"
st "$newsha" $'senior-mode/ci success' 'senior-mode/review success' 'senior-mode/security success' 'senior-mode/heavy success'
once || fail "D: serve failed: $(cat "$work/out")"
grep -q "^pr merge 170 --rebase --match-head-commit $newsha -R acme/app$" "$GH_LOG" || fail "D: not merged on the new heavy success: $(cat "$work/out")"

# E: the heavy fix rounds are the review's: the third failure is a person's; a candidate with a heavy failure is closed.
config '{}'
gd_config '.bestOf.n = 1'
boardx "71:In review:S:P1 next"
prs_reset
sha71=$(mkbranch feat/71-x f71.txt)
pr 171 feat/71-x "$sha71" clean
st "$sha71" $'senior-mode/ci success' 'senior-mode/review success' 'senior-mode/security success' 'senior-mode/heavy failure'
heavy_comment 171 "$sha71"
session 71-sonnet-ticket delivered pr
fresh
once || fail "E: serve failed: $(cat "$work/out")"
grep -q 'round 1 of 2' "$state/71.prompt" || fail "E: round 1 missing"
once || fail "E: serve failed: $(cat "$work/out")"
grep -q 'round 2 of 2' "$state/71.prompt" || fail "E: round 2 missing"
once || fail "E: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "E: a third round started: $(cat "$CLAUDE_LOG")"
grep -q 'issues/171/labels' "$GH_LOG" || fail "E: no needs-human after 2 rounds: $(cat "$GH_LOG")"
grep -q 'Waiting for a human.*pull request #171.*heavy checks still fail after 2 fix rounds' "$work/out" || fail "E: not reported: $(cat "$work/out")"

# F: a review that requests changes goes first; a heavy failure does not hide a review still to come (no review status: the reviewer runs on a head without a heavy failure).
config '{}'
boardx "72:In review:S:P1 next"
prs_reset
sha72=$(mkbranch feat/72-x f72.txt)
pr 172 feat/72-x "$sha72" clean
st "$sha72" 'senior-mode/ci success' 'senior-mode/review failure' 'senior-mode/heavy failure'
heavy_comment 172 "$sha72"
session 72-sonnet-ticket delivered pr
fresh
once || fail "F: serve failed: $(cat "$work/out")"
grep -q 'gh pr view 172 --comments' "$state/72.prompt" || fail "F: the review's fix prompt is not the one used: $(cat "$state/72.prompt")"
st "$sha72" 'senior-mode/ci success' 'senior-mode/review pending' 'senior-mode/heavy failure'
fresh
once || fail "F: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "F: a heavy fix started while the review is pending: $(cat "$CLAUDE_LOG")"

[ "$failures" -eq 0 ] && echo "serve heavy: all cases pass"
exit "$((failures > 0))"
