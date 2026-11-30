#!/usr/bin/env bash
# Tests for `senior-mode serve`: the sessions that end on a transient error. The backoff, the launch backoff after startup deaths, the API
# errors with no exit code. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
groups=2
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

if want 1; then
# AA: a session that ends on a transient error (#377, #334) is resumed on the same model after a backoff, with no
# failure counted, no escalation, no needs-human and no launch against sessionsPerHour; nothing else starts meanwhile.
config '{"maxConsecutiveFailures": 1}'
for msg in "Claude Code is still loading your organization's settings. Your organization requires them before a session can start." \
  'API Error: 529 {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}' \
  'getaddrinfo EAI_AGAIN api.anthropic.com' 'API Error: 503 Service Unavailable'; do
  board 70 71
  rm -f "$FIX"/flaky-done-*
  session 70-sonnet delivered pr "flaky:$msg"
  session 71-sonnet delivered pr
  fresh
  SENIOR_MODE_NOW=1800000000 once || fail "AA: serve failed: $(cat "$work/out")"
  grep -q '^app-70 opus' "$CLAUDE_LOG" && fail "AA: escalated to Opus after a transient end ($msg)"
  [ ! -e "$state/70.json" ] || fail "AA: an outcome was recorded for a transient end: $(cat "$state/70.json")"
  [ ! -e "$state/paused" ] || fail "AA: a transient end counted as a failure ($msg)"
  grep 'issues/70/' "$GH_LOG" | grep -vq worker && fail "AA: a transient end made the ticket needs-human"
  grep -q 'transient error' "$work/out" || fail "AA: not said ($msg): $(cat "$work/out")"
  [ "$(cat "$state/70.retry" 2>/dev/null)" = 1800000030 ] || fail "AA: no backoff of 30s: $(cat "$state/70.retry" 2>&1)"
  [ "$(cat "$state/70.model" 2>/dev/null)" = sonnet ] || fail "AA: the model is not kept"
  [ "$(awk 'END { print NR }' "$state/launches")" -eq 0 ] || fail "AA: the dead launch is counted: $(cat "$state/launches")"
  grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG" | grep -qx 1 || fail "AA: #70 not back to Ready: $(grep item-edit "$GH_LOG")"
  # In the backoff nothing starts, #71 included; after it #70 resumes on Sonnet.
  SENIOR_MODE_NOW=1800000010 once || fail "AA: serve failed: $(cat "$work/out")"
  [ ! -s "$CLAUDE_LOG" ] || fail "AA: a session started during the backoff: $(cat "$CLAUDE_LOG")"
  grep -q 'backing off' "$work/out" || fail "AA: the backoff is not said: $(cat "$work/out")"
  SENIOR_MODE_NOW=1800000031 once || fail "AA: serve failed: $(cat "$work/out")"
  grep -q '^app-70 sonnet' "$CLAUDE_LOG" || fail "AA: #70 not resumed on Sonnet: $(cat "$CLAUDE_LOG")"
  outcome_of 70 delivered AA
  [ ! -e "$state/70.retry" ] || fail "AA: the backoff is not cleared by the delivery"
done
# The backoff doubles at each end in a row; the seventh is a ticket's.
board 70
rm -f "$FIX"/flaky-done-*
session 70-sonnet delivered pr "flaky:getaddrinfo EAI_AGAIN api.anthropic.com"
fresh
mkdir -p "$state"
echo 2 >"$state/70.transient"
SENIOR_MODE_NOW=1800000000 once || fail "AA: serve failed: $(cat "$work/out")"
[ "$(cat "$state/70.retry" 2>/dev/null)" = 1800000120 ] || fail "AA: the third end in a row is not 120s: $(cat "$state/70.retry" 2>&1)"
grep -q 'end 3 in a row' "$work/out" || fail "AA: the third end is not said: $(cat "$work/out")"
# A transient end never becomes a ticket's: the tenth in a row sends one environment alert, the retries go on at the
# longest delay, no failure, no escalation, no needs-human; the session that finally runs sends `recovered`.
config '{"maxConsecutiveFailures": 1}' '{}' '{"webhook": "https://hooks.example/h"}'
board 70
for k in 9 10 11 12; do
  rm -f "$FIX"/flaky-done-*
  fresh
  mkdir -p "$state"
  echo $((k - 1)) >"$state/70.transient"
  : >"$CURL_LOG"
  SENIOR_MODE_NOW=1800000000 once || fail "AA: serve failed: $(cat "$work/out")"
  grep -q '^app-70 opus' "$CLAUDE_LOG" && fail "AA: transient end $k escalated: $(cat "$CLAUDE_LOG")"
  [ ! -e "$state/paused" ] && [ ! -e "$state/70.json" ] || fail "AA: transient end $k counted as a failure"
  grep 'issues/70/' "$GH_LOG" | grep -vq worker && fail "AA: transient end $k made the ticket needs-human"
  [ "$(cat "$state/70.transient")" = "$k" ] || fail "AA: end $k not counted: $(cat "$state/70.transient" 2>&1)"
  want=$((k < 6 ? 30 * (1 << (k - 1)) : 900))
  [ "$(cat "$state/70.retry" 2>/dev/null)" = $((1800000000 + want)) ] || fail "AA: end $k not retried in ${want}s: $(cat "$state/70.retry" 2>&1)"
  alerts=$(grep -c '"event":"environment"' "$CURL_LOG" || true)
  if [ "$k" = 10 ]; then
    [ "$alerts" = 1 ] || fail "AA: the tenth end sent $alerts environment alerts: $(cat "$CURL_LOG")"
    grep -q 'unreachable for about an hour' "$CURL_LOG" || fail "AA: the alert does not say why: $(cat "$CURL_LOG")"
  else
    [ "$alerts" = 0 ] || fail "AA: end $k sent an environment alert: $(cat "$CURL_LOG")"
  fi
done
: >"$CURL_LOG"
SENIOR_MODE_NOW=1800000901 once || fail "AA: serve failed: $(cat "$work/out")"
grep -q '"event":"recovered"' "$CURL_LOG" || fail "AA: no recovered alert once the API answers: $(cat "$CURL_LOG")"
outcome_of 70 delivered AA
fi
if want 2; then
# AD: a session that ends on an API error with no exit code (#819) is a transient failure, relaunched once; the same end
# twice in a row gives needs-human with both log tails; a batch is treated as one session, not failed one by one.
apierr='Error: No messages returned from query'
config '{"maxConsecutiveFailures": 1}'
board 90
session 90-sonnet delivered pr "vanish:$apierr"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AD: serve failed: $(cat "$work/out")"
grep -q 'leaving its exit code' "$work/out" && fail "AD: an API error was read as a vanished session: $(cat "$work/out")"
[ -s "$state/90.apierror" ] && [ "$(cat "$state/90.transient" 2>/dev/null)" = 1 ] || fail "AD: not a transient end: $(ls "$state")"
[ ! -e "$state/90.json" ] && [ ! -e "$state/paused" ] || fail "AD: counted as a failure"
grep 'issues/90/' "$GH_LOG" | grep -vq worker && fail "AD: the first end made the ticket needs-human"
grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG" | grep -qx 1 || fail "AD: #90 not back to Ready: $(grep item-edit "$GH_LOG")"
SENIOR_MODE_NOW=1800000100 once || fail "AD: serve failed: $(cat "$work/out")"
started 90 || fail "AD: not relaunched: $(cat "$work/out")"
grep -q 'issues/90/comments' "$GH_LOG" || fail "AD: the second end did not give needs-human: $(cat "$work/out")"
[ "$(grep -c 'No messages returned from query' "$GH_LOG")" -ge 2 ] || fail "AD: the comment lacks both log tails: $(grep issues/90 "$GH_LOG")"
grep -q 'First end' "$GH_LOG" || fail "AD: the first tail is not named"
grep -q 'Second end' "$GH_LOG" || fail "AD: the second tail is not named"
[ ! -e "$state/90.apierror" ] || fail "AD: the count outlived needs-human"
# One end, then a session that runs: the count is over.
board 91
session 91-sonnet delivered pr "vanish:$apierr"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AD: serve failed: $(cat "$work/out")"
session 91-sonnet delivered pr
SENIOR_MODE_NOW=1800000100 once || fail "AD: serve failed: $(cat "$work/out")"
outcome_of 91 delivered AD
[ ! -e "$state/91.apierror" ] || fail "AD: a delivery kept the API error count"
grep 'issues/91/' "$GH_LOG" | grep -v 'comments?per_page' | grep -vq worker && fail "AD: a recovered ticket got needs-human"
# A batch that ends this way: every ticket goes back to Ready together, none is failed.
saved_fields=$fields
fields=$(jq '. + {Paths: {id: "F_PA"}}' <<<"$fields")
config '{"maxConsecutiveFailures": 1}'
board 92 93
paths_of 92 'src/a/**'
paths_of 93 'src/a/x.ts'
session 92-sonnet "" "" "vanish:$apierr"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AD: serve failed: $(cat "$work/out")"
[ -s "$state/92.apierror" ] || fail "AD: the batch end is not an API error: $(cat "$work/out")"
[ ! -e "$state/92.json" ] && [ ! -e "$state/93.json" ] || fail "AD: a ticket of the batch was marked failed"
grep -q 'issues/9[23]/.*\(needs-human\|comments\)' "$GH_LOG" && fail "AD: a ticket of the batch got needs-human at the first end"
grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG" | grep -qx 2 || fail "AD: the batch is not back to Ready: $(grep item-edit "$GH_LOG")"
SENIOR_MODE_NOW=1800000100 once || fail "AD: serve failed: $(cat "$work/out")"
for n in 92 93; do
  grep -q "issues/$n/comments" "$GH_LOG" || fail "AD: #$n of the batch is not needs-human: $(grep issues/9 "$GH_LOG")"
done
fields=$saved_fields

# A session that dies at startup with no output at all is a transient end too (#334); the third in a row, across tickets,
# holds every launch until launch-backoff-until, said in the log, and escalates nothing.
config '{"parallel": 3, "maxConsecutiveFailures": 1}'
board 76 77 78 79
for t in 76 77 78; do session "$t-sonnet" delivered pr "flaky:Claude Code is still loading your organization's settings."; done
session 79-sonnet delivered pr
rm -f "$FIX"/flaky-done-*
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AA: serve failed: $(cat "$work/out")"
grep -q '^app-7[678] opus' "$CLAUDE_LOG" && fail "AA: a startup failure escalated: $(cat "$CLAUDE_LOG")"
[ "$(cat "$state/startup-streak" 2>/dev/null)" = 3 ] || fail "AA: the startup streak is not 3: $(cat "$state/startup-streak" 2>&1)"
[ "$(cut -d' ' -f1 "$state/launch-backoff-until" 2>/dev/null)" = 1800000120 ] || fail "AA: no launch backoff of 120s: $(cat "$state/launch-backoff-until" 2>&1)"
grep -q '3 sessions in a row died at startup; not launching until' "$work/out" || fail "AA: the streak is not said: $(cat "$work/out")"
[ ! -e "$state/paused" ] || fail "AA: startup failures tripped the breaker"
SENIOR_MODE_NOW=1800000060 once || fail "AA: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "AA: a session started in the launch backoff: $(cat "$CLAUDE_LOG")"
grep -q 'died at startup in a row' "$work/out" || fail "AA: the launch backoff is not said: $(cat "$work/out")"
SENIOR_MODE_NOW=1800000121 once || fail "AA: serve failed: $(cat "$work/out")"
started 76 || fail "AA: not launched after the launch backoff: $(cat "$CLAUDE_LOG")"
# No output and exit 1 within autonomy.startupSeconds: the same, by itself.
board 80
rm -f "$FIX/claude-80-sonnet"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AA: serve failed: $(cat "$work/out")"
[ "$(cat "$state/80.transient" 2>/dev/null)" = 1 ] || fail "AA: a session with no output at startup is not a transient end: $(cat "$work/out")"
{ [ ! -e "$state/80.json" ] && ! { grep 'issues/80/' "$GH_LOG" | grep -vq worker; }; } || fail "AA: a session with no output at startup counted as a failure"
fi

[ "$failures" -eq 0 ] && echo "serve transient: all cases pass"
exit "$failures"
