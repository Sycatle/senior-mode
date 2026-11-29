#!/usr/bin/env bash
# Tests for `senior-mode serve`: how it stops and holds. The circuit breaker, TERM and the grace, the systemd unit, a hanging gh, the watchdog,
# the ends that wait for a person. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
groups=3
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

if want 1; then
# F: the circuit breaker pauses and does not exit; the cooldown or --resume lifts it.
config '{"parallel": 3, "maxConsecutiveFailures": 2, "escalate": false}' '{"breakerCooldown": 100}'
board 40 41
session 40-sonnet "failed: broke"
session 41-sonnet "failed: broke too"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "F: serve exited with the breaker: $(cat "$work/out")"
[ "$(sed -n 1p "$state/paused" 2>/dev/null)" = 1800000100 ] || fail "F: no pause for the cooldown: $(cat "$state/paused" 2>&1)"
grep -q 'paused' "$work/out" || fail "F: the pause is not said: $(cat "$work/out")"
board 43
session 43-sonnet delivered pr
SENIOR_MODE_NOW=1800000050 once || fail "F: serve failed while paused: $(cat "$work/out")"
started 43 && fail "F: launched while paused"
grep -q 'circuit breaker' "$work/out" || fail "F: the hold is not said: $(cat "$work/out")"
(cd "$repo" && "$cli" serve --resume) >"$work/out" 2>&1 || fail "F: --resume failed: $(cat "$work/out")"
[ ! -e "$state/paused" ] || fail "F: --resume left the pause"
once || fail "F: serve failed: $(cat "$work/out")"
started 43 || fail "F: not launched after --resume: $(cat "$work/out")"
(cd "$repo" && "$cli" serve --resume) >"$work/out" 2>&1 || fail "F: --resume failed when not paused"
grep -q 'not paused' "$work/out" || fail "F: --resume when not paused: $(cat "$work/out")"
printf '%s\npaused by a test\n' 1800000100 >"$state/paused"
board 44
session 44-sonnet delivered pr
SENIOR_MODE_NOW=1800000101 once || fail "F: serve failed after the cooldown: $(cat "$work/out")"
started 44 || fail "F: not launched after the cooldown: $(cat "$work/out")"
[ ! -e "$state/paused" ] || fail "F: the pause outlived its cooldown"

# F2: with autonomy.maxConsecutiveFailures 3 (the default, #829), two failed tickets in a row do not pause serve, the third does.
config '{"parallel": 3, "escalate": false, "maxConsecutiveFailures": 3}' '{"breakerCooldown": 100}'
board 45 46
session 45-sonnet "failed: broke"
session 46-sonnet "failed: broke too"
session 47-sonnet "failed: broke again"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "F2: serve failed: $(cat "$work/out")"
[ ! -e "$state/paused" ] || fail "F2: two failures opened the breaker: $(cat "$state/paused")"
board 45 46 47
fresh
SENIOR_MODE_NOW=1800000000 once || fail "F2: serve failed: $(cat "$work/out")"
[ "$(sed -n 1p "$state/paused" 2>/dev/null)" = 1800000100 ] || fail "F2: three failures did not open the breaker: $(cat "$work/out")"

# G: TERM stops the launching at once and gives the sessions the grace. A session that ends within it is read;
# one that does not is killed and its ticket labelled needs-human. A second serve is refused meanwhile.
# Time unit: the cases wait on events (a file, a process) with polls of 0.1 s bounded by a count, never on a
# wall-clock budget, so a loaded machine slows them without failing them.
config '{"parallel": 1}' '{"interval": 5, "grace": 30}'
board 50
session 50-sonnet delivered pr "slow"
fresh
: >"$GH_LOG"; : >"$CLAUDE_LOG"
(cd "$repo" && exec "$cli" serve) >"$work/out" 2>&1 &
pid=$!
for _ in $(seq 600); do started 50 && break; sleep 0.1; done
started 50 || fail "G: no session started: $(cat "$work/out")"
(cd "$repo" && "$cli" serve) >"$work/out2" 2>&1 && fail "G: a second serve was accepted"
grep -q 'already runs' "$work/out2" || fail "G: second serve not refused for that: $(cat "$work/out2")"
board 51
kill -TERM "$pid"
: >"$FIX/release-50"
rc=0
wait "$pid" || rc=$?
[ "$rc" -eq 0 ] || fail "G: serve exited $rc on TERM: $(cat "$work/out")"
outcome_of 50 delivered G
started 51 && fail "G: launched after TERM"
[ ! -e "$state/serve.pid" ] || fail "G: pid file left"
config '{"parallel": 1}' '{"interval": 1, "grace": 1}'
board 52
session 52-sonnet "" "" hang
: >"$GH_LOG"; : >"$CLAUDE_LOG"
(cd "$repo" && exec "$cli" serve) >"$work/out" 2>&1 &
pid=$!
for _ in $(seq 600); do [ -f "$FIX/pids-52" ] && break; sleep 0.1; done
[ -f "$FIX/pids-52" ] || fail "G: the hanging session did not start: $(cat "$work/out")"
kill -TERM "$pid"
rc=0
wait "$pid" || rc=$?
[ "$rc" -eq 0 ] || fail "G: serve exited $rc after the grace: $(cat "$work/out")"
read -r -a pids <"$FIX/pids-52"
for p in "${pids[@]}"; do
  ! kill -0 "$p" 2>/dev/null || fail "G: the session is still running after the grace (pid $p)"
done
grep -q 'issues/52/labels.*needs-human' "$GH_LOG" || fail "G: no needs-human on the ticket killed at the end of the grace: $(cat "$GH_LOG")"
grep -q '^app-52 opus' "$CLAUDE_LOG" && fail "G: retried on Opus while stopping"

# H: install and uninstall of the systemd user unit.
config '{}' '{"grace": 120}'
unit=$XDG_CONFIG_HOME/systemd/user/senior-mode-serve.service
: >"$SYS_LOG"
(cd "$repo" && "$cli" serve --install) >"$work/out" 2>&1 || fail "H: install failed: $(cat "$work/out")"
[ -f "$unit" ] || fail "H: no unit file at $unit"
grep -qx "WorkingDirectory=$repo" "$unit" || fail "H: the unit does not run in the repository: $(cat "$unit" 2>&1)"
grep -q '^ExecStart=/bin/bash -lc "exec '"'"'.*bin/senior-mode'"'"' serve"$' "$unit" || fail "H: ExecStart wrong: $(cat "$unit" 2>&1)"
grep -qx 'Restart=on-failure' "$unit" || fail "H: no restart on failure"
grep -qx 'KillMode=mixed' "$unit" || fail "H: sessions would get the TERM too"
grep -qx 'TimeoutStopSec=180' "$unit" || fail "H: stop timeout is not the grace plus a minute: $(cat "$unit")"
grep -qx 'WantedBy=default.target' "$unit" || fail "H: no [Install] target"
grep -qx -- '--user enable --now senior-mode-serve.service' "$SYS_LOG" || fail "H: not enabled: $(cat "$SYS_LOG")"
grep -q 'enable-linger tester' "$work/out" || fail "H: no linger warning: $(cat "$work/out")"
(cd "$repo" && "$cli" serve --install) >"$work/out" 2>&1 || fail "H: second install failed: $(cat "$work/out")"
other="$work/other"
git init -q -b main "$other"
mkdir -p "$other/.claude"
cp "$repo/.claude/senior-mode.json" "$other/.claude/"
(cd "$other" && "$cli" serve --install) >"$work/out" 2>&1 && fail "H: a second repository took the unit"
grep -q "already serves $repo" "$work/out" || fail "H: the conflict is not said: $(cat "$work/out")"
: >"$SYS_LOG"
(cd "$repo" && "$cli" serve --uninstall) >"$work/out" 2>&1 || fail "H: uninstall failed: $(cat "$work/out")"
[ ! -e "$unit" ] || fail "H: unit file still there"
grep -qx -- '--user disable --now senior-mode-serve.service' "$SYS_LOG" || fail "H: not disabled: $(cat "$SYS_LOG")"
(cd "$repo" && "$cli" serve --uninstall) >"$work/out" 2>&1 || fail "H: second uninstall failed"
grep -q 'Nothing installed' "$work/out" || fail "H: second uninstall did not say so: $(cat "$work/out")"
touch "$FIX/no-systemd"
(cd "$repo" && "$cli" serve --install) >"$work/out" 2>&1 && fail "H: installed without systemd"
grep -q 'systemd user services' "$work/out" || fail "H: no systemd not explained: $(cat "$work/out")"
rm -f "$FIX/no-systemd"

# Y2: a gh call that hangs after a network blip does not stall serve (#382): it is cut, retried, and the poll goes on.
config '{}'
board 64
session 64-sonnet delivered pr
touch "$FIX/gh-hang"
fresh
start=$SECONDS
SENIOR_MODE_GH_TIMEOUT=1 once || fail "Y2: serve failed: $(cat "$work/out")"
rm -f "$FIX/gh-hang"
[ $((SECONDS - start)) -lt 60 ] || fail "Y2: the hanging gh call was not cut: $((SECONDS - start))s"
grep -q 'cannot read the open pull requests; trying again at the next poll' "$work/out" || fail "Y2: not said: $(cat "$work/out")"
# The cut is kept for the rest of the poll (spec 373, section 2): nothing that needs GitHub starts, and the next poll does.
started 64 && fail "Y2: a ticket started in a poll where gh did not answer: $(cat "$work/out")"
[ ! -e "$state/gh-down" ] || fail "Y2: the cut outlived serve: $(ls "$state")"
once || fail "Y2: serve failed on the next poll: $(cat "$work/out")"
started 64 || fail "Y2: the next poll did not launch #64: $(cat "$work/out")"

fi
if want 2; then
# AC: the breaker counts ticket failures only; its pause is min(serve.breakerMax, serve.breakerCooldown * 2^(trips-1)),
# 15, 30, 60, 120 then 240 minutes by default, and the trips start again after 24 hours without one (#377).
config '{"parallel": 1, "maxConsecutiveFailures": 1, "escalate": false}' '{"breakerCooldown": 100, "breakerMax": 350}'
board 75
session 75-sonnet "failed: broke"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AC: serve failed: $(cat "$work/out")"
[ "$(sed -n 1p "$state/paused" 2>/dev/null)" = 1800000100 ] || fail "AC: first pause is not 100s: $(cat "$state/paused" 2>&1)"
[ "$(cut -d' ' -f1 "$state/breaker")" = 1 ] || fail "AC: trips not counted: $(cat "$state/breaker" 2>&1)"
rm -f "$state/paused"
SENIOR_MODE_NOW=1800000000 once || fail "AC: serve failed: $(cat "$work/out")"
[ "$(sed -n 1p "$state/paused" 2>/dev/null)" = 1800000200 ] || fail "AC: second pause is not 200s: $(cat "$state/paused" 2>&1)"
rm -f "$state/paused"
SENIOR_MODE_NOW=1800000000 once || fail "AC: serve failed: $(cat "$work/out")"
[ "$(sed -n 1p "$state/paused" 2>/dev/null)" = 1800000350 ] || fail "AC: third pause is not capped at breakerMax: $(cat "$state/paused" 2>&1)"
# A delivery is not a merge: the trips stay. 24 hours without a trip start them again.
rm -f "$state/paused"
session 75-sonnet delivered pr
SENIOR_MODE_NOW=1800000000 once || fail "AC: serve failed: $(cat "$work/out")"
[ "$(cut -d' ' -f1 "$state/breaker" 2>/dev/null)" = 3 ] || fail "AC: a delivery reset the trips: $(cat "$state/breaker" 2>&1)"
session 75-sonnet "failed: broke"
rm -f "$state/paused"
SENIOR_MODE_NOW=$((1800000000 + 86400)) once || fail "AC: serve failed: $(cat "$work/out")"
[ "$(sed -n 1p "$state/paused" 2>/dev/null)" = $((1800000000 + 86400 + 100)) ] || fail "AC: trips not reset after 24 hours: $(cat "$state/paused" 2>&1)"
# Five transient ends never trip it.
config '{"parallel": 1, "maxConsecutiveFailures": 1, "escalate": false}' '{"breakerCooldown": 100}'
board 75
session 75-sonnet delivered pr "flaky5:API Error: 529 overloaded_error"
rm -f "$FIX"/flaky-done-*
fresh
for t in 0 31 92 213 454 935; do
  SENIOR_MODE_NOW=$((1800000000 + t)) once || fail "AC: serve failed: $(cat "$work/out")"
  [ ! -e "$state/paused" ] || fail "AC: transient ends tripped the breaker at +$t: $(cat "$work/out")"
done
outcome_of 75 delivered AC
grep -q '^app-75 opus' "$CLAUDE_LOG" && fail "AC: escalated"

# AF: reconciliation (#379, spec 373 section 2). Whatever a dead serve left, the next poll reads it from GitHub and the disk.
# AF1: a gh that never answers: the poll ends within serve.callTimeout plus the steps that need no GitHub, once, not once per call.
config '{}' '{"callTimeout": 1}'
board 100
session 100-sonnet delivered pr
fresh
touch "$FIX/gh-dead"
start=$SECONDS
once || fail "AF1: serve failed: $(cat "$work/out")"
rm -f "$FIX/gh-dead"
[ $((SECONDS - start)) -lt 25 ] || fail "AF1: the poll did not end within the call timeout: $((SECONDS - start))s"
[ "$(grep -c . "$GH_LOG")" -lt 8 ] || fail "AF1: every call waited for its own timeout: $(cat "$GH_LOG")"
started 100 && fail "AF1: a ticket started with gh down"
grep -q 'gh timed out after 1s' "$work/out" || fail "AF1: not said: $(cat "$work/out")"
fresh
once || fail "AF1: serve failed with gh back: $(cat "$work/out")"
started 100 || fail "AF1: the next poll did not launch #100: $(cat "$work/out")"


fi
if want 3; then
# AG: the watchdog (#384, spec 373 section 4). The minutes are seconds here (SENIOR_MODE_TIMEOUT_UNIT=1: the time unit of the delays); no wall-clock budget is asserted. A session on which
# nothing moves is stopped; the first stop is an interruption (the ticket goes back to Ready, resumes after the backoff, no
# failure counted), the second is needs-human. A session that works is left alone. What an ended session left behind is
# killed, and so is a stale git index.lock.
export SENIOR_MODE_TIMEOUT_UNIT=1
config '{"startupMinutes": 1, "stallMinutes": 1}'
board 110
session 110-sonnet "" "" hang
fresh
once || fail "AG: serve failed: $(cat "$work/out")"
grep -q '#110: the session is stopped, hung at startup' "$work/out" || fail "AG: the stop is not said: $(cat "$work/out")"
read -r -a pids <"$FIX/pids-110"
for p in "${pids[@]}"; do ! kill -0 "$p" 2>/dev/null || fail "AG: the hung session is still running (pid $p)"; done
grep -q 'issues/110/labels.*needs-human' "$GH_LOG" && fail "AG: the first stop is needs-human: $(cat "$GH_LOG")"
grep -q 'item-edit.*--single-select-option-id o1' "$GH_LOG" || fail "AG: the ticket is not back to Ready: $(grep item-edit "$GH_LOG")"
[ "$(cat "$state/110.resumed")" = 1 ] || fail "AG: the stop is not counted: $(cat "$state/110.resumed" 2>&1)"
grep -q 'was stopped' "$state/110.prompt" || fail "AG: the resumed session is not told: $(cat "$state/110.prompt")"
[ ! -e "$state/paused" ] || fail "AG: the first stop counted for the breaker"
SENIOR_MODE_NOW=1800003600 once || fail "AG: serve failed: $(cat "$work/out")"
started 110 || fail "AG: the ticket did not resume: $(cat "$CLAUDE_LOG")"
grep -q 'issues/110/labels.*needs-human' "$GH_LOG" || fail "AG: the second stop is not needs-human: $(cat "$GH_LOG")"
grep -q 'issues/110/comments' "$GH_LOG" || fail "AG: no comment on the second stop"
# A session that works, with a child that comes and goes, runs past the stall delay and is left alone.
# The delays are wide (30 s, 4 s): a loaded machine may start the session late, and the session still outlasts the stall delay.
config '{"startupMinutes": 30, "stallMinutes": 4}'
board 111
session 111-sonnet delivered pr "busy"
fresh
once || fail "AG: serve failed: $(cat "$work/out")"
grep -q 'is stopped' "$work/out" && fail "AG: a session that works was stopped: $(cat "$work/out")"
outcome_of 111 delivered AG
# A session that burns CPU but writes no output and changes no file is stalled (#829): only the worktree and the log count.
config '{"startupMinutes": 30, "stallMinutes": 2}'
board 113
session 113-sonnet "" "" spin
fresh
once || fail "AG: serve failed: $(cat "$work/out")"
grep -q '#113: the session is stopped, hung: nothing moved' "$work/out" || fail "AG: a session that only burns CPU was not stopped: $(cat "$work/out")"
# The wall clock follows the Size (#829): S 45, M 120, L 240 minutes by default; an S ticket stops at its own value, and a
# project's scalar autonomy.sessionTimeout applies to every Size (run's own timer is the same one then: either says it).
[ "$(cd "$repo" && "$cli" config get autonomy.sessionTimeoutBySize)" = '{"S":45,"M":120,"L":240}' ] || fail "AG: the timeouts by Size are not 45, 120, 240"
config '{"startupMinutes": 30, "stallMinutes": 30, "sessionTimeoutBySize": {"S": 2, "M": 120, "L": 240}}'
board 114
session 114-sonnet "" "" hang
fresh
once || fail "AG: serve failed: $(cat "$work/out")"
grep -q '#114: the session is stopped, timed out after 2 minutes (autonomy.sessionTimeout, Size S)' "$work/out" || fail "AG: the S timeout did not stop the session: $(cat "$work/out")"
config '{"startupMinutes": 30, "stallMinutes": 30, "sessionTimeout": 1, "sessionTimeoutBySize": {"S": 100, "M": 120, "L": 240}}'
board 114
fresh
once || fail "AG: serve failed: $(cat "$work/out")"
grep -q 'timed out after 1 minute' "$work/out" || fail "AG: the scalar timeout did not win over the Size: $(cat "$work/out")"
# What the session left behind is killed at the next poll, and only that.
config '{}'
board 112
session 112-sonnet delivered pr
printf 'sleep 300 &\necho $! >"%s/orphan-112"\ndisown\n' "$FIX" >"$FIX/after-112"
fresh
once || fail "AG: serve failed: $(cat "$work/out")"
orphan=$(cat "$FIX/orphan-112")
kill -0 "$orphan" 2>/dev/null || fail "AG: the process of the session ended at once, nothing to kill"
rm -f "$FIX/after-112"
once || fail "AG: serve failed: $(cat "$work/out")"
! kill -0 "$orphan" 2>/dev/null || fail "AG: the process the session left behind is still running"
grep -q 'its session left behind' "$work/out" || fail "AG: the kill is not said: $(cat "$work/out")"
# An index.lock over 10 minutes old, with no git running, goes; a recent one stays.
: >"$repo/.git/index.lock"
touch -d '20 minutes ago' "$repo/.git/index.lock"
once || fail "AG: serve failed: $(cat "$work/out")"
[ ! -e "$repo/.git/index.lock" ] || fail "AG: the stale index.lock is still there"
grep -q 'removed the stale' "$work/out" || fail "AG: not said: $(cat "$work/out")"
: >"$repo/.git/index.lock"
once || fail "AG: serve failed: $(cat "$work/out")"
[ -e "$repo/.git/index.lock" ] || fail "AG: a recent index.lock was removed"
rm -f "$repo/.git/index.lock"
unset SENIOR_MODE_TIMEOUT_UNIT
# BR: an end that waits for a person (#672) does not count for the circuit breaker: the ticket is needs-human, back in
# Backlog, and serve goes on. An outgrown ticket that is only too big counts, as does a failed one.
config '{"parallel": 3, "maxConsecutiveFailures": 2, "escalate": false}' '{"breakerCooldown": 100}'
board 40 41
session 40-sonnet "outgrown: needs a person: the rebased branch needs a force push, denied to agents"
session 41-sonnet "outgrown: a person must choose between the two documented options"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "BR: serve failed: $(cat "$work/out")"
[ ! -e "$state/paused" ] || fail "BR: two ends that wait for a person paused serve: $(cat "$state/paused")"
grep -q 'outgrown: needs a person: <what>' "$state/40.prompt" || fail "BR: the prompt does not name the person verdict: $(cat "$state/40.prompt")"
grep -q 'issues/40/labels.*needs-human' "$GH_LOG" || fail "BR: #40 not needs-human: $(cat "$GH_LOG")"
grep -q 'issues/41/labels.*needs-human' "$GH_LOG" || fail "BR: #41 not needs-human: $(cat "$GH_LOG")"
board 43
session 43-sonnet delivered pr
SENIOR_MODE_NOW=1800000001 once || fail "BR: serve failed: $(cat "$work/out")"
started 43 || fail "BR: serve did not go on launching: $(cat "$work/out")"
board 40 41
session 40-sonnet "outgrown: needs a data migration"
session 41-sonnet "outgrown: touches twelve modules"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "BR: serve failed: $(cat "$work/out")"
[ "$(sed -n 1p "$state/paused" 2>/dev/null)" = 1800000100 ] || fail "BR: two outgrown tickets did not trip the breaker: $(cat "$work/out")"
rm -f "$state/paused" "$state/breaker"
fi

[ "$failures" -eq 0 ] && echo "serve stop: all cases pass"
exit "$failures"
