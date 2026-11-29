# shellcheck shell=bash
# The usage bands (#752, spec 327 section 6): how many sessions serve may run follows the share of the subscription's usage
# windows (usage_windows, run.sh) that is left to it. B = 100 - autonomy.quotaReserve, lowered by 10 while an interactive claude
# runs, is the share the daemon may use; u is the larger used_percent of the two windows. u under 0.6 B: `full`, the target is
# autonomy.parallel. Up to 0.85 B: `half`, half of it (at least 1), and no pipeline draft. Up to B: `nonew`, no new ticket, but
# the reviewers, the integrator and the sessions that finish a ticket go on. From B: `reserve`, nothing launches until the
# window resets. The seven-day window used 15 points or more over the share of the week elapsed halves the target (`pace`; it
# does not add to the half band). A window past its resets_at is empty. The constants are first guesses that #158 measures.

# The band from the windows on stdin, with $now, $share (B), $parallel and $interactive: a JSON object {band, window, used, share,
# parallel, interactive, pace, target, resetsAt, line}. target is the sessions a new ticket may count with; resetsAt, when the
# band is `reserve`, is the reset of the last window that holds u at B or over.
# shellcheck disable=SC2016 # a jq program, not shell
USAGE_BAND_JQ='with_entries(if (.value.resets_at | type) == "number" and .value.resets_at <= $now then .value.used_percent = 0 else . end) as $v
  | ($v | to_entries | max_by(.value.used_percent)) as $top
  | $top.value.used_percent as $u
  | ($v.seven_day // null) as $d
  | (if $d != null and ($d.resets_at | type) == "number" and $d.resets_at - $now <= 604800 then 100 - ($d.resets_at - $now) * 100 / 604800 else null end) as $elapsed
  | ($elapsed != null and $d.used_percent > $elapsed + 15) as $pace
  | (if $u >= $share then "reserve" elif $u * 100 >= 85 * $share then "nonew" elif $u * 100 >= 60 * $share then "half" else "full" end) as $band
  | ([($parallel / 2 | floor), 1] | max) as $half
  | {band: $band, window: $top.key, used: $u, share: $share, parallel: $parallel, interactive: $interactive, pace: $pace,
      target: (if $band == "full" then (if $pace then $half else $parallel end) elif $band == "half" then $half else 0 end),
      resetsAt: (if $band == "reserve" then ([$v[] | select(.used_percent >= $share) | .resets_at | numbers] | max) else $top.value.resets_at end)}
  | .line = "band \(.band), \(.window) \(.used)% of \(.share)%, target \(.target) of \(.parallel)"
    + (if .pace then ", seven_day over the pace of the week" else "" end)
    + (if .interactive then ", an interactive claude runs" else "" end)
    + (if .resetsAt then ", resets at \(.resetsAt | todate)" else "" end)'

# Is a claude of this user running that serve did not start? A process of the user named claude whose environment lacks
# SENIOR_MODE_RUN=1 (run_launch sets it for every session). SENIOR_MODE_PROC replaces /proc, for the tests.
usage_interactive() {
  local d uid
  uid=$(id -u)
  for d in "${SENIOR_MODE_PROC:-/proc}"/[0-9]*; do
    [ "$(cat "$d/comm" 2>/dev/null)" = claude ] || continue
    [ "$(stat -c %u "$d" 2>/dev/null)" = "$uid" ] || continue
    tr '\0' '\n' <"$d/environ" 2>/dev/null | grep -qx 'SENIOR_MODE_RUN=1' || return 0
  done
  return 1
}

# usage_band <1 when sessions run> <parallel> <now>: the band in $USAGE_BAND (JSON); status 1, and {"band": "unknown"}, without a
# usable signal. Not in a subshell: usage_windows sets variables.
usage_band() {
  local share interactive=false
  USAGE_BAND='{"band": "unknown"}'
  usage_windows "$1" || return 1
  share=$((100 - $(config_get autonomy.quotaReserve)))
  if usage_interactive; then
    interactive=true
    share=$((share - 10))
  fi
  [ "$share" -ge 0 ] || share=0
  USAGE_BAND=$(jq -c --argjson now "$3" --argjson parallel "$2" --argjson share "$share" --argjson interactive "$interactive" "$USAGE_BAND_JQ" <<<"$USAGE_WINDOWS")
}

# Without a usable signal the reactive hold stands (the usage limit a session met, serve_hold) and autonomy.parallel is the
# ceiling; said once an hour (<serve dir>/usage-nosignal keeps the time).
serve_band_nosignal() {
  local now=$1
  [ $((now - $(state_num "$SERVE_DIR/usage-nosignal"))) -ge 3600 ] || return 0
  state_put "$SERVE_DIR/usage-nosignal" "$now" || return 0
  echo "serve: no usage signal; autonomy.parallel $SERVE_PARALLEL is the ceiling and the usage limit of a session holds the launches" >&2
}

# The band of this poll, in $SERVE_BAND and $SERVE_BAND_TARGET (called by serve_poll after the holds). A change of band or
# target is said. `reserve` holds the launches like a usage limit does, with the reset time, unless something else holds them.
serve_band() {
  local busy=0 now kind
  [ ${#running[@]} -eq 0 ] || busy=1
  now=$(serve_now)
  SERVE_BAND=unknown
  SERVE_BAND_TARGET=$SERVE_PARALLEL
  if ! usage_band "$busy" "$SERVE_PARALLEL" "$now"; then
    serve_band_nosignal "$now"
    return 0
  fi
  SERVE_BAND=$(jq -r .band <<<"$USAGE_BAND")
  SERVE_BAND_TARGET=$(jq -r .target <<<"$USAGE_BAND")
  kind="$SERVE_BAND $SERVE_BAND_TARGET"
  if [ "$kind" != "${SERVE_BAND_SAID:-}" ]; then
    SERVE_BAND_SAID=$kind
    echo "serve: usage $(jq -r .line <<<"$USAGE_BAND")"
  fi
  if [ "$SERVE_BAND" = reserve ] && [ -z "$SERVE_HELD" ]; then
    SERVE_HELD=$(jq -r '"held, usage reserve: \(.window) at \(.used)% of the \(.share)% the daemon may use; "
      + (if .resetsAt then "resumes at \(.resetsAt | todate)" else "the reset time is unknown" end)' <<<"$USAGE_BAND")
    echo "serve: not launching: $SERVE_HELD"
  fi
}

# The sessions that may run with a launch of this kind: a new ticket (no ticket given, $1) counts with the target of the band,
# the sessions of a ticket under way (reviewer, integrator, fix rounds) with autonomy.parallel. Nothing launches in the `reserve`
# band: serve_band holds it (SERVE_HELD).
serve_band_cap() {
  if [ -z "${1:-}" ]; then
    echo "${SERVE_BAND_TARGET:-$SERVE_PARALLEL}"
  else
    echo "$SERVE_PARALLEL"
  fi
}

# May a pipeline draft (the framing of a raw idea) start? Only under 0.6 B: not in the half band, nor above.
serve_band_drafts() {
  case ${SERVE_BAND:-unknown} in half | nonew | reserve) return 1 ;; esac
}
