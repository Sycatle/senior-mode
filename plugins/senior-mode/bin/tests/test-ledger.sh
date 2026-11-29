#!/usr/bin/env bash
# Tests for the cost ledger of serve (#460, spec 328 section 3.1): one line per session in <serve dir>/ledger-YYYY-MM, from the
# result file of the session or, when it left none, from its transcript; rebuilt from the run files; read mid-session; summed.
# Offline: the run files and the transcripts are written here, no claude, no gh.
# shellcheck disable=SC2016,SC2034,SC2329 # jq programs; arrays and stubs read by the modules
set -u
lib=$(cd "$(dirname "$0")/../lib" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

for m in common state run watchdog retro ledger; do
  # shellcheck source=/dev/null
  . "$lib/$m.sh"
done
LIB=$lib
serve_now() { echo "${SENIOR_MODE_NOW:-$(date +%s)}"; }

SERVE_DIR=$work/serve
RUN_DIR=$SERVE_DIR
export CLAUDE_CONFIG_DIR=$work/claude
mkdir -p "$SERVE_DIR" "$CLAUDE_CONFIG_DIR/projects/p"
declare -A RUN_ROLE=() RUN_MODEL=() RUN_STARTED=()
RUN_TIMEOUT=60
dead=2147483000
live=$(ps -o pgid= -p $$ | tr -d ' ')

t0=1900000000 # 2030-03-17
t1=$((t0 + 600))
month=$(date -u -d "@$t1" +%Y-%m)
ledger=$SERVE_DIR/ledger-$month

# meta <n> <role> <model> <session> <started>: what serve keeps of a session (run_meta)
meta() { jq -nc --argjson n "$1" --arg r "$2" --arg m "$3" --arg s "$4" --argjson t "$5" '{ticket: $n, role: $r, model: $m, session: $s, started: $t}' >"$SERVE_DIR/$1.meta"; echo "$4" >"$SERVE_DIR/$1.sid"; }
# msg <id> <model> <in> <out> <cacheCreate> <cacheRead>: a usage record of a transcript
msg() { jq -nc --arg i "$1" --arg m "$2" --argjson a "$3" --argjson b "$4" --argjson c "$5" --argjson d "$6" \
  '{type: "assistant", message: {id: $i, model: $m, usage: {input_tokens: $a, output_tokens: $b, cache_creation_input_tokens: $c, cache_read_input_tokens: $d}}}'; }
lines_of() { jq -c "select(.ticket == $1)" "$ledger" 2>/dev/null; }
count_of() { lines_of "$1" | grep -c . || true; }
fin() { return 0; }

# L1: a session that ends with a result carrying `usage` and `total_cost_usd`: run_reap reads it and exactly one line is
# appended, whatever the number of times the end is read again.
meta 61 ticket sonnet 00000061-0000-4000-8000-000000000000 "$t0"
{
  msg m1 claude-sonnet-4-6 1 1 1 1
  echo '{"type": "result", "result": "ok", "total_cost_usd": 1.25, "usage": {"input_tokens": 100, "output_tokens": 200, "cache_creation_input_tokens": 300, "cache_read_input_tokens": 400}}'
} >"$SERVE_DIR/61-sonnet.json"
echo 0 >"$SERVE_DIR/61.exit"
touch -d "@$t1" "$SERVE_DIR/61.exit"
RUN_ROLE[61]=ticket RUN_MODEL[61]=sonnet RUN_STARTED[61]=$SECONDS RUN_FINISH=fin
running=(61)
run_reap
ledger_append 61
ledger_rebuild
[ "$(count_of 61)" = 1 ] || fail "L1: expected one line for #61, got $(count_of 61): $(cat "$ledger" 2>&1)"
lines_of 61 | jq -e --argjson t0 "$t0" --argjson t1 "$t1" '.session == "00000061-0000-4000-8000-000000000000" and .role == "ticket" and .model == "sonnet" and .source == "result"
  and .started == $t0 and .ended == $t1 and .input == 100 and .output == 200 and .cacheCreate == 300 and .cacheRead == 400 and .usd == 1.25' >/dev/null ||
  fail "L1: the line of #61 is not the result's: $(lines_of 61)"

# L2: a session killed with no result file, only a transcript: one line, source transcript, tokens summed once per message
# (the stream writes a message again at each of its blocks), usd null.
meta 62 reviewer opus 00000062-0000-4000-8000-000000000000 "$t0"
echo "$dead" >"$SERVE_DIR/62.pgid"
{
  msg m1 claude-opus-5 5 6 7 8
  msg m1 claude-opus-5 10 20 30 40
  msg m2 claude-opus-5 1 2 3 4
} >"$CLAUDE_CONFIG_DIR/projects/p/00000062-0000-4000-8000-000000000000.jsonl"
touch -d "@$t1" "$CLAUDE_CONFIG_DIR/projects/p/00000062-0000-4000-8000-000000000000.jsonl"
ledger_rebuild
[ "$(count_of 62)" = 1 ] || fail "L2: expected one line for #62, got $(count_of 62): $(cat "$ledger" 2>&1)"
lines_of 62 | jq -e --argjson t1 "$t1" '.source == "transcript" and .role == "reviewer" and .model == "opus" and .input == 11 and .output == 22
  and .cacheCreate == 33 and .cacheRead == 44 and .usd == null and .ended == $t1' >/dev/null || fail "L2: the line of #62 is not the transcript's: $(lines_of 62)"

# L3: a result with no total_cost_usd: usd is null and the tokens are recorded.
meta 63 ticket sonnet 00000063-0000-4000-8000-000000000000 "$t0"
echo '{"type": "result", "result": "ok", "usage": {"input_tokens": 7, "output_tokens": 8, "cache_creation_input_tokens": 9, "cache_read_input_tokens": 10}}' >"$SERVE_DIR/63-sonnet.json"
echo 0 >"$SERVE_DIR/63.exit"
touch -d "@$t1" "$SERVE_DIR/63.exit"
ledger_rebuild
lines_of 63 | jq -e '.source == "result" and .usd == null and .input == 7 and .output == 8 and .cacheCreate == 9 and .cacheRead == 10' >/dev/null ||
  fail "L3: the line of #63 lost its tokens or has a cost: $(lines_of 63)"

# L4: a session that still runs has no line; reconciliation twice or after a restart never doubles a session id; with the ledger
# deleted, every line the run files support comes back.
meta 64 ticket sonnet 00000064-0000-4000-8000-000000000000 "$t0"
echo "$live" >"$SERVE_DIR/64.pgid"
msg m1 claude-sonnet-4-6 1 2 3 4 >"$CLAUDE_CONFIG_DIR/projects/p/00000064-0000-4000-8000-000000000000.jsonl"
ledger_rebuild
ledger_rebuild
[ "$(wc -l <"$ledger")" = 3 ] || fail "L4: expected 3 lines (#61, #62, #63), got $(wc -l <"$ledger"): $(cat "$ledger")"
[ "$(jq -r .session "$ledger" | sort | uniq -d | wc -l)" = 0 ] || fail "L4: a session id is duplicated: $(cat "$ledger")"
[ "$(count_of 64)" = 0 ] || fail "L4: a running session has a line: $(lines_of 64)"
before=$(jq -c . "$ledger" | sort)
rm -f "$SERVE_DIR"/ledger-*
ledger_rebuild
[ "$(jq -c . "$ledger" | sort)" = "$before" ] || fail "L4: the rebuilt ledger differs: $(jq -c . "$ledger" | sort) vs $before"

# L5: a running session whose transcript grows: the second reading is larger, in tokens and in USD (priced by lib/prices.json).
one=$(ledger_running 64) || fail "L5: ledger_running failed"
msg m2 claude-sonnet-4-6 100 200 300 400 >>"$CLAUDE_CONFIG_DIR/projects/p/00000064-0000-4000-8000-000000000000.jsonl"
two=$(ledger_running 64) || fail "L5: ledger_running failed the second time"
[ "$(jq -r .tokens <<<"$one")" = 6 ] || fail "L5: the first reading is not 1+2+3 tokens: $one"
jq -e -n --argjson a "$one" --argjson b "$two" '$b.tokens == 606 and $b.tokens > $a.tokens and ($a.usd | type) == "number" and $b.usd > $a.usd' >/dev/null ||
  fail "L5: the second reading is not larger: $one then $two"
ledger_running 61 >/dev/null 2>&1 && fail "L5: a session with no transcript has a reading"

# L6: ledger_sum: the tokens and USD of a ticket since an instant, over two days and two months; the total without a ticket.
rm -f "$SERVE_DIR"/ledger-*
day=86400
a=$((t0 + 100)) b=$((t0 + day + 100)) c=$((t0 + 40 * day))
row() { jq -nc --arg s "$1" --argjson t "$2" --argjson e "$3" --argjson u "$4" --argjson tok "$5" \
  '{session: $s, ticket: $t, role: "ticket", model: "sonnet", started: ($e - 10), ended: $e, input: $tok, output: $tok, cacheCreate: $tok, cacheRead: 1000, usd: $u, source: "result"}'; }
{
  row s1 7 "$a" 1.5 1
  row s2 7 "$b" null 2
  row s3 8 "$b" 0.25 3
} >"$SERVE_DIR/ledger-$(date -u -d "@$a" +%Y-%m)"
row s4 7 "$c" 4 10 >"$SERVE_DIR/ledger-$(date -u -d "@$c" +%Y-%m)"
[ "$(ledger_sum "$((t0 + day))" 7)" = '{"tokens":36,"usd":4}' ] || fail "L6: #7 since day 1: $(ledger_sum "$((t0 + day))" 7)"
[ "$(ledger_sum "$t0" 7)" = '{"tokens":39,"usd":5.5}' ] || fail "L6: #7 since the start: $(ledger_sum "$t0" 7)"
[ "$(ledger_sum "$((t0 + day))")" = '{"tokens":45,"usd":4.25}' ] || fail "L6: the total since day 1: $(ledger_sum "$((t0 + day))")"
[ "$(ledger_sum "$((c + 1))")" = '{"tokens":0,"usd":null}' ] || fail "L6: nothing after the last line: $(ledger_sum "$((c + 1))")"

[ "$failures" -eq 0 ] && echo "ledger: all cases pass"
exit "$failures"
