#!/usr/bin/env bash
# Tests for `senior-mode serve`: the merge train (spec 327 section 4, ADR 0023, #737). The pull requests that are queueable, the speculative stack on the
# base branch, the one check of its tip and its cache by tree, the entry that conflicts, a red base branch, `autonomy.train` 1 and merging off.
# Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

runs=$work/check-runs
: >"$runs"
# set_check [<command>]: the check of the repository adds to $runs the pull requests' files (f<n>.txt) of the tree it runs on, joined by +,
# then runs <command>: a line per run of `check`, whoever runs it (the base branch's head has none of them: an empty line).
set_check() {
  jq --arg c "ls | grep -E '^f[0-9]+\.txt\$' | paste -sd+ - >>$runs; ${1:-true}" '.checks = [{name: "count", run: $c}]' "$repo/.claude/senior-mode.json" >"$work/cfg.json" &&
    mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
  git -C "$repo" -c user.name=t -c user.email=t@t commit -qam "chore: count the checks" && git -C "$repo" push -q origin main
}
# sig_runs <files>: how many checks ran on a tree with those pull requests' files; runs_total: on any of them.
sig_runs() { grep -cx -- "$1" "$runs" || true; }
runs_total() { grep -c . "$runs" || true; }
# entries <jq expr>: a value of the train file.
train() { jq -r "$1" "$state/train"; }

# T: three queueable pull requests, the default autonomy.train (3): the train records the three entries in order with their
# speculative commits and trees (entry 1 on the base, entry 2 on entry 1...), and check runs once, on the tip.
config '{}'
set_check
boardx "61:In review:S:P1 next" "62:In review:S:P1 next" "63:In review:S:P1 next"
prs_reset
sha61=$(mkbranch feat/61-x f61.txt)
sha62=$(mkbranch feat/62-x f62.txt)
sha63=$(mkbranch feat/63-x f63.txt)
pr 161 feat/61-x "$sha61" clean
pr 162 feat/62-x "$sha62" clean
pr 163 feat/63-x "$sha63" clean
green "$sha61"
green "$sha62"
green "$sha63"
base=$(git -C "$repo" rev-parse origin/main)
fresh
once || fail "T: serve failed: $(cat "$work/out")"
[ "$(train '[.entries[].pr] | join(" ")')" = "161 162 163" ] || fail "T: the entries are not the three pull requests in order: $(cat "$state/train" 2>&1)"
[ "$(train '[.entries[].head] | join(" ")')" = "$sha61 $sha62 $sha63" ] || fail "T: the heads are not recorded: $(cat "$state/train" 2>&1)"
[ "$(train .base)" = "$base" ] || fail "T: the base is not the base branch's head: $(cat "$state/train" 2>&1)"
[ -n "$(train .id)" ] && [ "$(train .id)" != null ] || fail "T: no id: $(cat "$state/train" 2>&1)"
tip=$(train '.entries[-1].sha')
[ "$(git -C "$repo" rev-parse "$(train '.entries[0].sha')^")" = "$base" ] || fail "T: entry 1 is not on the base branch"
[ "$(git -C "$repo" rev-parse "$(train '.entries[1].sha')^")" = "$(train '.entries[0].sha')" ] || fail "T: entry 2 is not on entry 1"
[ "$(git -C "$repo" rev-parse "$tip^")" = "$(train '.entries[1].sha')" ] || fail "T: entry 3 is not on entry 2"
for i in 0 1 2; do
  [ "$(train ".entries[$i].tree")" = "$(git -C "$repo" rev-parse "$(train ".entries[$i].sha")^{tree}")" ] || fail "T: the tree of entry $((i + 1)) is not that of its speculative commit"
done
[ "$(git -C "$repo" ls-tree --name-only "$tip" | grep -c '^f6[123].txt$')" = 3 ] || fail "T: the tip does not hold the three pull requests"
[ "$(sig_runs 'f61.txt+f62.txt+f63.txt')" = 1 ] || fail "T: check did not run exactly once on the tip: $(cat "$runs") $(cat "$state/train.check.log" 2>&1)"
# The hourly snapshot (#423) reports the train of the poll: its id and its entries.
tail -n 1 "$state/snapshots.jsonl" 2>/dev/null | jq -e --arg id "$(train .id)" '.train.id == $id and .train.entries == 3 and .train.evicted == 0 and (.train.phase | type) == "string"' >/dev/null ||
  fail "T: the snapshot does not report the train: $(tail -n 1 "$state/snapshots.jsonl" 2>&1)"
[ "$(train .phase)" = merging ] || fail "T: a green tip is not in the merging phase: $(cat "$state/train" 2>&1)"
[ "$(train .check.state)" = success ] || fail "T: the result of the check is not kept: $(cat "$state/train" 2>&1)"
[ -z "$(find "$XDG_DATA_HOME/senior-mode/worktrees" -name 'train*' 2>/dev/null)" ] || fail "T: the train's worktree is left"
# A poll with the train in flight (the same base, the same heads) neither rebuilds it nor checks again.
prs_reset
pr 161 feat/61-x "$sha61" clean
pr 162 feat/62-x "$sha62" clean
pr 163 feat/63-x "$sha63" clean
green "$sha61"
green "$sha62"
green "$sha63"
id=$(train .id)
once || fail "T: serve failed: $(cat "$work/out")"
[ "$(train .id)" = "$id" ] || fail "T: a train in flight was rebuilt: $(cat "$state/train" 2>&1)"
[ "$(sig_runs 'f61.txt+f62.txt+f63.txt')" = 1 ] || fail "T: a train in flight was checked again"

# TC: main moves (an empty commit: another base, the same trees) and the train is rebuilt on it: its tip has a tree that was checked, so no
# check runs.
prs_reset
pr 161 feat/61-x "$sha61" clean
pr 162 feat/62-x "$sha62" clean
pr 163 feat/63-x "$sha63" clean
green "$sha61"
green "$sha62"
green "$sha63"
oldtip=$tip
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "chore: main moves"
git -C "$repo" push -q origin main
base=$(git -C "$repo" rev-parse origin/main)
rm -f "$state/train.check.log"
once || fail "TC: serve failed: $(cat "$work/out")"
[ "$(train .base)" = "$base" ] || fail "TC: the train was not rebuilt on the new head of the base branch: $(cat "$state/train" 2>&1)"
tip=$(train '.entries[-1].sha')
[ "$tip" != "$oldtip" ] || fail "TC: the rebuilt tip is the old commit"
[ "$(git -C "$repo" rev-parse "$tip^{tree}")" = "$(git -C "$repo" rev-parse "$oldtip^{tree}")" ] || fail "TC: the rebuilt tip has another tree"
[ "$(sig_runs 'f61.txt+f62.txt+f63.txt')" = 1 ] || fail "TC: check ran again on a tree it passed: $(cat "$runs")"
[ ! -e "$state/train.check.log" ] || fail "TC: check ran on a tree it passed: $(cat "$state/train.check.log")"
[ "$(train .phase)" = merging ] && [ "$(train .check.state)" = success ] || fail "TC: the cached result is not kept: $(cat "$state/train" 2>&1)"

# TR: a red tip is isolated (#421, test-serve-bisect.sh): #162 breaks the combination, so the train keeps #161 alone, merging, and
# #162 is out of it; its tree is not checked again at the next poll.
set_check '[ ! -e f62.txt ]'
prs_reset
pr 161 feat/61-x "$sha61" clean
pr 162 feat/62-x "$sha62" clean
green "$sha61"
green "$sha62"
fresh
once || fail "TR: serve failed: $(cat "$work/out")"
[ "$(sig_runs 'f61.txt+f62.txt')" = 2 ] || fail "TR: check did not run on the tip and on its confirmation: $(cat "$runs")"
[ "$(train '[.entries[].pr] | join(" ")')" = 161 ] && [ "$(train '[.evicted[].pr] | join(" ")')" = 162 ] || fail "TR: the green entry is not the train, or the culprit is not out of it: $(cat "$state/train" 2>&1)"
grep -q 'the train of #161, #162 fails its check on the tip' "$work/out" || fail "TR: the red tip is not said: $(cat "$work/out")"
prs_reset
pr 161 feat/61-x "$sha61" clean
pr 162 feat/62-x "$sha62" clean
green "$sha61"
green "$sha62"
once || fail "TR: serve failed: $(cat "$work/out")"
[ "$(sig_runs 'f61.txt+f62.txt')" = 2 ] || fail "TR: a tree that failed was checked again: $(cat "$runs")"
set_check

# TS: autonomy.train bounds the train (2 of 4 pull requests), and only a queueable pull request goes in: one whose statuses are not green
# or that is labelled needs-human is left out, the others keep their order.
boardx "61:In review:S:P1 next" "62:In review:S:P1 next" "63:In review:S:P1 next" "64:In review:S:P1 next" "65:In review:S:P1 next"
prs_reset
sha64=$(mkbranch feat/64-x f64.txt)
sha65=$(mkbranch feat/65-x f65.txt)
pr 161 feat/61-x "$sha61" clean
pr 162 feat/62-x "$sha62" clean
pr 163 feat/63-x "$sha63" clean needs-human
pr 164 feat/64-x "$sha64" clean
pr 165 feat/65-x "$sha65" clean
green "$sha61"
st "$sha62" "senior-mode/ci success" "senior-mode/review success" "senior-mode/security pending"
green "$sha63"
green "$sha64"
green "$sha65"
config '{"train": 2}'
set_check
fresh
once || fail "TS: serve failed: $(cat "$work/out")"
[ "$(train '[.entries[].pr] | join(" ")')" = "161 164" ] || fail "TS: not the first two queueable pull requests (#162 is pending, #163 needs a human): $(cat "$state/train" 2>&1)"

# TB: a pull request whose base is not the base branch is never queueable: alone, no train; with another one, a train of that one.
config '{}'
set_check
boardx "61:In review:S:P1 next" "64:In review:S:P1 next"
prs_reset
PRBASE=develop pr 161 feat/61-x "$sha61" clean
green "$sha61"
fresh
once || fail "TB: serve failed: $(cat "$work/out")"
[ ! -e "$state/train" ] || fail "TB: a pull request based on another branch formed a train: $(cat "$state/train")"
pr 164 feat/64-x "$sha64" clean
green "$sha64"
fresh
once || fail "TB: serve failed: $(cat "$work/out")"
[ "$(train '[.entries[].pr] | join(" ")')" = 164 ] || fail "TB: the stacked pull request is in the train: $(cat "$state/train" 2>&1)"

# TX: a conflicting entry leaves the train and serve_conflict starts for it; the others stay in it.
config '{}'
set_check
boardx "71:In review:S:P1 next" "72:In review:S:P1 next" "73:In review:S:P1 next"
prs_reset
sha71=$(mkbranch feat/71-x clash.txt)
sha72=$(mkbranch feat/72-x clash.txt)
sha73=$(mkbranch feat/73-x f73.txt)
pr 171 feat/71-x "$sha71" clean
pr 172 feat/72-x "$sha72" clean
pr 173 feat/73-x "$sha73" clean
green "$sha71"
green "$sha72"
green "$sha73"
session 72-opus-integrator "failed: the two sides disagree"
fresh
once || fail "TX: serve failed: $(cat "$work/out")"
[ "$(train '[.entries[].pr] | join(" ")')" = "171 173" ] || fail "TX: the conflicting entry is still in the train, or the others are not: $(cat "$state/train" 2>&1)"
grep -q '^app-72-r2 opus run=1 role=integrator$' "$CLAUDE_LOG" || fail "TX: serve_conflict did not start for #72: $(cat "$CLAUDE_LOG") $(cat "$work/out")"
[ "$(git -C "$repo" ls-tree --name-only "$(train '.entries[-1].sha')" | grep -c '^f73.txt$')" = 1 ] || fail "TX: the tip lacks the pull request after the conflict"
git -C "$repo" worktree list | grep -q '/train' && fail "TX: the train's worktree is left, with its rebase"

# TM: the base branch is red (senior-mode/ci failure on its head): no train, one alert, the hold.
config '{}' '{}' '{"webhook": "https://hooks.example/senior", "batchMinutes": 0}'
set_check
boardx "61:In review:S:P1 next" "62:In review:S:P1 next" "63:In review:S:P1 next"
prs_reset
pr 161 feat/61-x "$sha61" clean
pr 162 feat/62-x "$sha62" clean
pr 163 feat/63-x "$sha63" clean
green "$sha61"
green "$sha62"
green "$sha63"
st "$(git -C "$repo" rev-parse origin/main)" "senior-mode/ci failure"
: >"$CURL_LOG"
before=$(runs_total)
fresh
once || fail "TM: serve failed: $(cat "$work/out")"
[ ! -e "$state/train" ] || fail "TM: a train formed on a red base branch: $(cat "$state/train")"
[ "$(runs_total)" = "$before" ] || fail "TM: check ran on a red base branch"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = main-red ] || fail "TM: the red base branch is not a hold: $(cat "$work/out")"
[ "$(grep -c 'hooks.example' "$CURL_LOG")" = 1 ] || fail "TM: not one alert: $(cat "$CURL_LOG")"
# The next poll, still red: no train, and the alert is not sent again.
: >"$CURL_LOG"
once || fail "TM: serve failed: $(cat "$work/out")"
[ ! -e "$state/train" ] || fail "TM: a train formed at the next poll: $(cat "$state/train")"
[ ! -s "$CURL_LOG" ] || fail "TM: the alert was sent again: $(cat "$CURL_LOG")"
prs_reset

# TO: autonomy.train 1 forms no train (the pull request merges as before); nor does autonomy.merge false.
config '{"train": 1}'
set_check
boardx "61:In review:S:P1 next" "62:In review:S:P1 next"
pr 161 feat/61-x "$sha61" clean
pr 162 feat/62-x "$sha62" clean
green "$sha61"
green "$sha62"
fresh
once || fail "TO: serve failed: $(cat "$work/out")"
[ ! -e "$state/train" ] || fail "TO: autonomy.train 1 wrote a train file: $(cat "$state/train")"
grep -q "^pr merge 161 --rebase --match-head-commit $sha61 -R acme/app$" "$GH_LOG" || fail "TO: autonomy.train 1 does not merge as before: $(grep '^pr ' "$GH_LOG")"
config '{"merge": false}'
set_check
prs_reset
pr 161 feat/61-x "$sha61" clean
pr 162 feat/62-x "$sha62" clean
green "$sha61"
green "$sha62"
fresh
once || fail "TO: serve failed: $(cat "$work/out")"
[ ! -e "$state/train" ] || fail "TO: a train formed with autonomy.merge false: $(cat "$state/train")"
# A train left from before is dropped when the queue is off.
echo '{"id": "x", "base": "y", "phase": "merging", "entries": []}' >"$state/train"
config '{"train": 1}'
once || fail "TO: serve failed: $(cat "$work/out")"
[ ! -e "$state/train" ] || fail "TO: a train file is left with autonomy.train 1"

[ "$failures" -eq 0 ] && echo "serve train: all cases pass"
exit "$failures"
