#!/usr/bin/env bash
# Tests for `senior-mode serve`: the launch with the resolved row of `models` (#762, spec 330 sections 5.3, 5.4, 5.6): the model and the
# escalation of a row, the fallback after transient ends, the budget, a model the CLI rejects, the floors again at the launch.
# Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
groups=3
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

alerts() { grep -c '"event":"config"' "$CURL_LOG" || true; }
hook='{"webhook": "https://hooks.example/h"}'

if want 1; then
# A: no `models` key, or a row for another role: a failed ticket is retried on Opus as it always was.
config '{"parallel": 1}'
board 15
session 15-sonnet "failed: no luck"
session 15-opus delivered pr
fresh
once || fail "A: serve failed: $(cat "$work/out")"
grep -q '^app-15 opus' "$CLAUDE_LOG" || fail "A: not retried on Opus: $(cat "$CLAUDE_LOG")"
outcome_of 15 delivered A
gd_config '.models = [{role: "scout", model: "haiku"}]'
board 15
fresh
once || fail "A: serve failed: $(cat "$work/out")"
grep -q '^app-15 opus' "$CLAUDE_LOG" || fail "A: a row for another role changed the retry: $(cat "$CLAUDE_LOG")"
grep -q '^app-15 sonnet' "$CLAUDE_LOG" || fail "A: the first session is not on Sonnet: $(cat "$CLAUDE_LOG")"

# B: the row's escalation: `after` failed sessions, then the step, with its effort. A row that reached its step starts on it.
# autonomy.escalate false: the first model all the time.
config '{"parallel": 1}'
gd_config '.models = [{role: "implementer", model: "sonnet", escalate: [{after: 2, model: "opus", effort: "high"}]}]'
board 62
session 62-sonnet "failed: no luck"
session 62-opus delivered pr
fresh
once || fail "B: serve failed: $(cat "$work/out")"
[ "$(grep -c '^app-62 sonnet' "$CLAUDE_LOG")" = 2 ] || fail "B: not two sessions on Sonnet before the step: $(cat "$CLAUDE_LOG")"
[ "$(grep -c '^app-62 opus' "$CLAUDE_LOG")" = 1 ] || fail "B: not one session on Opus after two failed sessions: $(cat "$CLAUDE_LOG")"
[ "$(sed -n 3p <<<"$(grep -o '^app-62 [a-z]*' "$CLAUDE_LOG")")" = "app-62 opus" ] || fail "B: Opus is not the third session: $(cat "$CLAUDE_LOG")"
[ "$(cat "$state/62.fails.implementer" 2>/dev/null)" = 2 ] || fail "B: the failures are not counted: $(cat "$state/62.fails.implementer" 2>&1)"
grep -q -- '--effort high' "$FIX/args-all-62" || fail "B: the step's effort is not passed: $(cat "$FIX/args-all-62")"
outcome_of 62 delivered B
# One failed session of the ticket on record and after: 1: the first session of the ticket is already the escalated one.
gd_config '.models = [{role: "implementer", model: "sonnet", escalate: [{after: 1, model: "opus"}]}]'
board 63
session 63-opus delivered pr
fresh
mkdir -p "$state"
echo 1 >"$state/63.fails.implementer"
once || fail "B: serve failed: $(cat "$work/out")"
grep -q '^app-63 opus' "$CLAUDE_LOG" || fail "B: not on Opus with a failed session on record: $(cat "$CLAUDE_LOG")"
config '{"parallel": 1, "escalate": false}'
gd_config '.models = [{role: "implementer", model: "sonnet", escalate: [{after: 1, model: "opus"}]}]'
board 63
session 63-sonnet delivered pr
fresh
mkdir -p "$state"
echo 1 >"$state/63.fails.implementer"
once || fail "B: serve failed: $(cat "$work/out")"
grep -q '^app-63 sonnet' "$CLAUDE_LOG" || fail "B: autonomy.escalate false did not keep the first model: $(cat "$CLAUDE_LOG")"
grep -q '^app-63 opus' "$CLAUDE_LOG" && fail "B: autonomy.escalate false escalated"
fi

if want 2; then
# C: three transient ends in a row on Sonnet: the fourth launch uses the fallback; no transient end is a failure; the log says
# fallback. A ticket that is fresh probes the first model again, and its session that ends for its own reasons resets the streak.
config '{"maxConsecutiveFailures": 1}'
gd_config '.models = [{role: "implementer", model: "sonnet", fallback: {model: "haiku"}}]'
board 63
rm -f "$FIX"/flaky-done-*
session 63-sonnet delivered pr "flaky3:getaddrinfo EAI_AGAIN api.anthropic.com"
session 63-haiku delivered pr
fresh
t0=1800000000
for t in 0 31 92; do
  SENIOR_MODE_NOW=$((t0 + t)) once || fail "C: serve failed: $(cat "$work/out")"
  grep -q '^app-63 sonnet' "$CLAUDE_LOG" || fail "C: poll $t: no session on Sonnet: $(cat "$CLAUDE_LOG")"
done
[ "$(cat "$state/fallback-sonnet" 2>/dev/null)" = 3 ] || fail "C: the streak is not 3: $(cat "$state/fallback-sonnet" 2>&1)"
SENIOR_MODE_NOW=$((t0 + 213)) once || fail "C: serve failed: $(cat "$work/out")"
grep -q '^app-63 haiku' "$CLAUDE_LOG" || fail "C: the fourth launch is not on Haiku: $(cat "$CLAUDE_LOG")"
grep -q 'fallback' "$work/out" || fail "C: the fallback is not said: $(cat "$work/out")"
[ ! -e "$state/paused" ] || fail "C: a transient end counted as a failure"
[ ! -s "$state/63.fails.implementer" ] || fail "C: a transient end is counted in the failures of the row: $(cat "$state/63.fails.implementer")"
outcome_of 63 delivered C
board 64
session 64-sonnet delivered pr
SENIOR_MODE_NOW=$((t0 + 300)) once || fail "C: serve failed: $(cat "$work/out")"
grep -q '^app-64 sonnet' "$CLAUDE_LOG" || fail "C: a fresh ticket does not probe Sonnet: $(cat "$CLAUDE_LOG")"
[ ! -e "$state/fallback-sonnet" ] || fail "C: a session that ended for its own reasons did not reset the streak: $(cat "$state/fallback-sonnet")"

# D: budget.cost: the implementer sessions of the ticket cost 8.40, the row allows 8.0: no further session, needs-human with the
# cause budget (row and figures), RUN_FAILS unchanged. Not a failure: serve is not paused.
config '{"maxConsecutiveFailures": 1}'
gd_config '.models = [{role: "implementer", model: "sonnet", budget: {cost: 8.0}}]'
board 66
session 66-sonnet delivered pr
fresh
mkdir -p "$state"
printf '%s\n' '{"session":"s1","ticket":66,"role":"ticket","model":"sonnet","started":1799990000,"ended":1800000000,"input":1,"output":1,"cacheCreate":0,"cacheRead":0,"usd":8.4,"source":"result"}' >"$state/ledger-2027-01"
once || fail "D: serve failed: $(cat "$work/out")"
started 66 && fail "D: a session started over the budget: $(cat "$CLAUDE_LOG")"
grep -q 'issues/66/labels.*needs-human' "$GH_LOG" || fail "D: not needs-human: $(cat "$GH_LOG")"
grep -qF 'budget: $8.40 of $8.00' "$GH_LOG" || fail "D: the figures are not said: $(cat "$GH_LOG")"
grep -qF '"role":"implementer"' "$GH_LOG" || fail "D: the row is not said: $(cat "$GH_LOG")"
[ ! -e "$state/paused" ] || fail "D: the budget counted as a failure"
# The sessions of a ticket: the budget counts them, a resumed transient end is not one.
gd_config '.models = [{role: "implementer", model: "sonnet", budget: {sessions: 1}}]'
board 67
session 67-sonnet delivered pr
fresh
mkdir -p "$state"
echo 1 >"$state/67.sessions.implementer"
once || fail "D: serve failed: $(cat "$work/out")"
started 67 && fail "D: a session started over budget.sessions: $(cat "$CLAUDE_LOG")"
grep -q 'issues/67/labels.*needs-human' "$GH_LOG" || fail "D: budget.sessions is not needs-human: $(cat "$GH_LOG")"
board 68
rm -f "$FIX"/flaky-done-*
session 68-sonnet delivered pr "flaky:getaddrinfo EAI_AGAIN api.anthropic.com"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "D: serve failed: $(cat "$work/out")"
started 68 || fail "D: the first session did not start: $(cat "$CLAUDE_LOG")"
SENIOR_MODE_NOW=1800000031 once || fail "D: serve failed: $(cat "$work/out")"
started 68 || fail "D: the session resumed after a transient end is counted by budget.sessions: $(cat "$CLAUDE_LOG")"
outcome_of 68 delivered D
# budget.minutes replaces autonomy.sessionTimeout for the row.
export SENIOR_MODE_TIMEOUT_UNIT=1
config '{"startupMinutes": 30, "stallMinutes": 30, "sessionTimeout": 100}'
gd_config '.models = [{role: "implementer", model: "sonnet", budget: {minutes: 1}}]'
board 69
session 69-sonnet "" "" hang
fresh
once || fail "D: serve failed: $(cat "$work/out")"
grep -q 'timed out after 1 minute' "$work/out" || fail "D: budget.minutes did not stop the session: $(cat "$work/out")"
unset SENIOR_MODE_TIMEOUT_UNIT
fi

if want 3; then
# E: a row naming a model the CLI does not know: the first session ends with the CLI's error; the second runs on the default row;
# one `config` alert names the row; RUN_FAILS is unchanged; the ticket is delivered.
config '{"maxConsecutiveFailures": 1}' '{}' "$hook"
gd_config '.models = [{role: "implementer", model: "claud-opus", tier: 2}]'
board 80
rm -f "$FIX"/flaky-done-*
session 80-claud-opus delivered pr "flaky:There's an issue with the selected model (claud-opus). It may not exist or you may not have access to it."
session 80-sonnet delivered pr
fresh
: >"$CURL_LOG"
once || fail "E: serve failed: $(cat "$work/out")"
grep -q '^app-80 claud-opus' "$CLAUDE_LOG" || fail "E: no session on the rejected model: $(cat "$CLAUDE_LOG")"
[ ! -e "$state/80.json" ] || fail "E: an outcome was recorded for a rejected model: $(cat "$state/80.json")"
[ ! -e "$state/paused" ] || fail "E: a rejected model counted as a failure"
[ -s "$state/80.rejected.implementer" ] || fail "E: the rejection is not on record"
[ "$(alerts)" = 1 ] || fail "E: not one config alert: $(cat "$CURL_LOG")"
grep '"event":"config"' "$CURL_LOG" | grep -q 'claud-opus' || fail "E: the alert does not name the row: $(cat "$CURL_LOG")"
grep -q 'issues/80/labels.*needs-human' "$GH_LOG" && fail "E: a rejected model made the ticket needs-human"
once || fail "E: serve failed: $(cat "$work/out")"
grep -q '^app-80 sonnet' "$CLAUDE_LOG" || fail "E: the second session is not on the default row: $(cat "$CLAUDE_LOG")"
outcome_of 80 delivered E
[ "$(alerts)" = 1 ] || fail "E: the alert was sent again: $(cat "$CURL_LOG")"
[ ! -e "$state/paused" ] || fail "E: serve is paused"
# status lists the rows the CLI rejected while they are still configured.
(cd "$repo" && "$cli" status --json 2>/dev/null) | jq -e '.rejectedRows | any(.[]; .model == "claud-opus")' >/dev/null || fail "E: status does not list the rejected row: $(cd "$repo" && "$cli" status --json 2>&1 | head -c 600)"

# F: the reviewer's row equals the implementer's configured model: when about to launch the reviewer is held, with one config alert
# and the ticket needs-human with the cause config; it is not alerted again at the next poll.
config '{}' '{}' "$hook"
gd_config '.models = [{role: "implementer", model: "opus"}]'
sha=$(mkbranch feat/61-x f61.txt)
boardx "61:In review:S:P1 next"
prs_reset
pr 161 feat/61-x "$sha" clean
st "$sha" "senior-mode/ci success"
session 61-opus-reviewer "reviewed: success" "" "" review:success
fresh
: >"$CURL_LOG"
once || fail "F: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "F: the reviewer launched on the model of the implementer: $(cat "$CLAUDE_LOG")"
[ "$(alerts)" = 1 ] || fail "F: not one config alert: $(cat "$CURL_LOG")"
grep -q 'issues/61/labels.*needs-human' "$GH_LOG" || fail "F: the ticket is not needs-human: $(cat "$GH_LOG")"
grep -q 'config: ' "$GH_LOG" "$work/out" || fail "F: the cause config is not said: $(cat "$work/out")"
once || fail "F: serve failed: $(cat "$work/out")"
[ "$(alerts)" = 1 ] || fail "F: a second alert at the next poll: $(cat "$CURL_LOG")"
# The floors at the launch of an implementer: the reviewer's row is the implementer's tier at best: the ticket stays Ready, one alert.
config '{}' '{}' "$hook"
gd_config '.models = [{role: "reviewer", model: "haiku"}]'
prs_reset
board 82
session 82-sonnet delivered pr
fresh
: >"$CURL_LOG"
once || fail "F: serve failed: $(cat "$work/out")"
started 82 && fail "F: the implementer launched with a reviewer row below its tier: $(cat "$CLAUDE_LOG")"
[ "$(alerts)" = 1 ] || fail "F: not one config alert for the implementer: $(cat "$CURL_LOG")"
grep -q 'issues/82/labels.*needs-human' "$GH_LOG" && fail "F: the ticket of an implementer is needs-human"
grep -q 'item-edit.*--single-select-option-id o2' "$GH_LOG" && fail "F: the ticket left Ready: $(grep item-edit "$GH_LOG")"
once || fail "F: serve failed: $(cat "$work/out")"
[ "$(alerts)" = 1 ] || fail "F: a second alert at the next poll: $(cat "$CURL_LOG")"
fi

[ "$failures" -eq 0 ] && echo "serve models: all cases pass"
exit "$failures"
