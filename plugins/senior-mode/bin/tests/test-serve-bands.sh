#!/usr/bin/env bash
# Tests for `senior-mode serve`: the usage bands (#752, spec 327 section 6). The target of sessions follows the usage window left and the owner's
# interactive reserve: the four bands, the pace of the week, an interactive claude, no usable signal, and what `status` and the digest print.
# The windows are a file (SENIOR_MODE_USAGE), the processes a directory of the shape of /proc (SENIOR_MODE_PROC). Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

NOW=1800000000
RESET5=$((NOW + 9000))
WEEK=604800
export SENIOR_MODE_USAGE=$work/usage.json
export SENIOR_MODE_PROC=$work/proc
mkdir -p "$SENIOR_MODE_PROC"
# usage <five hour %> [<seven day %> [<seconds left in the week>]]: the windows, observed now.
usage() {
  jq -nc --argjson now "$NOW" --argjson r5 "$RESET5" --argjson u5 "$1" --argjson u7 "${2:-null}" --argjson left "${3:-$WEEK}" '
    {five_hour: {window: "five_hour", used_percent: $u5, resets_at: $r5, observed_at: $now}}
    + (if $u7 == null then {} else {seven_day: {window: "seven_day", used_percent: $u7, resets_at: ($now + $left), observed_at: $now}} end)' >"$SENIOR_MODE_USAGE"
}
# proc <pid> <environment>...: a claude process of this user in the fake /proc.
proc() {
  local pid=$1
  shift
  mkdir -p "$SENIOR_MODE_PROC/$pid"
  echo claude >"$SENIOR_MODE_PROC/$pid/comm"
  printf '%s\0' "$@" >"$SENIOR_MODE_PROC/$pid/environ"
}
count() { local n c=0; for n in "$@"; do ! started "$n" || c=$((c + 1)); done; echo "$c"; }
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }

# A: parallel 4, quotaReserve 20 (B 80), u 50%: half of 0.6 B (48) up to 0.85 B (68), so the target is 2. u 30% is under 0.6 B: the four start.
config '{"parallel": 4}'
board 10 11 12 13
usage 50
fresh
once || fail "A: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12 13)" = 2 ] || fail "A: u 50% of B 80 should start 2 of 4, started $(count 10 11 12 13): $(cat "$work/out")"
{ started 10 && started 11; } || fail "A: the first two tickets in pick order are not the ones started: $(cat "$CLAUDE_LOG")"
grep -q 'usage.*half.*target 2 of 4' "$work/out" || fail "A: the band and the target are not said: $(cat "$work/out")"
usage 30
fresh
once || fail "A: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12 13)" = 4 ] || fail "A: u 30% should start all 4, started $(count 10 11 12 13): $(cat "$work/out")"
# At least one session in the half band, however small the slots.
config '{"parallel": 1}'
usage 50
fresh
once || fail "A: serve failed: $(cat "$work/out")"
started 10 || fail "A: the half band left no session at parallel 1: $(cat "$work/out")"
# The larger of the two windows decides.
config '{"parallel": 4}'
usage 10 55
fresh
once || fail "A: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12 13)" = 2 ] || fail "A: the seven-day window at 55% should halve the target, started $(count 10 11 12 13)"

# B: u 70% (0.85 B is 68): no new ticket, but a reviewer, an integrator, a finishing session go on.
config '{"parallel": 4}'
sha=$(mkbranch feat/61-x f61.txt)
boardx "61:In review:S:P1 next" "20:Ready:S:P1 next"
prs_reset
pr 161 feat/61-x "$sha" clean
st "$sha" "senior-mode/ci success"
session 61-opus-reviewer "reviewed: success" "" "" review:success
usage 70
fresh
once || fail "B: serve failed: $(cat "$work/out")"
started 20 && fail "B: a ticket started at u 70% of B 80: $(cat "$CLAUDE_LOG")"
grep -q '^app-review-61 opus run=1 role=reviewer$' "$CLAUDE_LOG" || fail "B: the reviewer did not start in the no-new-ticket band: $(cat "$CLAUDE_LOG")"
grep -q 'usage.*nonew' "$work/out" || fail "B: the band is not said: $(cat "$work/out")"

# C: u 80% (B): nothing starts, the reviewer neither; the hold names the reserve and the reset time. After the reset it goes on.
st "$sha" "senior-mode/ci success"
usage 80
fresh
once || fail "C: serve failed: $(cat "$work/out")"
[ ! -s "$CLAUDE_LOG" ] || fail "C: a session started at u 80% of B 80: $(cat "$CLAUDE_LOG")"
grep -q "held, usage reserve.*$(iso "$RESET5")" "$work/out" || fail "C: the hold does not name the reserve and the reset time: $(cat "$work/out")"
[ ! -e "$state/limit-until" ] || fail "C: the reserve is not a usage limit of a session: $(cat "$state/limit-until")"
SENIOR_MODE_NOW=$((RESET5 + 1)) once || fail "C: serve failed: $(cat "$work/out")"
started 20 || fail "C: not launched after the reset: $(cat "$work/out")"
grep -q 'usage reserve' "$work/out" && fail "C: held after the reset: $(cat "$work/out")"
# The reserve is B: a repository that sets quotaReserve 10 launches at u 80% (the no-new-ticket band, 0.85 B is 76: only the reviewer).
gd_config '.autonomy.quotaReserve = 10'
st "$sha" "senior-mode/ci success"
usage 80
fresh
once || fail "C: serve failed: $(cat "$work/out")"
started 20 && fail "C: a ticket started at u 80% of B 90 (no-new-ticket band)"
grep -q '^app-review-61 ' "$CLAUDE_LOG" || fail "C: quotaReserve 10 did not let the reviewer start at u 80%: $(cat "$work/out")"
gd_config '.autonomy.quotaReserve = 20'

# D: the pace of the week. The seven-day window over the elapsed share of the week by more than 15 points halves the target.
# The literal case: 60% with 20% of the week elapsed. Then the isolated one (B 100, u 45% is full): 45% at 20% elapsed halves, at 40% it does not.
config '{"parallel": 4}'
boardx "10:Ready:S:P1 next" "11:Ready:S:P1 next" "12:Ready:S:P1 next" "13:Ready:S:P1 next"
prs_reset
usage 10 60 $((WEEK * 80 / 100))
fresh
once || fail "D: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12 13)" = 2 ] || fail "D: 60% of the week at 20% elapsed should halve the target, started $(count 10 11 12 13)"
gd_config '.autonomy.quotaReserve = 0'
usage 10 45 $((WEEK * 80 / 100))
fresh
once || fail "D: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12 13)" = 2 ] || fail "D: 45% at 20% elapsed with B 100 should halve the target, started $(count 10 11 12 13)"
grep -q 'pace' "$work/out" || fail "D: the pace is not said: $(cat "$work/out")"
usage 10 45 $((WEEK * 60 / 100))
fresh
once || fail "D: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12 13)" = 4 ] || fail "D: 45% at 40% elapsed is on pace, started $(count 10 11 12 13)"
gd_config '.autonomy.quotaReserve = 20'

# E: an interactive claude process of this user that serve did not start (no SENIOR_MODE_RUN=1) lowers B by 10: at u 45% (0.6 B is 48 with
# B 80, 42 with B 70) the target goes from 4 to 2. The processes of serve's own sessions do not count.
usage 45
fresh
once || fail "E: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12 13)" = 4 ] || fail "E: u 45% of B 80 should start 4, started $(count 10 11 12 13)"
proc 4001 HOME=/home/x SENIOR_MODE_RUN=1 PATH=/bin
fresh
once || fail "E: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12 13)" = 4 ] || fail "E: a claude of serve's own lowered B: started $(count 10 11 12 13)"
proc 4002 HOME=/home/x PATH=/bin
fresh
once || fail "E: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12 13)" = 2 ] || fail "E: an interactive claude should lower B to 70 (target 2 at u 45%), started $(count 10 11 12 13)"
grep -q 'of 70%' "$work/out" || fail "E: B 70 is not said: $(cat "$work/out")"
rm -rf "${SENIOR_MODE_PROC:?}"/*

# F: no usable signal. The reactive hold applies, "no usage signal" is logged once an hour, and autonomy.parallel is never exceeded.
rm -f "$SENIOR_MODE_USAGE"
config '{"parallel": 2}'
board 10 11 12
fresh
once || fail "F: serve failed: $(cat "$work/out")"
[ "$(count 10 11 12)" = 2 ] || fail "F: with no signal serve must stay at autonomy.parallel, started $(count 10 11 12)"
[ "$(grep -c 'no usage signal' "$work/out")" = 1 ] || fail "F: 'no usage signal' not logged once: $(cat "$work/out")"
board
SENIOR_MODE_NOW=$((NOW + 600)) once || fail "F: serve failed: $(cat "$work/out")"
grep -q 'no usage signal' "$work/out" && fail "F: 'no usage signal' logged twice within the hour: $(cat "$work/out")"
SENIOR_MODE_NOW=$((NOW + 3601)) once || fail "F: serve failed: $(cat "$work/out")"
[ "$(grep -c 'no usage signal' "$work/out")" = 1 ] || fail "F: 'no usage signal' not logged again an hour later: $(cat "$work/out")"
# The reactive hold: a usage limit a session met still holds the launches.
board 10
fresh
mkdir -p "$state"
echo $((NOW + 5000)) >"$state/limit-until"
once || fail "F: serve failed: $(cat "$work/out")"
started 10 && fail "F: launched under a usage limit with no signal"
grep -q 'usage limit' "$work/out" || fail "F: the reactive hold is not said: $(cat "$work/out")"
# A signal that is not an object, or with no window: no signal either.
echo '[]' >"$SENIOR_MODE_USAGE"
fresh
once || fail "F: serve failed: $(cat "$work/out")"
started 10 || fail "F: a garbled signal held the launches: $(cat "$work/out")"
grep -q 'no usage signal' "$work/out" || fail "F: a garbled signal is not 'no usage signal': $(cat "$work/out")"

# G: a signal 20 minutes old while sessions run is unknown: ignored, logged once; the poll goes by autonomy.parallel (and "no usage signal").
# Sessions that run at the start of a poll exist only in a daemon that polls again, so the band is read here as the poll reads it.
(
  cd "$repo" || exit 1
  lib=$(dirname "$cli")/lib
  for m in common state run serve serve-bands; do
    # shellcheck source=/dev/null
    . "$lib/$m.sh"
  done
  # shellcheck disable=SC2329 # called by serve_band
  config_get() { echo 20; }
  # shellcheck disable=SC2329 # called by serve_band
  serve_now() { echo "$NOW"; }
  # shellcheck disable=SC2034 # read by serve_band
  SERVE_DIR=$work/gdir SERVE_PARALLEL=4 SERVE_HELD=""
  mkdir -p "$SERVE_DIR"
  jq -nc --argjson t $((NOW - 1200)) --argjson r "$RESET5" '{five_hour: {window: "five_hour", used_percent: 79, resets_at: $r, observed_at: $t}}' >"$SENIOR_MODE_USAGE"
  running=(7)
  serve_band 2>"$work/g.err"
  [ "$SERVE_BAND" = unknown ] && [ "$SERVE_BAND_TARGET" = 4 ] || echo "FAIL: G: a 20-minute-old signal with a session running was used: $SERVE_BAND $SERVE_BAND_TARGET"
  [ -z "$SERVE_HELD" ] || echo "FAIL: G: held on a stale signal: $SERVE_HELD"
  serve_band 2>>"$work/g.err"
  [ "$(grep -c 'too old' "$work/g.err")" = 1 ] || echo "FAIL: G: the stale signal is not logged once: $(cat "$work/g.err")"
  # shellcheck disable=SC2034 # read by serve_band
  running=()
  serve_band 2>>"$work/g.err"
  [ "$SERVE_BAND" = nonew ] || echo "FAIL: G: with no session running the old signal is the last known one: $SERVE_BAND"
  exit 0
) >"$work/g.out" 2>&1
grep -q '^FAIL' "$work/g.out" && { cat "$work/g.out"; failures=$((failures + 1)); }
grep -q 'syntax error\|command not found\|unbound' "$work/g.out" "$work/g.err" && fail "G: $(cat "$work/g.out" "$work/g.err")"

# H: no pipeline draft in the half band (the framing of a raw idea is a draft): the same idea is framed under 0.6 B and not above.
ritem() {
  items=$(jq -c --argjson n "$1" --arg b "$2" '. + [{fieldValues: {nodes: [{name: "Backlog", field: {name: "Status"}}]},
    content: {authorAssociation: "OWNER", number: $n, title: "Ticket \($n)", url: "u", state: "OPEN", closedAt: null, body: $b,
      labels: {nodes: []}, milestone: null, blockedBy: {nodes: []}}}]' <<<"$items")
}
config '{"parallel": 3}'
items="[]"
ritem 200 $'Help page:\n1. add an FAQ\n2. add a contact form'
fboard
session 200-opus-framer "framed: rewritten in place" "" ""
cat >"$FIX/after-200" <<'AFTER'
printf '{"body": "Help page\\n\\n## Acceptance criteria\\n\\n- Given a, when b, then c.\\n\\nframed-by: serve\\n", "labels": []}\n' >"$FIX/issue-200.json"
AFTER
usage 50
fresh
once || fail "H: serve failed: $(cat "$work/out")"
grep -q 'role=framer' "$CLAUDE_LOG" && fail "H: an idea was framed in the half band: $(cat "$CLAUDE_LOG")"
rm -f "$FIX"/issue-*.json
usage 30
fresh
once || fail "H: serve failed: $(cat "$work/out")"
grep -q '^app-idea-200 opus run=1 role=framer$' "$CLAUDE_LOG" || fail "H: no framing in the full band: $(cat "$CLAUDE_LOG")"
rm -f "$FIX"/issue-*.json "$FIX"/after-* "$FIX"/claude-200-*

# I: `status` prints the band and the reset time (and the share, B 70 with an interactive claude); --json has them.
config '{"parallel": 4}'
board
usage 70
(cd "$repo" && "$cli" status) >"$work/st.out" 2>&1 || fail "I: status failed: $(cat "$work/st.out")"
grep -q "^Usage: band nonew, five_hour 70% of 80%, target 0 of 4, resets at $(iso "$RESET5")" "$work/st.out" || fail "I: status does not print the band and the reset time: $(grep -i usage "$work/st.out")"
(cd "$repo" && "$cli" status --json) >"$work/st.json" 2>/dev/null || fail "I: status --json failed"
jq -e --argjson r "$RESET5" '.usage.band == "nonew" and .usage.used == 70 and .usage.share == 80 and .usage.target == 0 and .usage.resetsAt == $r and .usage.window == "five_hour"' "$work/st.json" >/dev/null ||
  fail "I: status --json usage wrong: $(jq -c .usage "$work/st.json")"
proc 4003 HOME=/home/x
(cd "$repo" && "$cli" status --json) >"$work/st.json" 2>/dev/null || fail "I: status --json failed"
jq -e '.usage.share == 70 and .usage.interactive == true' "$work/st.json" >/dev/null || fail "I: status does not lower B for an interactive claude: $(jq -c .usage "$work/st.json")"
rm -rf "${SENIOR_MODE_PROC:?}"/*
rm -f "$SENIOR_MODE_USAGE"
(cd "$repo" && "$cli" status --json) >"$work/st.json" 2>/dev/null || fail "I: status --json failed"
jq -e '.usage.band == "unknown"' "$work/st.json" >/dev/null || fail "I: no signal is not band unknown: $(jq -c .usage "$work/st.json")"
(cd "$repo" && "$cli" status) >"$work/st.out" 2>&1
grep -q '^Usage' "$work/st.out" && fail "I: status prints a usage line with no signal: $(grep Usage "$work/st.out")"

# J: the digest of the day names the band.
export TZ=UTC
config '{}' '{}' '{"digestAt": "08:00", "webhook": "https://hooks.example/digest"}'
board
jq -c '.data.repository = {merged: {nodes: [{number: 300, title: "A change", mergedAt: "2027-01-15T07:00:00Z"}]}}' "$FIX/board.json" >"$FIX/board.tmp" &&
  mv "$FIX/board.tmp" "$FIX/board.json"
usage 50
fresh
: >"$CURL_LOG"
once || fail "J: serve failed: $(cat "$work/out")"
[ "$(grep -c '"event":"digest"' "$CURL_LOG")" = 1 ] || fail "J: no digest: $(cat "$work/out") $(cat "$CURL_LOG")"
jq -e '.digest.usage.band == "half" and (.reason | test("Usage: band half"))' <<<"$(sed -n 's/.* -d //p' "$CURL_LOG" | head -n 1)" >/dev/null ||
  fail "J: the digest does not show the band: $(cat "$CURL_LOG")"
unset TZ

# K: the key is in the schema: 0 to 100.
config '{"parallel": 2, "quotaReserve": 0}'
(cd "$repo" && "$cli" config validate) >"$work/out" 2>&1 || fail "K: quotaReserve 0 refused: $(cat "$work/out")"
config '{"parallel": 2, "quotaReserve": 101}'
(cd "$repo" && "$cli" config validate) >"$work/out" 2>&1 && fail "K: quotaReserve 101 passes"
grep -q 'quotaReserve' "$work/out" || fail "K: the error does not name quotaReserve: $(cat "$work/out")"

[ "$failures" -eq 0 ] && echo "serve bands: all cases pass"
exit "$failures"
