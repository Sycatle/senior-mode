#!/usr/bin/env bash
# Tests for `senior-mode serve`: recovery and state. The recovery after a crash, the batches, the state files cut in half, the reconciliation
# from GitHub, the hourly snapshot, the install plan of the probe. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

# M: recovery (#272). After a crash, a ticket serve launched that is still In progress with no live session goes
# back to Ready (a second poll then picks it again), or gets needs-human once autonomy.maxConsecutiveFailures
# recoveries are used up. A live session, a ticket serve already read the end of (its record is newer than its
# script), a ticket that waits for a human and one serve never launched are left alone.
config '{"maxConsecutiveFailures": 3}'
items="[]"
for n in 90 91 92 93 94 95 96; do fitem "$n" "In progress" '[]' "x"; done
items=$(jq -c 'map(if .content.number == 93 then .content.labels.nodes = [{name: "needs-human"}] else . end)' <<<"$items")
fboard
fresh
mkdir -p "$state"
for n in 90 91 92 93 94 96; do echo '#!/usr/bin/env bash' >"$state/$n.sh"; done
echo 4999999 >"$state/90.pgid"
setsid sleep 60 &
live=$!
echo "$live" >"$state/91.pgid"
echo 4999998 >"$state/92.pgid"
echo '{}' >"$state/92.json"
touch -d '2 minutes ago' "$state/92.sh"
echo 4999997 >"$state/93.pgid"
echo 0 >"$state/94.exit"
echo 4999996 >"$state/96.pgid"
echo 2 >"$state/96.recovered"
once || fail "M: serve failed: $(cat "$work/out")"
kill "$live" 2>/dev/null
grep -q 'item-edit.*--single-select-option-id o1' "$GH_LOG" || fail "M: nothing set back to Ready: $(cat "$GH_LOG")"
[ "$(grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG")" = 3 ] || fail "M: not exactly #90, #94 and #92 set Ready: $(grep item-edit "$GH_LOG")"
# #92: its end was read (#820), but nothing carries it, no pull request and no branch: the poll puts it back to Ready.
grep -q 'serve: #92: In progress with no open pull request and no branch; back to Ready' "$work/out" || fail "M: #92 not repaired: $(cat "$work/out")"
grep -q 'issues/90' "$GH_LOG" || fail "M: #90 (session gone) not recovered: $(cat "$GH_LOG")"
grep -q 'issues/94' "$GH_LOG" || fail "M: #94 (session ended unread) not recovered: $(cat "$GH_LOG")"
for n in 91 93 95; do grep -q "issues/$n/" "$GH_LOG" && fail "M: #$n was touched: $(cat "$GH_LOG")"; done
[ "$(cat "$state/90.recovered")" = 1 ] || fail "M: recovery not counted: $(cat "$state/90.recovered" 2>&1)"
grep -q 'issues/96/labels.*needs-human' "$GH_LOG" || fail "M: #96 not needs-human at the breaker count: $(cat "$GH_LOG")"
grep -q 'issues/96/comments.*needs a human' "$GH_LOG" || fail "M: #96 not commented: $(cat "$GH_LOG")"
grep -q 'recover' "$work/out" || fail "M: recovery not said: $(cat "$work/out")"

# N: a batch session lost in a crash puts every ticket of the batch back to Ready (#263).
config '{"maxConsecutiveFailures": 3}'
items="[]"
for n in 97 98; do fitem "$n" "In progress" '[]' "x"; done
fboard
fresh
mkdir -p "$state"
echo '#!/usr/bin/env bash' >"$state/97.sh"
echo 4999995 >"$state/97.pgid"
echo "97 98" >"$state/97.batch"
once || fail "N: serve failed: $(cat "$work/out")"
[ "$(grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG")" = 2 ] || fail "N: #97 and #98 not both set Ready: $(grep item-edit "$GH_LOG")"
grep -q '#98 was In progress' "$work/out" || fail "N: #98 of the batch not recovered: $(cat "$work/out")"

# AZ: a batch that fails, or that its pull request narrows, leaves no ticket In progress or In review with no branch and no
# pull request (#820). A halted batch (a session that timed out) puts every ticket back to Ready, held by needs-human.
saved_fields=$fields
fields=$(jq '. + {Paths: {id: "F_PA"}}' <<<"$fields")
config '{"sessionTimeout": 1}'
board 94 95
paths_of 94 'src/a/**'
paths_of 95 'src/a/x.ts'
session 94-sonnet "" "" hang
fresh
mkdir -p "$state" && echo 1 >"$state/94.resumed"
SENIOR_MODE_TIMEOUT_UNIT=1 once || fail "AZ: serve failed: $(cat "$work/out")"
for n in 94 95; do
  grep -q "issues/$n/labels.*needs-human" "$GH_LOG" || fail "AZ: #$n of the failed batch is not needs-human: $(grep "issues/$n" "$GH_LOG")"
  grep -q "issues/$n/comments" "$GH_LOG" || fail "AZ: #$n has no comment with the reason: $(grep "issues/$n" "$GH_LOG")"
done
grep -q 'the Status is back to Ready' "$GH_LOG" || fail "AZ: the comment does not say the Status is back to Ready"
grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG" | grep -qx 2 || fail "AZ: the failed batch is not back to Ready: $(grep item-edit "$GH_LOG")"
# A batch pull request that closes only the lead: the other ticket goes back to Ready with a comment that names the pull request.
config '{"parallel": 1}'
board 96 97
paths_of 96 'src/a/**'
paths_of 97 'src/a/x.ts'
session 96-sonnet "" pr
printf '#96 delivered\n#97 delivered\n' >"$FIX/outcome-96"
printf 'Closes #96\n' >"$FIX/pr-body-96"
fresh
once || fail "AZ: serve failed: $(cat "$work/out")"
grep -q 'issues/97/comments.*#196' "$GH_LOG" || fail "AZ: #97 left out of the pull request has no comment naming it: $(grep issues/97 "$GH_LOG")"
grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG" | grep -qx 1 || fail "AZ: #97 not back to Ready: $(grep item-edit "$GH_LOG")"
[ "$(cat "$state/96.batch")" = 96 ] || fail "AZ: the batch keeps #97: $(cat "$state/96.batch")"
jq -e '.outcome == "narrowed"' "$state/97.json" >/dev/null || fail "AZ: #97 not recorded as narrowed: $(cat "$state/97.json" 2>&1)"
outcome_of 96 delivered AE
# A pull request that closes all of them leaves the batch whole.
printf 'Closes #96\nCloses #97\n' >"$FIX/pr-body-96"
fresh
once || fail "AZ: serve failed: $(cat "$work/out")"
[ "$(cat "$state/96.batch")" = "96 97" ] || fail "AZ: a pull request that closes both narrowed the batch: $(cat "$state/96.batch")"
grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG" | grep -qx 0 || fail "AZ: a ticket of a whole batch went back to Ready"
rm -f "$FIX/outcome-96" "$FIX/pr-body-96"
fields=$saved_fields
# The poll repairs the drift of a ticket serve launched: In review, its end read, no pull request, no branch, no merged
# pull request. One with a pull request that closes it, or with a branch, is left alone.
config '{}'
items="[]"
for n in 86 87 88 89; do fitem "$n" "In review" '[]' "x"; done
fboard
fresh
mkdir -p "$state"
for n in 86 87 88 89; do echo '{}' >"$state/$n.json"; done
git -C "$repo" branch -q fix/88-x
echo '[{"number": 300, "head": {"ref": "feat/200-y", "sha": "s"}, "body": "Closes #87", "labels": []}]' >"$FIX/open-prs.json"
once || fail "AZ: serve failed: $(cat "$work/out")"
grep -q 'serve: #86: In review with no open pull request and no branch; back to Ready' "$work/out" || fail "AZ: #86 not repaired: $(cat "$work/out")"
grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG" | grep -qx 2 || fail "AZ: not exactly #86 and #89 repaired: $(grep item-edit "$GH_LOG")"
grep -q 'serve: #87' "$work/out" && fail "AZ: #87, carried by a pull request that closes it, was repaired"
grep -q 'serve: #88' "$work/out" && fail "AZ: #88, which has a branch, was repaired"
git -C "$repo" branch -q -D fix/88-x
rm -f "$FIX/open-prs.json"

# AE: the state files (spec 373 section 3). A serve.pid of a process that is not a serve (a reused pid) is replaced; a
# serve that runs refuses the second (G). Files cut to half, as a power cut leaves them without the atomic write, are set
# aside as <file>.corrupt-<epoch> once, the default applies, and the ticket still ends delivered.
config '{}'
board 98
session 98-sonnet delivered pr
fresh
mkdir -p "$state"
sleep 60 &
stale=$!
echo "$stale" >"$state/serve.pid"
half() { local n; n=$(wc -c <"$1"); head -c $((n / 2)) "$1" >"$1.half" && mv "$1.half" "$1"; }
jq -nc '{cause: "deps", since: 1800000000, probe: "expensive", nextProbe: 1900000000, detail: "npm install failed"}' >"$state/held"
echo "0123456789abcdef 98" >"$state/queued-300"
echo "1" >"$state/rounds-98"
echo "sonnet" >"$state/98.model"
echo "1800000000 ticket" >"$state/launches"
echo "1800000001 ticket" >>"$state/launches"
for f in held queued-300 rounds-98 98.model; do half "$state/$f"; done
half "$state/launches"
once || fail "AE: serve failed on cut files: $(cat "$work/out")"
kill "$stale" 2>/dev/null || true
grep -q 'already runs' "$work/out" && fail "AE: a pid that is not a serve stopped it: $(cat "$work/out")"
outcome_of 98 delivered AE
for f in held queued-300; do
  [ "$(find "$state" -name "$f.corrupt-*" | wc -l)" -eq 1 ] || fail "AE: $f was not set aside: $(ls "$state")"
  [ ! -e "$state/$f" ] || fail "AE: $f is still there"
done
[ "$(grep -c 'held could not be read' "$work/out")" -eq 1 ] || fail "AE: the cut hold is not said once: $(cat "$work/out")"
SENIOR_MODE_NOW=1800000030 once || fail "AE: serve failed on the next poll: $(cat "$work/out")"
grep -q 'could not be read' "$work/out" && fail "AE: a file set aside is said again: $(cat "$work/out")"
# A temporary file of a write that a kill cut stays out of the way and is removed at the next start.
echo partial >"$state/limit-until.tmp.4999990"
echo "done" >"$state/held.tmp.$$"
once || fail "AE: serve failed: $(cat "$work/out")"
[ ! -e "$state/limit-until.tmp.4999990" ] || fail "AE: the temporary file of a dead writer is left"
[ -e "$state/held.tmp.$$" ] || fail "AE: the temporary file of a live writer was removed"
rm -f "$state/held.tmp.$$"

# AF2: a session that wrote `delivered` and ended while serve was down is read at the next start: the ticket goes In
# review (o3), not back to Ready (o1).
config '{}'
items="[]"
fitem 101 "In progress" '[]' "x"
fboard
fresh
mkdir -p "$state"
echo '#!/usr/bin/env bash' >"$state/101.sh"
jq -nc '{ticket: 101, role: "ticket", model: "sonnet", branch: "feat/101-x", worktree: "/nonexistent", cwd: "", batch: "", pr: "", sha: "", started: 1799999000}' >"$state/101.meta"
echo 4999994 >"$state/101.pgid"
echo 0 >"$state/101.exit"
echo delivered >"$state/101.outcome"
echo '[{"number": 201, "author_association": "OWNER", "head": {"sha": "sha101"}, "labels": []}]' >"$FIX/pulls-101"
once || fail "AF2: serve failed: $(cat "$work/out")"
grep -q 'item-edit.*--single-select-option-id o3' "$GH_LOG" || fail "AF2: the delivered ticket is not In review: $(grep item-edit "$GH_LOG")"
grep -q 'item-edit.*--single-select-option-id o1' "$GH_LOG" && fail "AF2: the delivered ticket went back to Ready"
outcome_of 101 delivered AF2
grep -q 'taking over' "$work/out" || fail "AF2: the take-over is not said: $(cat "$work/out")"

# AF3: the serve dir deleted. The ticket In progress whose worktree holds serve's marker and where nothing runs goes back
# to Ready; the one In review is left to the pull request logic, nothing is done to it here.
config '{}'
items="[]"
fitem 102 "In progress" '[]' "x"
fitem 103 "In review" '[]' "x"
fboard
fresh
git -C "$repo" worktree add -q -b feat/102-x "$work/wt102" main
git -C "$work/wt102" rev-parse --absolute-git-dir | { read -r gd; echo 102 >"$gd/senior-mode-session"; }
once || fail "AF3: serve failed: $(cat "$work/out")"
grep -q 'issues/102' "$GH_LOG" || fail "AF3: #102 (worktree with the marker, no serve dir) not recovered: $(cat "$GH_LOG")"
[ "$(grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG")" = 1 ] || fail "AF3: not exactly #102 set Ready: $(grep item-edit "$GH_LOG")"
grep 'issues/103/' "$GH_LOG" | grep -vq worker && fail "AF3: #103, In review, was touched: $(cat "$GH_LOG")"
git -C "$repo" worktree remove --force "$work/wt102" 2>/dev/null
git -C "$repo" branch -D feat/102-x >/dev/null 2>&1

# AF4: a pull request MERGED whose ticket is In review (serve died after the merge): the next poll sets it Done, with no
# queued-<pr> file, and says so once.
config '{}'
items="[]"
fitem 104 "In review" '[]' "x"
fboard
echo '[{"number": 204, "headRefName": "feat/104-x", "body": "Closes #104"}]' >"$FIX/merged-prs"
fresh
once || fail "AF4: serve failed: $(cat "$work/out")"
grep -q 'item-edit.*--single-select-option-id o4' "$GH_LOG" || fail "AF4: #104 not set Done: $(cat "$GH_LOG")"
[ ! -e "$state/queued-204" ] || fail "AF4: a queued file appeared"
# An open pull request for the same ticket (a follow-up) keeps it In review.
echo '[{"number": 205, "head": {"ref": "feat/104-y", "sha": "sha205"}, "author_association": "OWNER", "labels": [], "mergeable_state": "clean"}]' >"$FIX/open-prs.json"
once || fail "AF4: serve failed: $(cat "$work/out")"
grep -q 'item-edit.*--single-select-option-id o4' "$GH_LOG" && fail "AF4: a ticket with an open pull request was set Done"
rm -f "$FIX/merged-prs" "$FIX/open-prs.json"

# AF5: a pushed branch with commits, `delivered` and no pull request: serve opens one, and only one when its end is read
# twice (the second read is the one of a serve that died after the pull request was opened).
config '{}'
board 105
session 105-sonnet delivered "" "" commit
fresh
rm -f "$FIX/pr-created" "$FIX/pulls-105"
once || fail "AF5: serve failed: $(cat "$work/out")"
[ "$(grep -c . "$FIX/pr-created" 2>/dev/null)" = 1 ] || fail "AF5: not exactly one pull request opened: $(cat "$FIX/pr-created" 2>&1)"
grep -q 'Closes #105' "$FIX/pr-created" || fail "AF5: the pull request does not close the ticket: $(cat "$FIX/pr-created")"
git -C "$work/github.com/acme/app.git" rev-parse -q --verify refs/heads/feat/105-ticket-105 >/dev/null ||
  [ -n "$(git -C "$work/github.com/acme/app.git" branch --list 'feat/105-*')" ] || fail "AF5: the branch was not pushed"
items="[]"
fitem 105 "In progress" '[]' "x"
fboard
rm -f "$state/105.json"
once || fail "AF5: serve failed on the second read: $(cat "$work/out")"
[ "$(grep -c . "$FIX/pr-created")" = 1 ] || fail "AF5: a second pull request was opened: $(cat "$FIX/pr-created")"
outcome_of 105 delivered AF5

# AF: the hourly snapshot (#423): one JSON line in snapshots.jsonl the first poll and then once an hour, with the sessions
# running, the free slots, the Ready tickets that could run, and null where nothing is known (no train, no quota band).
config '{"parallel": 2}'
board 10 11 12
session 10-sonnet delivered pr
session 11-sonnet delivered pr
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AF: serve failed: $(cat "$work/out")"
snaps="$state/snapshots.jsonl"
[ "$(awk 'END { print NR }' "$snaps" 2>/dev/null)" = 1 ] || fail "AF: no snapshot at the first poll: $(cat "$snaps" 2>&1)"
jq -e '.at == 1800000000 and .running == 2 and .free == 0 and .runnable == 1 and .train == null and .band == null and .held == null and (.started | type) == "number"' "$snaps" >/dev/null ||
  fail "AF: snapshot fields: $(cat "$snaps")"
jq -e 'has("leases") and has("mainCi") and has("drift")' "$snaps" >/dev/null || fail "AF: snapshot lacks leases, mainCi or drift: $(cat "$snaps")"
[ "$(cat "$state/snapshot-at")" = 1800000000 ] || fail "AF: the time of the snapshot is not kept: $(cat "$state/snapshot-at" 2>&1)"
SENIOR_MODE_NOW=1800001800 once || fail "AF: serve failed: $(cat "$work/out")"
[ "$(awk 'END { print NR }' "$snaps")" = 1 ] || fail "AF: a second snapshot within the hour: $(cat "$snaps")"
# A train left from a run with the merge queue on is dropped while the queue is off (#737): the snapshot reports none. The
# snapshot of a real train is in test-serve-train.sh (T).
echo '{"id": "t1", "phase": "checking", "entries": [{"pr": 1}, {"pr": 2}], "evicted": [{"pr": 3}]}' >"$state/train"
echo 'reserve 72%' >"$state/band"
printf '%s\nthe breaker tripped\n' "$((1800003600 + 99999))" >"$state/paused"
SENIOR_MODE_NOW=1800003600 once || fail "AF: serve failed: $(cat "$work/out")"
[ "$(awk 'END { print NR }' "$snaps")" = 2 ] || fail "AF: no snapshot an hour later: $(cat "$snaps")"
tail -n 1 "$snaps" | jq -e '.at == 1800003600 and .train == null and .band == "reserve 72%" and .held == "paused"' >/dev/null ||
  fail "AF: train, band or hold not in the snapshot: $(tail -n 1 "$snaps")"

# PK: serve installs like start does (#554, spec 325 section 8.1): the base probe runs the install plan, the root's command and
# one per Go module, each in its directory; a module that fails to install turns the probe red. With no packages the root
# command runs alone, as before.
packages_config() { # <root install> <module a install> <module b install>
  config '{}'
  mkdir -p "$repo/svc/a" "$repo/svc/b"
  echo "module a" >"$repo/svc/a/go.mod"
  echo "module b" >"$repo/svc/b/go.mod"
  jq --arg r "$1" --arg a "$2" --arg b "$3" '.commands.install = $r
    | .packages = {".": {preset: "go", commands: {install: $r}}, "svc/a": {preset: "go", commands: {install: $a}}, "svc/b": {preset: "go", commands: {install: $b}}}' \
    "$repo/.claude/senior-mode.json" >"$work/cfg.json" && mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
  git -C "$repo" add -A
  git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: packages"
  git -C "$repo" push -q origin main
  fresh
  mkdir -p "$state"
  jq -nc '{cause: "deps", since: 1799999000, probe: "expensive", nextProbe: 1799999500, detail: "the install command fails"}' >"$state/held"
  : >"$work/installs"
}
board
packages_config "echo root \$(basename \$PWD) >>$work/installs" "echo a \$(basename \$PWD) >>$work/installs" "echo b \$(basename \$PWD) >>$work/installs"
SENIOR_MODE_NOW=1800000000 once || fail "PK: serve failed: $(cat "$work/out")"
[ "$(tr '\n' ';' <"$work/installs")" = "root probe-env;a a;b b;" ] || fail "PK: the probe did not install the root and each module in its directory: $(cat "$work/installs")"
[ ! -e "$state/held" ] || fail "PK: a green install plan kept the hold: $(cat "$state/held")"
packages_config "echo root >>$work/installs" "echo a >>$work/installs; exit 1" "echo b >>$work/installs"
SENIOR_MODE_NOW=1800000000 once || fail "PK: serve failed: $(cat "$work/out")"
[ -s "$state/held" ] || fail "PK: a module that fails to install did not turn the probe red: $(cat "$work/out")"
config '{}'
jq --arg r "echo root >>$work/installs" '.commands.install = $r' "$repo/.claude/senior-mode.json" >"$work/cfg.json" && mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
git -C "$repo" -c user.name=t -c user.email=t@t commit -qam "chore: install command"
git -C "$repo" push -q origin main
fresh
mkdir -p "$state"
jq -nc '{cause: "deps", since: 1799999000, probe: "expensive", nextProbe: 1799999500, detail: "x"}' >"$state/held"
: >"$work/installs"
SENIOR_MODE_NOW=1800000000 once || fail "PK: serve failed: $(cat "$work/out")"
[ "$(cat "$work/installs")" = "root" ] || fail "PK: without packages the root command did not run once: $(cat "$work/installs")"

[ "$failures" -eq 0 ] && echo "serve recovery: all cases pass"
exit "$failures"
