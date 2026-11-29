#!/usr/bin/env bash
# Tests for `senior-mode serve`: rebase and supersede. The rebase by the server, the carried-over check, the conflicts and the integrator, the
# pull requests another one supersedes, the rebase of serve itself. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
groups=3
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

if want 1; then
# X: a pull request behind its base is rebased by the server. Same patches (git range-diff): check and publish
# run again on the new head, the review is carried over and the merge follows. Changed patches: a new review.
config '{}'
boardx "70:In review:S:P1 next" "71:In review:S:P1 next"
prs_reset
old70=$(mkbranch feat/70-x f70.txt)
old71=$(mkbranch feat/71-x f71.txt)
config '{}'
new70=$(mkrebased feat/70-x "$old70")
new71=$(mkrebased feat/71-x "$old71" extra71.txt)
pr 170 feat/70-x "$old70" behind
green "$old70"
echo "$new70" >"$FIX/rebase-170"
fresh
once || fail "X: serve failed: $(cat "$work/out")"
grep -q '^pr update-branch 170 --rebase -R acme/app$' "$GH_LOG" || fail "X: not rebased on the server: $(grep '^pr ' "$GH_LOG")"
grep -q "statuses/$new70 .*context=senior-mode/ci" "$GH_LOG" || fail "X: check and publish did not run on the new head: $(grep statuses "$GH_LOG")"
[ "$(status_of "$new70" senior-mode/review)" = success ] || fail "X: the review is not carried over: $(cat "$FIX/status-$new70" 2>&1)"
grep -q "^pr merge 170 --rebase --match-head-commit $new70 " "$GH_LOG" || fail "X: not merged on the new head: $(grep '^pr ' "$GH_LOG")"
[ ! -e "$state/rebased-170" ] || fail "X: the rebase marker is left"
[ -z "$(find "$XDG_DATA_HOME/senior-mode/worktrees" -name 'integrate-*' 2>/dev/null)" ] || fail "X: the check worktree is left"
prs_reset
pr 171 feat/71-x "$old71" behind
green "$old71"
echo "$new71" >"$FIX/rebase-171"
fresh
once || fail "X: serve failed: $(cat "$work/out")"
grep -q '^pr update-branch 171' "$GH_LOG" || fail "X: #71 not rebased"
[ -z "$(status_of "$new71" senior-mode/review)" ] || fail "X: a changed patch kept its review"
[ "$(status_of "$new71" senior-mode/ci)" = success ] || fail "X: no check on the changed head"
grep -q '^pr merge' "$GH_LOG" && fail "X: merged a rebase that changed the patches"
grep -q 'issues/171/comments' "$GH_LOG" || fail "X: no word on the pull request about the new review"
session 71-opus-reviewer "reviewed: success" "" "" review:success
once || fail "X: serve failed: $(cat "$work/out")"
grep -q '^app-review-71 opus run=1 role=reviewer$' "$CLAUDE_LOG" || fail "X: a new review is not requested: $(cat "$CLAUDE_LOG")"

# XC: a rebase whose new head has the tree of a commit with senior-mode/ci success (#412) runs no check: the status is carried
# over with a description naming the tree and the commit, one comment says so; another tree runs check and publish as in X.
config '{}'
boardx "90:In review:S:P1 next" "91:In review:S:P1 next"
prs_reset
old90=$(mkbranch feat/90-x f90.txt)
config '{}'
new90=$(mkrebased feat/90-x "$old90")
pr 190 feat/90-x "$old90" behind
green "$old90"
echo "$new90" >"$FIX/rebase-190"
fresh
once || fail "XC: serve failed: $(cat "$work/out")"
tree90=$(git -C "$repo" rev-parse "$new90^{tree}")
[ "$(git -C "$repo" rev-parse "$old90^{tree}")" = "$tree90" ] || fail "XC: the fixture's trees differ"
grep -q '^pr update-branch 190 --rebase' "$GH_LOG" || fail "XC: #90 not rebased: $(grep '^pr ' "$GH_LOG")"
[ ! -e "$state/90.check.log" ] || fail "XC: check ran on a tree that passed it: $(cat "$state/90.check.log")"
grep -q "statuses/$new90 .*state=success.*context=senior-mode/ci.*description=carried over from ${old90:0:7}: same tree ${tree90:0:12}" "$GH_LOG" ||
  fail "XC: the status does not name the tree and the commit: $(grep "statuses/$new90" "$GH_LOG")"
[ "$(status_of "$new90" senior-mode/ci)" = success ] || fail "XC: no senior-mode/ci success on the new head"
[ "$(grep -c 'issues/190/comments' "$GH_LOG")" = 1 ] || fail "XC: not one comment: $(grep 'issues/190/comments' "$GH_LOG")"
grep 'issues/190/comments' "$GH_LOG" | grep -q "${tree90:0:12}.*${old90:0:7}.*no check ran\|${old90:0:7}.*${tree90:0:12}.*no check ran" ||
  fail "XC: the comment does not say the tree, the commit and that no check ran: $(grep 'issues/190/comments' "$GH_LOG")"
[ "$(status_of "$new90" senior-mode/review)" = success ] || fail "XC: the review is not carried over"
grep -q "^pr merge 190 --rebase --match-head-commit $new90 " "$GH_LOG" || fail "XC: not merged on the new head: $(grep '^pr ' "$GH_LOG")"
# Another tree (main moved on): check and publish run as today.
prs_reset
old91=$(mkbranch feat/91-x f91.txt)
echo moved >"$repo/moved-main.txt"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "feat: main moves"
git -C "$repo" push -q origin main
new91=$(mkrebased feat/91-x "$old91")
pr 191 feat/91-x "$old91" behind
green "$old91"
echo "$new91" >"$FIX/rebase-191"
fresh
once || fail "XC: serve failed: $(cat "$work/out")"
[ "$(git -C "$repo" rev-parse "$old91^{tree}")" != "$(git -C "$repo" rev-parse "$new91^{tree}")" ] || fail "XC: the fixture's trees are the same"
[ -e "$state/91.check.log" ] || fail "XC: no check on a tree no check passed"
grep -q "statuses/$new91 .*context=senior-mode/ci" "$GH_LOG" || fail "XC: publish did not run: $(grep statuses "$GH_LOG")"
grep -q "statuses/$new91 .*context=senior-mode/ci.*description=carried over from" "$GH_LOG" && fail "XC: a status carried over for another tree"
grep 'issues/191/comments' "$GH_LOG" | grep -q 'check and publish ran again' || fail "XC: the comment does not say check ran: $(grep 'issues/191/comments' "$GH_LOG")"

fi
if want 2; then
config '{}'
# Y: a conflict starts an Opus integrator session on the -r2 branch; its pull request supersedes the old one,
# which is closed; unresolved, the pull request is needs-human. A resolution tried twice is a person's.
boardx "80:In review:S:P1 next" "81:In review:S:P1 next" "82:In review:S:P1 next"
prs_reset
sha80=$(mkbranch feat/80-x f80.txt)
sha81=$(mkbranch feat/81-x f81.txt)
sha82=$(mkbranch feat/82-x-r3 f82.txt)
pr 180 feat/80-x "$sha80" dirty
green "$sha80"
session 80-opus-integrator delivered pr:300
# The integrator session leaves #80 In progress (#285).
boardx "80:In progress:S:P1 next" "81:In review:S:P1 next" "82:In review:S:P1 next"
cp "$FIX/board.json" "$FIX/board-after-80"
boardx "80:In review:S:P1 next" "81:In review:S:P1 next" "82:In review:S:P1 next"
fresh
once || fail "Y: serve failed: $(cat "$work/out")"
rm -f "$FIX/board-after-80"
grep -q '^app-80-r2 opus run=1 role=integrator$' "$CLAUDE_LOG" || fail "Y: no integrator session: $(cat "$CLAUDE_LOG")"
git -C "$repo" rev-parse --verify -q feat/80-x-r2 >/dev/null || fail "Y: no -r2 branch"
grep -q 'Supersedes #180' "$state/80.prompt" || fail "Y: the prompt does not say what it supersedes"
[ -f "$FIX/closed-180" ] || fail "Y: the old pull request is not closed: $(grep PATCH "$GH_LOG")"
grep -q 'pull request #300 supersedes #180' "$work/out" || fail "Y: not said: $(cat "$work/out")"
# The ticket is In review again, on the new pull request, and serve does not recover it as a lost session (#285).
grep -q 'item-edit.*--single-select-option-id o3' "$GH_LOG" || fail "Y: #80 not left In review after its integrator: $(grep item-edit "$GH_LOG")"
outcome_of 80 delivered Y
once || fail "Y: serve failed: $(cat "$work/out")"
grep -q 'item-edit.*--single-select-option-id o1' "$GH_LOG" && fail "Y: #80 sent back to Ready after its integrator: $(cat "$work/out")"
grep -q '#80 was In progress' "$work/out" && fail "Y: #80 recovered after its integrator: $(cat "$work/out")"
boardx "80:In review:S:P1 next" "81:In review:S:P1 next" "82:In review:S:P1 next"
prs_reset
pr 180 feat/80-x "$sha80" dirty
green "$sha80"
session 80-opus-integrator "failed: the two sides disagree"
fresh
once || fail "Y: serve failed: $(cat "$work/out")"
[ ! -f "$FIX/closed-180" ] || fail "Y: closed a pull request the integrator did not resolve"
grep -q 'issues/180/labels.*needs-human' "$GH_LOG" || fail "Y: unresolved but not needs-human: $(grep issues "$GH_LOG")"
grep -q 'issues/80/labels.*needs-human' "$GH_LOG" || fail "Y: unresolved but not needs-human: $(grep issues "$GH_LOG")"
grep -q 'Waiting for a human.*#180' "$work/out" || fail "Y: not reported: $(cat "$work/out")"
# A conflict found by the server's rebase is the same.
prs_reset
pr 181 feat/81-x "$sha81" behind
green "$sha81"
touch "$FIX/update-conflict"
session 81-opus-integrator delivered pr:301
fresh
once || fail "Y: serve failed: $(cat "$work/out")"
grep -q '^app-81-r2 opus run=1 role=integrator$' "$CLAUDE_LOG" || fail "Y: a conflict at the rebase starts no integrator: $(cat "$CLAUDE_LOG")"
# Already resolved twice.
prs_reset
pr 182 feat/82-x-r3 "$sha82" dirty
green "$sha82"
fresh
once || fail "Y: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "Y: a third resolution started: $(cat "$CLAUDE_LOG")"
grep -q 'issues/182/labels.*needs-human' "$GH_LOG" || fail "Y: a third conflict is not needs-human"
# An integrator writes in its ticket's files: a Ready ticket whose Paths overlap waits for it (#426); a disjoint one runs.
config '{"parallel": 3}'
boardx "84:In review:S:P1 next" "85:Ready:S:P1 next" "86:Ready:S:P1 next"
paths_of 84 'src/lib/math.ts'
paths_of 85 'src/lib/math.ts'
paths_of 86 'docs/guide/**'
prs_reset
sha84=$(mkbranch feat/84-x f84.txt)
pr 184 feat/84-x "$sha84" dirty
green "$sha84"
session 84-opus-integrator delivered pr:302
for n in 85 86; do session "$n-sonnet" delivered pr; done
fresh
once || fail "Y: serve failed: $(cat "$work/out")"
grep -q '^app-84-r2 opus run=1 role=integrator$' "$CLAUDE_LOG" || fail "Y: no integrator session for #84: $(cat "$CLAUDE_LOG")"
started 85 && fail "Y: #85 started next to the integrator of #84, on the same Paths: $(cat "$CLAUDE_LOG")"
started 86 || fail "Y: the disjoint #86 did not start next to the integrator: $(cat "$CLAUDE_LOG")"
config '{}'
# YS: a pull request that another one supersedes is closed (#821), its branch kept: a chain leaves only the newest open,
# and the comment links it; one with a review is told its discussion goes on; a loop of claims closes nothing.
boardx "87:In review:S:P1 next"
prs_reset
pr 190 feat/87-x sha190 clean
PRBODY="Supersedes #190" pr 191 feat/87-x-r2 sha191 clean
PRBODY=$'Closes #87\nSupersedes #191' pr 192 feat/87-x-r3 sha192 clean
pr 193 feat/88-x sha193 clean
PRBODY="Supersedes #193" pr 194 feat/88-x-r2 sha194 clean
PRBODY="Supersedes #196" pr 195 feat/89-a sha195 clean
PRBODY="Supersedes #195" pr 196 feat/89-b sha196 clean
echo 1 >"$FIX/reviews-193"
fresh
once || fail "YS: serve failed: $(cat "$work/out")"
for n in 190 191 193; do [ -f "$FIX/closed-$n" ] || fail "YS: #$n not closed: $(grep PATCH "$GH_LOG")"; done
for n in 192 194 195 196; do [ ! -f "$FIX/closed-$n" ] || fail "YS: #$n closed: $(cat "$work/out")"; done
grep -q 'issues/190/comments.*Superseded by #192' "$GH_LOG" || fail "YS: #190 does not link the newest: $(grep comments "$GH_LOG")"
grep -q 'issues/191/comments.*Superseded by #192' "$GH_LOG" || fail "YS: #191 does not link the newest: $(grep comments "$GH_LOG")"
grep -q 'issues/193/comments.*discussion here continues on #194' "$GH_LOG" || fail "YS: #193 is not told its discussion goes on: $(grep comments "$GH_LOG")"
grep -q 'issues/190/comments.*discussion' "$GH_LOG" && fail "YS: #190 has no discussion: $(grep comments "$GH_LOG")"
grep -q 'git.*push.*--delete\|refs/heads/feat/87-x -X DELETE' "$GH_LOG" && fail "YS: a branch was deleted: $(cat "$GH_LOG")"
rm -f "$FIX/reviews-193"

fi
if want 3; then
config '{}'
# YR: main changed a file the session sandbox keeps read-only (#818). serve rebases the branch itself: clean, it pushes the
# next free -rN, opens the pull request with `Supersedes #<old>` and closes the old one, no session, no needs-human; a
# conflict is left stopped for the integrator, with the files named; a conflict in a protected path is a person's.
main_commit() { git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "$1" && git -C "$repo" push -q origin main; }
boardx "83:In review:S:P1 next"
prs_reset
sha83=$(mkbranch feat/83-x f83.txt)
gitx push -q origin "$sha83:refs/heads/feat/83-x-r2"
base78=$(gitx rev-parse origin/main)
mkdir -p "$repo/.claude"
echo '{"enabledPlugins": {"senior-mode@senior-mode": true}, "env": {"X": "1"}}' >"$repo/.claude/settings.json"
main_commit "chore: settings"
pr 283 feat/83-x "$sha83" dirty
green "$sha83"
rm -f "$FIX/pr-created"
fresh
once || fail "YR: serve failed: $(cat "$work/out")"
grep -q '^app-' "$CLAUDE_LOG" && fail "YR: a session was started for a clean rebase: $(cat "$CLAUDE_LOG")"
grep -q 'head=feat/83-x-r3' "$FIX/pr-created" || fail "YR: not pushed to the next free -rN: $(cat "$FIX/pr-created" 2>&1)"
grep -q 'Supersedes #283' "$FIX/pr-created" || fail "YR: the new pull request does not supersede the old: $(cat "$FIX/pr-created")"
git -C "$repo" ls-remote --exit-code -q origin refs/heads/feat/83-x-r3 >/dev/null || fail "YR: feat/83-x-r3 not pushed"
git -C "$repo" merge-base --is-ancestor origin/main origin/feat/83-x-r3 || fail "YR: feat/83-x-r3 is not on main"
[ -f "$FIX/closed-283" ] || fail "YR: the old pull request is not closed"
grep -q 'rebased by serve' "$work/out" || fail "YR: not said: $(cat "$work/out")"
grep -q 'issues/283/labels.*needs-human\|issues/83/labels.*needs-human' "$GH_LOG" && fail "YR: a clean rebase got needs-human: $(cat "$work/out")"
# A conflict: the rebase is left stopped for the integrator, which is told the files.
boardx "78:In review:S:P1 next"
prs_reset
gitx checkout -q -B feat/78-x "$base78"
echo branch >"$scratch/clash.txt" && gitx add clash.txt && gitx commit -q -m "feat: clash" && gitx push -q -f origin feat/78-x
sha78=$(gitx rev-parse HEAD)
echo main >"$repo/clash.txt"
main_commit "feat: clash on main"
pr 278 feat/78-x "$sha78" dirty
green "$sha78"
session 78-opus-integrator delivered pr:378
fresh
once || fail "YR: serve failed: $(cat "$work/out")"
grep -q '^app-78-r2 opus run=1 role=integrator$' "$CLAUDE_LOG" || fail "YR: a conflict starts no integrator: $(cat "$CLAUDE_LOG") $(cat "$work/out")"
grep -q 'stopped on conflicts in clash.txt' "$state/78.prompt" || fail "YR: the integrator is not told the stopped rebase: $(cat "$state/78.prompt")"
# The same conflict in a protected path: needs-human, no session.
PROT="clash.txt" config '{}'
fresh
once || fail "YR: serve failed: $(cat "$work/out")"
grep -q '^app-' "$CLAUDE_LOG" && fail "YR: a protected conflict started a session: $(cat "$CLAUDE_LOG")"
grep -q 'issues/278/comments.*protected path (clash.txt)' "$GH_LOG" || fail "YR: the protected conflict is not a person's: $(grep issues/278 "$GH_LOG")"
config '{}'
# A session that stops on the read-only file is not an environment problem: nothing is held, its pull request goes on.
boardx "79:Ready:S:P1 next"
prs_reset
PRBODY="Closes #79" pr 179 feat/79-x sha179 clean
session 79-sonnet "outgrown: error: unable to unlink old '.claude/settings.json': Read-only file system"
fresh
once || fail "YR: serve failed: $(cat "$work/out")"
grep -q '#79: the session could not write a file the sandbox keeps read-only' "$work/out" || fail "YR: not read as the read-only file: $(cat "$work/out")"
[ ! -s "$state/held" ] || fail "YR: launches are held: $(cat "$state/held")"
grep -q 'item-edit.*--single-select-option-id o3' "$GH_LOG" || fail "YR: #79 not In review: $(grep item-edit "$GH_LOG")"
grep -q 'issues/79/labels.*needs-human' "$GH_LOG" && fail "YR: #79 got needs-human: $(cat "$work/out")"
git -C "$repo" rm -q .claude/settings.json clash.txt && main_commit "chore: drop the YR files"
fi

[ "$failures" -eq 0 ] && echo "serve rebase: all cases pass"
exit "$failures"
