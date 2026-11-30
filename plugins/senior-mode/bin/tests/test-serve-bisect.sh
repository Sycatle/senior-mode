#!/usr/bin/env bash
# Tests for `senior-mode serve`: the isolation of a red train (spec 327 section 4, #421). A red tip is bisected over the prefixes of
# the train: the culprit gets the combination log and a fix round, the pull requests before it stay in the train, a red base
# branch is not blamed on the pull request, a failure that does not reproduce is a flaky check. Offline, with the stubs of
# lib/serve-fixture.sh and a stubbed `check` (the command of the repository, which counts its runs).
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

runs=$work/check-runs
: >"$runs"
# set_check [<command>]: the check of the repository adds to $runs the pull requests' files (f<n>.txt) of the tree it runs on, joined by +,
# then runs <command>: a line per run of `check`, whoever runs it, counted from the last set_check.
set_check() {
  : >"$runs"
  jq --arg c "ls | grep -E '^f[0-9]+\.txt\$' | paste -sd+ - >>$runs; ${1:-true}" '.checks = [{name: "count", run: $c}] | .bestOf.n = 1' "$repo/.claude/senior-mode.json" >"$work/cfg.json" &&
    mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
  git -C "$repo" -c user.name=t -c user.email=t@t commit -qam "chore: count the checks" && git -C "$repo" push -q origin main
}
# sig_runs <files>: how many checks ran on a tree with those pull requests' files; runs_total: on any of them.
sig_runs() { grep -cx -- "$1" "$runs" || true; }
runs_total() { grep -c . "$runs" || true; }
train() { jq -r "$1" "$state/train"; }
# nh <number>...: is each issue or pull request labelled needs-human in this poll?
nh() { local n; for n in "$@"; do grep -q "issues/$n/labels -f labels\[\]=needs-human" "$GH_LOG" || return 1; done; }
# any_nh <number>...: is one of them?
any_nh() { local n; for n in "$@"; do ! nh "$n" || return 0; done; return 1; }

config '{}'
boardx "61:In review:S:P1 next" "62:In review:S:P1 next" "63:In review:S:P1 next" "64:In review:S:P1 next"
sha61=$(mkbranch feat/61-x f61.txt)
sha62=$(mkbranch feat/62-x f62.txt)
sha63=$(mkbranch feat/63-x f63.txt)
sha64=$(mkbranch feat/64-x f64.txt)
# open3 / open4: the open pull requests (three or four), every status green.
open3() {
  prs_reset
  pr 161 feat/61-x "$sha61" clean
  pr 162 feat/62-x "$sha62" clean
  pr 163 feat/63-x "$sha63" clean
  green "$sha61"
  green "$sha62"
  green "$sha63"
}
open4() {
  open3
  pr 164 feat/64-x "$sha64" clean
  green "$sha64"
}

# BA: three pull requests, the third breaks the combination (the check fails where f63.txt is). The tip is red; the bisection
# checks the prefix of two entries (green) and the tip again (red): two runs. The third is the culprit: the first two stay in the
# train (merging) and the culprit is out of it. #161 merges now; #163 gets the combination log and its ticket session resumes.
config '{"parallel": 2}'
set_check '[ ! -e f63.txt ]'
open3
session 63-sonnet-ticket delivered pr
fresh
once || fail "BA: serve failed: $(cat "$work/out")"
[ "$(sig_runs 'f61.txt+f62.txt+f63.txt')" = 2 ] || fail "BA: the tip was not checked twice (the run and the confirmation): $(cat "$runs")"
[ "$(sig_runs 'f61.txt+f62.txt')" = 1 ] || fail "BA: the prefix of two entries was not checked once: $(cat "$runs")"
[ "$(sig_runs 'f61.txt')" = 0 ] || fail "BA: the prefix of one entry was checked: $(cat "$runs")"
[ "$(runs_total)" = 3 ] || fail "BA: not three runs in all (the tip, then 2 for the bisection): $(cat "$runs")"
[ "$(train '[.entries[].pr] | join(" ")')" = "161 162" ] || fail "BA: the train does not keep the two green entries: $(cat "$state/train" 2>&1)"
[ "$(train .phase)" = merging ] && [ "$(train .check.state)" = success ] || fail "BA: the green prefix is not in the merging phase: $(cat "$state/train" 2>&1)"
[ "$(train '[.evicted[].pr] | join(" ")')" = 163 ] || fail "BA: the culprit is not recorded as evicted: $(cat "$state/train" 2>&1)"
[ "$(git -C "$repo" ls-tree --name-only "$(train '.entries[-1].sha')" | grep -c '^f63.txt$')" = 0 ] || fail "BA: the tip of the train still holds the culprit"
grep -q 'issues/163/comments' "$GH_LOG" || fail "BA: the culprit got no comment: $(cat "$GH_LOG")"
grep -q 'combination' "$GH_LOG" || fail "BA: the comment has no combination log: $(cat "$GH_LOG")"
grep -q 'issues/16[12]/comments' "$GH_LOG" && fail "BA: a pull request that is not the culprit got a comment"
any_nh 161 162 163 61 62 63 && fail "BA: needs-human on the first round"
grep -q '^app-63 sonnet run=1 role=ticket$' "$CLAUDE_LOG" || fail "BA: the ticket session of the culprit did not resume: $(cat "$CLAUDE_LOG") $(cat "$work/out")"
grep -q 'round 1 of 2' "$state/63.prompt" || fail "BA: the prompt does not say the round: $(cat "$state/63.prompt" 2>&1)"
[ "$(cat "$state/rounds-63" 2>&1)" = 1 ] || fail "BA: the round is not counted with the fix rounds of serve_changes: $(cat "$state/rounds-63" 2>&1)"
grep -q "^pr merge 161 --rebase --match-head-commit $sha61 -R acme/app$" "$GH_LOG" || fail "BA: #161 did not merge: $(grep '^pr ' "$GH_LOG")"
grep -q '^pr merge 163 ' "$GH_LOG" && fail "BA: the culprit merged"
# The next poll: #162 merges after #161, the next train is built without the culprit (its head is the one that broke the train),
# and the culprit, whose session ended without a push, resumes for the round 2.
open3
merged 161
once || fail "BA: serve failed: $(cat "$work/out")"
[ "$(train '[.entries[].pr] | join(" ")')" = 162 ] || fail "BA: the next train is not rebuilt without the culprit: $(cat "$state/train" 2>&1)"
[ "$(sig_runs 'f62.txt')" = 1 ] || fail "BA: the next train was not checked: $(cat "$runs")"
grep -q "^pr merge 162 --rebase --match-head-commit $sha62 -R acme/app$" "$GH_LOG" || fail "BA: #162 did not merge: $(grep '^pr ' "$GH_LOG")"
grep -q '^pr merge 163 ' "$GH_LOG" && fail "BA: the culprit merged at the next poll"
[ "$(cat "$state/rounds-63" 2>&1)" = 2 ] || fail "BA: the second round did not start: $(cat "$state/rounds-63" 2>&1)"
grep -q 'round 2 of 2' "$state/63.prompt" || fail "BA: the prompt does not say the round 2: $(cat "$state/63.prompt" 2>&1)"
# After two rounds the culprit, still in the way, gets needs-human, on its pull request and its ticket.
open3
merged 161
merged 162
once || fail "BA: serve failed: $(cat "$work/out")"
nh 163 63 || fail "BA: no needs-human after two rounds: $(cat "$GH_LOG")"
[ ! -s "$CLAUDE_LOG" ] || fail "BA: a third round started: $(cat "$CLAUDE_LOG")"
grep -q '^pr merge 163 ' "$GH_LOG" && fail "BA: the culprit merged after its rounds"

# BB: the culprit is in the middle of four: the bisection narrows to it in two runs (the prefixes of two, then of one entry), the
# tip is not checked again; the entries after the culprit are neither blamed nor in the train (they form the next one).
config '{"train": 4}'
set_check '[ ! -e f62.txt ]'
open4
session 62-sonnet-ticket delivered pr
fresh
once || fail "BB: serve failed: $(cat "$work/out")"
[ "$(sig_runs 'f61.txt+f62.txt+f63.txt+f64.txt')" = 1 ] || fail "BB: the tip was checked more than once: $(cat "$runs")"
[ "$(sig_runs 'f61.txt+f62.txt')" = 1 ] && [ "$(sig_runs 'f61.txt')" = 1 ] || fail "BB: not the prefixes of two and of one entry: $(cat "$runs")"
[ "$(runs_total)" = 3 ] || fail "BB: not three runs in all: $(cat "$runs")"
[ "$(train '[.entries[].pr] | join(" ")')" = 161 ] || fail "BB: the train is not the entry before the culprit: $(cat "$state/train" 2>&1)"
[ "$(train '[.evicted[].pr] | join(" ")')" = 162 ] || fail "BB: the culprit is not #162: $(cat "$state/train" 2>&1)"
grep -q 'issues/162/comments' "$GH_LOG" || fail "BB: the culprit got no comment"
{ grep -q 'issues/16[34]/comments' "$GH_LOG" || any_nh 163 164 63 64; } && fail "BB: an entry after the culprit was blamed"
grep -q '^app-62 sonnet run=1 role=ticket$' "$CLAUDE_LOG" || fail "BB: the ticket session of the culprit did not resume: $(cat "$CLAUDE_LOG")"
grep -q '^app-6[34] ' "$CLAUDE_LOG" && fail "BB: a session for an entry after the culprit"

# BC: a train of one pull request whose check is red while senior-mode/ci of the base branch is failure as well (the check run
# sets it): the queue reports that the base branch is red, holds the launches (main-red) and raises one alert; the pull request
# is not blamed.
config '{}' '{}' '{"webhook": "https://hooks.example/senior", "batchMinutes": 0}'
set_check 'printf "senior-mode/ci failure\n" >"$FIX/status-$(git rev-parse origin/main)"; false'
prs_reset
pr 161 feat/61-x "$sha61" clean
green "$sha61"
: >"$CURL_LOG"
fresh
once || fail "BC: serve failed: $(cat "$work/out")"
[ "$(runs_total)" = 1 ] || fail "BC: the check ran more than once on a red base branch: $(cat "$runs")"
grep -q 'main is red' "$work/out" || fail "BC: \"main is red\" is not said: $(cat "$work/out")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = main-red ] || fail "BC: no environment pause: $(cat "$state/held" 2>&1) $(cat "$work/out")"
[ "$(grep -c 'hooks.example' "$CURL_LOG")" = 1 ] || fail "BC: not one alert: $(cat "$CURL_LOG")"
[ ! -e "$state/train" ] || fail "BC: the train is kept: $(cat "$state/train")"
{ grep -q 'issues/161/comments' "$GH_LOG" || any_nh 161 61; } && fail "BC: the pull request was blamed: $(cat "$GH_LOG")"
[ ! -s "$CLAUDE_LOG" ] || fail "BC: a session started: $(cat "$CLAUDE_LOG")"
rm -f "$FIX/status-$(git -C "$repo" rev-parse origin/main)"

# BD: the tip is red once and every prefix is green, tip included, when checked again: the failure does not reproduce. The train is
# rebuilt once, nobody is blamed, the event is logged as a flaky check. The same train red again with the same outcome goes to
# needs-human, every pull request of it. (The merges fail, so that the pull requests stay as they are.)
config '{}'
set_check "n=\$(grep -c . $runs); [ \$n -ne 1 ] && [ \$n -ne 4 ]"
open3
touch "$FIX/merge-fails"
fresh
once || fail "BD: serve failed: $(cat "$work/out")"
[ "$(runs_total)" = 3 ] || fail "BD: not the tip, the prefix of two entries and the tip again: $(cat "$runs")"
grep -q 'flaky check' "$work/out" || fail "BD: the flaky check is not logged: $(cat "$work/out")"
[ ! -e "$state/train" ] || fail "BD: the train is kept after a flaky check: $(cat "$state/train")"
{ grep -q 'issues/16[123]/comments' "$GH_LOG" || any_nh 161 162 163 61 62 63; } && fail "BD: a pull request was blamed for a flaky check: $(cat "$GH_LOG")"
[ ! -s "$CLAUDE_LOG" ] || fail "BD: a session started: $(cat "$CLAUDE_LOG")"
once || fail "BD: serve failed: $(cat "$work/out")"
[ "$(runs_total)" = 5 ] || fail "BD: the rebuilt train was not checked (its tip, then the tip again): $(cat "$runs")"
for p in 161 162 163; do
  nh "$p" "$((p - 100))" || fail "BD: #$p is not needs-human after a second flaky check: $(cat "$GH_LOG")"
done
[ ! -s "$CLAUDE_LOG" ] || fail "BD: a session started: $(cat "$CLAUDE_LOG")"
[ ! -e "$state/train" ] || fail "BD: the train is kept after the second flaky check"

[ "$failures" -eq 0 ] && echo "serve bisect: all cases pass"
exit "$failures"
