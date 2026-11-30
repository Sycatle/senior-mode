#!/usr/bin/env bash
# Tests for `senior-mode serve`: the launch limits. Free slots and pick order, the retry on Opus, sessions and tickets per hour, memory and
# load, the usage limit, batches by Paths, the options, the ticket prompt, the maintenance budget. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
groups=3
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

if want 1; then
# A: Ready tickets, free slots: one session per ticket, in pick order, outcomes recorded under serve/, state tidy.
config '{"parallel": 2}'
board 10 11 12
session 10-sonnet delivered pr
session 11-sonnet delivered pr
session 12-sonnet delivered pr
fresh
once || fail "A: serve failed: $(cat "$work/out")"
started 10 || fail "A: no session for #10: $(cat "$CLAUDE_LOG")"
started 11 || fail "A: no session for #11: $(cat "$CLAUDE_LOG")"
started 12 && fail "A: more sessions than autonomy.parallel"
grep -q '^app-10 sonnet run=1' "$CLAUDE_LOG" || fail "A: session not started as run does: $(cat "$CLAUDE_LOG")"
outcome_of 10 delivered A
outcome_of 11 delivered A
[ "$(awk 'END { print NR }' "$state/launches")" -eq 2 ] || fail "A: launches not counted: $(cat "$state/launches" 2>&1)"
[ ! -e "$state/serve.pid" ] && [ ! -e "$state/token" ] || fail "A: pid or token file left: $(ls "$state")"
[ ! -e "$repo/.git/senior-mode/runs" ] || fail "A: serve wrote under runs/"
grep -q 'Waiting for a human' "$work/out" && fail "A: a delivered ticket is reported as waiting, the reviewer takes it from here: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "A: a ticket session was merged by the reaper, the integrator pass does that"
grep -q 'issue view 10 ' "$GH_LOG" || fail "A: the worktree was not opened by senior-mode start"
grep -c 'item-edit.*--single-select-option-id o2' "$GH_LOG" | grep -qx 2 || fail "A: tickets not set In progress"
board 10 11
config '{"parallel": 1}'
fresh
once || fail "A: serve failed: $(cat "$work/out")"
started 10 || fail "A: one slot: #10 comes first: $(cat "$CLAUDE_LOG")"
started 11 && fail "A: one slot: #11 started too"

# B: a failed ticket is retried on Opus as in run; a second poll starts no session when no ticket is Ready.
config '{"parallel": 1}'
board 15
session 15-sonnet "failed: no luck"
session 15-opus delivered pr
fresh
once || fail "B: serve failed: $(cat "$work/out")"
grep -q '^app-15 opus' "$CLAUDE_LOG" || fail "B: not retried on Opus: $(cat "$CLAUDE_LOG")"
outcome_of 15 delivered B
board
once || fail "B: serve failed on an empty board: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "B: a session started with nothing Ready"

# C: sessions per hour. One launch an hour: the second ticket waits; an hour later it starts.
config '{"parallel": 2, "sessionsPerHour": 1}'
board 20 21
session 20-sonnet delivered pr
session 21-sonnet delivered pr
fresh
once || fail "C: serve failed: $(cat "$work/out")"
started 20 || fail "C: no launch: $(cat "$CLAUDE_LOG")"
started 21 && fail "C: two launches in the hour"
grep -q 'autonomy.sessionsPerHour 1' "$work/out" || fail "C: the wait is not said: $(cat "$work/out")"
board 21
SENIOR_MODE_NOW=1800000100 once || fail "C: serve failed: $(cat "$work/out")"
started 21 && fail "C: launched within the hour"
SENIOR_MODE_NOW=1800003601 once || fail "C: serve failed: $(cat "$work/out")"
started 21 || fail "C: not launched an hour later: $(cat "$work/out")"
# C2: tickets per hour (#355) count ticket starts, not role sessions; the log names the binding cap.
config '{"parallel": 2, "ticketsPerHour": 1}'
board 20 21
fresh
once || fail "C2: serve failed: $(cat "$work/out")"
started 20 || fail "C2: no launch: $(cat "$CLAUDE_LOG")"
started 21 && fail "C2: two tickets started in the hour"
grep -q 'autonomy.ticketsPerHour 1' "$work/out" || fail "C2: the binding cap is not named: $(cat "$work/out")"
grep -q 'autonomy.sessionsPerHour' "$work/out" && fail "C2: the session cap is named, it does not bind: $(cat "$work/out")"
# C3: autonomy.ticketsPerHour 0 (the default, #829) is no limit: with three tickets begun this hour, a fourth starts.
config '{"parallel": 2, "ticketsPerHour": 0}'
board 20 21
fresh
mkdir -p "$state"
printf '%s 1\n%s 2\n%s 3\n' 1799999000 1799999100 1799999200 >"$state/ticket-starts"
SENIOR_MODE_NOW=1800000000 once || fail "C3: serve failed: $(cat "$work/out")"
started 20 || fail "C3: ticketsPerHour 0 held the first ticket: $(cat "$work/out")"
started 21 || fail "C3: ticketsPerHour 0 held the second ticket: $(cat "$work/out")"
grep -q 'autonomy.ticketsPerHour' "$work/out" && fail "C3: a cap of 0 is named: $(cat "$work/out")"
# Without sessionsPerHour, the safety cap is 6 sessions per slot: 6 role sessions in the hour stop one slot, not two.
config '{"parallel": 1}'
board 20
fresh
mkdir -p "$state" && printf '1800000000\n%.0s' 1 2 3 4 5 6 >"$state/launches"
SENIOR_MODE_NOW=1800000100 once || fail "C2: serve failed: $(cat "$work/out")"
started 20 && fail "C2: launched past the safety cap of one slot"
grep -q 'autonomy.sessionsPerHour 6, the safety cap' "$work/out" || fail "C2: the safety cap is not named: $(cat "$work/out")"
config '{"parallel": 2}'
fresh
mkdir -p "$state" && printf '1800000000\n%.0s' 1 2 3 4 5 6 >"$state/launches"
SENIOR_MODE_NOW=1800000100 once || fail "C2: serve failed: $(cat "$work/out")"
started 20 || fail "C2: the safety cap does not scale with parallel: $(cat "$work/out")"

# D: memory and CPU: a launch waits for the next poll.
config '{"minMemoryMB": 99999999}'
board 25
session 25-sonnet delivered pr
fresh
once || fail "D: serve failed: $(cat "$work/out")"
started 25 && fail "D: launched with too little memory"
grep -q 'MB of memory available.*minMemoryMB' "$work/out" || fail "D: memory wait not said: $(cat "$work/out")"
config '{}'
SENIOR_MODE_LOADAVG=9999 once || fail "D: serve failed: $(cat "$work/out")"
started 25 && fail "D: launched with the load over the CPU count"
grep -q 'load average 9999' "$work/out" || fail "D: load wait not said: $(cat "$work/out")"
SENIOR_MODE_LOADAVG=0 once || fail "D: serve failed: $(cat "$work/out")"
started 25 || fail "D: not launched with room: $(cat "$work/out")"

fi
if want 2; then
# E: the usage limit. The reset time is in the message: nothing launches before it, the ticket goes back to Ready
# without a failure, and nothing is retried on Opus.
config '{}'
board 30 31
fresh
printf 'Claude AI usage limit reached|1800005000' >"$FIX/limit-msg"
session 30-sonnet "" "" limit
session 30-opus delivered pr
session 31-sonnet delivered pr
once || fail "E: serve failed: $(cat "$work/out")"
[ "$(cat "$state/limit-until" 2>/dev/null)" = 1800005060 ] || fail "E: reset time plus a minute not kept: $(cat "$state/limit-until" 2>&1)"
grep -q '^app-30 opus' "$CLAUDE_LOG" && fail "E: retried on Opus after a usage limit"
grep -c 'item-edit.*--single-select-option-id o1' "$GH_LOG" | grep -qx 1 || fail "E: ticket not set back to Ready: $(grep item-edit "$GH_LOG")"
grep 'issues/30/' "$GH_LOG" | grep -vq worker && fail "E: a usage limit was treated as a failure"
[ ! -e "$state/30.json" ] || fail "E: an outcome was recorded for a usage limit"
SENIOR_MODE_NOW=1800004000 once || fail "E: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "E: launched before the reset: $(cat "$CLAUDE_LOG")"
grep -q 'usage limit' "$work/out" || fail "E: the hold is not said: $(cat "$work/out")"
session 30-sonnet delivered pr
SENIOR_MODE_NOW=1800005030 once || fail "E: serve failed: $(cat "$work/out")"
started 30 && fail "E: launched within the minute after the reset: $(cat "$CLAUDE_LOG")"
SENIOR_MODE_NOW=1800005061 once || fail "E: serve failed: $(cat "$work/out")"
started 30 || fail "E: not launched after the reset: $(cat "$CLAUDE_LOG")"
[ ! -e "$state/limit-until" ] || fail "E: the limit is not lifted"
# A clock time with a zone: the reset time plus a minute, in the zone the message names.
fresh
board 32
printf "You've hit your limit · resets 3pm (UTC)" >"$FIX/limit-msg"
session 32-sonnet "" "" limit
SENIOR_MODE_NOW=$(date -u -d '2026-11-23 10:00' +%s) once || fail "E: serve failed: $(cat "$work/out")"
[ "$(cat "$state/limit-until" 2>/dev/null)" = "$(date -u -d '2026-11-23 15:01' +%s)" ] || fail "E: 3pm UTC not read: $(cat "$state/limit-until" 2>&1)"
fresh
printf "You've hit your limit · resets 3pm (Europe/Paris)" >"$FIX/limit-msg"
SENIOR_MODE_NOW=$(date -u -d '2026-11-23 10:00' +%s) once || fail "E: serve failed: $(cat "$work/out")"
[ "$(cat "$state/limit-until" 2>/dev/null)" = "$(TZ=Europe/Paris date -d '2026-11-23 15:01' +%s)" ] || fail "E: 3pm Paris not read: $(cat "$state/limit-until" 2>&1)"
session 32-sonnet delivered pr
SENIOR_MODE_NOW=$(TZ=Europe/Paris date -d '2026-11-23 15:00:30' +%s) once || fail "E: serve failed: $(cat "$work/out")"
started 32 && fail "E: launched before 15:01 Paris time: $(cat "$CLAUDE_LOG")"
SENIOR_MODE_NOW=$(TZ=Europe/Paris date -d '2026-11-23 15:01:01' +%s) once || fail "E: serve failed: $(cat "$work/out")"
started 32 || fail "E: not launched after 15:01 Paris time: $(cat "$work/out")"
# No reset time: 5, 10, 20, 40, then 60 minutes, never a flat hour; a ticket's own end starts the streak again.
fresh
printf 'limit reached, try later' >"$FIX/limit-msg"
session 32-sonnet "" "" limit
for want in 300 600 1200 2400 3600 3600; do
  rm -f "$state/limit-until" "$state/launches"
  SENIOR_MODE_NOW=1800000000 once || fail "E: serve failed: $(cat "$work/out")"
  [ "$(cat "$state/limit-until" 2>/dev/null)" = $((1800000000 + want)) ] || fail "E: no reset time is not $want s: $(cat "$state/limit-until" 2>&1)"
done
session 32-sonnet delivered pr
rm -f "$state/limit-until" "$state/launches"
SENIOR_MODE_NOW=1800000000 once || fail "E: serve failed: $(cat "$work/out")"
started 32 || fail "E: #32 not started after the last wait: $(cat "$work/out")"
[ ! -e "$state/limit-streak" ] || fail "E: the streak outlived a session that ran"

fi
if want 3; then
# J: Ready S tickets whose Paths overlap are one session and one slot (#263); what runs next to it overlaps nothing.
saved_fields=$fields
fields=$(jq '. + {Paths: {id: "F_PA"}}' <<<"$fields")
config '{"parallel": 2}'
board 21 22 23 24
paths_of 21 'src/a/**'
paths_of 22 'src/a/x.ts'
paths_of 23 'docs/guide/**'
paths_of 24 'docs/guide/y.md'
jq -c '(.data.node.items.nodes[] | select(.content.number == 24) | .fieldValues.nodes[] | select(.field.name == "Size") | .name) = "M"' \
  "$FIX/board.json" >"$work/b" && mv "$work/b" "$FIX/board.json"
session 21-sonnet "" pr
printf '#21 delivered\n#22 delivered\n' >"$FIX/outcome-21"
session 23-sonnet delivered pr
session 24-sonnet-test-author delivered "" "" commit
session 24-sonnet delivered pr
fresh
once || fail "J: serve failed: $(cat "$work/out")"
started 21 || fail "J: no session for the batch of #21 and #22: $(cat "$CLAUDE_LOG")"
started 22 && fail "J: a session of its own for #22, a ticket of the batch"
# #724: #24 (M) has the longer critical path, so it is picked before #23 (S), which overlaps it.
started 24 || fail "J: the batch is one slot, #24 should have started: $(cat "$CLAUDE_LOG")"
started 23 && fail "J: #23 overlaps #24 and started with it"
grep -c 'item-edit.*--single-select-option-id o2' "$GH_LOG" | grep -qx 3 || fail "J: #21, #22 and #24 not all In progress"
for n in 21 22; do
  grep -q "Status set to In review: #$n " "$work/out" || fail "J: #$n of the batch not set In review: $(cat "$work/out")"
done
grep -c 'item-edit.*--single-select-option-id o3' "$GH_LOG" | grep -qx 3 || fail "J: the delivered tickets are not In review: $(cat "$work/out")"
outcome_of 21 delivered J
outcome_of 22 delivered J
# #305: the batch session is told what a ticket session of serve is told: no review step, one delivered line per ticket.
grep -q 'SENIOR_MODE_ROLE=ticket' "$state/21.prompt" || fail "J: the batch prompt does not name the role: $(cat "$state/21.prompt")"
grep -qi 'at most 2 fix rounds\|reviewer agent reviews the pull request' "$state/21.prompt" && fail "J: the batch session is asked to review"
grep -q 'you never set it' "$state/21.prompt" || fail "J: the batch prompt does not forbid senior-mode/review"
grep -q 'delivered.*senior-mode/ci and senior-mode/security' "$state/21.prompt" || fail "J: the batch prompt does not end at ci and security"
grep -q '#22 ("Ticket 22")' "$state/21.prompt" || fail "J: the batch prompt does not list #22"
grep -q 'Standing rules' "$state/21.prompt" || fail "J: the batch prompt does not carry the standing rules (#679)"
# A ticket the batch session gives up is no longer of the batch: the merge of its pull request leaves it open.
board 21 22
paths_of 21 'src/a/**'
paths_of 22 'src/a/x.ts'
session 21-sonnet "" pr
printf '#21 outgrown: fixes code of an unmerged pull request\n#22 delivered\n' >"$FIX/outcome-21"
fresh
once || fail "J: serve failed: $(cat "$work/out")"
[ "$(cat "$state/21.batch")" = 22 ] || fail "J: the batch keeps a ticket it gave up: $(cat "$state/21.batch")"
fields=$saved_fields

# Z: a ticket launched in a poll reserves its Paths for the rest of that poll (#344), also when the config of the
# repository does not list the Paths field (a board carries Paths its config does not know): of two overlapping
# tickets that are not batched (#62 is not an S), only the first starts, next to the disjoint one.
size_of() { # <ticket> <size>: Size of a ticket of the board
  jq -c --argjson n "$1" --arg s "$2" '(.data.node.items.nodes[] | select(.content.number == $n) | .fieldValues.nodes[]
    | select(.field.name == "Size") | .name) = $s' "$FIX/board.json" >"$work/b" && mv "$work/b" "$FIX/board.json"
}
config '{"parallel": 3}'
board 61 62 63
paths_of 61 'src/lib/math.ts,src/lib/math.test.ts'
paths_of 62 'src/lib/math.ts,src/lib/math.test.ts'
paths_of 63 'docs/guide/**'
size_of 62 XS
session 61-sonnet delivered pr
session 62-sonnet delivered pr
session 63-sonnet delivered pr
fresh
once || fail "Z: serve failed: $(cat "$work/out")"
# #724: #62 has no known Size (weight 3), so its longer critical path puts it before #61.
started 62 || fail "Z: no session for #62: $(cat "$CLAUDE_LOG")"
started 61 && fail "Z: #61 started in the poll of #62, with the same Paths"
started 63 || fail "Z: the disjoint #63 did not start: $(cat "$CLAUDE_LOG")"
[ "$(grep -c '^app-' "$CLAUDE_LOG")" -eq 2 ] || fail "Z: not exactly two sessions: $(cat "$CLAUDE_LOG")"

# I: options and config are checked.
(cd "$repo" && "$cli" serve --bogus) >"$work/out" 2>&1 && fail "I: an unknown option was accepted"
grep -q 'usage:.*serve' "$work/out" || fail "I: usage does not name serve: $(cat "$work/out")"
config '{}' '{"interval": 0}'
# With a last valid config the daemon keeps it (test-config-layers.sh); with none it runs on the plugin defaults (#444) and says so.
rm -f "$repo"/.git/senior-mode/config.valid.json "$repo"/.git/senior-mode/config.cache.json
once || fail "I: serve.interval 0 stopped serve: $(cat "$work/out")"
grep -q 'serve.interval: 0 is below the minimum 1.*plugin defaults' "$work/out" || fail "I: bad interval not explained: $(cat "$work/out")"
grep -q 'polling every 60s' "$work/out" || fail "I: serve did not run on the default interval: $(cat "$work/out")"
echo '{}' >"$repo/.claude/senior-mode.json"
[ "$(cd "$repo" && "$cli" config get serve.interval)" = 60 ] &&
  [ "$(cd "$repo" && "$cli" config get serve.grace)" = 600 ] &&
  [ "$(cd "$repo" && "$cli" config get serve.breakerCooldown)" = 900 ] &&
  [ "$(cd "$repo" && "$cli" config get serve.breakerMax)" = 14400 ] &&
  [ "$(cd "$repo" && "$cli" config get serve.backoffBase)" = 30 ] &&
  [ "$(cd "$repo" && "$cli" config get serve.backoffMax)" = 900 ] &&
  [ "$(cd "$repo" && "$cli" config get autonomy.minDiskMB)" = 2048 ] &&
  [ "$(cd "$repo" && "$cli" config get autonomy.startupSeconds)" = 30 ] &&
  [ "$(cd "$repo" && "$cli" config get autonomy.sessionsPerHour)" = 0 ] &&
  [ "$(cd "$repo" && "$cli" config get autonomy.ticketsPerHour)" = 0 ] &&
  [ "$(cd "$repo" && "$cli" config get autonomy.minMemoryMB)" = 1024 ] &&
  [ "$(cd "$repo" && "$cli" config get notify.digest)" = true ] &&
  [ -z "$(cd "$repo" && "$cli" config get notify.mention)" ] &&
  [ -z "$(cd "$repo" && "$cli" config get notify.webhook)" ] || fail "I: config defaults wrong"


# R: a ticket session has its role and a prompt that leaves the review to the reviewer.
config '{}'
board 60
session 60-sonnet delivered pr
fresh
once || fail "R: serve failed: $(cat "$work/out")"
grep -q '^app-60 sonnet run=1 role=ticket$' "$CLAUDE_LOG" || fail "R: the ticket session has no role: $(cat "$CLAUDE_LOG")"
grep -q 'SENIOR_MODE_ROLE=ticket' "$state/60.prompt" || fail "R: the prompt does not name the role"
grep -qi 'at most 2 fix rounds\|reviewer agent reviews the pull request' "$state/60.prompt" && fail "R: the ticket session is still asked to review"
grep -q 'never set it' "$state/60.prompt" || fail "R: the prompt does not forbid senior-mode/review"
grep -q 'Standing rules' "$state/60.prompt" || fail "R: the prompt does not carry the standing rules (#679)"

# MB: the maintenance budget (#351, spec 325 section 6.1). maintenance.share of autonomy.parallel, rounded up, is kept for Ready
# gardening tickets: feature tickets cannot take the last reserved slot while one waits; with none waiting the slot goes to features.
mb_sessions() { local n; for n in "$@"; do session "$n-sonnet" delivered pr; done; }
mb_started() { local n out=""; for n in "$@"; do ! started "$n" || out="$out $n"; done; echo "${out# }"; }
mb_sessions 31 32 33 34 35 40 41
config '{"parallel": 4}'
boardx "31:Ready:S:P1 next" "32:Ready:S:P1 next" "33:Ready:S:P1 next" "34:Ready:S:P1 next" "35:Ready:S:P1 next" "40:Ready:S:P2 later:gardening"
fresh
once || fail "MB: serve failed: $(cat "$work/out")"
[ "$(mb_started 31 32 33 34 35 40 41)" = "31 32 33 40" ] || fail "MB: share 0.2 of 4 slots keeps one for gardening, expected 31 32 33 40: $(mb_started 31 32 33 34 35 40 41)"
grep -q 'the last free slot is kept for a gardening ticket' "$work/out" || fail "MB: the held slot is not said: $(cat "$work/out")"
# No Ready gardening ticket: the slot goes to features.
boardx "31:Ready:S:P1 next" "32:Ready:S:P1 next" "33:Ready:S:P1 next" "34:Ready:S:P1 next" "35:Ready:S:P1 next"
fresh
once || fail "MB: serve failed: $(cat "$work/out")"
[ "$(mb_started 31 32 33 34 35)" = "31 32 33 34" ] || fail "MB: with no gardening ticket the four slots go to features: $(mb_started 31 32 33 34 35)"
# A gardening ticket In progress in no queue does not hold the slot either: only a Ready one that could start does.
boardx "31:Ready:S:P1 next" "32:Ready:S:P1 next" "33:Ready:S:P1 next" "34:Ready:S:P1 next" "40:In progress:S:P2 later:gardening"
fresh
once || fail "MB: serve failed: $(cat "$work/out")"
[ "$(mb_started 31 32 33 34)" = "31 32 33 34" ] || fail "MB: a gardening ticket that is not Ready holds a slot: $(mb_started 31 32 33 34)"
# maintenance.share 0: nothing is reserved, pick order as before.
gd_config '.maintenance = {share: 0}'
boardx "31:Ready:S:P1 next" "32:Ready:S:P1 next" "33:Ready:S:P1 next" "34:Ready:S:P1 next" "35:Ready:S:P1 next" "40:Ready:S:P2 later:gardening"
fresh
once || fail "MB: serve failed: $(cat "$work/out")"
[ "$(mb_started 31 32 33 34 35 40 41)" = "31 32 33 34" ] || fail "MB: share 0 reserves nothing: $(mb_started 31 32 33 34 35 40 41)"
grep -q 'kept for a gardening ticket' "$work/out" && fail "MB: a slot is kept with share 0: $(cat "$work/out")"
# share 0.5 of 4 slots keeps two, gardening first or not: two features and two gardening tickets.
gd_config '.maintenance = {share: 0.5}'
boardx "31:Ready:S:P1 next" "32:Ready:S:P1 next" "33:Ready:S:P1 next" "40:Ready:S:P2 later:gardening" "41:Ready:S:P2 later:gardening"
fresh
once || fail "MB: serve failed: $(cat "$work/out")"
[ "$(mb_started 31 32 33 40 41)" = "31 32 40 41" ] || fail "MB: share 0.5 of 4 slots keeps two for gardening: $(mb_started 31 32 33 40 41)"
fi

[ "$failures" -eq 0 ] && echo "serve launch: all cases pass"
exit "$failures"
