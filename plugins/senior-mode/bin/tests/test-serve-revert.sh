#!/usr/bin/env bash
# Tests for `senior-mode serve`: a merge that turns the base branch red is reverted (spec 328 section 8.1, #312). The check of the new
# head after a merge, the revert pull request (one at a time), the ticket reopened, the pause of the merges while the base branch is red.
# Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

echo '[]' >"$FIX/issues.json"
# autonomy.train 1 throughout: the check of these repositories is red on the base branch itself (a merge turns it red), so a train would
# blame its pull request (#421); the merge of a single pull request is what is under test.
committer=(-c user.name=t -c user.email=t@t)
# breakmain: a commit on the base branch that adds a failing check (the commit a merge brings); $parent is the head before it.
breakmain() {
  parent=$(git -C "$repo" rev-parse origin/main)
  jq '.checks = [{name: "fmt", run: "false"}]' "$repo/.claude/senior-mode.json" >"$work/cfg.json" && mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
  git -C "$repo" "${committer[@]}" commit -qam "feat: breaks fmt"
  git -C "$repo" push -q origin main
  tip=$(git -C "$repo" rev-parse HEAD)
}
# more <file>: another commit on the base branch; $parent is the head before it.
more() {
  parent=$(git -C "$repo" rev-parse origin/main)
  echo "$1" >"$repo/$1"
  git -C "$repo" add "$1"
  git -C "$repo" "${committer[@]}" commit -qm "feat: $1"
  git -C "$repo" push -q origin main
  tip=$(git -C "$repo" rev-parse HEAD)
}
# merge_of <pr> <branch>: the approved pull request whose merge is the commit $tip (one commit, rebase merge).
merge_of() {
  local sha
  sha=$(mkbranch "$2" "f$1.txt")
  pr "$1" "$2" "$sha" clean
  green "$sha"
  jq -c --arg m "$tip" '.merge_commit_sha = $m | .commits = 1 | .title = "feat: breaks fmt"' "$FIX/pull-$1.json" >"$work/p.json" && mv "$work/p.json" "$FIX/pull-$1.json"
}
last_issue() { jq -r '[.[].number] | max' "$FIX/issues.json"; }
reverts_open() {
  local n
  n=$(grep -c ' head=revert/' "$FIX/pr-created" 2>/dev/null || true)
  echo "${n:-0}"
}
prs_clean() { prs_reset; rm -f "$FIX/pr-created" "$FIX/issue-patch" "$FIX"/body-*; echo '[]' >"$FIX/issues.json"; }

# RV1: the merge turns the base branch red while its parent passed: a revert pull request is opened (title, body with the ticket, the
# failing check and its output), on a branch of the revert issue, which is In review; its head is checked and published; the ticket
# is reopened (open, Backlog, needs-human, the failing output in a comment) and one revert alert is sent.
config '{"train": 1}' '{}' '{"webhook": "https://hooks.example/senior", "batchMinutes": 0}'
boardx "70:In review:S:P1 next"
prs_clean
breakmain
merge_of 170 feat/70-x
st "$parent" "senior-mode/ci success"
: >"$CURL_LOG"
fresh
once || fail "RV1: serve failed: $(cat "$work/out")"
grep -q "^pr merge 170 " "$GH_LOG" || fail "RV1: the pull request did not merge: $(grep '^pr ' "$GH_LOG")"
[ "$(status_of "$tip" senior-mode/ci)" = failure ] || fail "RV1: no failure published on the new head: $(cat "$FIX/status-$tip" 2>&1)"
rn=$(last_issue)
branch="revert/$rn-pr170"
[ "$(jq -r --arg t "revert: feat: breaks fmt (#170)" '[.[] | select(.title == $t)] | length' "$FIX/issues.json")" = 1 ] || fail "RV1: no revert issue: $(cat "$FIX/issues.json")"
[ "$(reverts_open)" = 1 ] || fail "RV1: no revert pull request: $(cat "$FIX/pr-created" 2>&1)"
grep -q "title=revert: feat: breaks fmt (#170)" "$FIX/pr-created" || fail "RV1: wrong title: $(cat "$FIX/pr-created")"
grep -q " head=$branch " "$FIX/pr-created" || fail "RV1: wrong branch (want $branch): $(cat "$FIX/pr-created")"
grep -q 'Reverts #170' "$FIX/pr-created" || fail "RV1: the body does not say what it reverts: $(cat "$FIX/pr-created")"
grep -q 'Refs #70' "$FIX/pr-created" || fail "RV1: the body does not name the ticket: $(cat "$FIX/pr-created")"
grep -q "Closes #$rn" "$FIX/pr-created" || fail "RV1: the body does not close the revert issue: $(cat "$FIX/pr-created")"
grep -q 'fmt' "$FIX/pr-created" || fail "RV1: the body does not name the failing check: $(cat "$FIX/pr-created")"
git -C "$repo" fetch -q origin
[ "$(git -C "$repo" show "origin/$branch:.claude/senior-mode.json" | jq '[.checks[].name] | index("fmt")')" = null ] || fail "RV1: the revert branch still has the failing check"
[ "$(git -C "$repo" log -1 --format=%B "origin/$branch" | grep -c "Closes #$rn")" = 1 ] || fail "RV1: the revert commit does not close its issue"
[ "$(status_of "$(git -C "$repo" rev-parse "origin/$branch")" senior-mode/ci)" = success ] || fail "RV1: the revert head is not checked and published"
grep -q 'item-edit.*--single-select-option-id o3' "$GH_LOG" || fail "RV1: the revert issue is not In review: $(grep item-edit "$GH_LOG")"
grep -q 'issues/70 -X PATCH.*state=open' "$FIX/issue-patch" || fail "RV1: ticket #70 not reopened: $(cat "$FIX/issue-patch" 2>&1)"
grep -q 'item-edit.*--single-select-option-id o0' "$GH_LOG" || fail "RV1: ticket #70 not back in Backlog: $(grep item-edit "$GH_LOG")"
grep -q 'issues/70/labels.*needs-human' "$GH_LOG" || fail "RV1: ticket #70 not labelled needs-human: $(cat "$GH_LOG")"
grep -q 'issues/70/comments.*fmt' "$GH_LOG" || fail "RV1: no failing output in a comment on #70: $(grep 'issues/70' "$GH_LOG")"
[ "$(grep -c '"event":"revert"' "$CURL_LOG")" = 1 ] || fail "RV1: not one revert alert: $(cat "$CURL_LOG")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = main-red ] || fail "RV1: the red base head is not a hold: $(cat "$work/out")"
jq -e 'any(.[]; .title | test("fails its checks"))' "$FIX/issues.json" >/dev/null && fail "RV1: a revert is no reason for a red-main issue: $(cat "$FIX/issues.json")"
git -C "$repo" push -q origin --delete "$branch" 2>/dev/null || true

# RV2: the parent was red already: the red predates the merge, no revert; the issue of the red base branch, as before. A parent with
# no status is checked: red too, no revert.
config '{"train": 1}'
boardx "70:In review:S:P1 next"
prs_clean
breakmain
merge_of 170 feat/70-x
st "$parent" "senior-mode/ci failure"
fresh
once || fail "RV2: serve failed: $(cat "$work/out")"
[ "$(reverts_open)" = 0 ] || fail "RV2: a revert for a merge whose parent was red: $(cat "$FIX/pr-created")"
jq -e 'any(.[]; .title | test("fails its checks"))' "$FIX/issues.json" >/dev/null || fail "RV2: no issue for the red base branch: $(cat "$FIX/issues.json")"
grep -q 'issues/70 -X PATCH' "$FIX/issue-patch" 2>/dev/null && fail "RV2: ticket #70 reopened with no revert"
config '{"train": 1}'
boardx "70:In review:S:P1 next"
prs_clean
breakmain
more g.txt
merge_of 170 feat/70-x
fresh
once || fail "RV2: serve failed: $(cat "$work/out")"
[ "$(reverts_open)" = 0 ] || fail "RV2: a revert for a merge whose parent fails its check: $(cat "$FIX/pr-created" 2>&1)"
[ "$(status_of "$parent" senior-mode/ci 2>/dev/null)" != success ] || fail "RV2: the parent passed its check"

# RV3: the revert does not fix it (it fails its own check): no pull request, its issue is closed, the issue of the red base branch is
# filed, and the ticket is not reopened.
config '{"train": 1}'
boardx "70:In review:S:P1 next"
prs_clean
breakmain
more h.txt
merge_of 170 feat/70-x
st "$parent" "senior-mode/ci success"
fresh
once || fail "RV3: serve failed: $(cat "$work/out")"
[ "$(reverts_open)" = 0 ] || fail "RV3: a revert pull request that fails its own check: $(cat "$FIX/pr-created" 2>&1)"
grep -q 'issues/[0-9]* -X PATCH.*state=closed' "$FIX/issue-patch" 2>/dev/null || fail "RV3: the revert issue is left open: $(cat "$FIX/issue-patch" 2>&1) $(cat "$work/out")"
jq -e 'any(.[]; .title | test("fails its checks"))' "$FIX/issues.json" >/dev/null || fail "RV3: no issue for the red base branch: $(cat "$FIX/issues.json")"
grep -q 'issues/70 -X PATCH.*state=open' "$FIX/issue-patch" 2>/dev/null && fail "RV3: a ticket reopened with no revert"

# RV4: at most one revert in flight: a revert pull request is open, so another red merge opens none.
config '{"train": 1}'
boardx "70:In review:S:P1 next"
prs_clean
breakmain
merge_of 170 feat/70-x
st "$parent" "senior-mode/ci success"
rsha=$(mkbranch revert/990-pr1 f990.txt)
pr 690 revert/990-pr1 "$rsha" clean needs-human
fresh
once || fail "RV4: serve failed: $(cat "$work/out")"
[ "$(reverts_open)" = 0 ] || fail "RV4: a second revert while one is in flight: $(cat "$FIX/pr-created" 2>&1)"
jq -e 'any(.[]; .title | test("fails its checks"))' "$FIX/issues.json" >/dev/null || fail "RV4: no issue for the red base branch: $(cat "$FIX/issues.json")"
git -C "$repo" push -q origin --delete revert/990-pr1 2>/dev/null || true

# RV5: autonomy.revert false: only the issue and the pause.
config '{"revert": false, "train": 1}'
boardx "70:In review:S:P1 next"
prs_clean
breakmain
merge_of 170 feat/70-x
st "$parent" "senior-mode/ci success"
fresh
once || fail "RV5: serve failed: $(cat "$work/out")"
[ "$(reverts_open)" = 0 ] || fail "RV5: a revert with autonomy.revert false: $(cat "$FIX/pr-created" 2>&1)"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = main-red ] || fail "RV5: no hold: $(cat "$work/out")"
jq -e 'any(.[]; .title | test("fails its checks"))' "$FIX/issues.json" >/dev/null || fail "RV5: no issue for the red base branch: $(cat "$FIX/issues.json")"

# RV6: a red base branch pauses the merges, but the revert's: the pull request of a ticket waits (and says why), the revert pull request
# merges; once the head is green again the first one merges.
config '{"train": 1}'
boardx "71:In review:S:P0 now" "777:In review:S:P1 next"
prs_clean
head=$(git -C "$repo" rev-parse origin/main)
sha71=$(mkbranch feat/71-x f71.txt)
sha777=$(mkbranch revert/777-pr1 f777.txt)
pr 171 feat/71-x "$sha71" clean
pr 777 revert/777-pr1 "$sha777" clean
green "$sha71"
green "$sha777"
st "$head" "senior-mode/ci failure"
fresh
once || fail "RV6: serve failed: $(cat "$work/out")"
grep -q '^pr merge 171' "$GH_LOG" && fail "RV6: a pull request merged on a red base branch: $(grep '^pr ' "$GH_LOG")"
grep -q "^pr merge 777 --rebase --match-head-commit $sha777 " "$GH_LOG" || fail "RV6: the revert did not merge on a red base branch: $(grep '^pr ' "$GH_LOG")"
grep -q 'Waiting for a human.*#71.*red' "$work/out" || fail "RV6: the pause is not said: $(cat "$work/out")"
st "$head" "senior-mode/ci success"
once || fail "RV6: serve failed: $(cat "$work/out")"
grep -q "^pr merge 171 --rebase --match-head-commit $sha71 " "$GH_LOG" || fail "RV6: the pull request did not merge once the base branch is green: $(grep '^pr ' "$GH_LOG")"

[ "$failures" -eq 0 ] && echo "serve revert: all cases pass"
exit "$failures"
