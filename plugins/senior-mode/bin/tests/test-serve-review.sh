#!/usr/bin/env bash
# Tests for `senior-mode serve`: the review of the pull requests. The reviewer role, the fix rounds, best-of-N, the test-author and the red
# tests, the usage limit on the reviewers, the reviewer model, the second review. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
groups=2
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

if want 1; then
# S: In review with CI success and no review status: a reviewer session on Opus, role reviewer, in a worktree of
# the head that is gone afterwards. Nothing starts without CI success, with a review status, or with needs-human.
config '{}'
sha=$(mkbranch feat/61-x f61.txt)
boardx "61:In review:S:P1 next"
prs_reset
pr 161 feat/61-x "$sha" clean
st "$sha" "senior-mode/ci success"
session 61-opus-reviewer "reviewed: success" "" "" review:success
fresh
once || fail "S: serve failed: $(cat "$work/out")"
grep -q '^app-review-61 opus run=1 role=reviewer$' "$CLAUDE_LOG" || fail "S: no reviewer session: $(cat "$CLAUDE_LOG")"
[ "$(status_of "$sha" senior-mode/review)" = success ] || fail "S: the reviewer's status is missing"
jq -se 'any(.[]; .ticket == 61 and .role == "reviewer" and .model == "claude-opus" and .output == 2)' "$repo/.git/senior-mode/usage.jsonl" >/dev/null ||
  fail "S: the reviewer's tokens are not in the ledger: $(cat "$repo/.git/senior-mode/usage.jsonl" 2>&1)"
[ -z "$(find "$XDG_DATA_HOME/senior-mode/worktrees" -name review-61 2>/dev/null)" ] || fail "S: the review worktree is left"
grep -q 'reviewed: senior-mode/review is success' "$work/out" || fail "S: the review is not said: $(cat "$work/out")"
st "$sha" "senior-mode/ci pending"
once || fail "S: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "S: reviewed without CI success: $(cat "$CLAUDE_LOG")"
st "$sha" "senior-mode/ci success" "senior-mode/review pending"
once || fail "S: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "S: reviewed again with a review status: $(cat "$CLAUDE_LOG")"
st "$sha" "senior-mode/ci success"
pr 161 feat/61-x "$sha" clean needs-human
once || fail "S: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "S: reviewed a needs-human pull request: $(cat "$CLAUDE_LOG")"
pr 161 feat/61-x "$sha" clean
boardx "61:In review:S:P1 next:needs-human"
once || fail "S: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "S: reviewed a needs-human ticket: $(cat "$CLAUDE_LOG")"
boardx "61:In review:S:P1 next"
session 61-opus-reviewer "" "" ""
once || fail "S: serve failed: $(cat "$work/out")"
grep -q 'issues/161/labels' "$GH_LOG" || fail "S: a reviewer that sets no status leaves the pull request unlabelled: $(cat "$GH_LOG")"
grep -q 'issues/61/labels' "$GH_LOG" || fail "S: its ticket is not labelled either"

# T: changes requested: the ticket session resumes on the same branch with the findings, twice; then needs-human.
boardx "62:In review:S:P1 next"
prs_reset
sha=$(mkbranch feat/62-x f62.txt)
pr 162 feat/62-x "$sha" clean
st "$sha" "senior-mode/ci success" "senior-mode/review failure"
session 62-sonnet-ticket delivered pr
jq '.bestOf.n = 1' "$repo/.claude/senior-mode.json" >"$work/cfg.json" && mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: bestOf" && git -C "$repo" push -q origin main
fresh
once || fail "T: serve failed: $(cat "$work/out")"
grep -q '^app-62 sonnet run=1 role=ticket$' "$CLAUDE_LOG" || fail "T: the ticket session did not resume: $(cat "$CLAUDE_LOG")"
grep -q 'round 1 of 2' "$state/62.prompt" || fail "T: the prompt does not say the round: $(cat "$state/62.prompt")"
grep -q 'gh pr view 162 --comments' "$state/62.prompt" || fail "T: the findings are not pointed to"
[ "$(cat "$state/rounds-62")" = 1 ] || fail "T: round not counted"
once || fail "T: serve failed: $(cat "$work/out")"
grep -q 'round 2 of 2' "$state/62.prompt" || fail "T: second round missing"
once || fail "T: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "T: a third round started: $(cat "$CLAUDE_LOG")"
grep -q 'issues/162/labels' "$GH_LOG" || fail "T: no needs-human after 2 rounds: $(cat "$GH_LOG")"
grep -q 'issues/62/labels' "$GH_LOG" || fail "T: no needs-human after 2 rounds: $(cat "$GH_LOG")"
grep -q 'Waiting for a human.*pull request #162.*2 fix rounds' "$work/out" || fail "T: not reported: $(cat "$work/out")"

# BO: best-of-N (#367, spec 325 section 8.3). A ticket whose pull request still has changes requested after 2 fix rounds has
# failed once: serve starts the next candidate on a branch -b2 in its own worktree (-b3 for a third, bestOf.n at most), the first
# whose review passes merges and the pull requests it beat are closed with a comment naming it; a candidate whose review fails is
# closed, and when all failed the ticket is needs-human. A ticket that never failed runs once (A), bestOf.n 1 is off (T).
config '{}'
boardx "70:In review:S:P1 next"
prs_reset
sha70=$(mkbranch feat/70-x f70.txt)
pr 170 feat/70-x "$sha70" clean
st "$sha70" "senior-mode/ci success" "senior-mode/review failure"
session 70-sonnet-ticket delivered pr
fresh
mkdir -p "$state"
echo 2 >"$state/rounds-70"
once || fail "BO: serve failed: $(cat "$work/out")"
grep -q '^app-70-b2 sonnet run=1 role=ticket$' "$CLAUDE_LOG" || fail "BO: no candidate session in its own worktree: $(cat "$CLAUDE_LOG") $(git -C "$repo" worktree list)"
git -C "$repo" branch --list 'feat/70-*-b2' | grep -q . || fail "BO: no branch -b2: $(git -C "$repo" branch)"
{ grep -q 'candidate 2 of 2' "$state/70.prompt" && grep -q 'pull request #170' "$state/70.prompt"; } || fail "BO: the candidate is not told about the first attempt: $(head -5 "$state/70.prompt")"
[ "$(cat "$state/bestof-70")" = 2 ] || fail "BO: the candidate is not counted: $(cat "$state/bestof-70" 2>&1)"
grep -q 'issues/170/labels\|issues/70/labels' "$GH_LOG" && fail "BO: needs-human before the candidates failed: $(cat "$GH_LOG")"
# The candidate delivered pull request 171; it is green and its review passed: it merges and the first attempt is closed.
sha71=$(mkbranch feat/70-ticket-70-b2 f70b.txt)
pr 171 feat/70-ticket-70-b2 "$sha71" clean
green "$sha71"
once || fail "BO: serve failed: $(cat "$work/out")"
grep -q "^pr merge 171 --rebase --match-head-commit $sha71 " "$GH_LOG" || fail "BO: the candidate that passed its review did not merge: $(grep '^pr ' "$GH_LOG")"
[ -e "$FIX/closed-170" ] || fail "BO: the first attempt was not closed: $(cat "$GH_LOG")"
grep -q 'issues/170/comments.*pull request #171 of #70' "$GH_LOG" || fail "BO: the comment does not name the winner: $(grep 'issues/170' "$GH_LOG")"
[ ! -e "$state/bestof-70" ] && [ ! -e "$state/rounds-70" ] || fail "BO: the best-of state is left: $(ls "$state")"
grep -q 'issues/170/labels' "$GH_LOG" && fail "BO: the loser was made needs-human"
# Every candidate fails its review: the candidate is closed, then the ticket needs a person.
prs_reset
pr 170 feat/70-x "$sha70" clean
st "$sha70" "senior-mode/ci success" "senior-mode/review failure"
pr 171 feat/70-ticket-70-b2 "$sha71" clean
st "$sha71" "senior-mode/ci success" "senior-mode/review failure"
fresh
mkdir -p "$state"
echo 2 >"$state/rounds-70"
echo 2 >"$state/bestof-70"
once || fail "BO: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "BO: a session started with every candidate out: $(cat "$CLAUDE_LOG")"
[ -e "$FIX/closed-171" ] || fail "BO: the candidate that failed its review was not closed: $(cat "$GH_LOG")"
grep -q 'issues/170/labels' "$GH_LOG" && fail "BO: needs-human while a candidate was still open"
prs_reset
pr 170 feat/70-x "$sha70" clean
st "$sha70" "senior-mode/ci success" "senior-mode/review failure"
once || fail "BO: serve failed: $(cat "$work/out")"
{ grep -q 'issues/170/labels' "$GH_LOG" && grep -q 'issues/70/labels' "$GH_LOG"; } || fail "BO: no needs-human once every candidate failed: $(cat "$GH_LOG")"
# bestOf.n 3: a third candidate starts once the second has delivered, and no fourth.
prs_reset
pr 170 feat/70-x "$sha70" clean
st "$sha70" "senior-mode/ci success" "senior-mode/review failure"
jq '.bestOf.n = 3' "$repo/.claude/senior-mode.json" >"$work/cfg.json" && mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: bestOf" && git -C "$repo" push -q origin main
session 70-sonnet-ticket delivered pr
fresh
mkdir -p "$state"
echo 2 >"$state/rounds-70"
once || fail "BO: serve failed: $(cat "$work/out")"
grep -q '^app-70-b2 ' "$CLAUDE_LOG" || fail "BO: n=3: no second candidate: $(cat "$CLAUDE_LOG")"
pr 171 feat/70-ticket-70-b2 "$sha71" clean
st "$sha71" "senior-mode/ci pending"
once || fail "BO: serve failed: $(cat "$work/out")"
grep -q '^app-70-b3 ' "$CLAUDE_LOG" || fail "BO: n=3: no third candidate: $(cat "$CLAUDE_LOG")"
[ "$(cat "$state/bestof-70")" = 3 ] || fail "BO: n=3: not counted: $(cat "$state/bestof-70" 2>&1)"
sha72=$(mkbranch feat/70-ticket-70-b3 f70c.txt)
pr 172 feat/70-ticket-70-b3 "$sha72" clean
st "$sha72" "senior-mode/ci pending"
once || fail "BO: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "BO: n=3: a fourth candidate started: $(cat "$CLAUDE_LOG")"
grep -q 'issues/170/labels' "$GH_LOG" && fail "BO: n=3: needs-human while candidates are open"
rm -f "$FIX/claude-70-"* "$FIX"/calls-70-* "$FIX"/prompt-70-*
config '{}'

# U: an M ticket: the test-author session first, then red-tests record, then the ticket session on the same branch.
boardx "63:Ready:M:P1 next" "64:Ready:M:P1 next"
prs_reset
session 63-sonnet-test-author delivered "" "" commit
session 63-sonnet-ticket delivered pr
session 64-sonnet-test-author "failed: criterion 2 cannot be tested"
config '{"parallel": 2}'
fresh
once || fail "U: serve failed: $(cat "$work/out")"
first=$(grep -n '^app-63 sonnet run=1 role=test-author$' "$CLAUDE_LOG" | cut -d: -f1)
second=$(grep -n '^app-63 sonnet run=1 role=ticket$' "$CLAUDE_LOG" | cut -d: -f1)
{ [ -n "$first" ] && [ -n "$second" ] && [ "$first" -lt "$second" ]; } || fail "U: test-author then ticket expected: $(cat "$CLAUDE_LOG")"
grep -qx 'tests-63.txt' "$repo/.git/senior-mode/runs/63/red-tests" || fail "U: the red tests are not recorded: $(cat "$repo/.git/senior-mode/runs/63/red-tests" 2>&1)"
grep -q 'written and committed already' "$state/63.prompt" || fail "U: the ticket prompt does not tell about the red tests"
grep -q 'red-tests verify' "$state/63.prompt" && fail "U: the prompt asks to verify tests the test-author recorded (#563)"
grep -q '^app-64 sonnet run=1 role=ticket$' "$CLAUDE_LOG" && fail "U: a ticket session after a failed test-author"
# #826: an M ticket outside the protected zones is on the light path: its session is not asked for a plan (test-run PL covers the zone and L).
grep -q 'Plan first' "$state/63.prompt" && fail "U: the prompt of a light M ticket has a plan step: $(cat "$state/63.prompt")"
grep -q 'plan-rejected:' "$state/63.prompt" && fail "U: the prompt of a light M ticket has a plan-rejected outcome"
outcome_of 64 failed M
grep -c 'item-edit.*--single-select-option-id o0' "$GH_LOG" | grep -qx 1 || fail "U: #64 is not back in Backlog: $(grep item-edit "$GH_LOG")"
boardx "63:Ready:M:P1 next"
rm -f "$FIX/pulls-63"
fresh
once || fail "U: serve failed: $(cat "$work/out")"
grep -q '^app-63 sonnet run=1 role=test-author$' "$CLAUDE_LOG" && fail "U: the red tests are recorded, no test-author again: $(cat "$CLAUDE_LOG")"
grep -q '^app-63 sonnet run=1 role=ticket$' "$CLAUDE_LOG" || fail "U: no ticket session"
config '{}'

fi
if want 2; then
# UP: an M ticket outside the protected zones needs no plan (#826, the zone case is in test-run PL), nor does an S ticket.
config '{"parallel": 2, "escalate": false}'
boardx "66:Ready:M:P1 next" "67:Ready:S:P1 next"
prs_reset
session 66-sonnet-test-author delivered "" "" commit
session 66-sonnet-ticket delivered pr
echo none >"$FIX/plan-66"
session 67-sonnet delivered pr
echo none >"$FIX/plan-67"
fresh
once || fail "UP: serve failed: $(cat "$work/out")"
outcome_of 66 delivered UP
outcome_of 67 delivered UP
grep -q 'Plan first' "$state/67.prompt" && fail "UP: an S ticket has a plan step"
# #346: the ticket session writes a checkpoint at each commit and fills in the draft pull request.
for want in 'senior-mode checkpoint --done' 'senior-mode:checkpoint -->' 'gh pr ready'; do
  grep -qF -- "$want" "$state/67.prompt" || fail "UP: the ticket prompt misses '$want'"
done
# #632: the ticket session starts with the preflight.
grep -qF 'senior-mode preflight 67' "$state/67.prompt" || fail "UP: the ticket prompt does not start with the preflight"
grep -qF 'senior-mode untested' "$state/67.prompt" || fail "UP: the ticket prompt does not ask for characterization tests"
rm -f "$FIX"/plan-6*
config '{}'

# UW: the implementer of an M ticket reports a red test as wrong (#589): the test-author is called back once, with the
# finding, on the same branch, then the implementer again; a second report is needs-human, as before.
boardx "880:Ready:M:P1 next" "881:Ready:M:P1 next"
prs_reset
session 880-sonnet-test-author delivered "" "" commit
session 880-sonnet-test-author.2 delivered "" "" commit
session 880-sonnet-ticket.1 "wrong-test: tests-880.txt anchors on # so it never fails for the right reason"
session 880-sonnet-ticket.2 delivered pr
session 881-sonnet-test-author delivered "" "" commit
session 881-sonnet-ticket.1 "wrong-test: the first finding"
session 881-sonnet-ticket.2 "wrong-test: the second finding"
config '{"parallel": 2}'
fresh
rm -f "$FIX"/prompt-*
once || fail "UW: serve failed: $(cat "$work/out")"
seq880=$(grep '^app-880 ' "$CLAUDE_LOG" | sed -E 's/.*role=//' | paste -sd' ')
[ "$seq880" = "test-author ticket test-author ticket" ] || fail "UW: #880 sessions: $seq880"
grep -q 'tests-880.txt anchors on #' "$FIX/prompt-880-test-author-2" || fail "UW: the finding is not in the test-author prompt: $(cat "$FIX/prompt-880-test-author-2" 2>&1)"
grep -q 'wrong-test' "$FIX/prompt-880-ticket-1" || fail "UW: the ticket prompt does not offer the wrong-test outcome"
grep -qx 'tests-880.txt' "$repo/.git/senior-mode/runs/880/red-tests" || fail "UW: the first red tests are not recorded"
grep -qx 'tests-880-2.txt' "$repo/.git/senior-mode/runs/880/red-tests" || fail "UW: the revised tests are not recorded: $(cat "$repo/.git/senior-mode/runs/880/red-tests")"
grep -q 'written and committed already' "$state/880.prompt" || fail "UW: the second ticket session has no ticket prompt: $(cat "$state/880.prompt")"
outcome_of 880 delivered UW
seq881=$(grep '^app-881 ' "$CLAUDE_LOG" | sed -E 's/.*role=//' | paste -sd' ')
[ "$seq881" = "test-author ticket test-author ticket" ] || fail "UW: #881 sessions: $seq881"
outcome_of 881 failed UW
grep -q 'issues/881/labels.*needs-human' "$GH_LOG" || fail "UW: no needs-human after a second wrong test: $(grep 881 "$GH_LOG")"
grep -q 'issues/880/labels.*needs-human' "$GH_LOG" && fail "UW: needs-human on #880, which was delivered"
grep -c 'item-edit.*--single-select-option-id o0' "$GH_LOG" | grep -qx 1 || fail "UW: #881 is not back in Backlog: $(grep item-edit "$GH_LOG")"
config '{}'

# V: the usage limit holds the reviewers too, without a failure; the pull request is reviewed after the reset. A
# merge needs no session: an approved pull request merges during the hold.
boardx "65:In review:S:P1 next" "75:In review:S:P1 next"
prs_reset
sha=$(mkbranch feat/65-x f65.txt)
sha75=$(mkbranch feat/75-x f75.txt)
pr 165 feat/65-x "$sha" clean
pr 175 feat/75-x "$sha75" clean
st "$sha" "senior-mode/ci success"
green "$sha75"
printf 'Claude AI usage limit reached|1800005000' >"$FIX/limit-msg"
session 65-opus-reviewer "" "" limit
fresh
once || fail "V: serve failed: $(cat "$work/out")"
[ "$(cat "$state/limit-until" 2>/dev/null)" = 1800005060 ] || fail "V: reset time not kept: $(cat "$state/limit-until" 2>&1)"
grep 'issues/65/' "$GH_LOG" | grep -vq worker && fail "V: a usage limit labelled the ticket: $(grep issues/65/ "$GH_LOG")"
grep -q 'item-edit' "$GH_LOG" && ! grep -q -- '--single-select-option-id o4' "$GH_LOG" && fail "V: a status was changed for a reviewer that hit the limit"
[ -z "$(status_of "$sha" senior-mode/review)" ] || fail "V: a review status was set"
session 65-opus-reviewer "reviewed: success" "" "" review:success
pr 175 feat/75-x "$sha75" clean
SENIOR_MODE_NOW=1800004000 once || fail "V: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "V: a reviewer started before the reset: $(cat "$CLAUDE_LOG")"
grep -q 'usage limit' "$work/out" || fail "V: the hold is not said"
grep -q "^pr merge 175 --rebase --match-head-commit $sha75 -R acme/app" "$GH_LOG" || fail "V: no merge during the hold: $(grep '^pr ' "$GH_LOG")"
SENIOR_MODE_NOW=1800005061 once || fail "V: serve failed: $(cat "$work/out")"
grep -q '^app-review-65 opus run=1 role=reviewer$' "$CLAUDE_LOG" || fail "V: not reviewed after the reset: $(cat "$CLAUDE_LOG")"

# AC: the reviewer runs on another model than the implementer (#304). Sonnet implemented: Opus reviews. A ticket that
# ended on Opus (escalated) is reviewed on review.otherModel. review.crossModel false keeps Opus. The model is
# written in the description of senior-mode/review.
config '{}'
sha=$(mkbranch feat/95-x f95.txt)
boardx "95:In review:S:P1 next"
prs_reset
pr 195 feat/95-x "$sha" clean
st "$sha" "senior-mode/ci success"
session 95-opus-reviewer "reviewed: success" "" "" review:success
fresh
once || fail "AC: serve failed: $(cat "$work/out")"
grep -q '^app-review-95 opus run=1 role=reviewer$' "$CLAUDE_LOG" || fail "AC: not reviewed on Opus after Sonnet: $(cat "$CLAUDE_LOG")"
grep -q 'reviewed on opus' "$state/95.prompt" || fail "AC: the prompt does not say the model: $(cat "$state/95.prompt")"
grep -q 'statuses/.* -f state=success -f context=senior-mode/review -f description=reviewed on opus' "$GH_LOG" ||
  fail "AC: the model is not recorded in the status description: $(grep statuses "$GH_LOG")"
st "$sha" "senior-mode/ci success"
session 95-sonnet-reviewer "reviewed: success" "" "" review:success
fresh
mkdir -p "$state"
echo '{"ticket": 95, "outcome": "delivered", "escalated": true, "model": "opus"}' >"$state/95.json"
once || fail "AC: serve failed: $(cat "$work/out")"
grep -q '^app-review-95 sonnet run=1 role=reviewer$' "$CLAUDE_LOG" || fail "AC: an Opus ticket is reviewed on Opus: $(cat "$CLAUDE_LOG")"
grep -q 'description=reviewed on sonnet' "$GH_LOG" || fail "AC: the Sonnet review is not recorded: $(grep statuses "$GH_LOG")"
config '{}'
jq '.review = {crossModel: false}' "$repo/.claude/senior-mode.json" >"$work/c" && mv "$work/c" "$repo/.claude/senior-mode.json"
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -am "chore: cross model off"
git -C "$repo" push -q origin main
st "$sha" "senior-mode/ci success"
fresh
mkdir -p "$state"
echo '{"ticket": 95, "outcome": "delivered", "escalated": true, "model": "opus"}' >"$state/95.json"
once || fail "AC: serve failed: $(cat "$work/out")"
grep -q '^app-review-95 opus run=1 role=reviewer$' "$CLAUDE_LOG" || fail "AC: crossModel false does not keep Opus: $(cat "$CLAUDE_LOG")"

# AD: a feature or bug pull request needs a red-tests record (#306). Without one the ticket session resumes once to
# prove its tests, then the pull request is needs-human; with a record (red-tests or red-verified) it merges; a chore, or
# a ticket with no type, needs none.
config '{}'
sha96=$(mkbranch feat/96-x f96.txt)
sha97=$(mkbranch feat/97-x f97.txt)
sha98=$(mkbranch feat/98-x f98.txt)
boardx "96:In review:S:P1 next:type:feature" "97:In review:S:P1 next:type:chore" "98:In review:S:P1 next:type:bug"
prs_reset
for n in 96 97 98; do size_item "$n" S; done
PRBODY="Closes #96" pr 196 feat/96-x "$sha96" clean
PRBODY="Closes #97" pr 197 feat/97-x "$sha97" clean
PRBODY="Closes #98" pr 198 feat/98-x "$sha98" clean
for x in "$sha96" "$sha97" "$sha98"; do green "$x"; done
session 96-sonnet-ticket delivered pr:196
fresh
once || fail "AD: serve failed: $(cat "$work/out")"
grep -q '^app-96 sonnet run=1 role=ticket$' "$CLAUDE_LOG" || fail "AD: the feature ticket session did not resume: $(cat "$CLAUDE_LOG")"
grep -q 'red-tests verify 96' "$state/96.prompt" || fail "AD: the retry prompt does not name the proof: $(cat "$state/96.prompt")"
grep -q '^pr merge 196' "$GH_LOG" && fail "AD: a feature pull request with no red tests was merged"
[ "$(cat "$state/gap-retry-96")" = 1 ] || fail "AD: the retry is not counted"
grep -q 'issues/196/labels' "$GH_LOG" && fail "AD: needs-human before the retry"
# autonomy.fixRounds (default 2, #817): a second round, then a person.
once || fail "AD: serve failed: $(cat "$work/out")"
grep -q '^app-96 sonnet' "$CLAUDE_LOG" || fail "AD: no second round: $(cat "$CLAUDE_LOG")"
grep -q 'issues/196/labels' "$GH_LOG" && fail "AD: needs-human before the second round"
once || fail "AD: serve failed: $(cat "$work/out")"
grep -q '^app-96 ' "$CLAUDE_LOG" && fail "AD: a third retry: $(cat "$CLAUDE_LOG")"
grep -q 'issues/196/labels.*needs-human' "$GH_LOG" || fail "AD: no needs-human after the retry: $(cat "$GH_LOG")"
grep -q 'Waiting for a human.*pull request #196, not ready: no red-tests record for #96 (feature)' "$work/out" || fail "AD: not reported: $(cat "$work/out")"
grep -q '^pr merge 197' "$GH_LOG" || fail "AD: a chore pull request needs no red tests: $(grep '^pr ' "$GH_LOG")"
# A bug ticket whose tests were verified merges; a recorded file the pull request lacks does not.
mkdir -p "$repo/.git/senior-mode/runs/98"
echo f98.txt >"$repo/.git/senior-mode/runs/98/red-verified"
printf 'f98.txt\n' >"$FIX/files-198"
once || fail "AD: serve failed: $(cat "$work/out")"
grep -q '^pr merge 198' "$GH_LOG" || fail "AD: a verified bug pull request is not merged: $(cat "$work/out") $(cat "$GH_LOG")"
echo other.txt >"$repo/.git/senior-mode/runs/98/red-verified"
prs_reset
PRBODY="Closes #98" pr 198 feat/98-x "$sha98" clean
green "$sha98"
once || fail "AD: serve failed: $(cat "$work/out")"
grep -q '^pr merge 198' "$GH_LOG" && fail "AD: merged with a red test the pull request does not carry"
grep -q 'the red tests of #98 include other.txt' "$work/out" || fail "AD: the missing red test is not named: $(cat "$work/out")"
rm -f "$FIX/files-198" "$FIX"/item-*.json

# BP: a pull request left at "approve, human merge" is looked at again (#674). The reviewer labelled it needs-human, so
# the pass over the pull requests skipped it. Once per head it gets a fresh review when the review rules changed after its
# review (CLAUDE.md or the config on the base branch), or when it is behind and its review is older than
# serve.pendingReviewHours; a conflict goes to the integrator.
config '{"parallel": 3}'
sha90=$(mkbranch feat/90-x f90.txt)
sha91=$(mkbranch feat/91-x f91.txt)
sha92=$(mkbranch feat/92-x f92.txt)
boardx "90:In review:S:P1 next" "91:In review:S:P1 next" "92:In review:S:P1 next"
prs_reset
pr 190 feat/90-x "$sha90" clean needs-human
pr 191 feat/91-x "$sha91" clean needs-human
pr 192 feat/92-x "$sha92" dirty needs-human
# 90: the review is older than the last change of the config; 91: newer; 92: older, in conflict.
st "$sha90" "senior-mode/ci success" "senior-mode/review pending 1700000000"
st "$sha91" "senior-mode/ci success" "senior-mode/review pending 1799990000"
st "$sha92" "senior-mode/ci success" "senior-mode/review pending 1700000000"
session 90-opus-reviewer "reviewed: success" "" "" review:success
session 92-opus-integrator "failed: not here"
fresh
once || fail "BP: serve failed: $(cat "$work/out")"
grep -q '^app-review-90 opus run=1 role=reviewer$' "$CLAUDE_LOG" || fail "BP: no new review of #190: $(cat "$CLAUDE_LOG")"
grep -q 'second review' "$state/90.prompt" || fail "BP: the prompt does not say it is a second review: $(cat "$state/90.prompt")"
grep -q '^app-review-91' "$CLAUDE_LOG" && fail "BP: #191 reviewed again although its review is newer than the rules"
grep -q '^app-92-r2 opus run=1 role=integrator$' "$CLAUDE_LOG" || fail "BP: the conflict of #192 is not given to the integrator: $(cat "$CLAUDE_LOG")"
# Once per head: the next poll does not start another review of #190.
prs_reset
pr 190 feat/90-x "$sha90" clean needs-human
st "$sha90" "senior-mode/ci success" "senior-mode/review pending 1700000000"
once || fail "BP: serve failed: $(cat "$work/out")"
grep -q '^app-review-90' "$CLAUDE_LOG" && fail "BP: #190 reviewed twice on the same head"
# Behind its base: a review older than serve.pendingReviewHours (12) gets a fresh one, a younger one does not.
rm -f "$state/rereview-"*
prs_reset
pr 191 feat/91-x "$sha91" behind needs-human
st "$sha91" "senior-mode/ci success" "senior-mode/review pending 1799990000"
once || fail "BP: serve failed: $(cat "$work/out")"
grep -q '^app-review-91' "$CLAUDE_LOG" && fail "BP: a pull request behind with a recent review was reviewed again"
st "$sha91" "senior-mode/ci success" "senior-mode/review pending 1799940000"
once || fail "BP: serve failed: $(cat "$work/out")"
grep -q '^app-review-91 opus run=1 role=reviewer$' "$CLAUDE_LOG" || fail "BP: no new review of #191, behind with an old review: $(cat "$CLAUDE_LOG")"
# A review that is not pending is not this pass's.
rm -f "$state/rereview-"*
st "$sha91" "senior-mode/ci success" "senior-mode/review failure 1700000000"
once || fail "BP: serve failed: $(cat "$work/out")"
grep -q '^app-review-91' "$CLAUDE_LOG" && fail "BP: a failed review of a needs-human pull request was reviewed again"
fi

[ "$failures" -eq 0 ] && echo "serve review: all cases pass"
exit "$failures"
