# shellcheck shell=bash
# serve's ticket leases (spec 327, section 8, ADR 0023, #767; the primitive is lease.sh). A worker claims `ticket-<n>` before it
# starts the ticket, so Status becomes In progress only after the claim; a lost claim means the ticket is skipped, with a line
# "leased by <worker>". The lease is released when the ticket ends (Done, closed or needs-human). The tickets with a valid lease
# of another worker count as running for pick_free, so Paths collisions hold across machines. The label `worker:<name>` mirrors
# the lease for people and is never read as authority. <serve dir>/leases keeps the numbers of the tickets this worker holds.
# Renewal, takeover and fencing are part 2.

# serve.leaseTtl under three poll intervals: a lease would be out of date before the worker can look at it three times.
serve_lease_check() {
  local ttl
  ttl=$(lease_ttl)
  [ "$ttl" -ge $((3 * $1)) ] ||
    die "serve.leaseTtl is $ttl seconds, under three serve.interval ($1 seconds each, $((3 * $1)) in all): raise serve.leaseTtl or lower serve.interval"
}

# Run by state_update: the numbers of the tickets held, one per line.
serve_lease_add() {
  { cat "$SERVE_DIR/leases" 2>/dev/null || true; echo "$1"; } | sort -un | state_write "$SERVE_DIR/leases"
}
serve_lease_drop() {
  [ -f "$SERVE_DIR/leases" ] || return 0
  { grep -vx "$1" "$SERVE_DIR/leases" || true; } | state_write "$SERVE_DIR/leases"
}

# The label that mirrors the lease of this worker: serve_lease_label add|remove <n>. Never fatal, never read back as authority.
serve_lease_label() {
  local label enc
  label=worker:$(lease_worker)
  if [ "$1" = add ]; then
    gh_retry api "repos/$RUN_SLUG/issues/$2/labels" -f "labels[]=$label" >/dev/null || echo "serve: #$2: could not label the ticket $label" >&2
  else
    enc=$(jq -rn --arg l "$label" '$l | @uri')
    gh_retry api "repos/$RUN_SLUG/issues/$2/labels/$enc" -X DELETE >/dev/null 2>&1 || true
  fi
}

# Claims the lease of the ticket $1: 0 when this worker holds it (claimed now, or already its own: a resume, a restart); 1 when it
# does not, and why is said. A worker whose clock is off from GitHub's claims nothing: SERVE_LEASE_BLOCK holds every launch of the poll.
serve_lease_claim() {
  local n=$1 rc=0 fresh=true
  lease_claim "ticket-$n" >/dev/null 2>&1 || rc=$?
  case $rc in
    0) ;;
    1)
      if ! lease_read "ticket-$n" 2>/dev/null; then
        echo "serve: #$n: its lease could not be claimed; skipped" >&2
        return 1
      fi
      if ! lease_held_by_me; then
        echo "serve: #$n is leased by $(lease_field worker); skipped"
        return 1
      fi
      fresh=false
      ;;
    *)
      SERVE_LEASE_BLOCK=clock
      echo "serve: the clock of this machine is off from GitHub's (clock); no ticket is claimed until it is right" >&2
      return 1
      ;;
  esac
  state_update serve_lease_add "$n" || true
  [ "$fresh" = false ] || serve_lease_label add "$n"
}

# Releases the lease of the ticket $1 and takes the label off. 1 when GitHub did not take the release: serve tries again at the
# next poll. A lease that is not this worker's any more, or not there, is nothing to release.
serve_lease_free() {
  local n=$1 rc=0 lr=0 held=true
  lease_release "ticket-$n" >/dev/null 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    lease_read "ticket-$n" 2>/dev/null || lr=$?
    case $lr in
      1) held=false ;;
      0) if lease_held_by_me; then held=true; else held=false; fi ;;
    esac
    if [ "$held" = true ]; then
      echo "serve: #$n: its lease is not released yet; trying again at the next poll" >&2
      return 1
    fi
  fi
  serve_lease_label remove "$n"
  state_update serve_lease_drop "$n" || true
}

# Every ticket of the session $1 (a batch is one session, several tickets) before it starts: all or none.
serve_lease_acquire() {
  local m g
  local -a got=()
  for m in $(run_members "$1"); do
    if ! serve_lease_claim "$m"; then
      for g in "${got[@]}"; do serve_lease_free "$g" || true; done
      return 1
    fi
    got+=("$m")
  done
}

# The tickets of the session $1, when it did not start.
serve_lease_back() {
  local m
  for m in $(run_members "$1"); do serve_lease_free "$m" || true; done
}

# The numbers of the tickets another worker leases, space-separated.
serve_leased() {
  local n
  for n in "${!SERVE_LEASE_OF[@]}"; do echo "$n"; done | paste -sd' ' -
}

# The leases of the tickets that ended are released: Done, closed or needs-human, and no session of ours on them. The board is
# read again when we hold a lease (the poll merged and labelled since it read its own), so that a ticket that ended in this
# poll is released in it, not one poll later. $1 is the board of the poll, kept when the new read fails.
serve_lease_sweep() {
  local data=$1 n busy fresh
  local -a held=()
  [ -s "$SERVE_DIR/leases" ] || return 0
  if fresh=$(board_data false 2>/dev/null); then data=$fresh; fi
  busy=" $(run_busy) "
  mapfile -t held <"$SERVE_DIR/leases"
  for n in "${held[@]}"; do
    [[ $n =~ ^[0-9]+$ ]] && [[ $busy != *" $n "* ]] || continue
    jq -e --argjson n "$n" '[.items[] | select(.number == $n and (.repo // "") == "")] | if length == 0 then true
      else any(.[]; (.open | not) or .status == "Done" or (.labels | index("needs-human"))) end' <<<"$data" >/dev/null || continue
    echo "serve: #$n ended; releasing its lease"
    serve_lease_free "$n" || true
  done
}

# At each poll, from the board $1: the leases of the tickets that ended are released, then the leases of the others are read
# (SERVE_LEASE_OF: ticket to worker) for the Paths. Nothing is claimed when GitHub cannot be read or the clock is off:
# SERVE_LEASE_BLOCK holds the launches of the poll.
serve_lease_poll() {
  local data=$1 n nums list rc=0 who
  SERVE_LEASE_BLOCK=""
  SERVE_LEASE_OF=()
  serve_lease_sweep "$data"
  nums=$(jq -r '[.items[] | select(.open and (.status | IN("Ready", "In progress", "In review")) and (.repo // "") == "") | .number] | join(" ")' <<<"$data")
  list=$(lease_list "$nums" 2>/dev/null) || rc=$?
  case $rc in
    0) ;;
    3)
      SERVE_LEASE_BLOCK=clock
      echo "serve: the clock of this machine is off from GitHub's (clock); no ticket is claimed until it is right" >&2
      return 0
      ;;
    *)
      SERVE_LEASE_BLOCK=unread
      echo "serve: cannot read the leases; nothing is launched, trying again at the next poll" >&2
      return 0
      ;;
  esac
  while read -r n who; do
    [ -z "$n" ] || SERVE_LEASE_OF[$n]=$who
  done < <(jq -r --arg w "$(lease_worker)" '.[] | select(.valid and .worker != $w) | "\(.name | ltrimstr("ticket-")) \(.worker)"' <<<"$list")
}
