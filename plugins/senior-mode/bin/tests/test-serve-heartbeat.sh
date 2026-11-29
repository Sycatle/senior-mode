#!/usr/bin/env bash
# Tests for `senior-mode serve`: the dead-man's switch heartbeat (#390, spec 373 section 6). One request to notify.heartbeat.url at the end
# of a completed poll, once notify.heartbeat.interval has passed, with the state, the running sessions and the last merge time; a hold or
# a pause still pings, a stuck poll sends nothing, a failed ping never fails the poll. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

hb=https://hc.example/ping/abc
t0=1800000000
pings() { grep -c "$hb" "$CURL_LOG" || true; }

# H1: interval 300 (the default), a poll every minute for 10 minutes: one ping per interval (at 0, 5 and 10 minutes), each with
# state=running, no session and no merge yet.
: >"$CURL_LOG"
config '{}' '{}' "{\"heartbeat\": {\"url\": \"$hb\"}}"
board
fresh
for ((i = 0; i <= 10; i++)); do
  SENIOR_MODE_NOW=$((t0 + 60 * i)) once || fail "H1: serve failed at minute $i: $(cat "$work/out")"
done
[ "$(pings)" = 3 ] || fail "H1: expected one ping per interval (3 in 10 minutes), got $(pings): $(cat "$CURL_LOG")"
grep -q -- "-X POST" "$CURL_LOG" || fail "H1: the ping is not a POST: $(cat "$CURL_LOG")"
grep -q 'state=running' "$CURL_LOG" || fail "H1: no state=running: $(cat "$CURL_LOG")"
grep -q 'lastMerge=never' "$CURL_LOG" || fail "H1: no last merge said: $(cat "$CURL_LOG")"

# H2: the interval is the key's: 120 seconds gives a ping every second poll.
: >"$CURL_LOG"
config '{}' '{}' "{\"heartbeat\": {\"url\": \"$hb\", \"interval\": 120}}"
fresh
for ((i = 0; i <= 4; i++)); do SENIOR_MODE_NOW=$((t0 + 60 * i)) once || fail "H2: serve failed: $(cat "$work/out")"; done
[ "$(pings)" = 3 ] || fail "H2: heartbeat.interval 120 should ping at 0, 2 and 4 minutes, got $(pings): $(cat "$CURL_LOG")"

# H3: the running sessions and the last merge time (the time of the last merge serve made) are in the ping.
: >"$CURL_LOG"
config '{}' '{}' "{\"heartbeat\": {\"url\": \"$hb\"}}"
board 60
session 60-sonnet delivered
fresh
mkdir -p "$state" && echo $((t0 - 600)) >"$state/last-merge"
SENIOR_MODE_NOW=$t0 once || fail "H3: serve failed: $(cat "$work/out")"
grep -q 'sessions=#60' "$CURL_LOG" || fail "H3: the running session is not in the ping: $(cat "$CURL_LOG")"
grep -q "lastMerge=$(date -u -d "@$((t0 - 600))" +%Y-%m-%dT%H:%M:%SZ)" "$CURL_LOG" || fail "H3: the last merge time is not in the ping: $(cat "$CURL_LOG")"

# H4: a merge by serve is the last merge time.
boardx "66:In review:S:P1 next"
prs_reset
sha66=$(mkbranch feat/66-x f66.txt)
pr 166 feat/66-x "$sha66" clean
green "$sha66"
fresh
SENIOR_MODE_NOW=$t0 once || fail "H4: serve failed: $(cat "$work/out")"
[ "$(cat "$state/last-merge" 2>/dev/null)" = "$t0" ] || fail "H4: serve_done did not keep the merge time: $(ls "$state")"
prs_reset
board

# H5: a hold on the disk: the poll still ends and the ping says held:disk.
: >"$CURL_LOG"
fresh
SENIOR_MODE_DISK_FREE_MB=100 SENIOR_MODE_NOW=$t0 once || fail "H5: serve failed: $(cat "$work/out")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = disk ] || fail "H5: no hold on the disk: $(cat "$work/out")"
grep -q 'state=held:disk' "$CURL_LOG" || fail "H5: the ping does not say held:disk: $(cat "$CURL_LOG")"

# H6: the circuit breaker paused: state=paused:breaker.
: >"$CURL_LOG"
fresh
mkdir -p "$state"
printf '%s\n%s\n' "$((t0 + 900))" "the breaker tripped" >"$state/paused"
SENIOR_MODE_NOW=$t0 once || fail "H6: serve failed: $(cat "$work/out")"
grep -q 'state=paused:breaker' "$CURL_LOG" || fail "H6: the ping does not say paused:breaker: $(cat "$CURL_LOG")"

# H7: a poll that never completes sends nothing: every gh call hangs, serve is still in its poll when we look, then it is killed.
: >"$CURL_LOG"
fresh
touch "$FIX/gh-dead"
(cd "$repo" && SENIOR_MODE_NOW=$t0 SENIOR_MODE_SERVE_ONCE=1 SENIOR_MODE_GH_TIMEOUT=60 "$cli" serve) >"$work/out" 2>&1 &
serve_pid=$!
sleep 3
kill -0 "$serve_pid" 2>/dev/null || fail "H7: serve ended before the poll could be seen stuck: $(cat "$work/out")"
[ "$(pings)" = 0 ] || fail "H7: a ping went out while the poll was stuck: $(cat "$CURL_LOG")"
kill -9 "$serve_pid" 2>/dev/null || true
wait "$serve_pid" 2>/dev/null || true
rm -f "$FIX/gh-dead"
[ "$(pings)" = 0 ] || fail "H7: a ping went out from a poll that never completed: $(cat "$CURL_LOG")"

# H8: a stub that answers 500 (curl -f fails) or is unreachable: the poll still completes, the failure is logged without the URL.
: >"$CURL_LOG"
fresh
touch "$FIX/curl-fails"
SENIOR_MODE_NOW=$t0 once || fail "H8: a failing heartbeat failed the poll: $(cat "$work/out")"
rm -f "$FIX/curl-fails"
[ "$(pings)" = 1 ] || fail "H8: the ping was not tried: $(cat "$CURL_LOG")"
grep -q 'heartbeat' "$work/out" || fail "H8: the failure is not logged: $(cat "$work/out")"
grep -q 'hc.example' "$work/out" && fail "H8: the log gives the URL: $(cat "$work/out")"
[ -s "$state/heartbeat-at" ] || fail "H8: no ping time kept, serve would ping at every poll"

# H9: an empty url: no request at all.
: >"$CURL_LOG"
config '{}' '{}' '{"heartbeat": {"url": ""}}'
fresh
SENIOR_MODE_NOW=$t0 once || fail "H9: serve failed: $(cat "$work/out")"
[ ! -s "$CURL_LOG" ] || fail "H9: a request went out with an empty url: $(cat "$CURL_LOG")"
config '{}'
fresh
SENIOR_MODE_NOW=$t0 once || fail "H9: serve failed: $(cat "$work/out")"
[ ! -s "$CURL_LOG" ] || fail "H9: a request went out with the default config: $(cat "$CURL_LOG")"

[ "$failures" -eq 0 ] && echo "serve heartbeat: all cases pass"
exit "$failures"
