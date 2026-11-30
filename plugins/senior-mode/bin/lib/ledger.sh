#!/usr/bin/env bash
# The cost ledger of serve (#460, spec 328 section 3.1): <serve dir>/ledger-YYYY-MM, one JSON line per session,
# {session, ticket, role, model, started, ended, input, output, cacheCreate, cacheRead, usd, source}, times in epoch seconds.
# `source` is `result` (the usage and total_cost_usd of <n>-<model>.json) or `transcript` (summed from the usage records of the
# session's transcript when it left no result: killed, timed out, stopped by the watchdog; usd is null then). A session id appears
# once. Tokens are input + output + cacheCreate. usage.jsonl, which `retro` reads, is not touched. Definitions only.

# The ledger's directory: the serve dir (the run dir of a plain `run`).
ledger_dir() {
  printf '%s' "${SERVE_DIR:-$RUN_DIR}"
}

# What a transcript says, as {input, output, cacheCreate, cacheRead, usd}: the usage of each message once (the stream writes a
# message again at each of its blocks, the last one counts), usd at the public API prices of prices.json (null when no model of
# it has a price). Needs --slurpfile prices, and USAGE_TOTAL_JQ (retro.sh). A line being written is not read.
# shellcheck disable=SC2016 # a jq program, not shell
LEDGER_TRANSCRIPT_JQ='$prices[0] as $p
  | '"$USAGE_TOTAL_JQ"'
  [inputs | fromjson? | select(type == "object" and .type == "assistant") | .message
      | select(type == "object" and .id != null and (.usage | type) == "object")]
  | group_by(.id) | map(.[-1] | {model: (.model // ""), input: (.usage.input_tokens // 0), output: (.usage.output_tokens // 0),
      cacheRead: (.usage.cache_read_input_tokens // 0), cacheWrite5m: (.usage.cache_creation_input_tokens // 0), cacheWrite1h: 0})
  | total | {input, output, cacheCreate: .cacheWrite5m, cacheRead, usd}'

# The result of a session file (one JSON object, or the stream it printed): its last `result` line that carries `usage`.
ledger_result() {
  { grep -a '"usage"' "$1" 2>/dev/null || true; } |
    jq -Rc 'fromjson? | select(type == "object" and .type == "result" and (.usage | type) == "object")' 2>/dev/null | tail -n 1
}

# Run by state_update. ledger_add <file> <session> <line>: appends the line unless the session is in a ledger already.
ledger_add() {
  grep -qsF "\"session\":\"$2\"" "$(dirname "$1")"/ledger-* && return 0
  state_append_now "$1" "$3"
}

# ledger_append <n>: the line of the last session of ticket $1, once it has ended (its exit file, or its process group gone),
# from its result file or else from its transcript. The facts are those of <n>.meta, else the arrays of `run`. Nothing is
# added for a session that still runs, that left neither a result nor a transcript, or that is in the ledger already.
ledger_append() {
  local n=$1 dir role model started sid meta res tr line ended src=result f
  dir=$(ledger_dir)
  [ -f "$dir/$n.exit" ] || run_dead "$n" || return 0
  role=${RUN_ROLE[$n]:-ticket}
  model=${RUN_MODEL[$n]:-}
  started=$(($(serve_now) - (SECONDS - ${RUN_STARTED[$n]:-$SECONDS})))
  sid=$(cat "$dir/$n.sid" 2>/dev/null) || sid=""
  if meta=$(state_json "$dir/$n.meta" 2>/dev/null); then
    role=$(jq -r '.role // "ticket"' <<<"$meta")
    model=$(jq -r '.model // ""' <<<"$meta")
    started=$(jq -r '.started // 0' <<<"$meta")
    sid=$(jq -r '.session // ""' <<<"$meta")
  fi
  [ -n "$model" ] || return 0
  [[ $started =~ ^[0-9]+$ ]] || started=0
  [ -n "$sid" ] || sid=$n-$model-$started
  res=$(ledger_result "$dir/$n-$model.json")
  if [ -z "$res" ]; then
    src=transcript
    tr=$(wd_transcript "$n") || return 0
  fi
  for f in "$dir/$n.exit" "$dir/$n-$model.json" "${tr:-}"; do
    [ -n "$f" ] && [ -e "$f" ] && ended=$(stat -c %Y "$f") && break
  done
  [[ ${ended:-} =~ ^[0-9]+$ ]] || ended=$(serve_now)
  if [ -n "$res" ]; then
    line=$(jq -c --arg s "$sid" --argjson t "$n" --arg r "$role" --arg m "$model" --argjson a "$started" --argjson e "$ended" \
      '{session: $s, ticket: $t, role: $r, model: $m, started: $a, ended: $e, input: (.usage.input_tokens // 0), output: (.usage.output_tokens // 0),
        cacheCreate: (.usage.cache_creation_input_tokens // 0), cacheRead: (.usage.cache_read_input_tokens // 0),
        usd: (.total_cost_usd | if type == "number" then . else null end), source: "result"}' <<<"$res") || return 0
  else
    line=$(jq -nRc --slurpfile prices "$LIB/prices.json" "$LEDGER_TRANSCRIPT_JQ" "$tr" | jq -c --arg s "$sid" --argjson t "$n" --arg r "$role" \
      --arg m "$model" --argjson a "$started" --argjson e "$ended" \
      '{session: $s, ticket: $t, role: $r, model: $m, started: $a, ended: $e, input, output, cacheCreate, cacheRead, usd: null, source: "transcript"}') || return 0
  fi
  state_update ledger_add "$dir/ledger-$(date -u -d "@$ended" +%Y-%m)" "$sid" "$line" || true
}

# Startup reconciliation (and the step of every poll): the line of each session the run files hold, killed ones included.
# A session already in the ledger costs a grep.
ledger_rebuild() {
  local dir f n sid
  dir=$(ledger_dir)
  for f in "$dir"/*.meta; do
    [ -e "$f" ] || continue
    n=$(basename "$f" .meta)
    [[ $n =~ ^[0-9]+$ ]] || continue
    sid=$(cat "$dir/$n.sid" 2>/dev/null) || sid=""
    if [ -n "$sid" ] && grep -qsF "\"session\":\"$sid\"" "$dir"/ledger-*; then continue; fi
    ledger_append "$n"
  done
}

serve_step_09_ledger() { ledger_rebuild; }

# ledger_running <n>: {"tokens": N, "usd": X} of the running session of ticket $1, from its transcript. Fails with none. usd is
# an estimate at the public API prices (null when the model has no price).
ledger_running() {
  local tr
  tr=$(wd_transcript "$1") || return 1
  jq -nRc --slurpfile prices "$LIB/prices.json" "$LEDGER_TRANSCRIPT_JQ" "$tr" | jq -c '{tokens: (.input + .output + .cacheCreate), usd}'
}

# ledger_sum <since epoch> [ticket [role]]: {"tokens": N, "usd": X} of the lines that ended at or after $1, of ticket $2 or of all of
# them. usd adds the lines that have a cost, null when none has.
ledger_sum() {
  { cat "$(ledger_dir)"/ledger-* 2>/dev/null || true; } |
    jq -Rsc --argjson since "$1" --arg ticket "${2:-}" --arg role "${3:-}" '
      [split("\n")[] | fromjson? | select(type == "object" and (.ended // 0) >= $since and ($ticket == "" or (.ticket | tostring) == $ticket) and ($role == "" or .role == $role))] as $l
      | {tokens: ([$l[] | .input + .output + .cacheCreate] | add // 0),
         usd: ([$l[].usd | numbers] | if length == 0 then null else add * 10000 | round / 10000 end)}'
}
