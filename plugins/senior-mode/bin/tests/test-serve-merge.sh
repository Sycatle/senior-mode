#!/usr/bin/env bash
# Tests for `senior-mode serve`: the integrator pass. The merge by priority, what waits, auto-merge, the pull request found by the ticket it
# closes, the check of the base head after a merge. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

config '{}'
# W: the integrator pass: at most one merge per poll, by priority, --match-head-commit, merged read back then Done.
boardx "66:In review:S:P1 next" "67:In review:S:P0 now"
prs_reset
sha66=$(mkbranch feat/66-x f66.txt)
sha67=$(mkbranch feat/67-x f67.txt)
pr 166 feat/66-x "$sha66" clean
pr 167 feat/67-x "$sha67" clean
green "$sha66"
green "$sha67"
fresh
once || fail "W: serve failed: $(cat "$work/out")"
grep -q "^pr merge 167 --rebase --match-head-commit $sha67 -R acme/app$" "$GH_LOG" || fail "W: #67 (P0) not merged first: $(grep '^pr ' "$GH_LOG")"
grep -q '^pr merge 166' "$GH_LOG" && fail "W: two merges in one poll"
grep -q 'Merged: #67' "$work/out" || fail "W: the merge is not reported: $(cat "$work/out")"
[ "$(done_count)" = 1 ] || fail "W: #67 not Done: $(grep item-edit "$GH_LOG")"
once || fail "W: serve failed: $(cat "$work/out")"
grep -q "^pr merge 166 --rebase --match-head-commit $sha66" "$GH_LOG" || fail "W: #66 not merged at the next poll"
# A batch (#263): one pull request, merged under its lead; every ticket of the batch is Done.
boardx "68:In review:S:P0 now" "69:In review:S:P1 next"
prs_reset
sha68=$(mkbranch feat/68-x f68.txt)
pr 168 feat/68-x "$sha68" clean
green "$sha68"
echo "68 69" >"$state/68.batch"
once || fail "W: serve failed: $(cat "$work/out")"
grep -q "^pr merge 168 --rebase --match-head-commit $sha68 -R acme/app$" "$GH_LOG" || fail "W: the batch pull request not merged: $(grep '^pr ' "$GH_LOG")"
grep -q 'Merged: #69' "$work/out" || fail "W: #69 of the batch not reported merged: $(cat "$work/out")"
[ "$(done_count)" = 2 ] || fail "W: #68 and #69 not both Done: $(grep item-edit "$GH_LOG")"
rm -f "$state/68.batch"
# What waits: needs-human, a missing success, a protected zone, merge off, a merge that fails.
boardx "66:In review:S:P1 next"
prs_reset
pr 166 feat/66-x "$sha66" clean
st "$sha66" "senior-mode/ci success" "senior-mode/review success" "senior-mode/security pending"
once || fail "W: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "W: merged with the security pass pending"
grep -q 'Waiting for a human.*#66.*pull request #166, senior-mode/security not green' "$work/out" || fail "W: the wait is not said: $(cat "$work/out")"
green "$sha66"
PROT='src/**' config '{}'
once || fail "W: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "W: merged a protected zone"
grep -q 'protected zone (src/app.ts)' "$work/out" || fail "W: protected zone not said: $(cat "$work/out")"
config '{"merge": false}'
once || fail "W: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "W: merged with autonomy.merge false"
grep -q 'merging is off' "$work/out" || fail "W: merge off not said: $(cat "$work/out")"
config '{}'
pr 166 feat/66-x "$sha66" clean needs-human
once || fail "W: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "W: merged a needs-human pull request"
pr 166 feat/66-x "$sha66" clean
touch "$FIX/merge-fails"
once || fail "W: serve failed: $(cat "$work/out")"
grep -q 'the merge failed: Pull request is not mergeable' "$work/out" || fail "W: a failed merge is not said: $(cat "$work/out")"
[ "$(done_count)" = 0 ] || fail "W: Done after a failed merge"
rm -f "$FIX/merge-fails"
# A pull request that can never merge on its own (#282): protection none, a protected zone, merge off. The pull
# request and its ticket get needs-human, a comment with the reason and one alert; a pull request that already
# has the label is left alone, so the next poll does nothing. A status not green yet is only logged, retried.
config '{}' '{}' '{"webhook": "https://hooks.example/senior", "batchMinutes": 0}'
rm -f "$state/questions"
jq '.github.protection = "none"' "$repo/.claude/senior-mode.json" >"$work/cfg.json" && mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
: >"$CURL_LOG"
once || fail "W: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "W: merged without server protection"
grep -q 'issues/166/labels.*needs-human' "$GH_LOG" || fail "W: #166 not labelled needs-human: $(cat "$GH_LOG")"
grep -q 'issues/66/labels.*needs-human' "$GH_LOG" || fail "W: ticket #66 not labelled needs-human: $(cat "$GH_LOG")"
grep -q 'issues/166/comments.*@acme.*no branch protection' "$GH_LOG" || fail "W: no comment with the reason: $(cat "$GH_LOG")"
[ "$(grep -c 'hooks.example' "$CURL_LOG")" = 1 ] || fail "W: the alert did not fire once: $(cat "$CURL_LOG")"
jq -e '.event == "decisions" and .count == 1 and .items[0].number == 166 and (.items[0].reason | test("no branch protection"))' <<<"$(sed -n 's/.* -d //p' "$CURL_LOG")" >/dev/null ||
  fail "W: webhook payload wrong: $(cat "$CURL_LOG")"
grep -q 'Waiting for a human.*#66.*pull request #166, the server enforces no branch protection' "$work/out" || fail "W: not reported: $(cat "$work/out")"
pr 166 feat/66-x "$sha66" clean needs-human
: >"$CURL_LOG"
once || fail "W: serve failed: $(cat "$work/out")"
grep -q 'issues/.*/labels\|issues/.*/comments' "$GH_LOG" && fail "W: a needs-human pull request is flagged again: $(cat "$GH_LOG")"
[ ! -s "$CURL_LOG" ] || fail "W: the alert fired again: $(cat "$CURL_LOG")"
pr 166 feat/66-x "$sha66" clean
PROT='src/**' config '{}'
once || fail "W: serve failed: $(cat "$work/out")"
grep -q 'issues/166/labels.*needs-human' "$GH_LOG" || fail "W: a protected zone is not needs-human: $(cat "$GH_LOG")"
config '{"merge": false}'
once || fail "W: serve failed: $(cat "$work/out")"
grep -q 'issues/166/comments.*merging is off' "$GH_LOG" || fail "W: merge off is not needs-human: $(cat "$GH_LOG")"
config '{}'
st "$sha66" "senior-mode/ci success" "senior-mode/review success" "senior-mode/security pending"
once || fail "W: serve failed: $(cat "$work/out")"
grep -q 'issues/.*/labels.*needs-human\|issues/.*/comments' "$GH_LOG" && fail "W: a transient blocker got needs-human: $(cat "$GH_LOG")"
grep -q 'Waiting for a human.*senior-mode/security not green' "$work/out" || fail "W: the transient wait is not said: $(cat "$work/out")"
green "$sha66"
# A pull request over its size budget only warns (ADR 0034) and merges; one that is not ready for its tickets (#297):
# needs-human on the pull request and the ticket, with the numbers; it is never merged. One with a commit per ticket merges.
size_item 66 S
size_item 67 S
printf 'src/big.ts\t450\npackage-lock.json\t9000\n' >"$FIX/files-166"
PRBODY="Closes #66" pr 166 feat/66-x "$sha66" clean
fresh
once || fail "X: serve failed: $(cat "$work/out")"
grep -q "^pr merge 166 --rebase --match-head-commit $sha66" "$GH_LOG" || fail "X: a pull request over its size budget is held: $(cat "$work/out")"
grep -q 'issues/166/labels.*needs-human' "$GH_LOG" && fail "X: #166 over its budget got needs-human: $(cat "$GH_LOG")"
printf 'src/ok.ts\t200\n' >"$FIX/files-166"
printf '%s\n' '[{"commit": {"message": "feat: both\n\nRefs #66"}}]' >"$FIX/commits-166.json"
PRBODY=$'Closes #66\nCloses #67' pr 166 feat/66-x "$sha66" clean
fresh
# A ticket with no commit is a mechanical gap (#817): the ticket session resumes with the gap and its fix, no needs-human.
session 66-sonnet-ticket delivered pr:166
once || fail "X: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "X: merged a batch without a commit for #67"
grep -q '^app-66 sonnet run=1 role=ticket$' "$CLAUDE_LOG" || fail "X: the gap did not resume the ticket session: $(cat "$CLAUDE_LOG") $(cat "$work/out")"
{ grep -q 'no commit references #67' "$state/66.prompt" && grep -q 'Refs #n' "$state/66.prompt"; } || fail "X: the prompt lacks the gap or its fix: $(cat "$state/66.prompt")"
grep -q 'issues/166/labels.*needs-human' "$GH_LOG" && fail "X: a mechanical gap got needs-human: $(cat "$GH_LOG")"
# Its rounds used up (autonomy.fixRounds 0 here): needs-human, with the gap named.
config '{"fixRounds": 0}'
fresh
once || fail "X: serve failed: $(cat "$work/out")"
config '{}'
grep -q '^pr merge' "$GH_LOG" && fail "X: merged a batch without a commit for #67"
grep -q 'issues/166/comments.*no commit references #67' "$GH_LOG" || fail "X: the missing ticket is not named: $(grep 'issues/166' "$GH_LOG")"
printf '%s\n' '[{"commit": {"message": "feat: a\n\nRefs #66"}}, {"commit": {"message": "feat: b\n\nCloses #67"}}]' >"$FIX/commits-166.json"
PRBODY=$'Closes #66\nCloses #67' pr 166 feat/66-x "$sha66" clean
fresh
once || fail "X: serve failed: $(cat "$work/out")"
grep -q "^pr merge 166 --rebase --match-head-commit $sha66" "$GH_LOG" || fail "X: a ready batch pull request was not merged: $(cat "$work/out")"
rm -f "$FIX"/item-*.json "$FIX/files-166" "$FIX/commits-166.json"
prs_reset
pr 166 feat/66-x "$sha66" clean
green "$sha66"
# Auto-merge (#173): queued with --auto and the head; Done only when MERGED is read back.
echo true >"$FIX/allow-auto"
touch "$FIX/auto-queues"
fresh
once || fail "W: serve failed: $(cat "$work/out")"
grep -q "^pr merge 166 --auto --rebase --match-head-commit $sha66 -R acme/app$" "$GH_LOG" || fail "W: not queued for auto-merge: $(grep '^pr ' "$GH_LOG")"
grep -q '^pr merge 166 --rebase' "$GH_LOG" && fail "W: merged by hand after queuing"
[ -f "$state/queued-166" ] || fail "W: the queue is not remembered"
[ "$(done_count)" = 0 ] || fail "W: Done before the merge"
once || fail "W: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "W: a queued pull request was queued again"
merged 166
once || fail "W: serve failed: $(cat "$work/out")"
[ "$(done_count)" = 1 ] || fail "W: not Done once merged: $(grep item-edit "$GH_LOG")"
[ ! -e "$state/queued-166" ] || fail "W: the queue entry is left"
# GitHub refuses auto-merge: the integrator merges.
rm -f "$FIX/auto-queues" "$FIX/state-166"
touch "$FIX/no-auto"
pr 166 feat/66-x "$sha66" clean
fresh
once || fail "W: serve failed: $(cat "$work/out")"
grep -q '^pr merge 166 --auto' "$GH_LOG" || fail "W: no fallback to a direct merge: $(grep '^pr ' "$GH_LOG")"
grep -q "^pr merge 166 --rebase --match-head-commit $sha66" "$GH_LOG" || fail "W: no fallback to a direct merge: $(grep '^pr ' "$GH_LOG")"
[ "$(done_count)" = 1 ] || fail "W: not Done after the direct merge"

# BQ: the pull request of a ticket is found by the ticket it closes or supersedes, not only by the branch the session started
# (#675): a delivered session whose fix went to another branch (`-r2`) is delivered and In review, not failed.
config '{"parallel": 1, "escalate": false}'
board 50 51
session 50-sonnet delivered
session 51-sonnet delivered
printf '%s\n' '[{"number": 250, "author_association": "OWNER", "head": {"ref": "fix/50-other-r2", "sha": "sha250"}, "labels": [], "body": "Supersedes #5\n\nCloses #50"},
  {"number": 2510, "author_association": "OWNER", "head": {"ref": "fix/510-x", "sha": "sha2510"}, "labels": [], "body": "Closes #510"}]' >"$FIX/open-prs.json"
fresh
once || fail "BQ: serve failed: $(cat "$work/out")"
outcome_of 50 delivered BQ
grep -q 'issues/50/labels.*needs-human' "$GH_LOG" && fail "BQ: #50 labelled needs-human although its pull request is open"
grep -q 'item-edit.*--single-select-option-id o3' "$GH_LOG" || fail "BQ: #50 not left In review: $(grep item-edit "$GH_LOG")"
board 51
fresh
once || fail "BQ: serve failed: $(cat "$work/out")"
outcome_of 51 failed BQ
rm -f "$FIX/open-prs.json"

# BS: after a merge, the head of the base branch is checked and the result is published there (#683). Two pull requests green
# on their own can fail together: the failure is published on the head, every launch is held, and a P0 ticket names the
# failing check. A green head gets its success and no hold.
# autonomy.train 1: the check of this repository is red on the base branch too; a train would blame the pull request (#421).
config '{"train": 1}'
boardx "96:In review:S:P1 next" "97:Ready:S:P1 next"
prs_reset
sha96=$(mkbranch feat/96-x f96.txt)
pr 196 feat/96-x "$sha96" clean
green "$sha96"
base=$(git -C "$repo" rev-parse origin/main)
session 97-sonnet delivered pr
fresh
once || fail "BS: serve failed: $(cat "$work/out")"
grep -q "^pr merge 196 " "$GH_LOG" || fail "BS: the pull request did not merge: $(grep '^pr ' "$GH_LOG")"
[ "$(status_of "$base" senior-mode/ci)" = success ] || fail "BS: no success published on the base head after the merge: $(cat "$FIX/status-$base" 2>&1)"
[ ! -e "$state/held" ] || fail "BS: a green base head held the launches: $(cat "$work/out")"
started 97 || fail "BS: #97 not started on a green base head: $(cat "$work/out")"
[ ! -e "$state/main-verify" ] || fail "BS: the check after the merge was not marked done"
jq '.checks = [{name: "fmt", run: "false"}]' "$repo/.claude/senior-mode.json" >"$work/cfg.json" && mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
git -C "$repo" -c user.name=t -c user.email=t@t commit -qam "chore: failing check"
git -C "$repo" push -q origin main
boardx "98:In review:S:P1 next" "99:Ready:S:P1 next"
prs_reset
sha98=$(mkbranch feat/98-x f98.txt)
pr 198 feat/98-x "$sha98" clean
green "$sha98"
base=$(git -C "$repo" rev-parse origin/main)
session 99-sonnet delivered pr
echo '[]' >"$FIX/issues.json"
fresh
once || fail "BS: serve failed: $(cat "$work/out")"
grep -q "^pr merge 198 " "$GH_LOG" || fail "BS: the pull request did not merge: $(grep '^pr ' "$GH_LOG")"
[ "$(status_of "$base" senior-mode/ci)" = failure ] || fail "BS: no failure published on the base head: $(cat "$FIX/status-$base" 2>&1)"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = main-red ] || fail "BS: a red base head after a merge is not a hold: $(cat "$work/out")"
started 99 && fail "BS: a ticket started on the red base head"
jq -e 'any(.[]; (.title | test("fails its checks")))' "$FIX/issues.json" >/dev/null || fail "BS: no ticket for the red base branch: $(cat "$FIX/issues.json")"
grep -q 'fmt' "$FIX"/body-* || fail "BS: the ticket does not name the failing check: $(cat "$FIX"/body-* 2>&1)"
grep -q 'item-edit.*--field-id F_P --single-select-option-id p0' "$GH_LOG" || fail "BS: the ticket is not P0: $(grep item-edit "$GH_LOG")"

[ "$failures" -eq 0 ] && echo "serve merge: all cases pass"
exit "$failures"
