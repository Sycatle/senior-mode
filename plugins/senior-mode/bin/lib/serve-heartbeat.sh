# shellcheck shell=bash
# The dead-man's switch (#390, spec 373 section 6): the step serve_step_15_heartbeat runs right after the poll, so a poll that
# never completes sends nothing, and silence is the alarm. Once notify.heartbeat.interval seconds (300) have passed since the
# last ping, one POST goes to notify.heartbeat.url (ntfy, healthchecks.io, a webhook; off when empty) with the lines
# state=running|held:<cause>|paused:breaker, sessions=#<n>,... and lastMerge=<UTC time>|never. A held or paused serve still
# pings: it is alive, and the hold has its own alert. The time of the attempt is kept in <serve dir>/heartbeat-at. A failed
# ping is said on stderr, without the URL (curl names the host), and never fails the poll.

serve_step_15_heartbeat() {
  local url interval now last body state merged
  url=$(config_get notify.heartbeat.url) || return 0
  [ -n "$url" ] || return 0
  interval=$(serve_int notify.heartbeat.interval 1) || return 0
  now=$(serve_now)
  last=$(state_num "$SERVE_DIR/heartbeat-at")
  [ $((now - last)) -ge "$interval" ] || return 0
  state=running
  if [ -f "$SERVE_DIR/paused" ]; then
    state=paused:breaker
  elif [ -s "$SERVE_DIR/held" ]; then
    state=held:$(serve_held cause)
  fi
  merged=$(state_num "$SERVE_DIR/last-merge")
  body="state=$state
sessions=$(IFS=,; echo "${running[*]/#/#}")
lastMerge=$([ "$merged" -gt 0 ] && iso_time "$merged" || echo never)"
  state_put "$SERVE_DIR/heartbeat-at" "$now" || return 0
  curl -fsS -m 10 -X POST -H 'Content-Type: text/plain' "$url" -d "$body" >/dev/null 2>&1 ||
    echo "serve: the heartbeat did not answer" >&2
  return 0
}
