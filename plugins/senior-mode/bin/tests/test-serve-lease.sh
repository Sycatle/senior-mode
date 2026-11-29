#!/usr/bin/env bash
# Tests for `senior-mode serve`: the ticket leases (spec 327 section 8, ADR 0023, #767). A worker claims `ticket-<n>` before it
# starts a ticket and releases it when the ticket ends; the tickets with a valid lease on any machine are the ones that "run" for
# Paths; a worker with a clock off claims nothing; serve.leaseTtl under three poll intervals stops serve. Offline, with the stubs
# of lib/serve-fixture.sh: gh serves the refs of the git database from $GH_SERVER (lib/gh-git-stub.sh), one server for every
# worker; SENIOR_MODE_WORKER names the worker of a call.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

lib=$(dirname "$cli")/lib
lease_ref() { echo "$GH_SERVER/refs/refs_senior-mode_leases_ticket-$1"; }
# lease_of <ticket> <field>: a field of the lease commit (empty when there is no lease).
lease_of() {
  [ -e "$(lease_ref "$1")" ] || return 0
  jq -r ".message | fromjson | .$2" "$GH_SERVER/obj/$(cat "$(lease_ref "$1")")"
}
# lease_as <worker> <function> <args>...: a function of the lease module, run in the repository as that worker.
lease_as() {
  local w=$1
  shift
  (cd "$repo" && SENIOR_MODE_WORKER=$w bash -c '. "$1/common.sh"; . "$1/lease.sh"; shift; "$@"' _ "$lib" "$@")
}
lease_reset() { rm -f "$GH_SERVER"/refs/* "$GH_SERVER/log" "$GH_SERVER/now"; }
# wonce <worker>: one poll of serve as that worker.
wonce() { local w=$1; shift; SENIOR_MODE_WORKER=$w once "$@"; }
unset SENIOR_MODE_WORKER

# A: a worker claims the ticket before anything is started, and Status becomes In progress only after the claim. The worker is
# serve.worker; the label worker:<name> mirrors the lease.
config '{"parallel": 1}' '{"worker": "zed"}'
board 10
session 10-sonnet delivered pr
lease_reset
fresh
once || fail "A: serve failed: $(cat "$work/out")"
started 10 || fail "A: no session for #10: $(cat "$work/out")"
[ "$(lease_of 10 worker)" = zed ] && [ "$(lease_of 10 reason)" = claim ] || fail "A: #10 is not leased by zed: $(lease_of 10 worker) $(lease_of 10 reason)"
claim_at=$(grep -n 'git/refs ' "$GH_LOG" | head -n 1 | cut -d: -f1)
status_at=$(grep -n 'item-edit.*--single-select-option-id o2' "$GH_LOG" | head -n 1 | cut -d: -f1)
{ [ -n "$claim_at" ] && [ -n "$status_at" ] && [ "$claim_at" -lt "$status_at" ]; } || fail "A: Status In progress (line ${status_at:-none}) is not after the claim (line ${claim_at:-none})"
grep -q 'issues/10/labels.*labels\[\]=worker:zed' "$GH_LOG" || fail "A: no label worker:zed on #10: $(grep labels "$GH_LOG")"
grep -qx 10 "$state/leases" || fail "A: serve does not keep that it holds #10: $(cat "$state/leases" 2>&1)"
# The default worker is the hostname.
config '{"parallel": 1}'
lease_reset
fresh
once || fail "A: serve failed: $(cat "$work/out")"
[ "$(lease_of 10 worker)" = "$(hostname)" ] || fail "A: the default worker is not the hostname: $(lease_of 10 worker)"
# A ticket whose lease is this worker's already (serve restarted, a resume) starts.
fresh
once || fail "A: serve failed: $(cat "$work/out")"
started 10 || fail "A: a ticket whose lease is mine did not start again: $(cat "$work/out")"

# B: two workers, one Ready ticket, polling at once: exactly one starts it, the other says it is leased.
config '{"parallel": 1}'
[ -d "$work/app2/.git" ] || git clone -q "$work/github.com/acme/app.git" "$work/app2"
repo2=$work/app2
board 10
session 10-sonnet delivered pr
lease_reset
fresh
rm -rf "$repo2/.git/senior-mode"
: >"$GH_LOG"
: >"$CLAUDE_LOG"
(cd "$repo" && SENIOR_MODE_WORKER=A SENIOR_MODE_SERVE_ONCE=1 "$cli" serve >"$work/outA" 2>&1) &
pa=$!
(cd "$repo2" && SENIOR_MODE_WORKER=B SENIOR_MODE_SERVE_ONCE=1 "$cli" serve >"$work/outB" 2>&1) &
pb=$!
wait "$pa" || fail "B: serve of A failed: $(cat "$work/outA")"
wait "$pb" || fail "B: serve of B failed: $(cat "$work/outB")"
[ "$(grep -c '^app-10 ' "$CLAUDE_LOG")" -eq 1 ] || fail "B: not exactly one session for #10: $(cat "$CLAUDE_LOG")"
winner=$(lease_of 10 worker)
case $winner in A) loser=B ;; B) loser=A ;; *) loser=""; fail "B: the lease of #10 is not a worker's: '$winner'" ;; esac
grep -q "leased by $winner" "$work/out$loser" || fail "B: $loser does not say that #10 is leased by $winner: $(cat "$work/out$loser")"
grep -q 'leased by' "$work/out$winner" && fail "B: the winner says it is leased: $(cat "$work/out$winner")"
[ "$(grep -c 'item-edit.*--single-select-option-id o2' "$GH_LOG")" -eq 1 ] || fail "B: #10 was set In progress by both workers"
rm -rf "$repo2/.git/senior-mode"

# C: a ticket another worker leases is not started, and the log says by whom; no Status change, no session.
board 10
lease_reset
fresh
lease_as A lease_claim ticket-10 >/dev/null || fail "C: A could not claim"
wonce B || fail "C: serve failed: $(cat "$work/out")"
started 10 && fail "C: B started #10, leased by A"
grep -q '#10.*leased by A' "$work/out" || fail "C: the lease of A is not said: $(cat "$work/out")"
grep -q 'item-edit.*--single-select-option-id o2' "$GH_LOG" && fail "C: a Status was set In progress without the claim"
[ "$(lease_of 10 worker)" = A ] || fail "C: the lease of A changed: $(lease_of 10 worker)"
# Released by its holder, the ticket is B's.
lease_as A lease_release ticket-10 || fail "C: A could not release"
fresh
wonce B || fail "C: serve failed: $(cat "$work/out")"
started 10 || fail "C: B did not take the released #10: $(cat "$work/out")"
[ "$(lease_of 10 worker)" = B ] || fail "C: #10 is not B's: $(lease_of 10 worker)"

# D: Paths hold across machines. A holds ticket-5 (In progress, Paths docs/**); ticket 6 (docs/guide/x.md) overlaps: B does not
# start it. Ticket 7 (src/**) does not overlap and starts. Without the lease, 6 starts.
boardx "5:In progress:S:P1 next" "6:Ready:S:P1 next" "7:Ready:S:P2 later"
paths_of 5 'docs/**'
paths_of 6 'docs/guide/x.md'
paths_of 7 'src/**'
session 6-sonnet delivered pr
session 7-sonnet delivered pr
config '{"parallel": 2}'
lease_reset
fresh
lease_as A lease_claim ticket-5 >/dev/null || fail "D: A could not claim #5"
wonce B || fail "D: serve failed: $(cat "$work/out")"
started 6 && fail "D: B started #6 while A holds #5 with overlapping Paths: $(cat "$work/out")"
started 7 || fail "D: B did not start #7, which overlaps nothing: $(cat "$work/out")"
lease_as A lease_release ticket-5 || fail "D: A could not release"
lease_reset
fresh
wonce B || fail "D: serve failed: $(cat "$work/out")"
started 6 || fail "D: #6 did not start with no lease on #5: $(cat "$work/out")"
# A lease that expired holds nothing (server time, plus the 30 s of grace): B takes #6 again once #5's lease is dead.
lease_reset
fresh
lease_as A lease_claim ticket-5 >/dev/null || fail "D: A could not claim #5"
SENIOR_MODE_NOW=1800000631 wonce B || fail "D: serve failed: $(cat "$work/out")"
started 6 || fail "D: an expired lease still holds the Paths of #5: $(cat "$work/out")"

# E: a clock 120 s fast (leaseTtl 400: a quarter is 100 s). Nothing is claimed, "clock" is said, no lease is taken.
config '{"parallel": 1}' '{"leaseTtl": 400}'
board 10
lease_reset
echo 1800000000 >"$GH_SERVER/now"
fresh
SENIOR_MODE_NOW=1800000120 wonce A || fail "E: serve failed on a clock that is off: $(cat "$work/out")"
started 10 && fail "E: a ticket started with the clock off"
grep -qi 'clock' "$work/out" || fail "E: the clock is not said: $(cat "$work/out")"
[ -z "$(ls "$GH_SERVER/refs")" ] || fail "E: a lease was taken with the clock off: $(ls "$GH_SERVER/refs")"
grep -q 'item-edit.*--single-select-option-id o2' "$GH_LOG" && fail "E: a Status was set with the clock off"
# Another worker's live lease is not taken from it either.
lease_as B lease_claim ticket-10 >/dev/null || fail "E: B could not claim"
SENIOR_MODE_NOW=1800000120 wonce A || fail "E: serve failed: $(cat "$work/out")"
[ "$(lease_of 10 worker)" = B ] || fail "E: the lease of B was taken: $(lease_of 10 worker)"
# With the right clock, the ticket starts.
lease_reset
fresh
once || fail "E: serve failed: $(cat "$work/out")"
started 10 || fail "E: a ticket did not start with the right clock: $(cat "$work/out")"

# F: serve.leaseTtl under three poll intervals: serve refuses to start, naming both values. Three intervals exactly is fine.
board 10
config '{"parallel": 1}' '{"interval": 300, "leaseTtl": 600}'
lease_reset
fresh
once && fail "F: serve started with leaseTtl 600 under three intervals of 300"
{ grep -q 'serve.leaseTtl' "$work/out" && grep -q '600' "$work/out" && grep -q 'serve.interval' "$work/out" && grep -q '300' "$work/out"; } ||
  fail "F: the refusal does not name both values: $(cat "$work/out")"
started 10 && fail "F: a session started"
config '{"parallel": 1}' '{"interval": 200, "leaseTtl": 600}'
fresh
once || fail "F: serve refused leaseTtl 600 with intervals of 200: $(cat "$work/out")"
started 10 || fail "F: no session with leaseTtl at three intervals: $(cat "$work/out")"

# G: a ticket that ends has its lease released and the label removed: Done, or needs-human. A ticket still In progress or In
# review keeps it.
config '{"parallel": 1}'
for case_ in Done needs-human; do
  board 10
  session 10-sonnet delivered pr
  lease_reset
  fresh
  wonce A || fail "G $case_: serve failed: $(cat "$work/out")"
  [ "$(lease_of 10 reason)" = claim ] || fail "G $case_: #10 is not leased: $(lease_of 10 reason)"
  grep -qx 10 "$state/leases" || fail "G $case_: #10 is not kept in leases"
  case $case_ in
    Done) boardx "10:Done:S:P1 next" ;;
    needs-human) boardx "10:In progress:S:P1 next:needs-human" ;;
  esac
  rm -f "$state"/10.* "$state"/10-*
  wonce A || fail "G $case_: serve failed: $(cat "$work/out")"
  [ "$(lease_of 10 reason)" = release ] || fail "G $case_: the lease of #10 is not released: $(lease_of 10 reason)"
  grep -q 'issues/10/labels/worker%3AA -X DELETE' "$GH_LOG" || fail "G $case_: the label is not removed: $(grep labels "$GH_LOG")"
  grep -qx 10 "$state/leases" 2>/dev/null && fail "G $case_: #10 is still kept in leases"
done
for case_ in "In progress" "In review"; do
  boardx "10:Ready:S:P1 next"
  lease_reset
  fresh
  wonce A || fail "G $case_: serve failed: $(cat "$work/out")"
  boardx "10:$case_:S:P1 next"
  wonce A || fail "G $case_: serve failed: $(cat "$work/out")"
  [ "$(lease_of 10 reason)" = claim ] || fail "G $case_: the lease of #10 is not kept: $(lease_of 10 reason)"
done

[ "$failures" -eq 0 ] && echo "serve lease: all cases pass"
exit "$failures"
