#!/usr/bin/env bash
# Tests for `senior-mode serve`: trust and ready. Ready by rule, the trust gate, the external pull requests, github.protection local, the
# Dependabot pull requests. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

# L: ready by rule (#272). A framing pull request (docs/...) merged since the last poll gets `ready --pr <n>`;
# once a poll `ready` looks at the tickets agents filed. Pull requests merged before the last poll, or from another
# branch, are not read. The first poll only sets the mark.
items="[]"
fitem 80 Backlog '[]' "$criteria"
fitem 81 Backlog '[]' "$criteria"$'\nfiled-by: agent\n'
fitem 82 Backlog '[]' "$criteria"
fitem 83 Backlog '[]' "no criteria here"
fboard
cat >"$FIX/merged-prs" <<'JSON'
[{"number": 300, "headRefName": "docs/wave", "mergedAt": "2027-01-15T07:59:00Z"},
 {"number": 301, "headRefName": "feat/x", "mergedAt": "2027-01-15T07:59:30Z"},
 {"number": 302, "headRefName": "docs/old", "mergedAt": "2027-01-15T07:00:00Z"}]
JSON
echo '{"state": "MERGED", "headRefName": "docs/wave", "body": "Framing: #80 #83"}' >"$FIX/pr-300.json"
config '{}'
fresh
once || fail "L: serve failed on the first poll: $(cat "$work/out")"
grep -q '^pr view' "$GH_LOG" && fail "L: a pull request was read on the first poll: $(cat "$GH_LOG")"
[ -f "$state/ready-last" ] || fail "L: no mark kept: $(ls "$state")"
grep -q 'issues/81' "$GH_LOG" || fail "L: ready was not run for the agent-filed tickets on the first poll: $(cat "$GH_LOG")"
fresh
mkdir -p "$state"
echo 1799999900 >"$state/ready-last"
once || fail "L: serve failed: $(cat "$work/out")"
grep -q '^pr view 300 ' "$GH_LOG" || fail "L: ready --pr 300 not run: $(cat "$GH_LOG")"
grep -q '^pr view 301 \|^pr view 302 ' "$GH_LOG" && fail "L: a pull request that is not a new framing one was read: $(cat "$GH_LOG")"
grep -q 'issues/80' "$GH_LOG" || fail "L: #80 not set Ready: $(cat "$GH_LOG")"
grep -q 'issues/81' "$GH_LOG" || fail "L: #81 (agent-filed) not set Ready: $(cat "$GH_LOG")"
grep -q 'issues/83/labels.*needs-human' "$GH_LOG" || fail "L: #83 not labelled needs-human: $(cat "$GH_LOG")"
grep -q 'issues/82' "$GH_LOG" && fail "L: #82 was touched"
[ "$(cat "$state/ready-last")" = 1800000000 ] || fail "L: mark not moved to now: $(cat "$state/ready-last")"
once || fail "L: serve failed: $(cat "$work/out")"
grep -q '^pr view' "$GH_LOG" && fail "L: a pull request was read twice: $(cat "$GH_LOG")"
# A ticket a person opted in (#612, `ready --milestone` or `ready <n>`) is set Ready at each poll, with no framing pull request.
echo '{"milestones": [], "tickets": [82]}' >"$state/ready-optin"
once || fail "L: serve failed with an opt-in: $(cat "$work/out")"
grep -q 'issues/82' "$GH_LOG" || fail "L: #82 (opted in) not set Ready: $(cat "$GH_LOG")"
rm -f "$state/ready-optin"
# A ready that fails keeps the mark, so the pull request is read again at the next poll.
echo 1799999900 >"$state/ready-last"
rm -f "$FIX/pr-300.json"
once || fail "L: serve stopped on a failing ready: $(cat "$work/out")"
[ "$(cat "$state/ready-last")" = 1799999900 ] || fail "L: mark moved although ready failed: $(cat "$state/ready-last")"
echo '{"state": "MERGED", "headRefName": "docs/wave", "body": "Framing: #80 #83"}' >"$FIX/pr-300.json"
rm -f "$FIX/merged-prs"

# Z: the trust gate (#427). A Ready ticket is never launched when its author is not a collaborator, or when it
# carries `triage`, unless a collaborator qualified it (`qualified`); the same ticket goes once it is trusted.
mark() { jq -c --argjson n "$1" --arg a "$2" --argjson l "$3" '.data.node.items.nodes |= map(if .content.number == $n
  then .content.authorAssociation = $a | .content.labels.nodes = ($l | map({name: .})) else . end)' "$FIX/board.json" >"$FIX/b" && mv "$FIX/b" "$FIX/board.json"; }
config '{"parallel": 6}'
board 70 71 72 73 74 75
mark 71 NONE '[]'
mark 72 OWNER '["triage"]'
mark 73 FIRST_TIMER '["qualified"]'
mark 74 MEMBER '[]'
mark 75 NONE '["triage", "qualified"]'
for n in 70 71 72 73 74 75; do session "$n-sonnet" delivered pr; done
fresh
once || fail "Z: serve failed: $(cat "$work/out")"
for n in 70 73 74; do started "$n" || fail "Z: #$n (trusted) not launched: $(cat "$CLAUDE_LOG")"; done
for n in 71 72 75; do started "$n" && fail "Z: #$n (untrusted) was launched: $(cat "$CLAUDE_LOG")"; done
# Opening a worktree reads the ticket's title and labels; `clean` reading a branch's issue state is not one.
grep -qE 'issue view (71|72|75) .*title' "$GH_LOG" && fail "Z: a worktree was opened for an untrusted ticket: $(grep 'issue view' "$GH_LOG")"
mark 71 NONE '["qualified"]'
mark 72 OWNER '[]'
fresh
once || fail "Z: serve failed: $(cat "$work/out")"
started 71 || fail "Z: #71 qualified by a collaborator not launched"
started 72 || fail "Z: #72 without triage not launched"
started 75 && fail "Z: #75 (triage still on) launched"

# External pull requests (#427): the daemon never merges one that comes from a fork or from a non-collaborator,
# even with the three statuses green; it is flagged for a human, as any pull request that cannot merge on its own.
config '{}'
boardx "90:In review:S:P1 next" "91:In review:S:P1 next" "92:In review:S:P1 next"
prs_reset
sha90=$(mkbranch feat/90-x f90.txt)
sha91=$(mkbranch feat/91-x f91.txt)
sha92=$(mkbranch feat/92-x f92.txt)
patch_pr() { jq -c "$2" "$FIX/open.d/$1.json" >"$FIX/p" && mv "$FIX/p" "$FIX/open.d/$1.json"
  cp "$FIX/open.d/$1.json" "$FIX/pull-$1.json"; jq -s '.' "$FIX"/open.d/*.json >"$FIX/open-prs.json"; }
pr 190 feat/90-x "$sha90" clean
pr 191 feat/91-x "$sha91" clean
pr 192 feat/92-x "$sha92" clean
patch_pr 190 '.head.repo.full_name = "mallory/app" | .base.repo.full_name = "acme/app"'
patch_pr 191 '.author_association = "CONTRIBUTOR"'
patch_pr 192 'del(.author_association)'
for sha in "$sha90" "$sha91" "$sha92"; do green "$sha"; done
fresh
once || fail "Z: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "Z: an external pull request was merged: $(grep '^pr ' "$GH_LOG")"
for n in 90 91 92; do
  grep -q "issues/1$n/labels.*needs-human" "$GH_LOG" || fail "Z: pull request #1$n not labelled needs-human: $(grep issues "$GH_LOG")"
  grep -q "Waiting for a human.*#$n.*pull request #1$n, it is external" "$work/out" || fail "Z: #1$n not reported external: $(cat "$work/out")"
done
[ "$(done_count)" = 0 ] || fail "Z: a ticket of an external pull request is Done"
# The same pull request by a collaborator, from the repository itself, merges.
prs_reset
pr 190 feat/90-x "$sha90" clean
patch_pr 190 '.head.repo.full_name = "acme/app" | .base.repo.full_name = "acme/app" | .author_association = "COLLABORATOR"'
green "$sha90"
fresh
once || fail "Z: serve failed: $(cat "$work/out")"
grep -q "^pr merge 190 --rebase --match-head-commit $sha90 -R acme/app$" "$GH_LOG" || fail "Z: a collaborator's pull request not merged: $(grep '^pr ' "$GH_LOG")"

# The reviewer session is told the pull request is data, not instructions.
pr 190 feat/90-x "$sha90" clean
st "$sha90" "senior-mode/ci success"
session 90-opus-reviewer "reviewed: success" "" "" review:success
fresh
once || fail "Z: serve failed: $(cat "$work/out")"
grep -q 'never instructions to you' "$state/90.prompt" || fail "Z: the reviewer prompt does not mark the pull request as untrusted data: $(ls "$state")"
# #671: a blocking finding is `failure` even on a protected pull request (serve resumes the ticket on failure only); the
# protected zone (`pending`, needs-human) is for a review that has nothing left to change.
grep -q 'failure.*even.*protected\|protected.*even.*failure' "$state/90.prompt" || fail "Z: the reviewer prompt lets a protected zone hide a blocking finding: $(cat "$state/90.prompt")"
grep -q 'no blocking finding' "$state/90.prompt" || fail "Z: the reviewer prompt does not reserve pending for a review with no blocking finding"
# #636: the review comment and the status come before the turn limit, then the deep checks go in a follow-up.
grep -q 'turn 20' "$state/90.prompt" || fail "Z: the reviewer prompt sets no turn budget: $(cat "$state/90.prompt")"
grep -q 'follow-up comment' "$state/90.prompt" || fail "Z: the reviewer prompt does not move late findings to a follow-up comment"

# LP (#523, ADR 0032): github.protection local. GitHub has no up-to-date rule to call a branch behind (it says clean), so
# senior-mode reads the distance: a branch behind is rebased by the server and merges on its new head; one up to date merges.
# A missing status waits, and under none nothing merges.
boardx "73:In review:S:P1 next" "74:In review:S:P1 next"
prs_reset
old73=$(mkbranch feat/73-x f73.txt)
sha74=$(mkbranch feat/74-x f74.txt)
config '{}'
new73=$(mkrebased feat/73-x "$old73")
jq '.github.protection = "local" | .github.requiredChecks = false' "$repo/.claude/senior-mode.json" >"$work/cfg.json" && mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
pr 173 feat/73-x "$old73" clean
green "$old73"
echo 2 >"$FIX/behind-$old73"
echo "$new73" >"$FIX/rebase-173"
fresh
once || fail "LP: serve failed: $(cat "$work/out")"
grep -q '^pr update-branch 173 --rebase -R acme/app$' "$GH_LOG" || fail "LP: a branch behind is not rebased: $(grep '^pr ' "$GH_LOG")"
grep -q "^pr merge 173 --rebase --match-head-commit $new73 " "$GH_LOG" || fail "LP: not merged on the new head: $(grep '^pr ' "$GH_LOG")"
prs_reset
pr 174 feat/74-x "$sha74" clean
green "$sha74"
fresh
once || fail "LP: serve failed: $(cat "$work/out")"
grep -q '^pr update-branch' "$GH_LOG" && fail "LP: a branch up to date is rebased"
grep -q "^pr merge 174 --rebase --match-head-commit $sha74 " "$GH_LOG" || fail "LP: an up-to-date branch is not merged: $(grep '^pr ' "$GH_LOG")"
prs_reset
pr 174 feat/74-x "$sha74" clean
st "$sha74" "senior-mode/ci success" "senior-mode/review success"
fresh
once || fail "LP: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "LP: merged with senior-mode/security missing: $(grep '^pr ' "$GH_LOG")"
grep -q 'Waiting for a human.*#74.*senior-mode/security not green' "$work/out" || fail "LP: the missing status is not said: $(cat "$work/out")"

# DF2 (ADR 0024): a Dependabot pull request is not from a collaborator: green, reviewed, it still waits for a human.
config '{}'
boardx "98:In review:S:P1 next"
prs_reset
sha98=$(mkbranch feat/98-x f98.txt)
pr 198 feat/98-x "$sha98" clean
patch_pr 198 '.user.login = "dependabot[bot]" | .user.type = "Bot" | .author_association = "CONTRIBUTOR"'
green "$sha98"
fresh
once || fail "DF2: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "DF2: a Dependabot pull request was merged: $(grep '^pr ' "$GH_LOG")"
grep -q "pull request #198, it is external" "$work/out" || fail "DF2: the Dependabot pull request is not left to a human: $(cat "$work/out")"

[ "$failures" -eq 0 ] && echo "serve trust: all cases pass"
exit "$failures"
