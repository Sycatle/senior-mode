# shellcheck shell=bash
# The ticket leases (spec 327, section 8, #767): each lease not released, with its worker and the time left (`left`, seconds in
# GitHub's time, negative once past), for the tickets still on the board, and the labels `worker:<name>` repaired where they do not
# match: a missing one is added, one with no lease or another worker's is removed (the label is never authority, the lease is).
# Prints {leases: [{ticket, worker, expires, left, valid}], leaseLabels: [{ticket, label, action}]}; leasesNote says why the leases
# were not read (the clock, GitHub), and the report goes on without them.
STATUS_SECTION_LEASES_ORDER=450
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_LEASES_TEXT_JQ='if (.leases | length) + (.leaseLabels | length) > 0 or (.leasesNote // "") == "clock" then
    sec("Leases (\(.leases | length))";
      (if .leasesNote == "clock" then ["not read: the clock of this machine is off from GitHub'"'"'s"] else [] end)
      + [.leases[] | "#\(.ticket) \(.worker), " + (if .valid then "expires in \(.left | age_text)" else "expired \(0 - .left | age_text) ago" end)]
      + [.leaseLabels[] | "label \(.label) \(.action) on #\(.ticket)"])
  else empty end'
status_section_leases_json() {
  local data=$1 nums list rc=0 plan slug item
  nums=$(jq -r '[.items[] | select(.open and (.repo // "") == "" and ((.status | IN("Ready", "In progress", "In review")) or any(.labels[]; startswith("worker:")))) | .number] | join(" ")' <<<"$data")
  list=$(cd "$3" && lease_list "$nums" 2>/dev/null) || rc=$?
  if [ "$rc" -ne 0 ]; then
    jq -nc --arg note "$([ "$rc" -eq 3 ] && echo clock || echo unread)" '{leases: [], leaseLabels: [], leasesNote: $note}'
    return 0
  fi
  list=$(jq -c '[.[] | select(.reason != "release")]' <<<"$list")
  # shellcheck disable=SC2016 # a jq program, not shell
  plan=$(jq -nc --argjson l "$list" --argjson d "$data" '
    def num: .name | ltrimstr("ticket-") | tonumber;
    ([$l[] | . as $x | select($d.items | any(.number == ($x | num) and .open and (.repo // "") == "" and ((.labels | index("worker:\($x.worker)")) | not)))
      | {ticket: num, label: "worker:\(.worker)", action: "added"}]
     + [$d.items[] | select(.open and (.repo // "") == "") | . as $i
      | ([$l[] | select(num == $i.number) | "worker:\(.worker)"]) as $want
      | $i.labels[] | select(startswith("worker:") and ($want | index(.) | not))
      | {ticket: $i.number, label: ., action: "removed"}])')
  slug=$(cd "$3" && repo_slug)
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    if [ "$(jq -r .action <<<"$item")" = added ]; then
      gh_retry api "repos/$slug/issues/$(jq -r .ticket <<<"$item")/labels" -f "labels[]=$(jq -r .label <<<"$item")" >/dev/null 2>&1 </dev/null || continue
    else
      gh_retry api "repos/$slug/issues/$(jq -r .ticket <<<"$item")/labels/$(jq -rn --arg l "$(jq -r .label <<<"$item")" '$l | @uri')" -X DELETE >/dev/null 2>&1 </dev/null || continue
    fi
    printf '%s\n' "$item"
  done < <(jq -c '.[]' <<<"$plan") |
    jq -sc --argjson l "$list" '{leases: [$l[] | {ticket: (.name | ltrimstr("ticket-") | tonumber), worker, expires, left, valid}], leaseLabels: .}'
}
