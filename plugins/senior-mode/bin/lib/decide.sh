# shellcheck shell=bash
# The decision marker (spec 328 section 6.1, #799): a question with options is a comment that ends with
# `<!-- senior-mode:decision {"id":"d12-1","options":[{"key":"a","label":"Keep SQLite","recommended":true},...]} -->`.
# `notify` writes it (decide_block), `status` and the expiry read it (DECIDE_DEF). The marker of #363, with no JSON, is another
# thing and stays as it is. A comment is read only when a collaborator wrote it (ADR 0024). The answer (#800, spec 328 section 6.2)
# is one act, `decide_answer`, which every transport calls (`/decide` comments here, ntfy, Telegram). Definitions only.

# The decision of a ticket from its comments, a jq array of {body, authorAssociation, createdAt} in order: `decide_marked` is
# {body, assoc, at, id, options, expired, answered, answer} when the last alert of a collaborator (a marker, or a plain "this needs a human")
# carries a marker, else null. An older marker under a newer plain alert is not the question any more. `expired` is true when
# a collaborator's comment after it carries `<!-- senior-mode:expired {"id":"<id>"} -->`; `answered` is true, and `answer` the
# {key, by, via} of its marker, when one carries `<!-- senior-mode:answer {"id":"<id>",...} -->`. `decide_last_answer` is, for the
# comments of a ticket, the {line, label} of the last answer of a collaborator (its first line, the text of the option), else null.
# shellcheck disable=SC2016 # a jq program, not shell
DECIDE_DEF='def decide_collab: (.authorAssociation // "") | IN("OWNER", "MEMBER", "COLLABORATOR");
  def decide_marked: . as $cs
    | ([$cs | to_entries[] | select((.value | decide_collab) and (.value.body // "" | (contains("<!-- senior-mode:decision {") or contains("this needs a human (")))) ] | last // null) as $m
    | if $m == null or ($m.value.body | contains("<!-- senior-mode:decision {") | not) then null
      else ([$m.value.body | try (capture("<!-- senior-mode:decision (?<j>\\{.*?\\}) -->").j | fromjson) catch empty] | first // null) as $j
        | if ($j | type) != "object" or (($j.id // null) | type) != "string" then null
          else ([$cs[$m.key + 1:][] | select(decide_collab and (.body // "" | contains("<!-- senior-mode:answer {\"id\":\"\($j.id)\""))) | .body] | first // null) as $a
            | {body: $m.value.body, assoc: $m.value.authorAssociation, at: $m.value.createdAt, id: $j.id,
            answered: ($a != null),
            answer: (if $a == null then null else ([$a | try (capture("<!-- senior-mode:answer (?<j>\\{.*?\\}) -->").j | fromjson) catch empty] | first // null) end),
            options: [($j.options // [])[:5][] | select(type == "object" and (.key | type) == "string") | {key, label: ((.label // "") | tostring), recommended: (.recommended == true)}],
            expired: ($cs[$m.key + 1:] | any(.[]; decide_collab and (.body // "" | contains("<!-- senior-mode:expired {\"id\":\"\($j.id)\"}"))))} end end;
  def decide_last_answer: [.[] | select(decide_collab and (.body // "" | contains("<!-- senior-mode:answer {")))] | last // null
    | if . == null then null
      else (.body | gsub("\r"; "") | split("\n")[0] | gsub("[[:cntrl:]]"; " ") | .[:300]) as $line
        | if ($line | startswith("Decision ")) then {line: $line, label: ($line | try capture("^Decision [^:]+: (?<l>.*?)( \\(by [^)]*\\))?$").l catch null)} else null end end;'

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

# The answer to a decision (spec 328 section 6.2, ADR 0024, #800). The comments of ticket or pull request $1, a stream of
# {id, login, body, authorAssociation, createdAt}.
decide_comments() {
  gh_bound api "repos/${RUN_SLUG:-$(repo_slug)}/issues/$1/comments?per_page=100" --paginate \
    --jq '.[] | {id, login: .user.login, body, authorAssociation: .author_association, createdAt: .created_at}'
}

# Where answers keep their state: `decide.seen` (one line `<comment id> <epoch> <ok|reason>` for each /decide comment read) and
# `decide-pending-<n>` (an answer posted whose effect is not finished).
decide_dir() {
  local dir=${SERVE_DIR:-$(git rev-parse --path-format=absolute --git-common-dir)/senior-mode/serve}
  mkdir -p "$dir"
  printf '%s\n' "$dir"
}

# What an answer $2 (a key) by $3 would be for the decision `decide_marked` printed in $1: `open`, `unknown-id` (the open decision
# of the ticket has another id), `answered` (`recorded` when it is this very answer, by the same person: a poll that read it again),
# `expired` or `unknown-key`.
decide_verdict() {
  jq -r --arg id "$2" --arg k "$3" --arg by "$4" 'if . == null or .id != $id then "unknown-id"
    elif .answered then (if .answer.key == $k and .answer.by == $by and .answer.via == "github" then "recorded" else "answered" end)
    elif .expired then "expired"
    elif ([.options[] | select(.key == $k)] | length) == 0 then "unknown-key"
    else "open" end' <<<"$1"
}

# The effect of an answer on ticket or pull request $1 ($2 true for a pull request): a ticket goes back to Ready (a failure is said,
# the label still goes: the Status shows as drift), and needs-human goes, last, so that an effect cut short is finished at the next
# poll. A pull request gets nothing else: never a merge, an approval or a Status (ADR 0018, 0024).
decide_effect() {
  local n=$1 pr=$2
  [ "$pr" = true ] || (item_set "$n" Status Ready) >/dev/null 2>&1 || echo "decide: #$n: could not set the Status Ready" >&2
  gh_retry api -X DELETE "repos/${RUN_SLUG:-$(repo_slug)}/issues/$n/labels/needs-human" >/dev/null ||
    { echo "decide: #$n: could not remove needs-human; the next poll tries again" >&2; return 1; }
}

# `decide_answer <id> <key> <by> <via>`: the one act, whoever asks (the /decide comment of a collaborator, via `github`, by the login;
# ntfy, Telegram: their own via; the caller has checked who asked). Exit 0 when it answered; 1, with the reason on stderr and
# nothing changed, when the id is not an open decision of a ticket that waits (needs-human), the key is none of its options, it is
# expired or already answered. It comments `<!-- senior-mode:answer {"id","key","by","via"} -->`, then applies the effect; an effect
# that fails is finished by the next poll (decide_finish), the answer being on GitHub.
decide_answer() {
  local id=${1:-} key=${2:-} by=${3:-} via=${4:-} n slug meta open st pr m verdict label who dir json
  [[ $id =~ ^d([0-9]+)-[0-9]+$ ]] || { echo "decide: '$id' is not a decision id" >&2; return 1; }
  n=${BASH_REMATCH[1]}
  [[ $key =~ ^[A-Za-z0-9_-]{1,20}$ ]] || { echo "decide: '$key' is not an option key" >&2; return 1; }
  [[ $by =~ ^[A-Za-z0-9_.:-]{1,64}$ ]] || { echo "decide: '$by' is not who answers" >&2; return 1; }
  [[ $via =~ ^[a-z0-9_-]{1,20}$ ]] || { echo "decide: '$via' is not a transport" >&2; return 1; }
  slug=${RUN_SLUG:-$(repo_slug)}
  meta=$(gh_retry api "repos/$slug/issues/$n" --jq '[.state, ([.labels[].name] | index("needs-human") != null), (.pull_request != null)] | @tsv') ||
    { echo "decide: cannot read #$n" >&2; return 1; }
  IFS=$'\t' read -r st open pr <<<"$meta"
  { [ "$st" = open ] && [ "$open" = true ]; } || { echo "decide: $id is not open: #$n does not wait for a person" >&2; return 1; }
  m=$(decide_comments "$n" | jq -sc "$DECIDE_DEF"'decide_marked') || { echo "decide: cannot read the comments of #$n" >&2; return 1; }
  verdict=$(decide_verdict "$m" "$id" "$key" "$by")
  [ "$verdict" = open ] || { echo "decide: $id $key refused ($verdict)" >&2; return 1; }
  label=$(jq -r --arg k "$key" '[.options[] | select(.key == $k) | .label][0]' <<<"$m")
  label=$(notify_plain "$label")
  label=${label//[<>]/}
  if [ "$via" = github ]; then who="@$by"; else who="$by via $via"; fi
  json=$(jq -nc --arg id "$id" --arg key "$key" --arg by "$by" --arg via "$via" '{id: $id, key: $key, by: $by, via: $via}')
  dir=$(decide_dir)
  printf '%s\n' "$id" | state_write "$dir/decide-pending-$n"
  gh_bound api "repos/$slug/issues/$n/comments" -f body="Decision $id: $label (by $who)

<!-- senior-mode:answer $json -->" >/dev/null || { rm -f "$dir/decide-pending-$n"; echo "decide: could not comment on #$n" >&2; return 1; }
  fault_point decide-answered
  if decide_effect "$n" "$pr"; then rm -f "$dir/decide-pending-$n"; fi
  return 0
}

# The answers whose effect a kill cut short (decide-pending-<n>, written before the comment): the answer is posted and the ticket
# still waits, so the effect is applied again, without a second comment; else the file is dropped.
decide_finish() {
  local f n meta open pr st dir id
  dir=$(decide_dir)
  for f in "$dir"/decide-pending-*; do
    [ -e "$f" ] || continue
    n=${f##*-}
    id=$(cat "$f" 2>/dev/null) || id=""
    meta=$(gh_retry api "repos/${RUN_SLUG:-$(repo_slug)}/issues/$n" --jq '[.state, ([.labels[].name] | index("needs-human") != null), (.pull_request != null)] | @tsv' 2>/dev/null) || continue
    IFS=$'\t' read -r st open pr <<<"$meta"
    if [ "$st" = open ] && [ "$open" = true ] &&
      decide_comments "$n" 2>/dev/null | jq -se --arg id "$id" "$DECIDE_DEF"'decide_marked | . != null and .id == $id and .answered' >/dev/null; then
      decide_effect "$n" "$pr" || continue
    fi
    rm -f "$f"
  done
}

# The poll of the answers (a step of the serve loop): the comments `/decide <id> <key>`, alone on their comment, of the tickets and
# pull requests labelled needs-human, written after the open decision. Only a collaborator (OWNER, MEMBER, COLLABORATOR) answers,
# only with an option of the decision, once; any other comment is ignored without a reply and counted in `status`. Each comment is
# read once: <serve dir>/decide.seen keeps its id and its fate.
decide_poll() {
  local f n comments m cid login assoc cmd_id key verdict
  decide_finish
  f=$(decide_dir)/decide.seen
  for n in $(gh_retry api "repos/${RUN_SLUG:-$(repo_slug)}/issues?labels=needs-human&state=open&per_page=100" --jq '.[].number' 2>/dev/null); do
    comments=$(decide_comments "$n" 2>/dev/null </dev/null) || continue
    m=$(jq -sc "$DECIDE_DEF"'decide_marked' <<<"$comments") || continue
    [ "$m" != null ] || continue
    while IFS=$'\t' read -r cid login assoc cmd_id key; do
      [ -n "$cid" ] || continue
      ! grep -q "^$cid " "$f" 2>/dev/null || continue
      if [[ $assoc != OWNER && $assoc != MEMBER && $assoc != COLLABORATOR ]]; then
        verdict=outsider
      else
        verdict=$(decide_verdict "$m" "$cmd_id" "$key" "$login")
        case $verdict in
          open)
            if decide_answer "$cmd_id" "$key" "$login" github 2>/dev/null </dev/null; then
              verdict=ok
              m=$(jq -c --arg k "$key" --arg by "$login" '.answered = true | .answer = {key: $k, by: $by, via: "github"}' <<<"$m")
            else
              verdict=refused
            fi
            ;;
          recorded) verdict=ok ;;
        esac
      fi
      printf '%s %s %s\n' "$cid" "$(serve_now)" "$verdict" | state_append "$f"
    done < <(jq -sr --arg at "$(jq -r .at <<<"$m")" '.[] | select(.createdAt >= $at)
      | ((.body // "") | gsub("\r"; "") | try capture("\\A\\s*/decide (?<id>d[0-9]+-[0-9]+) (?<key>[A-Za-z0-9_-]{1,20})\\s*\\z") catch null) as $c
      | select($c != null) | [.id, (.login // ""), (.authorAssociation // ""), $c.id, $c.key] | @tsv' <<<"$comments")
  done
}

# What a session is told of a ticket that was answered (#800): `decide_briefing <n>` is the line of its last answer, for the start of
# the briefing (`context`); `decide_owner_line <n>` the sentence of a session resumed after it. Nothing when there is no answer, or
# when GitHub does not answer; only a collaborator's answer counts.
decide_briefing() {
  decide_comments "$1" 2>/dev/null | jq -sr "$DECIDE_DEF"'decide_last_answer | .line // empty' 2>/dev/null || true
}
decide_owner_line() {
  decide_comments "$1" 2>/dev/null | jq -sr "$DECIDE_DEF"'decide_last_answer | .label // empty | "The owner decided: \(.)"' 2>/dev/null || true
}

serve_step_24_decision_answers() { decide_poll; }
