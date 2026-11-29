#!/usr/bin/env bash
# Tests for `senior-mode serve`: alerts and holds. The alerts and the webhook, the daily digest, the environment holds (disk, gh), the
# unknown failures of one ticket, a red base head. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
groups=3
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

if want 1; then
# J: alerts (#155). A failed ticket gets needs-human and a mention of the repository owner, and the webhook gets
# {event, repo, number, url, reason}; a ticket stopped for good (timeout) is a needs-human event; the breaker
# pause is an event without a number. A webhook that fails does not stop serve; no webhook, no curl.
: >"$CURL_LOG"
config '{"escalate": false}' '{}' '{"webhook": "https://hooks.example/senior"}'
board 60
session 60-sonnet "failed: it broke"
fresh
once || fail "J: serve failed: $(cat "$work/out")"
grep -q 'issues/60/labels.*needs-human' "$GH_LOG" || fail "J: failed ticket not labelled needs-human: $(cat "$GH_LOG")"
grep -q 'issues/60/comments.*@acme' "$GH_LOG" || fail "J: the owner is not mentioned: $(cat "$GH_LOG")"
jq -e '.event == "failed" and .repo == "acme/app" and .number == 60 and .url == "https://github.com/acme/app/issues/60"
  and (.reason | test("it broke"))' <<<"$(sed -n 's/.* -d //p' "$CURL_LOG" | head -n 1)" >/dev/null ||
  fail "J: webhook payload wrong: $(cat "$CURL_LOG")"
grep -q 'https://hooks.example/senior' "$CURL_LOG" || fail "J: webhook url not called: $(cat "$CURL_LOG")"
config '{"escalate": false}' '{}' '{"mention": "bob"}'
session 60-sonnet "failed: it broke"
: >"$CURL_LOG"
fresh
once || fail "J: serve failed: $(cat "$work/out")"
grep -q 'issues/60/comments.*@bob' "$GH_LOG" || fail "J: notify.mention not used: $(cat "$GH_LOG")"
[ ! -s "$CURL_LOG" ] || fail "J: curl called without notify.webhook: $(cat "$CURL_LOG")"
# SENIOR_MODE_NOTIFY_WEBHOOK (#522) gives the webhook out of the tracked config and wins over the key; empty, the
# key applies.
session 60-sonnet "failed: it broke"
: >"$CURL_LOG"
fresh
SENIOR_MODE_NOTIFY_WEBHOOK=https://env.example/alone once || fail "J: serve failed: $(cat "$work/out")"
grep -q 'https://env.example/alone' "$CURL_LOG" || fail "J: the variable alone is not used: $(cat "$CURL_LOG")"
config '{"escalate": false}' '{}' '{"webhook": "https://hooks.example/senior"}'
session 60-sonnet "failed: it broke"
: >"$CURL_LOG"
fresh
SENIOR_MODE_NOTIFY_WEBHOOK=https://env.example/wins once || fail "J: serve failed: $(cat "$work/out")"
grep -q 'https://env.example/wins' "$CURL_LOG" || fail "J: the variable does not win over notify.webhook: $(cat "$CURL_LOG")"
! grep -q 'hooks.example' "$CURL_LOG" || fail "J: notify.webhook called despite the variable: $(cat "$CURL_LOG")"
session 60-sonnet "failed: it broke"
: >"$CURL_LOG"
fresh
SENIOR_MODE_NOTIFY_WEBHOOK='' once || fail "J: serve failed: $(cat "$work/out")"
grep -q 'https://hooks.example/senior' "$CURL_LOG" || fail "J: an empty variable hides notify.webhook: $(cat "$CURL_LOG")"
# A timeout is a needs-human event; a failing webhook is said on stderr and serve goes on. batchMinutes 0: no wait (#308).
config '{"sessionTimeout": 1}' '{}' '{"webhook": "https://hooks.example/senior", "batchMinutes": 0}'
board 61
session 61-sonnet "" "" hang
touch "$FIX/curl-fails"
fresh
# The watchdog stops a session once and resumes it; this is the second stop, the ticket's own.
mkdir -p "$state" && echo 1 >"$state/61.resumed"
SENIOR_MODE_TIMEOUT_UNIT=1 once || fail "J: serve failed with a failing webhook: $(cat "$work/out")"
rm -f "$FIX/curl-fails"
grep -q '"event":"decisions"' "$CURL_LOG" || fail "J: no decisions event: $(cat "$CURL_LOG")"
grep -q 'webhook' "$work/out" || fail "J: the failing webhook is not said: $(cat "$work/out")"
# The questions are batched (#308): a needs-human event labels and mentions at once but is queued, and the webhook gets one
# `decisions` notification once the oldest has waited notify.batchMinutes (default 60), whatever the number of questions.
config '{"sessionTimeout": 1}' '{}' '{"webhook": "https://hooks.example/senior"}'
board 61
session 61-sonnet "" "" hang
: >"$CURL_LOG"
fresh
# The second stop again: the first is resumed, and which of the two timers fires first is a race.
mkdir -p "$state" && echo 1 >"$state/61.resumed"
SENIOR_MODE_TIMEOUT_UNIT=1 once || fail "J: serve failed: $(cat "$work/out")"
grep -q 'issues/61/labels.*needs-human' "$GH_LOG" || fail "J: the question did not label the ticket at once: $(cat "$GH_LOG")"
[ ! -s "$CURL_LOG" ] || fail "J: a question went out before its batch: $(cat "$CURL_LOG")"
[ "$(wc -l <"$state/questions")" = 1 ] || fail "J: the question is not queued: $(cat "$state/questions" 2>&1)"
now=$SENIOR_MODE_NOW
printf '{"at": %s, "number": 7, "url": "https://github.com/acme/app/issues/7", "reason": "first\\u0007 question"}\n' "$((now - 600))" >>"$state/questions"
printf '{"at": %s, "number": 8, "url": "https://github.com/acme/app/issues/8", "reason": "second"}\n' "$((now - 300))" >>"$state/questions"
board
once || fail "J: serve failed: $(cat "$work/out")"
[ ! -s "$CURL_LOG" ] || fail "J: the batch went out before batchMinutes: $(cat "$CURL_LOG")"
SENIOR_MODE_NOW=$((now + 3601)) once || fail "J: serve failed: $(cat "$work/out")"
[ "$(wc -l <"$CURL_LOG")" = 1 ] || fail "J: not one notification for three questions: $(cat "$CURL_LOG")"
jq -e '.event == "decisions" and .number == null and .count == 3 and (.items | map(.number) | sort) == [7, 8, 61]
  and (.reason | startswith("3 decisions wait for you: ") and length <= 300 and (test("[[:cntrl:]]") | not))' \
  <<<"$(sed -n 's/.* -d //p' "$CURL_LOG")" >/dev/null || fail "J: batched payload wrong: $(cat "$CURL_LOG")"
[ ! -s "$state/questions" ] || fail "J: the queue is not emptied: $(cat "$state/questions")"
# The breaker pause.
config '{"parallel": 3, "maxConsecutiveFailures": 2, "escalate": false}' '{"breakerCooldown": 100}' '{"webhook": "https://hooks.example/senior"}'
board 62 63
session 62-sonnet "failed: broke"
session 63-sonnet "failed: broke too"
: >"$CURL_LOG"
fresh
once || fail "J: serve failed: $(cat "$work/out")"
[ "$(grep -c '"event":"breaker"' "$CURL_LOG")" = 1 ] || fail "J: breaker event not sent once: $(cat "$CURL_LOG")"
grep '"event":"breaker"' "$CURL_LOG" | grep -q '"number":null' || fail "J: breaker event has a number: $(cat "$CURL_LOG")"
rm -f "$state/paused"

# K: the daily digest (#155): `status --since 24h` posted as a Project status update once a day.
: >"$FIX/status-updates"
config '{}' '{}' '{"digest": true}'
board 70
session 70-sonnet delivered pr
fresh
SENIOR_MODE_NOW=1800000000 once || fail "K: serve failed: $(cat "$work/out")"
[ "$(grep -c 'createProjectV2StatusUpdate' "$FIX/status-updates")" = 1 ] || fail "K: no status update posted: $(cat "$work/out")"
jq -e '.variables.project == "PVT_1" and (.variables.body | test("Done in the last 24h"))' "$FIX/status-updates" >/dev/null ||
  fail "K: status update wrong: $(cat "$FIX/status-updates")"
[ "$(cat "$state/digest" 2>/dev/null)" = 1800000000 ] || fail "K: the mark is not kept: $(cat "$state/digest" 2>&1)"
SENIOR_MODE_NOW=1800003600 once || fail "K: serve failed: $(cat "$work/out")"
[ "$(grep -c 'createProjectV2StatusUpdate' "$FIX/status-updates")" = 1 ] || fail "K: a second digest within the day"
SENIOR_MODE_NOW=1800086400 once || fail "K: serve failed: $(cat "$work/out")"
[ "$(grep -c 'createProjectV2StatusUpdate' "$FIX/status-updates")" = 2 ] || fail "K: no digest the next day: $(cat "$work/out")"
config '{}' '{}' '{"digest": false}'
rm -f "$state/digest"
SENIOR_MODE_NOW=1800200000 once || fail "K: serve failed: $(cat "$work/out")"
[ "$(grep -c 'createProjectV2StatusUpdate' "$FIX/status-updates")" = 2 ] || fail "K: digest posted with notify.digest false"

fi
if want 2; then
# K2: the digest of the day through the webhook (#309). Sent once a day after notify.digestAt, with the pull requests
# merged and the cost of the tokens; nothing without activity, before the time, without a webhook or twice a day.
export TZ=UTC
digest_cfg='{"digestAt": "08:00", "webhook": "https://hooks.example/digest"}'
digests() { grep -c '"event":"digest"' "$CURL_LOG"; }
usage_line() { printf '{"ticket": 70, "role": "ticket", "at": "2027-01-15T06:00:00Z", "model": "claude-fable-5-2", "input": 1000000, "output": 0, "cacheRead": 0, "cacheWrite5m": 0, "cacheWrite1h": 0}\n' >"$repo/.git/senior-mode/usage.jsonl"; }
rm -f "$repo/.git/senior-mode/usage.jsonl"
config '{}' '{}' "$digest_cfg"
board
fresh
: >"$CURL_LOG"
once || fail "K2: serve failed: $(cat "$work/out")"
[ "$(digests)" = 0 ] || fail "K2: a digest with no activity: $(cat "$CURL_LOG")"
jq -c '.data.repository = {merged: {nodes: [{number: 300, title: "A change", mergedAt: "2027-01-15T07:00:00Z"}]}}' "$FIX/board.json" >"$FIX/board.tmp" &&
  mv "$FIX/board.tmp" "$FIX/board.json"
usage_line
: >"$CURL_LOG"
SENIOR_MODE_NOW=1799999000 once || fail "K2: serve failed: $(cat "$work/out")"
[ "$(digests)" = 0 ] || fail "K2: a digest before digestAt: $(cat "$CURL_LOG")"
fresh
config '{}' '{}' '{"digestAt": "08:00"}'
: >"$CURL_LOG"
once || fail "K2: serve failed: $(cat "$work/out")"
[ "$(digests)" = 0 ] || fail "K2: a digest without a webhook: $(cat "$CURL_LOG")"
config '{}' '{}' "$digest_cfg"
fresh
: >"$CURL_LOG"
once || fail "K2: serve failed: $(cat "$work/out")"
[ "$(digests)" = 1 ] || fail "K2: no digest at digestAt: $(cat "$work/out")"
grep -q 'https://hooks.example/digest' "$CURL_LOG" || fail "K2: webhook url not called: $(cat "$CURL_LOG")"
jq -e '.event == "digest" and .repo == "acme/app" and .number == null and .url == null and .digest.merged == 1
  and .digest.tokens.usd == 8 and .digest.tokens.input == 1000000 and (.digest.board | has("drift"))
  and (.reason | test("Merged pull requests: 1")) and (.reason | test("Needs a human: nothing")) and (.reason | test("Token cost: \\$8 "))' \
  <<<"$(sed -n 's/.* -d //p' "$CURL_LOG" | head -n 1)" >/dev/null || fail "K2: digest payload wrong: $(cat "$CURL_LOG")"
[ "$(cat "$state/digest-at")" = 2027-01-15 ] || fail "K2: the day is not kept: $(cat "$state/digest-at" 2>&1)"
: >"$CURL_LOG"
once || fail "K2: serve failed: $(cat "$work/out")"
[ "$(digests)" = 0 ] || fail "K2: a second digest the same day"
SENIOR_MODE_NOW=1800086400 once || fail "K2: serve failed: $(cat "$work/out")"
[ "$(digests)" = 1 ] || fail "K2: no digest the next day: $(cat "$work/out")"
rm -f "$repo/.git/senior-mode/usage.jsonl"
unset TZ

# AB: a disk problem (#377, spec 373 section 1): the session's end cleans (logs over 7 days), probes again and, still
# red, holds every launch with the exact cause, one alert, no failure, no needs-human; the cheap probes run at each
# poll, and a green one lifts the hold by itself with a `recovered` alert and the ticket starts.
config '{"maxConsecutiveFailures": 1}' '{}' '{"webhook": "https://hooks.example/h"}'
board 72 73
session 72-sonnet "failed: environment: npm install failed: ENOSPC: no space left on device"
session 73-sonnet delivered pr
fresh
mkdir -p "$state"
echo old >"$state/9-sonnet.log"
echo new >"$state/10-sonnet.log"
touch -d '10 days ago' "$state/9-sonnet.log"
: >"$FIX/status-updates"
: >"$CURL_LOG"
echo 'echo 100 >"$FIX/disk-free"' >"$FIX/after-72"
SENIOR_MODE_NOW=1800000000 once || fail "AB: serve failed: $(cat "$work/out")"
grep -q '^app-72 opus' "$CLAUDE_LOG" && fail "AB: an environment end was escalated"
[ ! -e "$state/9-sonnet.log" ] && [ -e "$state/10-sonnet.log" ] || fail "AB: the logs over 7 days are not the ones removed: $(ls "$state")"
grep -q 'holding all launches, environment problem (disk): #72: .*no space left' "$work/out" || fail "AB: no diagnosis in the log: $(cat "$work/out")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = disk ] || fail "AB: no hold: $(cat "$state/held" 2>&1)"
jq -e '.detail | test("disk full, 100 MB free of autonomy.minDiskMB 2048 on /")' "$state/held" >/dev/null || fail "AB: the hold does not name the disk and mount: $(cat "$state/held")"
[ ! -e "$state/paused" ] && [ ! -e "$state/72.json" ] || fail "AB: an environment end counted as a failure"
grep 'issues/72/' "$GH_LOG" | grep -vq worker && fail "AB: an environment end made the ticket needs-human"
grep -q AT_RISK "$FIX/status-updates" || fail "AB: the hold is not in the Project status: $(cat "$FIX/status-updates")"
[ "$(grep -c '"event":"environment"' "$CURL_LOG")" = 1 ] || fail "AB: not exactly one alert: $(cat "$CURL_LOG" 2>&1)"
grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG" | grep -qx 1 || fail "AB: #72 not back to Ready"
[ ! -s "$CLAUDE_LOG" ] || [ "$(grep -c '^app-' "$CLAUDE_LOG")" = 1 ] || fail "AB: a second session started in the hold: $(cat "$CLAUDE_LOG")"
# Held: nothing starts, the cheap probe is red at every poll, and there is still one alert.
: >"$CLAUDE_LOG"
SENIOR_MODE_NOW=1800000030 once || fail "AB: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "AB: a session started while held: $(cat "$CLAUDE_LOG")"
grep -q 'environment problem (disk)' "$work/out" || fail "AB: the hold is not said: $(cat "$work/out")"
grep -q 'the probe is red' "$work/out" || fail "AB: a red probe is not said: $(cat "$work/out")"
[ "$(grep -c '"event":"environment"' "$CURL_LOG")" = 1 ] || fail "AB: a second alert for the same hold: $(cat "$CURL_LOG")"
session 72-sonnet delivered pr
rm -f "$FIX/disk-free" "$FIX/after-72"
SENIOR_MODE_NOW=1800000061 once || fail "AB: serve failed: $(cat "$work/out")"
grep -q 'environment is healthy again' "$work/out" || fail "AB: not resumed on a green probe: $(cat "$work/out")"
[ ! -e "$state/held" ] || fail "AB: the hold is not lifted"
started 72 || fail "AB: #72 not started after the hold: $(cat "$CLAUDE_LOG")"
grep -q ON_TRACK "$FIX/status-updates" || fail "AB: the resume is not in the Project status"
[ "$(grep -c '"event":"recovered"' "$CURL_LOG")" = 1 ] || fail "AB: no recovered alert: $(cat "$CURL_LOG")"
# With room again after the clean, a session dead of ENOSPC is a transient end: no hold, no failure.
board 72
session 72-sonnet delivered pr "flaky:ENOSPC: no space left on device"
rm -f "$FIX"/flaky-done-*
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AB: serve failed: $(cat "$work/out")"
[ ! -e "$state/held" ] && [ "$(cat "$state/72.transient" 2>/dev/null)" = 1 ] || fail "AB: ENOSPC with room again is not a transient end: $(cat "$work/out")"
# gh not signed in: the probe is gh's; nothing is labelled needs-human; it resumes by itself once gh answers.
board 74
session 74-sonnet "failed: environment: HTTP 401 Bad credentials"
fresh
touch "$FIX/gh-auth-bad"
SENIOR_MODE_NOW=1800000000 once || fail "AB: serve failed: $(cat "$work/out")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = gh-auth ] || fail "AB: gh auth not recognised: $(cat "$state/held" 2>&1)"
grep 'issues/74/' "$GH_LOG" | grep -vq worker && fail "AB: a gh auth problem made the ticket needs-human"
SENIOR_MODE_NOW=1800000061 once || fail "AB: serve failed: $(cat "$work/out")"
grep -q 'the probe is red' "$work/out" || fail "AB: gh auth probe not red: $(cat "$work/out")"
rm -f "$FIX/gh-auth-bad"
session 74-sonnet delivered pr
SENIOR_MODE_NOW=1800000122 once || fail "AB: serve failed: $(cat "$work/out")"
{ [ ! -e "$state/held" ] && started 74; } || fail "AB: not resumed once gh answers: $(cat "$work/out")"
# --resume lifts a hold and the breaker's pause by hand, and sets the trips to 0.
printf '%s\n%s\n' 1800009999 "paused by a test" >"$state/paused"
echo "2 1800000000" >"$state/breaker"
jq -nc '{cause: "deps", since: 1800000000, probe: "expensive", nextProbe: 1800009999, detail: "x"}' >"$state/held"
(cd "$repo" && "$cli" serve --resume) >"$work/out" 2>&1 || fail "AB: --resume failed: $(cat "$work/out")"
[ ! -e "$state/held" ] && [ ! -e "$state/paused" ] && [ ! -e "$state/breaker" ] || fail "AB: --resume left a hold: $(ls "$state")"
# Diagnose before blame: an end with no verdict while a cheap probe is red is the environment's, not the ticket's. A
# session's own `failed:` verdict stands (one failure for the breaker) and the hold starts before the next launch.
config '{"maxConsecutiveFailures": 1, "escalate": false}'
board 81
echo 'touch "$FIX/gh-auth-bad"' >"$FIX/after-81"
session 81-sonnet ""
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AB: serve failed: $(cat "$work/out")"
rm -f "$FIX/gh-auth-bad"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = gh-auth ] || fail "AB: an end with no verdict while gh is signed out is not the environment's: $(cat "$work/out")"
[ ! -e "$state/81.json" ] && [ ! -e "$state/paused" ] || fail "AB: it was counted as a failure: $(ls "$state")"
grep 'issues/81/' "$GH_LOG" | grep -vq worker && fail "AB: it made the ticket needs-human"
session 81-sonnet "failed: broke"
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AB: serve failed: $(cat "$work/out")"
rm -f "$FIX/gh-auth-bad"
outcome_of 81 failed AB
[ -e "$state/paused" ] && [ "$(jq -r .cause "$state/held" 2>/dev/null)" = gh-auth ] || fail "AB: a failed verdict is not both a failure and a hold: $(ls "$state")"
# With every probe green, an end with no verdict is the ticket's.
rm -f "$FIX/after-81"
session 81-sonnet ""
fresh
SENIOR_MODE_NOW=1800000000 once || fail "AB: serve failed: $(cat "$work/out")"
[ ! -e "$state/held" ] && outcome_of 81 failed AB

fi
if want 3; then
# AB2: a `failed: environment:` with a cause serve has no pattern for, and a probe that is always green (#569), is not
# launched again in a loop: the ticket waits 1, 2 minutes, the third end is needs-human with the last output and no more
# launch, one alert for the ticket, nothing sent by the retries. A new commit on the base branch lets it start again with
# a fresh count; `--resume` also starts the count again. Only that ticket waits (#630): the others keep launching, and a
# ticket labelled needs-human is launched by neither the retry nor `--resume`.
config '{"parallel": 2, "ticketsPerHour": 100, "sessionsPerHour": 100}' '{}' '{"webhook": "https://hooks.example/h"}'
board 691 692
session 691-sonnet "failed: environment: the build box is haunted"
session 692-sonnet delivered pr
fresh
: >"$CURL_LOG"
launches=0
other=0
poll691() {
  SENIOR_MODE_NOW=$1 once || fail "AB2: serve failed: $(cat "$work/out")"
  if started 691; then launches=$((launches + 1)); fi
  if started 692; then other=$((other + 1)); fi
}
poll691 1800000000
[ "$launches" = 1 ] || fail "AB2: the first launch is missing: $(cat "$work/out")"
[ ! -e "$state/held" ] || fail "AB2: an unknown failure of one ticket holds every launch: $(cat "$state/held")"
[ "$(cut -d' ' -f1 "$state/691.envhold" 2>/dev/null)" = 1800000060 ] || fail "AB2: the first backoff is not 1 minute: $(cat "$state/691.envhold" 2>&1)"
grep 'issues/691/' "$GH_LOG" | grep -vq worker && fail "AB2: the first end made the ticket needs-human"
poll691 1800000030
[ "$launches" = 1 ] || fail "AB2: relaunched inside the backoff: $(cat "$work/out")"
[ "$other" = 2 ] || fail "AB2: the other ticket did not launch while #691 waits: $other $(cat "$work/out")"
poll691 1800000061
[ "$launches" = 2 ] || fail "AB2: no retry after the backoff: $(cat "$work/out")"
[ "$(cut -d' ' -f1 "$state/691.envhold")" = 1800000181 ] || fail "AB2: the second backoff is not 2 minutes: $(cat "$state/691.envhold")"
poll691 1800000150
[ "$launches" = 2 ] || fail "AB2: relaunched inside the second backoff: $(cat "$work/out")"
poll691 1800000182
[ "$launches" = 3 ] || fail "AB2: no third launch: $(cat "$work/out")"
grep -q 'issues/691/labels' "$GH_LOG" || fail "AB2: the third end did not raise needs-human: $(cat "$GH_LOG")"
grep -q 'the build box is haunted' "$state/questions" || fail "AB2: the decision has no error output: $(cat "$state/questions" 2>&1)"
[ "$(cut -d' ' -f1 "$state/691.envhold")" = 0 ] || fail "AB2: attempts used up but a retry is planned: $(cat "$state/691.envhold")"
for t in 1800000300 1800010000 1800090000; do poll691 "$t"; done
[ "$launches" = 3 ] || fail "AB2: $launches launches of one ticket with nothing changed: $(cat "$work/out")"
grep -q 'attempts used up' "$work/out" || fail "AB2: the stop is not said: $(cat "$work/out")"
[ "$(grep -c '"event":"environment"' "$CURL_LOG")" = 1 ] || fail "AB2: not one alert for the ticket: $(cat "$CURL_LOG")"
[ "$(grep -c '"event":"recovered"' "$CURL_LOG")" = 0 ] || fail "AB2: a retry sent recovered: $(cat "$CURL_LOG")"
[ ! -e "$state/paused" ] && [ ! -e "$state/691.json" ] || fail "AB2: the unknown failures counted for the breaker"
# A new commit on the base branch: one new attempt, counted from 1.
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "fix: something"
git -C "$repo" push -q origin main
poll691 1800090060
[ "$launches" = 4 ] || fail "AB2: a change on the base branch did not lift the wait: $(cat "$work/out")"
[ "$(cut -d' ' -f1 "$state/691.envhold")" = 1800090120 ] || fail "AB2: the count did not start again: $(cat "$state/691.envhold")"
# --resume lifts the wait and starts the count again.
(cd "$repo" && "$cli" serve --resume) >"$work/out" 2>&1 || fail "AB2: --resume failed: $(cat "$work/out")"
[ ! -e "$state/691.envhold" ] && [ ! -e "$state/691.envfail" ] || fail "AB2: --resume left the count: $(ls "$state")"
# A ticket labelled needs-human is not launched, by the retry or after --resume (#630).
items="[]"
fitem 691 Ready '["needs-human"]' "x"
fitem 692 Ready '[]' "x"
fboard
fresh
launches=0
other=0
poll691 1800100000
poll691 1800100061
[ "$launches" = 0 ] || fail "AB2: a needs-human ticket was launched: $(cat "$work/out")"
[ "$other" = 2 ] || fail "AB2: the ticket without the label did not launch: $other"
# The backoff is capped by serve.unknownBackoffMax and the attempts by serve.unknownMaxAttempts.
config '{}' '{"unknownBackoffMax": 1, "unknownMaxAttempts": 3}'
board 691
fresh
launches=0
poll691 1800100000
poll691 1800100061
[ "$(cut -d' ' -f1 "$state/691.envhold")" = 1800100121 ] || fail "AB2: the second backoff is not capped at 1 minute: $(cat "$state/691.envhold")"
config '{}' '{"unknownMaxAttempts": 2}'
fresh
launches=0
poll691 1800200000
poll691 1800200061
[ "$(cut -d' ' -f1 "$state/691.envhold")" = 0 ] && [ "$launches" = 2 ] || fail "AB2: two attempts are not the cap: $launches $(cat "$state/691.envhold")"

# AH: a red base head (spec 373 section 1): no ticket session starts and an approved green pull request waits (a red main
# pauses the merges, #312); a green main lifts the hold by itself, the pull request merges and the merge sets the breaker's
# trips back to 0.
config '{}'
boardx "94:In review:S:P1 next" "95:Ready:S:P1 next"
prs_reset
sha94=$(mkbranch feat/94-x f94.txt)
pr 194 feat/94-x "$sha94" clean
green "$sha94"
base=$(git -C "$repo" rev-parse origin/main)
st "$base" "senior-mode/ci failure"
session 95-sonnet delivered pr
fresh
mkdir -p "$state"
echo "2 1800000000" >"$state/breaker"
once || fail "AH: serve failed: $(cat "$work/out")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = main-red ] || fail "AH: a red main is not a hold: $(cat "$work/out")"
started 95 && fail "AH: a ticket started on a red main: $(cat "$CLAUDE_LOG")"
grep -q '^pr merge' "$GH_LOG" && fail "AH: a pull request merged on a red main: $(grep '^pr ' "$GH_LOG")"
grep -q 'Waiting for a human.*#94.*is red' "$work/out" || fail "AH: the pause of the merge is not said: $(cat "$work/out")"
[ -e "$state/breaker" ] || fail "AH: the trips were reset with no merge"
grep 'issues/95/' "$GH_LOG" | grep -vq worker && fail "AH: a red main made a ticket needs-human"
st "$base" "senior-mode/ci success"
once || fail "AH: serve failed: $(cat "$work/out")"
grep -q "^pr merge 194 --rebase --match-head-commit $sha94 -R acme/app$" "$GH_LOG" || fail "AH: the green pull request did not merge once main is green: $(grep '^pr ' "$GH_LOG")"
[ ! -e "$state/breaker" ] || fail "AH: a merged ticket did not reset the trips: $(cat "$state/breaker")"
[ ! -e "$state/held" ] || fail "AH: a green main did not lift the hold: $(cat "$state/held")"
started 95 || fail "AH: #95 not started once main is green: $(cat "$work/out")"
fi

[ "$failures" -eq 0 ] && echo "serve alerts: all cases pass"
exit "$failures"
