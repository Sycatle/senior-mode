#!/usr/bin/env bash
# Tests for `senior-mode serve`: a session that is stuck (#360). The same normalized error three times in its tool results, or
# tokens above stuck.tokens for its ticket's Size, stop it as the watchdog's stall does (the first stop is resumed, the second is
# needs-human), and the comment of the second stop gives a diagnosis. Offline, with the stubs of lib/serve-fixture.sh: the
# claude stub copies $FIX/transcript-<n> to where claude keeps the transcript of the --session-id it was given.
# The minutes are seconds here (SENIOR_MODE_TIMEOUT_UNIT=1: the time unit of the delays); no wall-clock budget is asserted.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

export SENIOR_MODE_TIMEOUT_UNIT=1
# err <text>: a tool result in error. use <message id> <output tokens> <tool> <what>: an assistant message with its usage and a tool call.
err() { jq -nc --arg t "$1" '{type: "user", message: {role: "user", content: [{type: "tool_result", tool_use_id: "t1", is_error: true, content: $t}]}}'; }
use() {
  jq -nc --arg id "$1" --argjson o "$2" --arg name "$3" --arg what "$4" '{type: "assistant", message: {id: $id, role: "assistant",
    usage: {input_tokens: 10, output_tokens: $o, cache_read_input_tokens: 0, cache_creation_input_tokens: 0},
    content: [{type: "tool_use", id: "u1", name: $name, input: {command: $what}}]}}'
}
stuck_config() { # <stuck json>: the watchdog's delays out of the way, and the project's stuck settings
  config '{"startupMinutes": 30, "stallMinutes": 30}'
  gd_config ".stuck = $1"
}

# SK1: the same normalized error three times (the numbers, the hashes and the spacing do not tell them apart) stops the session; the
# first stop is an interruption, the ticket goes back to Ready and resumes, uncounted.
stuck_config '{}'
board 120
session 120-sonnet "" "" hang
{
  use m1 50 Bash "npm test"
  err $'Exit code 1\nError: ENOENT: no such file or directory, open /tmp/build-4711/a1b2c3d4e5f6.json'
  use m2 50 Bash "npm test -- --retry"
  err $'Exit code 1\nError: ENOENT: no such file or directory, open /tmp/build-4812/ffee00112233.json  '
  err 'Exit code 2: a different failure'
  use m3 50 Edit "src/app.ts"
  err $'exit code 1\nerror: enoent: no such file or directory, open /tmp/build-9/0a0b0c0d0e0f.json'
} >"$FIX/transcript-120"
fresh
once || fail "SK1: serve failed: $(cat "$work/out")"
grep -q '#120: the session is stopped, stuck: the same error 3 times' "$work/out" || fail "SK1: the stop is not said: $(cat "$work/out")"
grep -q 'enoent: no such file' "$work/out" || fail "SK1: the error is not named: $(cat "$work/out")"
read -r -a pids <"$FIX/pids-120"
for p in "${pids[@]}"; do ! kill -0 "$p" 2>/dev/null || fail "SK1: the stuck session is still running (pid $p)"; done
grep -q 'issues/120/labels.*needs-human' "$GH_LOG" && fail "SK1: the first stop is needs-human: $(cat "$GH_LOG")"
grep -q 'item-edit.*--single-select-option-id o1' "$GH_LOG" || fail "SK1: the ticket is not back to Ready: $(grep item-edit "$GH_LOG")"
[ "$(cat "$state/120.resumed")" = 1 ] || fail "SK1: the stop is not counted: $(cat "$state/120.resumed" 2>&1)"
grep -q 'was stopped' "$state/120.prompt" || fail "SK1: the resumed session is not told: $(cat "$state/120.prompt")"
[ ! -e "$state/paused" ] || fail "SK1: the first stop counted for the breaker"

# SK2: the second stop of the same ticket is needs-human, with a diagnosis in the comment: what was tried, the last errors, a hypothesis.
SENIOR_MODE_NOW=1800003600 once || fail "SK2: serve failed: $(cat "$work/out")"
started 120 || fail "SK2: the ticket did not resume: $(cat "$CLAUDE_LOG")"
grep -q 'issues/120/labels.*needs-human' "$GH_LOG" || fail "SK2: the second stop is not needs-human: $(cat "$GH_LOG")"
comment=$(grep -A40 'issues/120/comments' "$GH_LOG")
for s in 'What was tried' 'Bash' 'npm test' 'The last errors' 'enoent' 'seen 3 times' 'Hypothesis' 'missing'; do
  grep -qi -- "$s" <<<"$comment" || fail "SK2: the diagnosis misses '$s': $comment"
done
[ ! -e "$state/120.diagnosis" ] || fail "SK2: the diagnosis file stayed after the comment"

# SK3: no false alarm. Two identical errors and three different ones are not the same error three times; a message the stream
# repeats counts once for the tokens; a session that delivers is left alone.
stuck_config '{"tokens": {"S": 1000, "M": 1000000, "L": 1000000}}'
board 121
session 121-sonnet delivered pr busy
{
  use m1 600 Bash "ls"
  use m1 600 Bash "ls"
  err 'Exit code 1: first'
  err 'Exit code 1: second'
  err 'Exit code 1: first'
  err 'Exit code 1: third'
} >"$FIX/transcript-121"
fresh
once || fail "SK3: serve failed: $(cat "$work/out")"
grep -q 'is stopped' "$work/out" && fail "SK3: a session that makes progress was stopped: $(cat "$work/out")"
outcome_of 121 delivered SK3

# SK4: tokens above stuck.tokens for the Size of the ticket stop the session in the same way; the diagnosis blames the Size.
stuck_config '{"tokens": {"S": 1000, "M": 1000000, "L": 1000000}}'
board 122
session 122-sonnet "" "" hang
{
  use m1 600 Bash "make"
  use m2 600 Bash "make again"
} >"$FIX/transcript-122"
fresh
once || fail "SK4: serve failed: $(cat "$work/out")"
grep -q '#122: the session is stopped, stuck: 1220 tokens, above stuck.tokens for Size S (1000)' "$work/out" ||
  fail "SK4: the token stop is not said: $(cat "$work/out")"
[ "$(cat "$state/122.resumed")" = 1 ] || fail "SK4: the stop is not counted: $(cat "$state/122.resumed" 2>&1)"
SENIOR_MODE_NOW=1800003600 once || fail "SK4: serve failed: $(cat "$work/out")"
grep -q 'issues/122/labels.*needs-human' "$GH_LOG" || fail "SK4: the second stop is not needs-human: $(cat "$GH_LOG")"
grep -A40 'issues/122/comments' "$GH_LOG" | grep -qi 'larger than its Size' || fail "SK4: the hypothesis does not name the Size: $(grep -A40 'issues/122/comments' "$GH_LOG")"

# SK5: the budget is the one of the ticket's Size: the same tokens on an M ticket (budget 1000000) are left alone.
boardx 123:Ready:M:P1
session 123-sonnet "" "" busy
{
  use m1 600 Bash "make"
  use m2 600 Bash "make again"
} >"$FIX/transcript-123"
fresh
once || fail "SK5: serve failed: $(cat "$work/out")"
started 123 || fail "SK5: the M ticket did not start: $(cat "$CLAUDE_LOG")"
grep -q 'is stopped' "$work/out" && fail "SK5: an M ticket was stopped on the budget of S: $(cat "$work/out")"

# SK6: the defaults and the schema: stuck.tokens by Size, generous; a value that is not a number is refused.
config '{}'
[ "$(cd "$repo" && "$cli" config get stuck.tokens)" = '{"S":5000000,"M":10000000,"L":20000000}' ] || fail "SK6: the default budgets are not 5M, 10M, 20M: $(cd "$repo" && "$cli" config get stuck.tokens 2>&1)"
gd_config '.stuck = {"tokens": {"S": "many"}}'
(cd "$repo" && "$cli" config validate) >"$work/validate" 2>&1 && fail "SK6: a stuck.tokens that is not a number validates"
grep -q 'stuck' "$work/validate" || fail "SK6: the refusal does not name stuck: $(cat "$work/validate")"

unset SENIOR_MODE_TIMEOUT_UNIT
[ "$failures" -eq 0 ] && echo "serve stuck: all cases pass"
exit "$failures"
