# shellcheck shell=bash
# The decision marker (spec 328 section 6.1, #799): a question with options is a comment that ends with
# `<!-- senior-mode:decision {"id":"d12-1","options":[{"key":"a","label":"Keep SQLite","recommended":true},...]} -->`.
# `notify` writes it (decide_block), `status` and the expiry read it (DECIDE_DEF). The marker of #363, with no JSON, is another
# thing and stays as it is. A comment is read only when a collaborator wrote it (ADR 0024). Definitions only.

# The decision of a ticket from its comments, a jq array of {body, authorAssociation, createdAt} in order: `decide_marked` is
# {body, assoc, at, id, options, expired} when the last alert of a collaborator (a marker, or a plain "this needs a human")
# carries a marker, else null. An older marker under a newer plain alert is not the question any more. `expired` is true when
# a collaborator's comment after it carries `<!-- senior-mode:expired {"id":"<id>"} -->`.
# shellcheck disable=SC2016 # a jq program, not shell
DECIDE_DEF='def decide_collab: (.authorAssociation // "") | IN("OWNER", "MEMBER", "COLLABORATOR");
  def decide_marked: . as $cs
    | ([$cs | to_entries[] | select((.value | decide_collab) and (.value.body // "" | (contains("<!-- senior-mode:decision {") or contains("this needs a human (")))) ] | last // null) as $m
    | if $m == null or ($m.value.body | contains("<!-- senior-mode:decision {") | not) then null
      else ([$m.value.body | try (capture("<!-- senior-mode:decision (?<j>\\{.*?\\}) -->").j | fromjson) catch empty] | first // null) as $j
        | if ($j | type) != "object" or (($j.id // null) | type) != "string" then null
          else {body: $m.value.body, assoc: $m.value.authorAssociation, at: $m.value.createdAt, id: $j.id,
            options: [($j.options // [])[:5][] | select(type == "object" and (.key | type) == "string") | {key, label: ((.label // "") | tostring), recommended: (.recommended == true)}],
            expired: ($cs[$m.key + 1:] | any(.[]; decide_collab and (.body // "" | contains("<!-- senior-mode:expired {\"id\":\"\($j.id)\"}"))))} end end;'

# Plain text for a notification (spec 328 section 6.1, ADR 0024): the markup tags and the escape sequences gone, every other
# control character a space (runs of spaces made one), 300 characters at most. A title or a reason can come from an outsider.
notify_plain() {
  printf '%s' "$1" | jq -Rrs 'gsub("\u001b\\[[0-9;]*[A-Za-z]"; "") | gsub("<[^>]*>"; "") | gsub("[[:cntrl:]]"; " ") | gsub(" {2,}"; " ") | gsub("^ +| +$"; "") | .[:300]'
}

# The end of the comment of a question with options: decide_block <ticket> [--option key=label]... [--recommended key] prints
# the list of the options and the marker, with the id d<ticket>-<sequence> (the sequence follows the markers already on the
# ticket). It fails with a message, before anything is posted, for more than 5 options, a key twice, more than one
# recommended, a recommended key that is no option, or a ticket whose comments cannot be read.
decide_block() {
  local n=$1 rec="" seq prev json lines="" i
  local -a keys=() labels=()
  shift
  [[ $n =~ ^[0-9]+$ ]] || { echo "notify: options need a ticket number, not '$n'" >&2; return 1; }
  while [ $# -gt 0 ]; do
    case $1 in
      --option)
        [[ ${2:-} =~ ^([A-Za-z0-9_-]{1,20})=(.+)$ ]] || { echo "notify: --option takes key=label, a key of letters, digits, - or _ (got '${2:-}')" >&2; return 1; }
        [[ " ${keys[*]:-} " != *" ${BASH_REMATCH[1]} "* ]] || { echo "notify: the option key ${BASH_REMATCH[1]} is given twice" >&2; return 1; }
        keys+=("${BASH_REMATCH[1]}")
        labels+=("$(notify_plain "${BASH_REMATCH[2]}")")
        shift 2
        ;;
      --recommended)
        [ -z "$rec" ] || { echo "notify: one recommended option at most, not two" >&2; return 1; }
        [ -n "${2:-}" ] || { echo "notify: --recommended takes a key" >&2; return 1; }
        rec=$2
        shift 2
        ;;
      *) echo "notify: unknown argument '$1'" >&2; return 1 ;;
    esac
  done
  [ ${#keys[@]} -gt 0 ] || { echo "notify: a decision needs at least one --option" >&2; return 1; }
  [ ${#keys[@]} -le 5 ] || { echo "notify: at most 5 options, not ${#keys[@]}" >&2; return 1; }
  [ -z "$rec" ] || [[ " ${keys[*]} " == *" $rec "* ]] || { echo "notify: the recommended key '$rec' is not one of the options" >&2; return 1; }
  prev=$(gh_retry api "repos/$RUN_SLUG/issues/$n/comments?per_page=100" --paginate --jq '.[].body' 2>/dev/null) ||
    { echo "notify: cannot read the comments of #$n, nothing posted" >&2; return 1; }
  seq=$(grep -oE "senior-mode:decision \{\"id\":\"d$n-[0-9]+\"" <<<"$prev" | sed -E 's/.*-([0-9]+)"$/\1/' | sort -n | tail -n 1 || true)
  seq=$((${seq:-0} + 1))
  for i in "${!keys[@]}"; do
    lines+="- ${keys[$i]}: ${labels[$i]}$([ "${keys[$i]}" != "$rec" ] || echo " (recommended)")"$'\n'
  done
  json=$(for i in "${!keys[@]}"; do printf '%s\t%s\n' "${keys[$i]}" "${labels[$i]}"; done |
    jq -Rsc --arg id "d$n-$seq" --arg rec "$rec" '{id: $id, options: [split("\n")[] | select(. != "") | split("\t")
      | {key: .[0], label: (.[1:] | join("\t"))} | if .key == $rec then . + {recommended: true} else . end]}')
  # A `>` or `<` in a label must not close the comment: it is written as an escape of the JSON string.
  json=${json//>/\\u003e}
  json=${json//</\\u003c}
  printf 'Options:\n%s\n<!-- senior-mode:decision %s -->' "$lines" "$json"
}

# A decision with options expires after decision.ttl (a duration such as 168h): the daemon comments "decision expired" once, with
# the marker `<!-- senior-mode:expired {"id":"d12-1"} -->` that says so to `status` and to the next poll. The ticket stays
# needs-human: an expired decision is still waiting for a person, only an answer by /decide is refused (#466b).
decide_expire() {
  local ttl secs now n found id
  ttl=$(config_get decision.ttl)
  secs=$(duration_seconds "$ttl" 2>/dev/null) || { echo "decide: decision.ttl '$ttl' is not a duration; nothing expires" >&2; return 0; }
  now=$(serve_now)
  for n in $(gh_retry api "repos/$RUN_SLUG/issues?labels=needs-human&state=open&per_page=100" --jq '.[].number' 2>/dev/null); do
    found=$(gh_retry api "repos/$RUN_SLUG/issues/$n/comments?per_page=100" --paginate \
      --jq '.[] | {body, authorAssociation: .author_association, createdAt: .created_at}' 2>/dev/null |
      jq -rs --argjson now "$now" --argjson ttl "$secs" "$DECIDE_DEF"'decide_marked | select(. != null and (.expired | not) and .at != null
        and ($now - (.at | fromdateiso8601)) >= $ttl) | .id') || continue
    for id in $found; do
      gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="decision expired: $id got no answer within $ttl; #$n stays needs-human.

<!-- senior-mode:expired {\"id\":\"$id\"} -->" >/dev/null || echo "#$n: could not comment that $id expired" >&2
    done
  done
}

serve_step_25_decision_expiry() { decide_expire; }
