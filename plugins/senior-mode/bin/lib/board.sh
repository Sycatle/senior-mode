# shellcheck shell=bash
# A ticket named by its ref (#450, spec 329 §2.1): `n` for a ticket of the current repository, `owner/name#n` for one of any
# repository of the Project (an issue number is unique per repository, not per Project). ref_split prints `<owner/name>\t<n>`
# (the current repository for a plain number) and fails on anything else.
REF_RE='^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#([1-9][0-9]*)$'
ref_split() {
  if [[ $1 =~ ^[1-9][0-9]*$ ]]; then
    printf '%s\t%s\n' "$(repo_slug)" "$1"
  elif [[ $1 =~ $REF_RE ]]; then
    printf '%s\t%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
  else
    return 1
  fi
}

# Whether the repository $1 is the current one (GitHub names are case-insensitive).
repo_is_here() {
  [ "${1,,}" = "$(repo_slug | tr '[:upper:]' '[:lower:]')" ]
}

# The number of the ticket named by the ref $1 when it is a ticket of this clone's repository; another repository's ref is refused
# (a session works in a clone of its own repository). Usage error on anything that is no ref.
ref_here() {
  local parts repo
  parts=$(ref_split "$1") || usage
  repo=${parts%%$'\t'*}
  repo_is_here "$repo" || die "$1 is a ticket of $repo: run it in a clone of $repo"
  printf '%s\n' "${parts#*$'\t'}"
}

# How a ticket of the repository $1 and number $2 is written: `#n` in this repository, its ref in another.
ref_label() {
  if repo_is_here "$1"; then printf '#%s\n' "$2"; else printf '%s#%s\n' "$1" "$2"; fi
}

# Id of a board option cached in the config; dies naming the known fields or options. Called in a command substitution,
# it only ends that subshell: the caller must stop on its status (`|| return 1`), whether `set -e` is on or not.
option_id() {
  local file=$1 field=$2 option=$3 id
  jq -e --arg f "$field" '.project.fields[$f].id' "$file" >/dev/null ||
    die "unknown board field: $field (known: $(jq -r '.project.fields // {} | keys | join(", ")' "$file")); a config created before this field existed lacks it: rerun senior-mode setup github"
  id=$(jq -r --arg f "$field" --arg o "$option" '.project.fields[$f].options[$o] // empty' "$file")
  [ -n "$id" ] ||
    die "unknown option $option for $field (known: $(jq -r --arg f "$field" '.project.fields[$f].options | keys | join(", ")' "$file"))"
  printf '%s\n' "$id"
}

# Sets fields of an issue's Project item (pairs of field and option), using the ids cached in the
# config. A field cached without options is a text field (Paths, #174): its "option" is the text. The
# Iteration field (#180) takes an iteration title or `current`, Start and End a date as YYYY-MM-DD.
# Every pair is checked before the item is touched: an unknown field or option fails with its message and nothing is
# written. Fails when gh does, even where `set -e` is off (a caller's `||`), so `(item_set ...) || ...` sees it.
item_set() {
  [ $# -ge 3 ] && [ $(($# % 2)) -eq 1 ] || usage
  local issue=$1 file project owner number item field option i parts repo label
  local ids=() flags=()
  shift
  parts=$(ref_split "$issue") || usage
  repo=${parts%%$'\t'*}
  issue=${parts#*$'\t'}
  label=$(ref_label "$repo" "$issue")
  file=$(config_file)
  project=$(jq -r '.project.id // empty' "$file")
  owner=$(jq -r '.project.owner // empty' "$file")
  number=$(jq -r '.project.number // empty' "$file")
  [ -n "$project" ] && [ -n "$owner" ] && [ -n "$number" ] ||
    die "no Project in .claude/senior-mode.json; run /senior-mode:setup"
  for ((i = 1; i < $#; i += 2)); do
    field=${!i}
    if jq -e --arg f "$field" '.project.fields[$f] | type == "object" and .iteration == true' "$file" >/dev/null 2>&1; then
      option=$(iteration_find "${@:i+1:1}") || die "no iteration ${*:i+1:1} on the board; rerun senior-mode setup github, or extend the Iteration field in the Project settings"
      option=${option%%$'\t'*}
      flags+=(--iteration-id)
    elif jq -e --arg f "$field" '.project.fields[$f] | type == "object" and .date == true' "$file" >/dev/null 2>&1; then
      option=${*:i+1:1}
      [[ $option =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die "$field takes a date as YYYY-MM-DD, not $option"
      flags+=(--date)
    elif jq -e --arg f "$field" '.project.fields[$f] | type == "object" and (has("options") | not)' "$file" >/dev/null 2>&1; then
      option=${*:i+1:1}
      flags+=(--text)
    else
      option=$(option_id "$file" "$field" "${@:i+1:1}") || return 1
      flags+=(--single-select-option-id)
    fi
    ids+=("$(jq -r --arg f "$field" '.project.fields[$f].id' "$file")" "$option")
  done
  item=$(gh_retry project item-add "$number" --owner "$owner" \
    --url "https://github.com/$repo/issues/$issue" --format json --jq .id) || return 1
  for ((i = 0; i < ${#ids[@]}; i += 2)); do
    gh_retry project item-edit --project-id "$project" --id "$item" \
      --field-id "${ids[i]}" "${flags[i / 2]}" "${ids[i + 1]}" >/dev/null || return 1
    echo "$label ${*:i+1:1} = ${*:i+2:1}"
  done
}

# `senior-mode item set`: item_set, then, for a Status, reads it back after $SENIOR_MODE_READBACK_DELAY seconds (3;
# `off` to skip) and warns when it is not what was written (#633): a Project workflow ("Sync with issue status", an
# item-added or reopened workflow) turns it back within a second, and nothing else notices. A read that fails says
# nothing; the exit status is item_set's.
item_set_checked() {
  item_set "$@" || return $?
  local issue=$1 delay=${SENIOR_MODE_READBACK_DELAY:-3} want="" got i
  [ "$delay" != off ] || return 0
  shift
  for ((i = 1; i < $#; i += 2)); do
    [ "${!i}" != Status ] || want=${*:i+1:1}
  done
  [ -n "$want" ] || return 0
  sleep "$delay"
  got=$(item_get "$issue" Status 2>/dev/null) || return 0
  [ "$got" = "$want" ] ||
    echo "senior-mode: warning: #$issue Status is ${got:-empty}, not $want, $delay seconds after it was set; a Project workflow may be resetting it (senior-mode doctor lists the workflows)" >&2
  return 0
}

# Prints the board fields of an issue's Project item, read in one GraphQL call: the value of one
# field (empty when it has none), or "#<issue> <field> = <value>" for each field that has one.
# shellcheck disable=SC2016 # a GraphQL query, not shell
ITEM_QUERY='query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) { issue(number: $number) { projectItems(first: 20) { nodes {
    project { id }
    fieldValues(first: 20) { nodes { ... on ProjectV2ItemFieldSingleSelectValue { name field { ... on ProjectV2FieldCommon { name } } }
      ... on ProjectV2ItemFieldTextValue { text field { ... on ProjectV2FieldCommon { name } } } } } } } } }
}'
item_get() {
  [ $# -ge 1 ] && [ $# -le 2 ] || usage
  local issue field=${2:-} file project slug answer err parts label
  parts=$(ref_split "$1") || usage
  slug=${parts%%$'\t'*}
  issue=${parts#*$'\t'}
  label=$(ref_label "$slug" "$issue")
  file=$(config_file)
  project=$(jq -r '.project.id // empty' "$file")
  [ -n "$project" ] || die "no Project in .claude/senior-mode.json; run /senior-mode:setup"
  answer=$(jq -nc --arg q "$ITEM_QUERY" --arg o "${slug%%/*}" --arg n "${slug#*/}" --argjson i "$issue" \
    '{query: $q, variables: {owner: $o, name: $n, number: $i}}' | gh_retry api graphql --input -) ||
    die "cannot read $label from GitHub"
  err=$(jq -r '.errors[0].message // empty' <<<"$answer" 2>/dev/null) || die "GitHub answered something that is not JSON"
  [ -z "$err" ] || die "GitHub refused the query for $label: $err"
  jq -e --arg p "$project" '[.data.repository.issue.projectItems.nodes[]? | select(.project.id == $p)] | length > 0' \
    <<<"$answer" >/dev/null || die "$label is not on the board"
  jq -r --arg p "$project" --arg f "$field" --arg i "$label" '
    [.data.repository.issue.projectItems.nodes[] | select(.project.id == $p) | .fieldValues.nodes[] | select(.field.name)] | map(.name = (.name // .text))
    | if $f == "" then .[] | "\($i) \(.field.name) = \(.name)" else (map(select(.field.name == $f) | .name)[0] // "") end' <<<"$answer"
}

# Numbers of the issues linked to an issue through a REST list (blocked_by, sub_issues), or with $4 = refs their `owner/name#n`.
linked() {
  if [ "${4:-}" = refs ]; then
    gh_retry api "repos/$1/issues/$2/$3" --paginate --jq '.[] | "\(.repository_url | sub(".*/repos/"; ""))#\(.number)"'
  else
    gh_retry api "repos/$1/issues/$2/$3" --paginate --jq '.[].number'
  fi
}

# Adds a link unless it exists. Not retried: a POST applied before a timeout would fail again. $6 is the repository of the
# issue $5 when it is not the one of $2 (a link across repositories, #450).
link() {
  local slug=$1 issue=$2 path=$3 key=$4 other=$5 other_slug=${6:-$1} existing id
  if [ "$other_slug" = "$slug" ]; then
    existing=$(linked "$slug" "$issue" "$path")
    ! grep -qx "$other" <<<"$existing" || return 0
  else
    existing=$(linked "$slug" "$issue" "$path" refs)
    ! grep -qixF "$other_slug#$other" <<<"$existing" || return 0
  fi
  id=$(gh_retry api "repos/$other_slug/issues/$other" --jq .id)
  gh api -X POST "repos/$slug/issues/$issue/$path" -F "$key=$id" >/dev/null
}

# Priority a Severity implies: critical is P0, high is P1, the others none. With --priority too,
# the stricter of the two wins (the lower P number).
severity_priority() {
  case $1 in critical) echo "P0 now" ;; high) echo "P1 next" ;; esac
}

# The details of a critical risk go in a draft security advisory, private to the maintainers. A
# private repository has none: say so. The details are needed before anything is filed.
advisory() {
  local slug=$1 title=$2 details=$3 private url
  private=$(gh_retry repo view "$slug" --json isPrivate --jq .isPrivate)
  if [ "$private" = true ]; then
    echo "private repository: no security advisory opened, keep the details out of the issue"
    return 0
  fi
  [ -n "$details" ] || die "a critical risk in a public repository needs --details-file (the advisory holds the details)"
  [ "$details" != - ] || details=/dev/stdin
  url=$(jq -n --arg s "$title" --rawfile d "$details" --arg n "${slug#*/}" \
    '{summary: $s, description: $d, severity: "critical", vulnerabilities: [{package: {ecosystem: "other", name: $n}}]}' |
    gh api -X POST "repos/$slug/security-advisories" --input - --jq .html_url) || die "could not open the security advisory"
  echo "draft security advisory: $url"
}

# A finding whose fix lives in senior-mode itself (it cites a file under plugins/senior-mode/, or --upstream says it is a
# behaviour of a `senior-mode` command) is no ticket of the project (#678): the project's agents would try to work on it.
# In any repository but senior-mode's own, writes it as a draft under .claude/upstream/ naming the target repository, for
# the owner to file there, and says so. Returns 0 when it drafted.
UPSTREAM_REPO=Sycatle/senior-mode
upstream_draft() {
  local slug=$1 title=$2 text=$3 cites=$4 dir file
  [ "$slug" != "$UPSTREAM_REPO" ] || return 1
  [ -n "$cites" ] || [[ $text$title =~ (^|[^[:alnum:]_./-])plugins/senior-mode/ ]] || return 1
  dir=$(git rev-parse --show-toplevel)/.claude/upstream
  mkdir -p "$dir"
  file=$dir/$(printf '%s' "$title" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-//; s/-$//' | cut -c1-60).md
  printf 'Target repository: %s\nFound in: %s\nTitle: %s\n\n%s\n' "$UPSTREAM_REPO" "$slug" "$title" "$text" >"$file"
  echo "upstream draft: $file (target repository $UPSTREAM_REPO); no ticket created in $slug"
}

# The Paths of a finding (#677): the directory of its file as a glob (`tooling/x/a.mjs:12` is `tooling/x/**`), a file at the
# root as itself. The file is $1 (with or without `:line`), else the first `path/to/file.ext:NN` of the text $2.
# Fails when there is none.
paths_of_finding() {
  local f=$1
  [ -n "$f" ] || f=$(grep -oE '[A-Za-z0-9_.@+-]+(/[A-Za-z0-9_.@+-]+)+\.[A-Za-z0-9]+:[0-9]+' <<<"$2" | head -1)
  f=${f%%:*}
  [[ $f =~ ^[A-Za-z0-9_.@+/-]+$ ]] && [ "${f#/}" = "$f" ] || return 1
  case $f in
    */*) printf '%s/**' "${f%/*}" ;;
    *) printf '%s' "$f" ;;
  esac
}

# Creates a ticket with its board fields, milestone, type label, blocked-by links and parent epic.
# --severity adds the Severity field and the label `security`. --kind, --path and --rule (a risk
# outside the ticket) add the line `security-id: <sha256 of the three>` to the body: an open issue
# that carries it is reported and left alone. A critical one in a public repository also opens a
# draft security advisory holding --details-file, which never goes in the issue (spec 130);
# --no-advisory skips that for a risk that is no flaw of the project's own code (an alert GitHub raises).
# An open issue with the same title is reused, so a run cut short can be repeated (spec 0001 §7):
# its body, fields, milestone, label and links converge to the arguments, its Status only with --status.
issue_create() {
  local title="" body="" size="" priority="" severity="" status="" milestone="" type="" parent="" paths="" timebox=""
  local kind="" path="" rule="" details="" sid="" text private no_advisory="" upstream="" repo="" tag="" parts
  local blockers=() edits=() file slug found number url b fields implied have
  while [ $# -gt 0 ]; do
    case $1 in -h | --help)
      echo "usage: senior-mode issue create --title <t> --body-file <file|-> --size <S|M|L> [--priority <option>] [--severity critical|high|moderate|low] [--kind <k> --path <p> --rule <r> [--details-file <file|-> | --no-advisory]] [--status <option>] [--milestone <title>] [--type feature|bug|task|chore|spike] [--timebox <N>m|<N>h|<N>[k] tokens] [--paths <globs>] [--blocked-by <n>]... [--parent <n>] [--repo <owner/name>] [--upstream]"
      echo "--repo files the ticket in another repository linked to the Project (default: this one); --parent and --blocked-by take a number or owner/name#n, whatever their repository."
      echo "--timebox is the timebox of a spike (--type spike needs it, no other type takes it): a duration or a token budget, written to the body as the line Timebox: <value>."
      echo "--paths is a comma-separated list of the globs the ticket touches (the board field Paths: tickets whose paths overlap never run at the same time). A session (SENIOR_MODE_RUN) that gives none gets the directory of --path <file>, else of the first file:line of the body, else the command fails."
      echo "--upstream marks a finding whose fix is in senior-mode itself: no ticket, a draft under .claude/upstream/ naming Sycatle/senior-mode (a body or --path citing plugins/senior-mode/ does the same)."
      echo "--priority is required unless --severity is critical (P0) or high (P1). --kind, --path and --rule go together and need --severity."
      return 0 ;;
    esac
    if [ "$1" = --no-advisory ]; then
      no_advisory=1
      shift
      continue
    fi
    if [ "$1" = --upstream ]; then
      upstream=1
      shift
      continue
    fi
    [ $# -ge 2 ] || usage
    case $1 in
      --title) title=$2 ;;
      --body-file) body=$2 ;;
      --size) size=$2 ;;
      --priority) priority=$2 ;;
      --severity) severity=$2 ;;
      --kind) kind=$2 ;;
      --path) path=$2 ;;
      --rule) rule=$2 ;;
      --details-file) details=$2 ;;
      --status) status=$2 ;;
      --milestone) milestone=$2 ;;
      --type) type=$2 ;;
      --timebox) timebox=$2 ;;
      --paths) paths=$2 ;;
      --blocked-by) blockers+=("$2") ;;
      --parent) parent=$2 ;;
      --repo) repo=$2 ;;
      *) usage ;;
    esac
    shift 2
  done
  case $severity in "" | critical | high | moderate | low) ;; *) die "unknown severity $severity (critical, high, moderate, low)" ;; esac
  implied=$(severity_priority "$severity")
  [ -n "$priority" ] || priority=$implied
  [ -n "$title" ] && [ -n "$size" ] && [ -n "$priority" ] ||
    die "issue create needs --title, --body-file, --size and --priority (optional with --severity critical or high)"
  [ "$body" = - ] || [ -f "$body" ] || die "no body file: $body"
  case $path in *$'\n'*) die "--path cannot hold a newline" ;; esac
  if [ -n "$kind$rule" ]; then
    [ -n "$kind" ] && [ -n "$path" ] && [ -n "$rule" ] || die "--kind, --path and --rule go together, none empty"
    [ -n "$severity" ] || die "--kind, --path and --rule need --severity"
    case $kind$rule in *$'\n'*) die "--kind, --path and --rule cannot hold a newline" ;; esac
    sid=$(printf '%s\n%s\n%s\n' "$kind" "$path" "$rule" | sha256sum | cut -d' ' -f1)
  fi
  if [ -n "$details" ]; then
    [ "$severity" = critical ] && [ -n "$sid" ] || die "--details-file is for a critical risk with --kind, --path and --rule"
    [ "$details" = - ] || [ -f "$details" ] || die "no details file: $details"
    [ "$details" != - ] || [ "$body" != - ] || die "--body-file and --details-file cannot both read stdin"
  fi
  [ -z "$no_advisory" ] || [ -z "$details" ] || die "--no-advisory and --details-file exclude each other"
  # A body from stdin is read here and put back on stdin for the reads below.
  text=$(cat "$body")
  [ "$body" != - ] || exec 0<<<"$text"
  ! upstream_draft "$(repo_slug)" "$title" "$text $path $paths" "$upstream" || return 0
  case $type in "" | feature | bug | task | chore | spike) ;; *) die "unknown type $type (feature, bug, task, chore, spike)" ;; esac
  # A spike (#321) is timeboxed: a duration (45m, 2h) or a token budget (200000 tokens, 200k tokens); only a spike has one.
  if [ "$type" = spike ]; then
    [[ $timebox =~ ^([1-9][0-9]*[mh]|[1-9][0-9]*k?\ tokens)$ ]] ||
      die "a spike needs --timebox, a duration (45m, 2h) or a token budget (200k tokens), not '$timebox'"
  else
    [ -z "$timebox" ] || die "--timebox is for --type spike"
  fi
  if [ -n "$paths" ]; then
    case $paths in *$'\n'*) die "--paths cannot hold a newline" ;; esac
    paths=$(printf '%s' "$paths" | sed -E 's/[[:space:]]*,[[:space:]]*/,/g; s/^[[:space:],]+//; s/[[:space:],]+$//; s/,+/,/g')
    [ -n "$paths" ] || die "--paths holds no glob"
  fi
  # What an agent files without Paths runs alone and stalls the parallel slots (#677): Paths come from --path or the first
  # `file:line` of the body when --paths is not given, and a session that has neither must say them.
  if [ -z "$paths" ] && [ -n "${SENIOR_MODE_RUN:-}" ] && jq -e '.project.fields.Paths.id' "$(config_file)" >/dev/null 2>&1; then
    paths=$(paths_of_finding "$path" "$text") ||
      die "a ticket filed by an agent needs Paths: pass --paths \"<globs>\", or --path <file>, or cite a file:line in the body"
  fi
  # ${a[@]+...}: an empty array is unbound under set -u before bash 4.4.
  for b in ${blockers[@]+"${blockers[@]}"}; do
    ref_split "$b" >/dev/null || die "not an issue number: $b"
  done
  [ -z "$parent" ] || ref_split "$parent" >/dev/null || die "not an issue number: $parent"
  file=$(config_file)
  [ -z "$priority" ] || option_id "$file" Priority "$priority" >/dev/null
  if [ -n "$implied" ]; then
    [[ $priority =~ ^P([0-9]+) ]] && have=${BASH_REMATCH[1]} || have=99
    [[ $implied =~ ^P([0-9]+) ]]
    [ "$have" -lt "${BASH_REMATCH[1]}" ] || priority=$implied
  fi
  fields=(Priority "$priority" Size "$size")
  [ -z "$severity" ] || fields+=(Severity "$severity")
  if [ -n "$paths" ]; then
    jq -e '.project.fields.Paths.id' "$file" >/dev/null ||
      die "no Paths field in .claude/senior-mode.json; a config created before it existed lacks it: rerun senior-mode setup github"
    fields+=(Paths "$paths")
  fi
  option_id "$file" Size "$size" >/dev/null
  [ -z "$severity" ] || option_id "$file" Severity "$severity" >/dev/null
  option_id "$file" Priority "$priority" >/dev/null
  option_id "$file" Status "${status:-Backlog}" >/dev/null
  slug=$(repo_slug)
  # A repository of the Project (#450, spec 329 §2.2): it must be linked to it, so nothing is filed in a stranger's repository.
  if [ -n "$repo" ]; then
    [[ $repo == */* ]] || repo=${slug%%/*}/$repo
    [[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "--repo takes owner/name, not $repo"
    if repo_is_here "$repo"; then
      repo=""
    else
      project_repos | grep -qixF "$repo" || die "--repo $repo is not adopted with this Project (its repositories: $(project_repos | paste -sd, - | sed 's/,/, /g')); nothing was created"
      slug=$repo
      tag=$slug
    fi
  fi

  if [ -n "$sid" ]; then
    found=$(gh_retry issue list --repo "$slug" --state open --limit 1000 --json number,title,body,labels |
      jq -r --arg l "security-id: $sid" 'first(.[] | select(any(.labels[]?; .name == "security") and ((.body // "") | split("\n") | index($l))) | "#\(.number) \(.title)") // empty')
    if [ -n "$found" ]; then
      echo "$found (already filed, security-id ${sid:0:12})"
      return 0
    fi
    # Read once, before anything is created: stdin is gone after the first read.
    text=$(cat "$body")
    [ "$severity" != critical ] || [ -n "$no_advisory" ] || advisory "$slug" "$title" "$details"
    body=$(mktemp)
    printf '%s\n\nsecurity-id: %s\n' "$text" "$sid" >"$body"
  fi
  # What an unattended session files ends with `filed-by: agent`: `ready` applies its stricter rule to it (#154).
  # The timebox of a spike is a line of its body, `Timebox: <value>`, read by the daemon (#321).
  if [ -n "${SENIOR_MODE_RUN:-}$timebox" ]; then
    if [ -z "$sid" ]; then
      text=$(cat "$body")
      body=$(mktemp)
      printf '%s\n' "$text" >"$body"
    fi
    [ -z "$timebox" ] || printf '\nTimebox: %s\n' "$timebox" >>"$body"
    [ -z "${SENIOR_MODE_RUN:-}" ] || printf '\nfiled-by: agent\n' >>"$body"
    # A ticket of a framing session (#585) is an agent's, and may be an M (ready_missing).
    [ "${SENIOR_MODE_ROLE:-}" != framer ] || printf 'framed-by: serve\n' >>"$body"
  fi

  # The number of an open issue with this title, then its type labels other than the asked one.
  # With a fingerprint only the security-id matches: another issue of the same title is left alone.
  [ -n "$sid" ] || found=$(gh_retry issue list --repo "$slug" --state open --limit 1000 --json number,title,labels |
    jq -r --arg t "$title" --arg k "type:$type" 'first(.[] | select(.title == $t)
      | [.number | tostring] + [.labels[]?.name | select(startswith("type:") and . != $k)]
      | join("\n")) // empty')
  number=$(head -1 <<<"$found")
  if [ -n "$number" ]; then
    echo "$tag#$number $title (already open, body updated)"
    [ -z "$milestone" ] || edits+=(--milestone "$milestone")
    [ -z "$severity" ] || edits+=(--add-label security)
    if [ -n "$type" ]; then
      edits+=(--add-label "$(workflow_label "" "type:$type")")
      while IFS= read -r b; do
        [ -z "$b" ] || edits+=(--remove-label "$b")
      done <<<"$(tail -n +2 <<<"$found")"
    fi
    [ ${#edits[@]} -eq 0 ] || gh_retry issue edit "$number" --repo "$slug" "${edits[@]}" >/dev/null
    # Not retried: a body read from stdin is gone after the first attempt.
    gh issue edit "$number" --repo "$slug" --body-file "$body" >/dev/null
  else
    url=$(gh issue create --repo "$slug" --title "$title" --body-file "$body" \
      ${milestone:+--milestone "$milestone"} ${type:+--label "$(workflow_label "" "type:$type")"} ${severity:+--label security})
    number=${url##*/}
    echo "$tag#$number $title (created)"
    status=${status:-Backlog}
  fi
  [ -z "$sid${SENIOR_MODE_RUN:-}$timebox" ] || rm -f "$body"
  [ -z "$status" ] || fields=(Status "$status" "${fields[@]}")
  item_set "$tag${tag:+#}$number" "${fields[@]}"
  # A blocker or a parent is a number of this repository or a ref of any repository of the Project (#450).
  for b in ${blockers[@]+"${blockers[@]}"}; do
    parts=$(ref_split "$b")
    link "$slug" "$number" dependencies/blocked_by issue_id "${parts#*$'\t'}" "${parts%%$'\t'*}"
    echo "$tag#$number blocked by $(ref_label "${parts%%$'\t'*}" "${parts#*$'\t'}")"
  done
  if [ -n "$parent" ]; then
    parts=$(ref_split "$parent")
    # The parent holds the sub-issue: its repository is the one of the POST, the child's the one of the id.
    if err=$(link "${parts%%$'\t'*}" "${parts#*$'\t'}" sub_issues sub_issue_id "$number" "$slug" 2>&1); then
      echo "$tag#$number under $(ref_label "${parts%%$'\t'*}" "${parts#*$'\t'}")"
    elif [ "${parts%%$'\t'*}" = "$slug" ]; then
      part_of_body "$slug" "$number" "${parts#*$'\t'}" "$err"
    else
      printf '%s\n' "$err" >&2
      return 1
    fi
  fi
}

# The repositories linked to the Project of the config (`owner/name`, one a line), plus this one: the repositories a ticket may
# be filed in (#450). Fails when GitHub does not answer.
# shellcheck disable=SC2016 # a GraphQL query, not shell
PROJECT_REPOS_QUERY='query($project: ID!) { node(id: $project) { ... on ProjectV2 { repositories(first: 100) { nodes { nameWithOwner } } } } }'
project_repos() {
  local project answer
  project=$(jq -r '.project.id // empty' "$(config_file)")
  [ -n "$project" ] || die "no Project in .claude/senior-mode.json; run /senior-mode:setup"
  repo_slug
  answer=$(jq -nc --arg q "$PROJECT_REPOS_QUERY" --arg p "$project" '{query: $q, variables: {project: $p}}' | gh_retry api graphql --input -) ||
    die "cannot read the repositories of the Project from GitHub"
  jq -r '.data.node.repositories.nodes[]?.nameWithOwner' <<<"$answer"
}

# A parent that refuses one more sub-issue (GitHub allows 100 per parent, #614): the ticket says `Part of #<parent>` in
# its body instead, once, and the hierarchy of `status` reads that line. Any other refusal fails as before.
part_of_body() { # slug issue parent error
  local cur tmp
  grep -qiE '422|sub.?issues?|limit|maximum|more than 100' <<<"$4" || {
    printf '%s\n' "$4" >&2
    return 1
  }
  cur=$(gh_retry issue view "$2" --repo "$1" --json body --jq '.body // ""') || return 1
  if ! grep -qxE "Part of #$3[[:space:]]*" <<<"$cur"; then
    tmp=$(mktemp)
    printf '%s\n\nPart of #%s\n' "$cur" "$3" >"$tmp"
    gh issue edit "$2" --repo "$1" --body-file "$tmp" >/dev/null || {
      rm -f "$tmp"
      return 1
    }
    rm -f "$tmp"
  fi
  echo "senior-mode: the sub-issue link of #$2 under #$3 was refused ($(head -1 <<<"$4")); its body says Part of #$3 instead" >&2
  echo "#$2 under #$3 (Part of #$3 in its body)"
}

# The open alerts GitHub itself raises (#172), as one JSON object per line: severity, kind, path and
# rule for `issue create`, a title and a body. Only high and critical Dependabot alerts count (GitHub
# says "medium" where we say moderate); a secret-scanning alert is critical. The body names the alert
# and where to read it, never the vulnerability's details, and the secret's value is never read.
# shellcheck disable=SC2016 # jq programs, not shell
DEPENDABOT_ALERTS_JQ='.[] | select(.state == "open" and (.security_advisory.severity | IN("high", "critical")))
  | .security_advisory.severity as $sev | .security_advisory.ghsa_id as $id | .dependency.package.name as $pkg
  | (.dependency.manifest_path // "unknown") as $manifest | .html_url as $url
  | {severity: $sev, kind: "dependabot", path: $manifest, rule: "\($id) \($pkg)",
     title: "Update \($pkg): \($sev) Dependabot alert (\($id))",
     body: "## Context\n\nDependabot reports an open \($sev) alert on `\($pkg)` (\(.dependency.package.ecosystem)) in `\($manifest)`: \($id).\nAlert: \($url)\n\n## Acceptance criteria\n\n- Given the alert is open, when `\($pkg)` is updated to a patched version or removed, then the alert closes.\n"}
  | @json'
# shellcheck disable=SC2016 # jq programs, not shell
SECRET_ALERTS_JQ='.[] | select(.state == "open") | .number as $n | .secret_type as $type
  | (.secret_type_display_name // $type) as $name | .html_url as $url
  | {severity: "critical", kind: "secret-scanning", path: "alerts/\($n)", rule: $type,
     title: "Revoke exposed secret: \($name) (alert #\($n))",
     body: "## Context\n\nGitHub secret scanning reports an exposed \($name) in this repository. The value is not repeated here.\nAlert: \($url)\n\n## Acceptance criteria\n\n- Given the secret is exposed, when it is revoked at its provider and removed from the repository, then the alert is resolved.\n"}
  | @json'

# Files one issue for each open high or critical Dependabot alert and each open secret-scanning alert
# (treated as critical), through `issue create` with a fingerprint, so a second pass files nothing
# new (#144, #172). Below high nothing is filed. An alert source GitHub refuses (scanning not enabled,
# no permission, 404) or an issue that cannot be filed is said on stderr and never stops the caller.
security_alerts() {
  local slug source prog alerts line sev kind path rule title body
  slug=$(repo_slug)
  for source in dependabot secret-scanning; do
    case $source in dependabot) prog=$DEPENDABOT_ALERTS_JQ ;; *) prog=$SECRET_ALERTS_JQ ;; esac
    if ! alerts=$(gh_retry api "repos/$slug/$source/alerts?state=open&per_page=100" --paginate --jq "$prog" 2>&1); then
      echo "security alerts: $source alerts not read ($(head -n 1 <<<"${alerts#gh: }"))" >&2
      continue
    fi
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      IFS=$'\t' read -r sev kind path rule title < <(jq -r '[.severity, .kind, .path, .rule, .title] | @tsv' <<<"$line")
      body=$(mktemp)
      jq -r .body <<<"$line" >"$body"
      "$SELF" issue create --title "$title" --body-file "$body" --size S --severity "$sev" \
        --kind "$kind" --path "$path" --rule "$rule" --no-advisory </dev/null ||
        echo "security alerts: $kind alert $rule not filed" >&2
      rm -f "$body"
    done <<<"$alerts"
  done
}

# The open tickets of the Project with what the Definition of Ready reads (#154), as a JSON array: number,
# status, priority, size, severity, labels, body, `agent` (the body ends with the `filed-by: agent` line that
# `issue create` adds in an unattended session) and `paths`: the globs of the text field Paths, split on
# commas and spaces, brackets and quotes ignored. Paths is read here, not from the board query of `pick`: a
# Project without the field (not set up yet) gives no Paths, which the Definition of Ready counts as missing.
# shellcheck disable=SC2016 # GraphQL and jq programs, not shell
READY_QUERY='query($project: ID!, $after: String) { node(id: $project) { ... on ProjectV2 { items(first: 100, after: $after) {
  pageInfo { hasNextPage endCursor }
  nodes { fieldValues(first: 20) { nodes {
      ... on ProjectV2ItemFieldSingleSelectValue { name field { ... on ProjectV2FieldCommon { name } } }
      ... on ProjectV2ItemFieldTextValue { text field { ... on ProjectV2FieldCommon { name } } } } }
    content { ... on Issue { number repository { nameWithOwner } state body labels(first: 20) { nodes { name } } milestone { title }
      blockedBy(first: 20) { nodes { number state repository { nameWithOwner } } }
      subIssues(first: 50) { nodes { number state repository { nameWithOwner } labels(first: 10) { nodes { name } }
        blockedBy(first: 20) { nodes { number repository { nameWithOwner } } } } }
      parent { number labels(first: 20) { nodes { name } } milestone { title description } } } } } } } } }'
# An issue number is unique per repository, not per Project (#450, spec 329 §2.1): an item of the Project is a ticket of this
# repository when its issue is in it (an item with no repository, as old fixtures have, is). Needs $slug. `blocker` names a blocking issue: its
# number in this repository, its ref in another.
# shellcheck disable=SC2016 # a jq program, not shell
REPO_DEF='def mine: ((.content.repository.nameWithOwner // $slug) | ascii_downcase) == ($slug | ascii_downcase);
  def blocker: if ((.repository.nameWithOwner // $slug) | ascii_downcase) == ($slug | ascii_downcase) then .number else "\(.repository.nameWithOwner)#\(.number)" end;'
# The hierarchy (spec 325 §7, #358): the reason a ticket is an orphan, null when it is not. A ticket needs a parent epic
# under a milestone whose description has a `Goal:` line, unless it carries a label of $h.exempt (hierarchy.exempt, default security and hotfix)
# or sits under the maintenance epic (label `maintenance`); an epic (label `epic`) needs no parent. Its input has `labels`
# and `parent`, the epic as {number, labels, milestone: {title, description}} or null (`epic_of` reads it from GraphQL). $bp is
# the epic named by a `Part of #n` line of the body (`part_of`, #614, a parent that was full): it stands for the parent link.
# shellcheck disable=SC2016 # a jq program, not shell
PART_OF_DEF='def part_of: ((. // "") | capture("(^|\n)Part of #(?<n>[0-9]+)[ \t]*(\r?\n|$)")? | .n | tonumber) // null;'
# shellcheck disable=SC2016 # a jq program, not shell
ORPHAN_DEF=$PART_OF_DEF'def epic_of: if . then {number, labels: [.labels.nodes[].name], milestone} else null end;
  def orphan($h; $bp): ($h.exempt // ["security", "hotfix"]) as $ex | if any(.labels[]; . as $l | $ex | index($l) != null) or (.labels | index("epic")) != null then null
    elif .parent == null then (if $bp != null then null else "no parent epic" end)
    elif (.parent.labels | index("maintenance")) != null then null
    elif .parent.milestone == null then "its epic #\(.parent.number) has no milestone, so no Goal"
    elif (.parent.milestone.description // "" | test("(^|\n)[ \t]*Goal:[ \t]*\\S")) then null
    else "the milestone \"\(.parent.milestone.title)\" of its epic #\(.parent.number) has no Goal: line" end;
  def orphan($h): orphan($h; null);'

# The Status of an item, GitHub's default Todo read as Backlog (#556): on some organisations an option named Backlog
# makes GitHub put every issue back to it after each move, so the board keeps Todo. Needs a def single($f).
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_DEF='def status: single("Status") | if . != null and ascii_downcase == "todo" then "Backlog" else . end;'
# shellcheck disable=SC2016 # a jq program, not shell
READY_ITEMS=$REPO_DEF$ORPHAN_DEF'def single($f): [.fieldValues.nodes[]? | select(.field.name == $f and .name != null) | .name][0];
  def text($f): [.fieldValues.nodes[]? | select(.field.name == $f and .text != null) | .text][0];
  '$STATUS_DEF'
  [.[].data.node.items.nodes[]? | select(.content.number != null and mine) | .content as $c
    | {number: $c.number, open: ($c.state == "OPEN"), body: ($c.body // ""), labels: [$c.labels.nodes[].name], assoc: $c.authorAssociation, parent: ($c.parent | epic_of), bodyParent: ($c.body | part_of),
       milestone: ($c.milestone.title // null), blockers: [$c.blockedBy.nodes[]? | select(.state == "OPEN") | blocker],
       status: status, priority: single("Priority"), size: single("Size"), severity: single("Severity"),
       agent: (($c.body // "") | test("(^|\n)filed-by: agent[ \t]*(\n|$)")),
       framed: (($c.body // "") | test("(^|\n)framed-by: serve[ \t]*(\n|$)")),
       subs: [$c.subIssues.nodes[]? | (.repository.nameWithOwner // $slug) as $r | {repo: $r, number, ref: "\($r)#\(.number)", labels: [.labels.nodes[]?.name],
         blockedBy: [.blockedBy.nodes[]? | "\(.repository.nameWithOwner // $slug)#\(.number)"]}],
       paths: ((text("Paths") // "") | gsub("[\\[\\]\"\u0027]"; "") | [split("[,\\s]+"; null)[] | select(length > 0)])}]'
ready_items() {
  local file project slug page pages="[]" after="" more=true count=0 err
  file=$(config_file)
  project=$(jq -r '.project.id // empty' "$file")
  [ -n "$project" ] || die "no Project in .claude/senior-mode.json; run /senior-mode:setup"
  slug=$(repo_slug)
  while [ "$more" = true ]; do
    page=$(jq -nc --arg q "$READY_QUERY" --arg p "$project" --arg a "$after" \
      '{query: $q, variables: ({project: $p} + (if $a == "" then {} else {after: $a} end))}' | gh_retry api graphql --input -) ||
      die "cannot read the Project from GitHub"
    err=$(jq -r '.errors[0].message // empty' <<<"$page" 2>/dev/null) || die "GitHub answered something that is not JSON"
    [ -z "$err" ] || die "GitHub refused the Project query: $err"
    pages=$(json_append "$pages" "$page")
    more=$(jq -r '.data.node.items.pageInfo.hasNextPage // false' <<<"$page")
    after=$(jq -r '.data.node.items.pageInfo.endCursor // empty' <<<"$page")
    count=$((count + 1))
    [ "$count" -lt 20 ] || break
  done
  jq -c --arg slug "$slug" "$READY_ITEMS" <<<"$pages" || die "could not read the Project"
}

# The shape of a cross-repo epic (spec 329 §5.1, #457). An epic (label `epic`) whose sub-issues are in two repositories or more
# (`epic_cross`) has a `## Contract` section with the keys Name, Version, Compatible and Remove when, and sub-issues of three roles,
# the labels contract:produce, contract:consume and contract:remove, linked produce, then every consume, then remove. `epic_problems`
# says, one string each, what is wrong with it: a missing section or key, no produce or no remove ticket, a consume not blocked by
# a produce, a remove not blocked by a consume, a produce blocked by either, a sub-issue in a repository outside the served set
# ($set, product_served's {served, unserved}, null when it was not read; this repository $slug is served). Its input is an item of
# ready_items. An epic whose tickets are in one repository is an ordinary epic: none of this applies to it.
# shellcheck disable=SC2016 # a jq program, not shell
EPIC_SHAPE_DEF='def epic_cross: ([.subs[].repo | ascii_downcase] | unique | length) >= 2;
  def role($r): [.subs[] | select(.labels | index("contract:\($r)"))];
  def blocked_by($x): (.blockedBy | map(ascii_downcase)) | index($x.ref | ascii_downcase) != null;
  def contract_gaps: (.body | split("\n")) as $ls
    | ([$ls | to_entries[] | select(.value | test("^##[ \\t]+Contract[ \\t]*\\r?$"; "i")) | .key][0]) as $i
    | if $i == null then ["no ## Contract section"] else
        ($ls[$i + 1:]) as $rest
        | ([$rest | to_entries[] | select(.value | test("^#{1,6}[ \\t]")) | .key][0] // ($rest | length)) as $end
        | [("Name", "Version", "Compatible", "Remove when") as $k
          | select($rest[:$end] | any(test("^\\s*\($k)\\s*:\\s*\\S"; "i")) | not) | "## Contract lacks the key \($k):"]
      end;
  def epic_problems($slug; $set): role("produce") as $p | role("consume") as $c | role("remove") as $r
    | contract_gaps
    + (if ($p | length) == 0 then ["no contract:produce ticket"] else [] end)
    + (if ($r | length) == 0 then ["no contract:remove ticket"] else [] end)
    + [$c[] as $x | $p[] as $y | select($x | blocked_by($y) | not) | "consume \($x.ref) is not blocked by produce \($y.ref)"]
    + [$r[] as $x | $c[] as $y | select($x | blocked_by($y) | not) | "remove \($x.ref) is not blocked by consume \($y.ref)"]
    + [$p[] as $y | ($c[] | {ref, k: "consume"}), ($r[] | {ref, k: "remove"}) | . as $x | select($y | blocked_by($x))
       | "produce \($y.ref) is blocked by \($x.k) \($x.ref)"]
    + (if $set == null then [] else
        [.subs | group_by(.repo | ascii_downcase)[] | .[0] as $s | ($s.repo | ascii_downcase) as $k
          | select($k != ($slug | ascii_downcase) and ($set.served | map(ascii_downcase) | index($k) | not))
          | "sub-issue \($s.ref) is in \($s.repo), which is not served (\([$set.unserved[] | select(.repository | ascii_downcase == $k) | .reason][0] // "not on the Project, or left out by serve.include or serve.exclude"))"]
      end);'
# The shape of each open cross-repo epic of $1 (ready_items), as a JSON array of {number, problems, waiting}: `waiting` is true
# when a sub-issue is outside the served set, which only a human can settle. The served set is read once, and only when an epic
# spans repositories; when GitHub does not answer, the repositories are not checked.
epic_shapes() {
  local cross set=null
  cross=$(jq -c "$EPIC_SHAPE_DEF"'[.[] | select(.open and (.labels | index("epic")) and epic_cross)]' <<<"$1") || return 1
  [ "$cross" != "[]" ] || {
    echo '[]'
    return 0
  }
  set=$(product_served) || {
    echo "senior-mode: the served set was not read; the repositories of the cross-repo epics are not checked" >&2
    set=null
  }
  jq -c --arg slug "$(repo_slug)" --argjson set "$set" "$EPIC_SHAPE_DEF"'[.[] | {number, problems: epic_problems($slug; $set)}
    | . + {waiting: (.problems | any(contains(", which is not served (")))}]' <<<"$cross"
}

# The open issues of the repository that are not on the Project of the config (#687): "Auto-add to project" cannot be
# enabled through the API, so an issue filed with plain `gh issue create`, by another tool or by hand never reaches
# the board. One number per line; an issue labelled wontfix is not one. One paginated query, no call per issue.
# shellcheck disable=SC2016 # a GraphQL query, not shell
UNBOARDED_QUERY='query($owner: String!, $name: String!, $after: String) {
  repository(owner: $owner, name: $name) { issues(states: OPEN, first: 100, after: $after) {
    pageInfo { hasNextPage endCursor }
    nodes { number labels(first: 20) { nodes { name } } projectItems(first: 20) { nodes { project { id } } } } } }
}'
unboarded_issues() {
  local project slug page after="" more=true count=0 err
  project=$(jq -r '.project.id // empty' "$(config_file)")
  [ -n "$project" ] || return 1
  slug=$(repo_slug)
  while [ "$more" = true ]; do
    page=$(jq -nc --arg q "$UNBOARDED_QUERY" --arg o "${slug%%/*}" --arg n "${slug#*/}" --arg a "$after" \
      '{query: $q, variables: ({owner: $o, name: $n} + (if $a == "" then {} else {after: $a} end))}' | board_graphql) || return 1
    err=$(jq -r '.errors[0].message // empty' <<<"$page" 2>/dev/null) || return 1
    [ -z "$err" ] || return 1
    jq -e '.data.repository.issues.nodes | type == "array"' <<<"$page" >/dev/null 2>&1 || return 1
    jq -r --arg p "$project" '.data.repository.issues.nodes[]
      | select((.labels.nodes | map(.name) | index("wontfix") | not) and ([.projectItems.nodes[].project.id] | index($p) | not)) | .number' <<<"$page"
    more=$(jq -r '.data.repository.issues.pageInfo.hasNextPage // false' <<<"$page")
    after=$(jq -r '.data.repository.issues.pageInfo.endCursor // empty' <<<"$page")
    count=$((count + 1))
    [ "$count" -lt 20 ] || break
  done
}

# Adds the open issues missing from the Project to Backlog (#687), and says which on one line; says nothing when
# there are none. With $1 = true, only says which would be. Never Ready: a human-filed issue still goes through
# framing. A failure is a warning: the sweep must not stop `ready`.
board_sweep() {
  local nums n added=() dry=${1:-false}
  nums=$(unboarded_issues) || {
    echo "ready: cannot list the open issues missing from the Project; not added to the board" >&2
    return 0
  }
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    if [ "$dry" = true ]; then
      added+=("#$n")
    elif item_set "$n" Status Backlog >/dev/null; then
      added+=("#$n")
    else
      echo "#$n: could not add the issue to the Project" >&2
    fi
  done <<<"$nums"
  [ "${#added[@]}" -eq 0 ] || {
    [ "$dry" = true ] && echo "would be added to the board: ${added[*]}" || echo "added to the board: ${added[*]}"
  }
}

# The protected globs, JSON, as the default branch has them (a branch cannot lift its own zone), else as the
# working tree has them.
ready_zones() {
  local base zones
  if base=$(default_branch) && git cat-file -e "$base:.claude/senior-mode.json" 2>/dev/null; then
    zones=$(git show "$base:.claude/senior-mode.json" | jq -c '.protected // []') || zones=null
  else
    zones=$(jq -c '.protected // []' "$(config_file)")
  fi
  jq -e 'type == "array" and all(type == "string")' <<<"$zones" >/dev/null ||
    die "protected in .claude/senior-mode.json must be an array of globs"
  printf '%s\n' "$zones"
}

# Whether the Paths glob $2 may reach a protected zone of the JSON list $1. An approximation, on the side of
# caution: the glob, or a file name made of it (`*` as x, its fixed start plus a name), matches a protected
# glob as `protected` reads them, or a protected glob anchored in a directory shares its fixed start with it.
ready_in_zone() {
  local zones=$1 path=${2#/} lit zone fixed
  lit=${path%%[*?[]*}
  [ -z "$(printf '%s\n' "$path" "${path//[*?]/x}" "${lit}x" | protected_match "$zones")" ] || return 0
  [ -n "$lit" ] || return 1
  while IFS= read -r zone; do
    zone=${zone#/}
    [[ $zone == */* ]] || continue
    fixed=${zone%%[*?[]*}
    [[ $fixed == "$lit"* || $lit == "$fixed"* ]] && return 0
  done < <(jq -r '.[]' <<<"$zones")
  return 1
}

# The paths run sessions cannot write (hooks/self-protect.sh): workflows, `.claude/` (agent memory apart) and `.githooks/`.
READY_UNWRITABLE='[".github/workflows/**", ".claude/**", ".githooks/**"]'

# The Paths globs of the ticket $1 (an item of ready_items) that may reach a path a session cannot write (#822), one a line.
# Only Paths counts: a ticket that merely reads such a path names it in its body, not in the field.
ready_unwritable() {
  local p
  while IFS= read -r p; do
    [[ ${p#/} == .claude/agent-memory/* ]] || ! ready_in_zone "$READY_UNWRITABLE" "$p" || printf '%s\n' "$p"
  done < <(jq -r '.paths[]' <<<"$1")
}

# What stops the ticket $1 (an item of ready_items) from being Ready, as a JSON array of reasons, empty when
# nothing does. The Definition of Ready for any ticket: acceptance criteria (a list under an "Acceptance
# criteria", "Acceptance" or "Criteria" heading, #611), Size, Priority, Paths. A ticket an agent filed, with $2 the protected globs: also size S or M,
# no high or critical security severity, no Paths in a protected zone. $3 is the hierarchy settings as JSON
# ({enforce, exempt}): when enforced, an orphan (see ORPHAN_DEF) lacks its link to a goal.
# shellcheck disable=SC2016 # a jq program, not shell
ready_missing() {
  local it=$1 zones=$2 hier=${3:-'{"enforce": false}'} reasons hits="" p
  reasons=$(jq -c --argjson h "$hier" "$ORPHAN_DEF$HAS_CRITERIA_DEF"'[(if (.body | has_criteria) then empty else "acceptance criteria" end),
    (if .size == null then "Size" else empty end), (if .priority == null then "Priority" else empty end),
    (if (.paths | length) == 0 then "Paths" else empty end),
    (if .agent or .framed then
      (if .size != null and .size != "S" and .size != "M" then "size \(.size) (a ticket an agent filed is Ready only when S or M)" else empty end),
      (if .severity == "high" or .severity == "critical" then "\(.severity) security severity (a ticket an agent filed is never Ready by rule)" else empty end)
     else empty end),
    (if $h.enforce == true then orphan($h; .bodyParent) | if . then "hierarchy: \(.)" else empty end else empty end)]' <<<"$it")
  if jq -e '.agent or .framed' <<<"$it" >/dev/null; then
    while IFS= read -r p; do
      ! ready_in_zone "$zones" "$p" || hits+=${hits:+, }$p
    done < <(jq -r '.paths[]' <<<"$it")
    [ -z "$hits" ] || reasons=$(jq -c --arg h "$hits" '. + ["protected zone: \($h)"]' <<<"$reasons")
  fi
  # The tools it declares (`Needs: tool`, #632) must be on this machine, where its session will run.
  while IFS= read -r p; do
    command -v "$p" >/dev/null 2>&1 || reasons=$(jq -c --arg t "$p" '. + ["tool not installed: \($t) (declared by its Needs: line)"]' <<<"$reasons")
  done < <(ticket_needs "$(jq -r '.body // ""' <<<"$it")")
  printf '%s\n' "$reasons"
}

# The tickets a pull request body closes (Closes, Fixes or Resolves #n, any case), one number a line, sorted.
pr_closed_tickets() {
  grep -oiE '\b(close[sd]?|fix(e[sd])?|resolve[sd]?)[: ]+#[0-9]+' <<<"$1" | grep -oE '[0-9]+$' | sort -nu || true
}

# Whether a changed file counts towards the size budget of a pull request (#303): not a lockfile, a generated
# file or a fixture.
diff_countable() {
  case $1 in
    docs/incidents/* | *.lock | package-lock.json | */package-lock.json | npm-shrinkwrap.json | */npm-shrinkwrap.json | pnpm-lock.yaml | */pnpm-lock.yaml | \
      bun.lockb | */bun.lockb | go.sum | */go.sum | *.min.js | *.min.css | *.map | *.snap | *.pb.go | *_pb2.py | *.generated.* | *_generated.* | \
      dist/* | */dist/* | generated/* | */generated/* | __generated__/* | */__generated__/* | \
      fixtures/* | */fixtures/* | fixture/* | */fixture/* | __fixtures__/* | */__fixtures__/* | testdata/* | */testdata/* | \
      fixture-* | */fixture-* | *.fixture.*) return 1 ;;
  esac
}

# The kind of a changed file for the size budget (#637): `tests` (a test directory or a test file by name), `docs`
# (documentation: docs/, a README, Markdown; not the Markdown of a skill, an agent or a command, which is code that
# an agent runs) or `code`. Tests and docs weigh less than code (`limits.diffWeights`).
diff_kind() {
  case $1 in
    */skills/* | */agents/* | */commands/*) ;;
    docs/* | */docs/* | README* | */README* | CHANGELOG* | */CHANGELOG* | *.md | *.mdx) echo docs; return ;;
  esac
  case $1 in
    test/* | tests/* | */test/* | */tests/* | __tests__/* | */__tests__/* | spec/* | */spec/* | *.test.* | *.spec.* | *_test.* | test_*.* | */test_*.* | test-*.* | */test-*.* | *-test.*)
      echo tests ;;
    *) echo code ;;
  esac
}

# What stops the pull request $2 of $1 (owner/name) from being ready to merge on account of the tickets it
# closes, in one phrase, or nothing. $3 is its REST object and $4 its changed files as `<path>\t<changed lines>`
# lines. Starts with "not ready: " when the pull request itself is at fault (#297, #303):
# - it closes a spike ticket (label type:spike) and changes a file outside docs/ (#321);
# - it closes several tickets and some are named by no commit (`Refs #n` or `Closes #n`): one commit per ticket;
# - its changed lines, lockfiles, generated and fixture files (and the globs of limits.diffExclude) left out, test
#   and documentation lines weighing less than code (limits.diffWeights, #637), exceed the sum of the budgets
#   (limits.diffLines) of the Size of the tickets it closes.
# A pull request that closes no ticket, or one, with a commit of its own, is only held to the second rule.
# Other phrases say what could not be read.
# The size budget and the Self-review table only warn (ADR 0034): the reason goes to stderr as a `warning: ` line and
# the pull request is not held; callers that only gate drop stderr.
# The acceptance criteria of the tickets $3... that the "Self-review" table of the pull request body $2 lacks
# or leaves without evidence (#356), as "#<n>.<k>" words. A criterion is a top-level bullet under the
# "Acceptance criteria" heading of the issue (or `Acceptance`, `Criteria`, #611); its row starts with `#<n>.<k>` (or `<k>` when the pull request
# closes one ticket) and its last cell is the evidence. Exit 1 when an issue cannot be read.
self_review_gaps() {
  local slug=$1 body=$2 n issue gaps=""
  shift 2
  for n in "$@"; do
    issue=$(gh_retry issue view "$n" --repo "$slug" --json body 2>/dev/null) || return 1
    gaps+=$(jq -r --arg n "$n" --arg pr "$body" --argjson one "$([ $# -eq 1 ] && echo true || echo false)" '
      [(.body // "") | split("\n") | foreach .[] as $l ({in: false};
          if ($l | test("^#{1,6}\\s")) then .in = ($l | test("^#{1,6}\\s+(acceptance criteria|(acceptance|criteria)\\s*:?\\s*$)"; "i")) else . end;
          select(.in and ($l | test("^[-*]\\s"))) | 1)] | length as $count
      | [$pr | split("\n") | foreach .[] as $l ({in: false};
          if ($l | test("^#{1,6}\\s")) then .in = ($l | test("^#{1,6}\\s+self-review"; "i")) else . end;
          select(.in and ($l | test("^\\s*\\|"))) | $l)] as $rows
      | [$rows[] | [split("|")[1:-1][] | gsub("^\\s+|\\s+$"; "")]] as $cells
      | [range(1; $count + 1) as $k | select([$cells[] | select(length >= 2
            and (.[0] | test("^(#?\($n)\\.\($k)" + (if $one then "|\($k)" else "" end) + ")(\\b|[^0-9]|$)"))
            and (.[-1] | test("^(-+|todo|n/a|tbd)?$"; "i") | not))] | length == 0) | "#\($n).\($k)"] | join(" ")' <<<"$issue" 2>/dev/null) || return 1
    gaps+=" "
  done
  printf '%s\n' "$gaps" | tr -s ' ' | sed 's/^ //; s/ $//'
}

delivery_blocker() {
  local slug=$1 pr=$2 pull=$3 files=$4 tickets=() n missing="" msgs size cfg budget total=0 lines=0 code=0 tests=0 docs=0 excluded=() weights skip glob detail path changed sizes="" gaps outside spike hot hotfix=false
  mapfile -t tickets < <(pr_closed_tickets "$(jq -r '.body // ""' <<<"$pull")")
  [ "${#tickets[@]}" -gt 0 ] || return 0
  # A spike (#321) ends in a note, an ADR or framed tickets, never in code: only docs/ may change.
  outside=$(printf '%s\n' "$files" | cut -f1 | grep -v '^$' | grep -v '^docs/' | paste -sd, - | sed 's/,/, /g') || outside=""
  if [ -n "$outside" ]; then
    for n in "${tickets[@]}"; do
      spike=$(gh_retry issue view "$n" --repo "$slug" --json labels) || {
        echo "the type of #$n could not be read"
        return 0
      }
      ! jq -e '[.labels[]?.name] | index("type:spike") != null' <<<"$spike" >/dev/null || {
        echo "not ready: #$n is a spike and its pull request changes code outside docs/ ($outside)"
        return 0
      }
    done
  fi
  if [ "${#tickets[@]}" -gt 1 ]; then
    msgs=$(gh_retry api "repos/$slug/pulls/$pr/commits" --paginate --jq '.[].commit.message') || {
      echo "its commits could not be read"
      return 0
    }
    for n in "${tickets[@]}"; do
      grep -qiE "\b(refs?|closes?|fix(es)?|resolves?)[: ]+#$n([^0-9]|\$)" <<<"$msgs" || missing+=${missing:+, }#$n
    done
    [ -z "$missing" ] || {
      echo "not ready: it closes ${#tickets[@]} tickets and no commit references $missing (one commit per ticket, ending with Refs #n or Closes #n)"
      return 0
    }
  fi
  cfg=$(config_get limits.diffLines 2>/dev/null) || cfg=null
  jq -e 'type == "object" and all(.[]; type == "number" and . > 0 and . == floor)' <<<"$cfg" >/dev/null 2>&1 ||
    {
      echo "limits.diffLines must be positive whole numbers by size (S, M, L)"
      return 0
    }
  for n in "${tickets[@]}"; do
    hot=$(ticket_hotfix "$slug" "$n") || {
      echo "the labels of #$n could not be read"
      return 0
    }
    # A hotfix (#322) is held to the S budget, whatever its Size.
    if [ "$hot" = yes ]; then
      hotfix=true
      size=S
    else
      size=$( (item_get "$n" Size) 2>/dev/null) || size=""
    fi
    [ -n "$size" ] || {
      echo "the Size of #$n is unknown"
      return 0
    }
    budget=$(jq -r --arg s "$size" '.[$s] // empty' <<<"$cfg")
    [ -n "$budget" ] || {
      echo "limits.diffLines has no budget for the size $size of #$n"
      return 0
    }
    total=$((total + budget))
    sizes+=${sizes:+, }"#$n $size"
    [ "$hot" != yes ] || sizes+=" hotfix"
  done
  # The whole pull request of a hotfix is capped at one S, not at the sum of its tickets.
  [ "$hotfix" != true ] || total=$(jq -r '.S' <<<"$cfg")
  mapfile -t excluded < <(config_get limits.diffExclude 2>/dev/null | jq -r '.[]?' 2>/dev/null)
  weights=$(config_get limits.diffWeights 2>/dev/null) || weights='{"tests": 0.5, "docs": 0.25}'
  while IFS=$'\t' read -r path changed; do
    [[ ${changed:-} =~ ^[0-9]+$ ]] || continue
    diff_countable "$path" || continue
    skip=false
    for glob in ${excluded[@]+"${excluded[@]}"}; do
      # shellcheck disable=SC2053 # the glob is the point
      [[ $path == $glob ]] && skip=true
    done
    [ "$skip" = false ] || continue
    case $(diff_kind "$path") in
      tests) tests=$((tests + changed)) ;;
      docs) docs=$((docs + changed)) ;;
      *) code=$((code + changed)) ;;
    esac
  done <<<"$files"
  lines=$(jq -r --argjson c "$code" --argjson t "$tests" --argjson d "$docs" \
    '($c + $t * (.tests // 0.5) + $d * (.docs // 0.25)) | ceil' <<<"$weights")
  if [ "$lines" -gt "$total" ]; then
    detail=""
    [ $((tests + docs)) -eq 0 ] ||
      detail=" ($code of code, $tests of tests counted at $(jq -r '.tests // 0.5' <<<"$weights"), $docs of docs counted at $(jq -r '.docs // 0.25' <<<"$weights"))"
    echo "warning: $lines changed lines$detail, $((lines - total)) over the size budget of $total (limits.diffLines: $sizes)" >&2
  fi
  gaps=$(skeleton_blocker "$slug" "$pr" "$pull" "$files")
  [ -z "$gaps" ] || {
    echo "$gaps"
    return 0
  }
  gaps=$(characterize_blocker "$slug" "$pr" "$pull" "$files")
  [ -z "$gaps" ] || {
    echo "$gaps"
    return 0
  }
  gaps=$(self_review_gaps "$slug" "$(jq -r '.body // ""' <<<"$pull")" "${tickets[@]}") || {
    echo "the acceptance criteria of its tickets could not be read"
    return 0
  }
  [ -z "$gaps" ] ||
    echo "warning: the Self-review table has no row with evidence for ${gaps// /, } (one row per acceptance criterion: | #<ticket>.<k> criterion | evidence |)" >&2
  eval_blocker "$slug" "$pr" "$pull" "$files"
}

# senior-mode ready --pr <n> on an open pull request that is no framing one: whether it is ready to merge on
# account of its tickets (see delivery_blocker). Says so, and fails when it is not; its warnings are printed and do not fail it.
ready_delivery() {
  local slug=$1 pr=$2 pull files reason warned
  pull=$(gh_retry api "repos/$slug/pulls/$pr") || die "cannot read pull request #$pr"
  files=$(gh_retry api "repos/$slug/pulls/$pr/files" --paginate --jq '.[] | "\(.filename)\t\(.changes // 0)"') ||
    die "cannot read the files of pull request #$pr"
  warned=$(mktemp)
  reason=$(delivery_blocker "$slug" "$pr" "$pull" "$files" 2>"$warned")
  grep '^warning: ' "$warned" || true
  rm -f "$warned"
  case $reason in
    "") echo "pull request #$pr is ready" ;;
    "not ready: "*)
      echo "pull request #$pr is $reason"
      return 1
      ;;
    *)
      echo "pull request #$pr cannot be checked: $reason"
      return 1
      ;;
  esac
}

# Whether the changed file $1 is a lockfile: it never counts as outside the Paths of a ticket (#732).
paths_lockfile() {
  case ${1##*/} in
    *.lock | package-lock.json | npm-shrinkwrap.json | pnpm-lock.yaml | bun.lockb | go.sum) return 0 ;;
  esac
  return 1
}

# senior-mode ready --touched <pr>: the Paths of the ticket the pull request $2 of $1 (owner/name) closes against
# `git diff --name-only --no-renames <base>...<head>` (#732, spec 327 section 3). `outside` are the files that match no
# declared glob (lockfiles apart), `unused` the declared globs that match no file. An outside file widens the field to
# the declared globs plus the outside files, and the ticket gets one comment that starts with the marker
# `<!-- paths-gap: outside=N unused=M -->`, which `retro` reads. No outside file, no write: a rerun, the field being
# widened, finds none. A pull request that closes no ticket or several is not compared (one Paths field per ticket).
# $3 = true only says what would happen.
ready_touched() {
  local slug=$1 pr=$2 dry=${3:-false} info tickets=() n base head files declared glob f outside=() unused=() widened note list unused_list=""
  info=$(gh_retry pr view "$pr" --repo "$slug" --json baseRefName,headRefName,headRefOid,body) || die "cannot read pull request #$pr"
  mapfile -t tickets < <(pr_closed_tickets "$(jq -r '.body // ""' <<<"$info")")
  if [ "${#tickets[@]}" -ne 1 ]; then
    echo "pull request #$pr closes ${#tickets[@]} tickets: Paths not compared (it takes exactly one)"
    return 0
  fi
  n=${tickets[0]}
  base=$(jq -r '.baseRefName' <<<"$info")
  for f in "origin/$base" "$base"; do
    git rev-parse -q --verify "$f^{commit}" >/dev/null && base=$f && break
  done
  git rev-parse -q --verify "$base^{commit}" >/dev/null || die "cannot read the base of pull request #$pr ($base)"
  for f in "$(jq -r '.headRefOid' <<<"$info")" "origin/$(jq -r '.headRefName' <<<"$info")" "$(jq -r '.headRefName' <<<"$info")"; do
    git rev-parse -q --verify "$f^{commit}" >/dev/null && head=$f && break
  done
  [ -n "${head:-}" ] || die "cannot read the head of pull request #$pr: fetch its branch first"
  files=$(git -c core.quotePath=false diff --name-only --no-renames "$base...$head") || die "cannot compare $base with $head"
  declared=$(item_get "$n" Paths) || exit 1
  declared=$(tr -s ', \t' '\n' <<<"${declared//[\[\]\"\']/}" | grep -v '^$' || true)
  while IFS= read -r f; do
    [ -n "$f" ] && ! paths_lockfile "$f" || continue
    [ -n "$declared" ] && [ -n "$(protected_match "$(jq -Rsc 'split("\n") | map(select(. != ""))' <<<"$declared")" <<<"$f")" ] || outside+=("$f")
  done <<<"$files"
  while IFS= read -r glob; do
    [ -n "$glob" ] || continue
    [ -n "$(protected_match "$(jq -nc --arg g "$glob" '[$g]')" <<<"$files")" ] || unused+=("$glob")
  done <<<"$declared"
  if [ "${#outside[@]}" -eq 0 ]; then
    echo "pull request #$pr: no gap between its files and the Paths of #$n"
    return 0
  fi
  widened=$( { printf '%s\n' "$declared"; printf '%s\n' "${outside[@]}"; } | grep -v '^$' | paste -sd, -)
  list=$(printf '%s\n' "${outside[@]}" | paste -sd, - | sed 's/,/, /g')
  [ "${#unused[@]}" -eq 0 ] || unused_list=$(printf '%s\n' "${unused[@]}" | paste -sd, - | sed 's/,/, /g')
  echo "pull request #$pr: outside=${#outside[@]} unused=${#unused[@]} for #$n: $list"
  if [ "$dry" = true ]; then
    echo "#$n Paths would be $widened"
    return 0
  fi
  item_set "$n" Paths "$widened" || die "cannot write the Paths of #$n"
  if [ -z "$declared" ]; then
    note="This ticket had no Paths; the field is filled from the files of pull request #$pr."
  else
    note="Pull request #$pr touches files outside the Paths of this ticket; the field now adds them."
  fi
  gh_bound api "repos/$slug/issues/$n/comments" -f body="<!-- paths-gap: outside=${#outside[@]} unused=${#unused[@]} -->
senior-mode: $note
Outside: $list
Unused: ${unused_list:-none}
Paths: $widened" >/dev/null || echo "#$n: could not comment on the ticket" >&2
}

# The opt-in of a person (#612): the milestones and tickets whose Backlog tickets `ready --optin` makes Ready by rule.
# It lives in the clone's serve dir, `ready-optin` (JSON {milestones, tickets}), so it needs no board change and is per machine.
ready_optin_file() {
  printf '%s/ready-optin' "${SERVE_DIR:-$(git rev-parse --path-format=absolute --git-common-dir)/senior-mode/serve}"
}

# The opt-in as {milestones, tickets}, empty when there is no file or it was set aside.
ready_optin_read() {
  { state_json "$(ready_optin_file)" 2>/dev/null || echo '{}'; } |
    jq -c '{milestones: ((.milestones // []) | map(select(type == "string"))), tickets: ((.tickets // []) | map(select(type == "number")))}'
}

# ready_optin_merge <opt-in> <milestones json> <tickets json>
ready_optin_merge() {
  jq -c --argjson m "$2" --argjson t "$3" '{milestones: ((.milestones + $m) | unique), tickets: ((.tickets + $t) | unique)}' <<<"$1"
}

ready_optin_add() {
  local file
  file=$(ready_optin_file)
  mkdir -p "$(dirname "$file")"
  ready_optin_merge "$(ready_optin_read)" "$1" "$2" | state_write "$file"
}

# senior-mode ready [--pr <n> | --touched <n> | --milestone <m>... | --optin | <n>...] [--dry-run]: tickets become Ready by rule, with no human step (#154).
# --touched <n> (#732) compares the files of pull request n with the Paths of its ticket (ready_touched) and nothing else.
# --milestone and the ticket numbers add to the opt-in (#612) and consider those tickets at once; --optin (what serve calls) considers
# the opted-in tickets, human-filed or not, and leaves one with an open blocker in Backlog, unlabelled, for a later run.
# Candidates are the Backlog tickets without `needs-human` or `needs-info`: with --pr, those the merged
# framing pull request n (branch docs/...) names; without it, those an agent filed. A ticket with nothing
# missing (see ready_missing) is set Ready; any other gets `needs-human` and a comment that says what is
# missing, and is left alone until a person removes the label. A ticket whose Paths reach a path a session cannot write
# (ready_unwritable, #822) is not Ready for an agent: it gets `interactive` and a comment naming the path, and `pick` never takes it. --dry-run only says what would happen.
# It always ends with a summary line (#610): the tickets considered and what became of them, and the open tickets
# it skipped, by reason; with no candidate, "no candidate: <reason>" with the counts.
ready() {
  local pr="" touched="" dry=false slug info items zones hier nums="null" it n why considered=0 made=0 held=0 skipped line
  local optin=false add_m="[]" add_t="[]" cur="" named uig bad inter=0 shapes shape
  while [ $# -gt 0 ]; do
    case $1 in
      --pr)
        [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || usage
        pr=$2
        shift
        ;;
      --milestone)
        [ -n "${2:-}" ] || usage
        add_m=$(jq -c --arg m "$2" '. + [$m]' <<<"$add_m")
        optin=true
        shift
        ;;
      --touched)
        [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || usage
        touched=$2
        shift
        ;;
      --optin) optin=true ;;
      --dry-run) dry=true ;;
      [1-9]* | [A-Za-z0-9]*/*#*)
        n=$(ref_here "$1") || exit 1
        add_t=$(jq -c --argjson n "$n" '. + [$n]' <<<"$add_t")
        optin=true
        ;;
      *) usage ;;
    esac
    shift
  done
  [ -z "$pr" ] || [ "$optin" = false ] || usage
  slug=$(repo_slug)
  if [ -n "$touched" ]; then
    [ -z "$pr" ] && [ "$optin" = false ] || usage
    ready_touched "$slug" "$touched" "$dry"
    return
  fi
  if [ "$optin" = true ]; then
    cur=$(ready_optin_read)
    if [ "$add_m$add_t" != "[][]" ]; then
      cur=$(ready_optin_merge "$cur" "$add_m" "$add_t")
      [ "$dry" = true ] || state_update ready_optin_add "$add_m" "$add_t" || die "cannot write the opt-in $(ready_optin_file)"
    fi
  fi
  if [ -n "$pr" ]; then
    info=$(gh_retry pr view "$pr" --repo "$slug" --json state,headRefName,body) || die "cannot read pull request #$pr"
    # An open pull request that is no framing one is a delivery: whether it is ready to merge (#297, #303).
    if [ "$(jq -r '.state' <<<"$info")" = OPEN ] && [[ $(jq -r '.headRefName' <<<"$info") != docs/* ]]; then
      ready_delivery "$slug" "$pr"
      return
    fi
    [ "$(jq -r '.state' <<<"$info")" = MERGED ] || die "pull request #$pr is not merged: its tickets are not Ready until it is"
    [[ $(jq -r '.headRefName' <<<"$info") == docs/* ]] ||
      die "pull request #$pr is not a framing pull request (its branch is not docs/...)"
    nums=$(jq -c --argjson pr "$pr" '[(.body // "") | scan("#([0-9]+)") | .[0] | tonumber | select(. != $pr)] | unique' <<<"$info")
  fi
  [ -n "$pr" ] || [ "$optin" = true ] || board_sweep "$dry"
  items=$(ready_items) || exit 1
  if [ "$optin" = true ]; then
    # The open tickets of the opted-in milestones and the tickets named; an empty opt-in has no candidate.
    nums=$(jq -c --argjson o "$cur" '[.[] | select((.open and (.milestone | IN($o.milestones[]))) or (.number | IN($o.tickets[]))) | .number] | unique' <<<"$items")
    while IFS= read -r named; do
      [ "$(jq --arg m "$named" '[.[] | select(.milestone == $m)] | length' <<<"$items")" -gt 0 ] ||
        echo "ready: no ticket of the board is in the milestone \"$named\" yet; it stays opted in" >&2
    done < <(jq -r '.[]' <<<"$add_m")
  fi
  zones=$(ready_zones) || exit 1
  hier=$(config_get hierarchy) || exit 1
  uig=$(ui_globs)
  shapes=$(epic_shapes "$(jq -c '[.[] | select(.status == "Backlog")]' <<<"$items")") || exit 1
  while IFS= read -r it; do
    n=$(jq -r '.number' <<<"$it")
    why=$(ready_missing "$it" "$zones" "$hier" | jq -r 'join(", ")')
    shape=$(jq -r --argjson n "$n" '[.[] | select(.number == $n) | .problems[]] | join("; ")' <<<"$shapes")
    [ -z "$shape" ] || why+="${why:+, }$shape"
    considered=$((considered + 1))
    bad=$(ready_unwritable "$it" | paste -sd, - | sed 's/,/, /g')
    if [ -n "$bad" ]; then
      inter=$((inter + 1))
      if [ "$dry" = true ]; then
        echo "#$n would get interactive: $bad"
      else
        gh_retry api "repos/$slug/issues/$n/labels" -f 'labels[]=interactive' >/dev/null ||
          echo "#$n: could not label the ticket interactive" >&2
        gh_bound api "repos/$slug/issues/$n/comments" -f body="senior-mode: this ticket is not Ready for an agent: its Paths reach $bad, which run sessions cannot write (workflows, .claude/, .githooks/). Deliver it interactively; \`senior-mode status\` lists it. Move those paths to another ticket if the rest can be done by an agent." \
          >/dev/null || echo "#$n: could not comment on the ticket" >&2
        echo "#$n interactive: $bad"
      fi
      continue
    fi
    ! ui_predicted "$it" "$uig" || echo "#$n UI ticket (predicted)"
    if [ -z "$why" ]; then
      if [ "$dry" = true ]; then
        made=$((made + 1))
        echo "#$n would be Ready"
      elif item_set "$n" Status Ready; then
        made=$((made + 1))
      else
        echo "#$n: could not set Ready" >&2
      fi
    elif [ "$dry" = true ]; then
      held=$((held + 1))
      echo "#$n would get needs-human: $why"
    else
      held=$((held + 1))
      gh_retry api "repos/$slug/issues/$n/labels" -f 'labels[]=needs-human' >/dev/null ||
        echo "#$n: could not label the ticket needs-human" >&2
      gh_bound api "repos/$slug/issues/$n/comments" -f body="senior-mode: this ticket is not Ready by rule. Missing: $why. Fix it and remove the needs-human label; \`senior-mode ready\` checks it again." \
        >/dev/null || echo "#$n: could not comment on the ticket" >&2
      echo "#$n needs-human: $why"
    fi
  done < <(jq -c --argjson nums "$nums" --argjson optin "$optin" "$TRUST_DEF"'.[] | select(.open and trusted and .status == "Backlog" and (.labels | index("needs-human") | not)
    and (.labels | index("interactive") | not) and (.labels | index("needs-info") | not) and (.labels | index("needs-decision") | not)) | select(if $nums == null then (.agent or .framed) else (.number | IN($nums[])) end)
    | select(($optin | not) or (.blockers | length == 0))' <<<"$items")
  skipped=$(jq -r --argjson nums "$nums" --argjson optin "$optin" "$TRUST_DEF"'[.[] | select(.open) | (if .status != "Backlog" then "not Backlog"
      elif (trusted | not) then "not trusted"
      elif (.labels | index("needs-human")) then "needs-human"
      elif (.labels | index("interactive")) then "interactive"
      elif (.labels | index("needs-info")) then "needs-info"
      elif (.labels | index("needs-decision")) then "needs-decision"
      elif $nums == null and (.agent or .framed | not) then "not agent-filed"
      elif $nums != null and (.number | IN($nums[]) | not) then (if $optin then "not opted in" else "not named in the pull request" end)
      elif $optin and (.blockers | length) > 0 then "blocked"
      else empty end)] as $r
    | ([.[] | select(.open) | .number] as $open | if $nums == null then [] else [$nums[] | select(IN($open[]) | not)] end | length) as $gone
    | ($r + [range(0; $gone) | if $optin then "opted in but not an open ticket of the board" else "named in the pull request but not an open ticket of the board" end]) as $all
    | ([$all | group_by(.)[] | {r: .[0], n: length}] | sort_by(-.n) | map("\(.n) \(.r)") | join(", ")) as $by
    | "\($all | length)\(if ($all | length) > 0 then ": " + $by else "" end)"' <<<"$items") || skipped="?"
  if [ "$considered" -eq 0 ]; then
    if [ "$optin" = true ]; then
      if [ "$cur" = '{"milestones":[],"tickets":[]}' ]; then line="nothing is opted in (senior-mode ready --milestone <m>, or ready <n>...)"; else line="no opted-in Backlog ticket can be considered"; fi
    elif [ -n "$pr" ]; then
      if [ "$nums" = "[]" ]; then line="pull request #$pr names no ticket"; else line="pull request #$pr names $(jq 'length' <<<"$nums") ticket(s), none a Backlog ticket it can make Ready"; fi
    else
      line="no open Backlog ticket filed by an agent can be considered"
    fi
    echo "no candidate: $line; skipped $skipped"
  elif [ "$dry" = true ]; then
    echo "ready: $considered considered, $made would be Ready, $held would get needs-human$([ "$inter" -eq 0 ] || echo ", $inter would get interactive"); skipped $skipped"
  else
    echo "ready: $considered considered, $made set Ready, $held needs-human$([ "$inter" -eq 0 ] || echo ", $inter interactive"); skipped $skipped"
  fi
}

# What the hygiene report reads of a pull request and of a branch (the board query and its follow-up).
HYGIENE_PR_FIELDS='number title headRefName baseRefName isDraft isCrossRepository authorAssociation author { login } updatedAt body'
HYGIENE_BRANCH_FIELDS='name branchProtectionRule { id } associatedPullRequests(first: 1) { totalCount } target { oid ... on Commit { committedDate } }'

# The Project items, and with $1 = true the repository facts that `status` adds, in one GraphQL
# query (spec 0001 §7, §15); only a Project of more than 100 items takes a second call.
# shellcheck disable=SC2016 # a GraphQL query, not shell
BOARD_QUERY='query($project: ID!, $owner: String!, $name: String!, $after: String, $repo: Boolean!) {
  node(id: $project) { ... on ProjectV2 { items(first: 100, after: $after) {
    pageInfo { hasNextPage endCursor }
    nodes {
      id isArchived updatedAt
      fieldValues(first: 20) { nodes { ... on ProjectV2ItemFieldSingleSelectValue { name field { ... on ProjectV2FieldCommon { name } } }
        ... on ProjectV2ItemFieldTextValue { text field { ... on ProjectV2FieldCommon { name } } } } }
      content { ... on Issue { number repository { nameWithOwner } title url state body closedAt updatedAt authorAssociation labels(first: 20) { nodes { name } }
        milestone { title dueOn number } blockedBy(first: 20) { nodes { number state repository { nameWithOwner } } }
        parent { number labels(first: 20) { nodes { name } } milestone { title description } }
        comments(last: 10) { nodes { body authorAssociation createdAt } } } } } } } }
  repository(owner: $owner, name: $name) @include(if: $repo) {
    latestRelease { tagName publishedAt }
    defaultBranchRef { name }
    branches: refs(refPrefix: "refs/heads/", first: 100) { pageInfo { hasNextPage endCursor }
      nodes { '"$HYGIENE_BRANCH_FIELDS"' } }
    pullRequests(states: OPEN, first: 50) { pageInfo { hasNextPage endCursor }
      nodes { '"$HYGIENE_PR_FIELDS"' url labels(first: 10) { nodes { name } }
      comments(last: 1) { nodes { body authorAssociation } }
      commits(last: 1) { nodes { commit { statusCheckRollup { state contexts(first: 30) { nodes { __typename
        ... on StatusContext { context state } ... on CheckRun { name conclusion } } } } } } } } }
    closed: issues(states: CLOSED, first: 50, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { number title closedAt stateReason } }
    merged: pullRequests(states: MERGED, first: 50, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { number title mergedAt } }
  }
}'

# The pages of branches and open pull requests the board query leaves out, for the hygiene report: it
# judges a branch by its pull requests and a ticket by its pull request, so it needs every one.
# shellcheck disable=SC2016 # a GraphQL query, not shell
HYGIENE_MORE_QUERY='query($owner: String!, $name: String!, $prs: Boolean!, $branches: Boolean!, $prsAfter: String, $branchesAfter: String) {
  repository(owner: $owner, name: $name) {
    pullRequests(states: OPEN, first: 100, after: $prsAfter) @include(if: $prs) { pageInfo { hasNextPage endCursor }
      nodes { '"$HYGIENE_PR_FIELDS"' } }
    branches: refs(refPrefix: "refs/heads/", first: 100, after: $branchesAfter) @include(if: $branches) { pageInfo { hasNextPage endCursor }
      nodes { '"$HYGIENE_BRANCH_FIELDS"' } }
  }
}'

# How the hygiene report keeps a pull request and a branch.
# shellcheck disable=SC2016 # a jq program, not shell
HYGIENE_NODES='def hpr: {number, title, branch: .headRefName, base: .baseRefName, draft: .isDraft, fork: .isCrossRepository,
    author: .author.login, association: .authorAssociation, updatedAt, body};
  def hbr: {name, prs: .associatedPullRequests.totalCount, protected: (.branchProtectionRule != null), oid: .target.oid, date: .target.committedDate};
  def more($p): if $p.hasNextPage then $p.endCursor else null end;'

# Reads the pages of open pull requests and branches after the first one (in $1, a board_data result with
# its `hygiene` cursors) and returns the result with the whole lists.
# shellcheck disable=SC2016 # a jq program, not shell
board_more() {
  local data=$1 slug after_prs after_branches page count=0 err
  slug=$(repo_slug)
  while :; do
    after_prs=$(jq -r '.hygiene.prsMore // empty' <<<"$data")
    after_branches=$(jq -r '.hygiene.branchesMore // empty' <<<"$data")
    [ -n "$after_prs$after_branches" ] || break
    count=$((count + 1))
    [ "$count" -le 20 ] || die "more than 2000 open pull requests or branches: cannot judge the repository hygiene"
    page=$(jq -nc --arg q "$HYGIENE_MORE_QUERY" --arg o "${slug%%/*}" --arg n "${slug#*/}" --arg p "$after_prs" --arg b "$after_branches" \
      '{query: $q, variables: ({owner: $o, name: $n, prs: ($p != ""), branches: ($b != "")}
      + (if $p == "" then {} else {prsAfter: $p} end) + (if $b == "" then {} else {branchesAfter: $b} end))}' | gh_retry api graphql --input -) ||
      die "cannot read the pull requests and branches from GitHub"
    err=$(jq -r '.errors[0].message // empty' <<<"$page" 2>/dev/null) || die "GitHub answered something that is not JSON"
    [ -z "$err" ] || die "GitHub refused the pull request query: $err"
    data=$(jq -c --slurpfile page <(printf '%s' "$page") "$HYGIENE_NODES"'$page[0].data.repository as $r | .hygiene as $h
      | .hygiene.prs += [$r.pullRequests.nodes[]? | hpr] | .hygiene.branches += [$r.branches.nodes[]? | hbr]
      | .hygiene.prsMore = (if $r.pullRequests then more($r.pullRequests.pageInfo) else null end)
      | .hygiene.branchesMore = (if $r.branches then more($r.branches.pageInfo) else null end)' <<<"$data") ||
      die "could not read the pull requests and branches"
  done
  printf '%s\n' "$data"
}

# Runs the GraphQL query on stdin (gh_retry). A fine-grained token cannot read check runs (#548): GitHub answers
# with the data and a FORBIDDEN error per CheckRun of a statusCheckRollup, and gh fails. Such an answer is kept,
# its errors dropped (the unreadable contexts count as not failing); any other error fails as before.
board_graphql() {
  local query out err
  query=$(cat)
  err=$(mktemp)
  if out=$(gh_retry api graphql --input - <<<"$query" 2>"$err"); then
    rm -f "$err"
    printf '%s\n' "$out"
    return 0
  fi
  out=$(gh_bound api graphql --input - <<<"$query" 2>/dev/null) || true
  if jq -e '.data != null and (.errors | length > 0)
      and all(.errors[]; .type == "FORBIDDEN" and ((.path // []) | index("statusCheckRollup")))' <<<"$out" >/dev/null 2>&1; then
    rm -f "$err"
    jq -c 'del(.errors)' <<<"$out"
    return 0
  fi
  cat "$err" >&2
  rm -f "$err"
  return 1
}

# Prints {items, prs, closed, merged, release}: tickets with their board fields, labels, milestone and
# open blockers (an archived item (#179) is still there, `archived`); open pull requests with their failing statuses; recent closed issues and merged pull
# requests; the latest release. The last four are empty unless $1 is true.
# shellcheck disable=SC2016 # a jq program, not shell
board_data() {
  local with_repo=${1:-false} repo file project slug after="" page pages="[]" more=true count=0 err data hier
  repo=$with_repo
  file=$(config_file)
  project=$(jq -r '.project.id // empty' "$file")
  [ -n "$project" ] || die "no Project in .claude/senior-mode.json; run /senior-mode:setup"
  slug=$(repo_slug)
  while [ "$more" = true ]; do
    page=$(jq -nc --arg q "$BOARD_QUERY" --arg p "$project" --arg o "${slug%%/*}" --arg n "${slug#*/}" \
      --arg a "$after" --argjson r "$with_repo" '{query: $q, variables: ({project: $p, owner: $o, name: $n, repo: $r}
      + (if $a == "" then {} else {after: $a} end))}' | board_graphql) ||
      die "cannot read the Project from GitHub"
    err=$(jq -r '.errors[0].message // empty' <<<"$page" 2>/dev/null) || die "GitHub answered something that is not JSON"
    [ -z "$err" ] || die "GitHub refused the Project query: $err"
    pages=$(json_append "$pages" "$page")
    more=$(jq -r '.data.node.items.pageInfo.hasNextPage // false' <<<"$page")
    after=$(jq -r '.data.node.items.pageInfo.endCursor // empty' <<<"$page")
    with_repo=false
    count=$((count + 1))
    [ "$count" -lt 20 ] || break
  done
  hier=$(config_get hierarchy) || exit 1
  data=$(jq -c --argjson hier "$hier" --arg slug "$slug" "$REPO_DEF$HYGIENE_NODES$ORPHAN_DEF"'def single($f): [.fieldValues.nodes[] | select(.field.name == $f) | .name][0];
    def text($f): [.fieldValues.nodes[] | select(.field.name == $f) | .text][0];
    '"$STATUS_DEF"'
    def failing: [.commits.nodes[0].commit.statusCheckRollup.contexts.nodes[]?
      | select((.state // "") | IN("FAILURE", "ERROR")) // select((.conclusion // "") | IN("FAILURE", "TIMED_OUT", "CANCELLED", "STARTUP_FAILURE"))
      | .context // .name];
    '"$DECIDE_DEF"'def lastc($n): ($n.comments.nodes[-1] // null) | if . then {body, assoc: .authorAssociation} else null end;
    def decisionc($n): ([($n.comments.nodes // [])[] | select((.body | contains("<!-- senior-mode:decision -->")) and (.authorAssociation | IN("OWNER", "MEMBER", "COLLABORATOR")))][-1] // null)
      | if . then {body} else null end;
    (.[0].data.repository // {}) as $r
    | {items: [.[].data.node.items.nodes[] | select(.content.number != null and mine) | .updatedAt as $moved | .id as $iid | (.isArchived // false) as $arch | .content as $c
        | {number: $c.number, title: $c.title, url: $c.url, open: ($c.state == "OPEN"), itemId: $iid, archived: $arch, closedAt: $c.closedAt,
           status: status, priority: single("Priority"), size: single("Size"), severity: single("Severity"), paths: (text("Paths") // ""),
           labels: [$c.labels.nodes[].name], assoc: $c.authorAssociation, milestone: $c.milestone.title, due: $c.milestone.dueOn, mnum: $c.milestone.number,
           updated: ([$c.updatedAt, $moved] | map(select(. != null)) | max), moved: $moved,
           blockers: [$c.blockedBy.nodes[] | select(.state == "OPEN") | blocker], last: lastc($c), decision: decisionc($c), marked: ($c.comments.nodes // [] | decide_marked), parent: ($c.parent | epic_of),
           spec: ([($c.body // "") | scan("docs/specs/[A-Za-z0-9._-]+\\.md")][0])}
        | . + {orphan: orphan($hier; $c.body | part_of)}],
       hierarchy: {enforce: ($hier.enforce == true)},
       others: ([.[].data.node.items.nodes[] | select(.content.number != null and (mine | not)) | .content.repository.nameWithOwner]
         | group_by(.) | map({repository: .[0], items: length})),
       prs: [$r.pullRequests.nodes[]? | {number, title, url, branch: .headRefName, labels: [.labels.nodes[].name], failing: failing,
         updated: .updatedAt, last: lastc(.)}],
       branches: [$r.branches.nodes[]?.name],
       hygiene: {base: $r.defaultBranchRef.name, prs: [$r.pullRequests.nodes[]? | hpr], branches: [$r.branches.nodes[]? | hbr],
         prsMore: more($r.pullRequests.pageInfo // {}), branchesMore: more($r.branches.pageInfo // {})},
       closed: [$r.closed.nodes[]? | {number, title, closedAt, reason: .stateReason}],
       merged: [$r.merged.nodes[]? | {number, title, mergedAt}],
       release: ($r.latestRelease | if . then {tag: .tagName, date: .publishedAt} else null end)}' <<<"$pages") ||
    die "could not read the Project"
  data=$(board_spec_merged "$data")
  if [ "$repo" = true ]; then board_more "$data"; else printf '%s\n' "$data"; fi
}

# A board_data result with `specMerged` on its items: an L ticket whose body names a spec (docs/specs/<file>.md) is specced
# once the file is on the default branch, its framing pull request merged (ADR 0034, `pick`).
board_spec_merged() {
  local base n spec ok=()
  base=$(default_branch 2>/dev/null) || base=""
  if [ -n "$base" ]; then
    while IFS=$'\t' read -r n spec; do
      ! git cat-file -e "$base:$spec" 2>/dev/null || ok+=("$n")
    done < <(jq -r '.items[] | select(.size == "L" and .spec != null) | [.number, .spec] | @tsv' <<<"$1")
  fi
  jq -c --argjson ok "$(printf '%s\n' ${ok[@]+"${ok[@]}"} | jq -Rsc '[split("\n")[] | select(. != "") | tonumber]')" \
    '.items |= map(. + {specMerged: (.number | IN($ok[]))})' <<<"$1"
}

# The trust gate (ADR 0024, #427), the one rule every selection of a ticket to work on applies (`pick`, hence
# `next`, `run` and `serve`, and `ready`): an issue is trusted when it does not carry `triage` and either its
# author is a collaborator (author_association OWNER, MEMBER or COLLABORATOR) or a collaborator qualified it
# with the label `qualified`. A missing association is not a collaborator. Its input is an item of
# board_data or ready_items.
# shellcheck disable=SC2016 # a jq program, not shell
TRUST_DEF='def trusted: . as $i | (($i.labels | index("triage")) | not)
    and ((["OWNER", "MEMBER", "COLLABORATOR"] | index($i.assoc // "")) != null or ($i.labels | index("qualified")) != null);'

# Does a body hold an "Acceptance criteria" heading followed by a list (the Definition of Ready, and what a raw idea lacks, #585)?
# shellcheck disable=SC2016 # a jq program, not shell
HAS_CRITERIA_DEF='def has_criteria: test("(^|\n)#{1,6}[ \t]*(acceptance criteria|acceptance|criteria)[ \t]*:?[ \t]*\n+[ \t]*([-*]|[0-9]+[.)])[ \t]+\\S"; "i");'

# The blocked-by graph of a board_data result (#724, spec 327 §2): a node is an open ticket, or an open blocker that is not on
# the board (weight 3); an edge runs from a blocker to the ticket it blocks. Weights: S 1, M 3, L 8, no Size 3. `sched` gives
# `cp`, per node, its weight plus the largest `cp` of the tickets it blocks inside the same milestone (the longest chain that
# cannot start before it ends); `max`, the largest `cp` of each milestone; `adj`, the edges, for `reach`. The tickets of a cycle
# (or between two) are left out of the graph: they are not schedulable. `reach` counts the open tickets that depend on a node,
# directly or not, in any milestone.
# shellcheck disable=SC2016 # a jq program, not shell
SCHED_DEF='def wt: if .size == "S" then 1 elif .size == "M" then 3 elif .size == "L" then 8 else 3 end;
  def sched: [.items[] | select(.open)] as $its
    | ($its | map({key: (.number | tostring), value: {w: wt, m: .milestone}}) | from_entries) as $on
    | def nw($n): $on[$n].w // 3;
      def nm($n): $on[$n].m;
      [$its[] | (.number | tostring) as $t | .blockers[] | {from: tostring, to: $t}] | unique as $edges
    | ($edges | group_by(.from) | map({key: .[0].from, value: map(.to)}) | from_entries) as $out
    | ($edges | group_by(.to) | map({key: .[0].to, value: map(.from)}) | from_entries) as $in
    | def alive($cur): ($cur | map({key: ., value: true}) | from_entries) as $L
        | [$cur[] | select(any(($in[.] // [])[]; $L[.]) and any(($out[.] // [])[]; $L[.]))];
      ([$edges[] | .from, .to] | unique) as $nodes
    | ($nodes | until(. as $c | alive($c) == $c; alive(.)) | map({key: ., value: true}) | from_entries) as $cyc
    | ($out | with_entries(select($cyc[.key] | not) | .value |= map(select($cyc[.] | not)))) as $adj
    | (($on | keys) + $nodes | unique | map(select($cyc[.] | not))) as $all
    | ($all | map({key: ., value: nw(.)}) | from_entries) as $w0
    | def step($c): $w0 | with_entries(.key as $k | .value += ([($adj[$k] // [])[] | select(nm($k) != null and nm(.) == nm($k)) | $c[.]] | max // 0));
      ($w0 | until(. as $c | step($c) == $c; . as $c | step($c))) as $cp
    | {cp: $cp, adj: $adj,
       max: ([$all[] | select(nm(.) != null) | {m: nm(.), cp: $cp[.]}] | group_by(.m) | map({key: .[0].m, value: (map(.cp) | max)}) | from_entries)};
  def reachset($adj; $s): {seen: {}, front: [$s]}
    | until(.front | length == 0; .seen as $seen | ([.front[] | ($adj[.] // [])[]] | unique | map(select($seen[.] | not))) as $new
      | {seen: ($seen + ($new | map({key: ., value: true}) | from_entries)), front: $new})
    | .seen | keys;
  def reach($adj; $s): reachset($adj; $s) | length;'

# The blocked-by cycles of a board_data result (#727, spec 327 §2): the strongly connected components of two or more open tickets of
# the board, each as its sorted numbers; two tickets are in one when each reaches the other through open blockers.
# shellcheck disable=SC2016 # a jq program, not shell
CYCLES_DEF=$SCHED_DEF'def cycles: [.items[] | select(.open)] as $its
  | ($its | map({key: (.number | tostring), value: true}) | from_entries) as $on
  | [$its[] | (.number | tostring) as $t | .blockers[] | {from: tostring, to: $t}] | unique as $edges
  | ($edges | group_by(.from) | map({key: .[0].from, value: map(.to)}) | from_entries) as $adj
  | ($adj | keys) as $nodes
  | ($nodes | map({key: ., value: reachset($adj; .)}) | from_entries) as $r
  | [$nodes[] | . as $v | [$v] + [$r[$v][] | select(. != $v and (($r[.] // []) | index($v) != null))]
    | unique | map(select($on[.])) | map(tonumber) | sort]
  | map(select(length >= 2)) | unique;'

# The critical path of the nearest milestone (#727, spec 327 §2): the milestone with the earliest due date (then the lowest
# number) among those with an open ticket in the graph, and from the ticket with its largest `cp` the chain of tickets that
# block one another by largest `cp` (ties: the lower number). `points` is the `cp` of the first, `split` the tickets of size L on
# the path. null when no open ticket has a milestone.
# shellcheck disable=SC2016 # a jq program, not shell
CRITICAL_PATH_DEF=$SCHED_DEF'def critical_path: sched as $g
  | [.items[] | select(.open and .milestone != null and $g.cp[.number | tostring] != null)] as $its
  | if ($its | length) == 0 then null else
    ($its | sort_by([(.due // "9999"), (.mnum // 1e9), .milestone])[0].milestone) as $m
    | ($its | map(select(.milestone == $m)) | map({key: (.number | tostring), value: .}) | from_entries) as $mt
    | def best($ns): $ns | sort_by([($g.cp[.] * -1), tonumber]) | .[0];
      (best($mt | keys)) as $start
    | [$start | recurse(best([($g.adj[.] // [])[] | select($mt[.] != null)]); . != null)] as $path
    | {milestone: $m, path: ($path | map(tonumber)), points: $g.cp[$start], split: [$path[] | select($mt[.].size == "L") | tonumber]}
    end;'

# The tickets `run` and `next` take (spec 0001 §7): Ready, open, trusted, not size L unless its spec is merged (`specMerged`, ADR 0034), not blocked (open
# "blocked by" link, `blocked` label), not waiting for information (`needs-info`) or for a decision (`needs-decision`, #363), not reserved for a person (`needs-human`, #603), not to deliver interactively (`interactive`, #822).
# Their order (#724) is the first difference in: urgent first (P0, a critical Severity, or Ready for over 72 hours: the board
# item's `moved`, its last change); the milestone due date (none last), then the milestone's number (the order milestones
# were created in, for milestones with no due date; no milestone last); `cp`, descending; `unblocks`, descending; Priority
# (P0 first); Size (S before M); the number. Each ticket also carries `cp`, `unblocks` and `critical` (the milestone's largest `cp`).
# The clock is SENIOR_MODE_NOW (epoch seconds) when set.
# shellcheck disable=SC2016 # a jq program, not shell
PICK_DEF=$TRUST_DEF$SCHED_DEF'def pick: . as $d | sched as $g
  | (if ($ENV.SENIOR_MODE_NOW // "") != "" then ($ENV.SENIOR_MODE_NOW | tonumber) else now end) as $now
  | def prio: [(.priority // "") | scan("^P([0-9]+)") | .[0] | tonumber] | first // 99;
    def aged: .moved != null and ($now - (.moved | try fromdateiso8601 catch $now)) > 259200;
    def urgent: prio == 0 or .severity == "critical" or aged;
  [.items[] | select(.open and trusted and .status == "Ready" and (.size != "L" or .specMerged == true) and (.blockers | length == 0)
    and ($d.hierarchy.enforce != true or .orphan == null)
    and ((.labels | index("blocked")) | not) and ((.labels | index("needs-info")) | not)
    and ((.labels | index("needs-decision")) | not) and ((.labels | index("needs-human")) | not)
    and ((.labels | index("interactive")) | not))
    | ($g.cp[.number | tostring] // wt) as $cp
    | . + {cp: $cp, unblocks: reach($g.adj; .number | tostring), critical: (.milestone != null and $cp == $g.max[.milestone])}]
  | sort_by([(if urgent then 0 else 1 end), (.due // "9999"), (.mnum // 1e9), -.cp, -.unblocks, prio, ({S: 0, M: 1, L: 2}[.size // ""] // 3), .number]);'

# The Paths of a ticket (#174, #152): globs separated by commas. Two globs overlap when their static
# parts do: the text before the first wildcard, cut back to a whole directory when there is one, so a
# glob of one ticket matches a path prefix of the other, or is the same glob. A ticket with no Paths
# overlaps every other (it runs alone).
# shellcheck disable=SC2016 # a jq program, not shell
PATHS_DEF='def globs: (.paths // "") | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""));
  def gstatic: sub("^\\./"; "") | . as $g | (capture("^(?<s>[^*?\\[{]*)").s) as $s
    | (if $s == $g then $s else ($s | sub("[^/]*$"; "")) end) | sub("/+$"; "");
  def pclash($p; $q): $p == $q or $p == "" or $q == "" or ($q | startswith($p + "/")) or ($p | startswith($q + "/"));
  def overlap($a; $b): ($a | map(gstatic)) as $sa | ($b | map(gstatic)) as $sb | any($sa[]; . as $p | any($sb[]; pclash($p; .)));
  def collide($a; $b): ($a | length) == 0 or ($b | length) == 0 or overlap($a; $b);'

# The index in the queue of the first ticket that can start next to the running ones (#152), nothing when
# none can: `pick_free <board data> "<running numbers>" "<queued entries>"`; an entry is a ticket number or, for a
# batch (#263), its numbers joined by `+`, and the running numbers are those of every ticket of the sessions
# running. Tickets whose Paths overlap never run at the same time and a ticket with no Paths runs alone. A board
# whose tickets have no Paths at all (no Paths field) has no paths to compare: the first queued ticket is free, as
# before. What the board carries decides, not the config: a config from before the field existed still has its
# tickets compared (#344).
pick_free() {
  if ! jq -e 'any(.items[]; (.paths // "") != "")' <<<"$1" >/dev/null; then
    [ -z "$3" ] || echo 0
    return 0
  fi
  # A ticket is a number, or `owner/name#n` for an item of another repository (#450): Paths are relative to their repository, so
  # tickets of two repositories never collide.
  jq -r --arg r "$2" --arg q "$3" "$PATHS_DEF"'
    def key: if test("#") then . else "#" + . end;
    ($r | split(" ") | map(select(. != "") | key)) as $run
    | ($q | split(" ") | map(select(. != "") | split("+") | map(key))) as $queue
    | ([.items[] | {key: ((if .repo then "\(.repo)" else "" end) + "#\(.number)"), value: {repo: (.repo // ""), globs: globs}}] | from_entries) as $g
    | def clash($a; $b): $g[$a].repo == $g[$b].repo and collide($g[$a].globs; $g[$b].globs);
    [range(0; $queue | length) | select(. as $i | $run | all(.[]; . as $r | $queue[$i] | all(.[]; clash(.; $r) | not)))] | first // empty' <<<"$1"
}

# Batches (#189): the picked tickets in order, each with `batch`, the numbers of the tickets delivered
# together with it (itself included), or null. Only Ready S tickets with Paths, and no spike (#321) nor hotfix (#322), are batched, and only
# with a ticket whose Paths overlap one already in the batch; at most $cap per batch. A ticket joins the
# first batch that takes it, else starts one. A hotfix (#322) is delivered alone.
# shellcheck disable=SC2016 # a jq program, not shell
BATCH_DEF='def batchable: .size == "S" and (globs | length) > 0 and ((.labels // []) | index("type:spike") | not) and ((.labels // []) | index("hotfix") | not);
  def grouped($cap): reduce .[] as $t ([]; ([range(0; length) as $i | select($t | batchable)
      | select((.[$i] | length) < $cap and (.[$i][0] | batchable) and any(.[$i][]; overlap(globs; $t | globs))) | $i] | first) as $at
    | if $at == null then . + [[$t]] else .[$at] += [$t] end);
  def batched($cap): . as $all | (grouped($cap) | map(map(.number))) as $g
    | $all | map(.number as $n | . + {batch: ([$g[] | select(length > 1 and any(.[]; . == $n))] | first // null)});'

# How many tickets a batch holds: an S is about 50 lines (skill triage), so limits.prLines / 50, 3 at most.
batch_cap() {
  local cap
  cap=$(config_get limits.prLines)
  [[ $cap =~ ^[1-9][0-9]*$ ]] || die "limits.prLines must be a positive whole number, not $cap"
  cap=$((cap / 50))
  [ "$cap" -le 3 ] || cap=3
  echo "$cap"
}

# The picked tickets of a board_data result as `number<TAB>size<TAB>title<TAB>batch` lines, in pick order: batch is the
# numbers delivered together with the ticket, space-separated and empty for a ticket alone (#263). $2 keeps the
# first N tickets when given, before the batches are formed, as `pick --max`. The first line of a batch is its lead.
queue_lines() {
  local cap
  cap=$(batch_cap) || exit 1
  jq -r --argjson max "${2:-0}" --argjson cap "$cap" "$PICK_DEF$PATHS_DEF$BATCH_DEF"'pick | if $max > 0 then .[:$max] else . end
    | batched($cap)[] | [.number, (.size // "-"), .title, (.batch // [] | map(tostring) | join(" "))] | @tsv' <<<"$1"
}

# senior-mode pick [--json] [--max N]
pick() {
  local json=false max="" data cap
  while [ $# -gt 0 ]; do
    case $1 in
      --json) json=true ;;
      --max)
        [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || die "pick --max needs a positive number"
        max=$2
        shift
        ;;
      *) usage ;;
    esac
    shift
  done
  data=$(board_data false) || exit 1
  cap=$(batch_cap) || exit 1
  if [ "$json" = true ]; then
    jq -c --argjson max "${max:-0}" --argjson cap "$cap" "$PICK_DEF$PATHS_DEF$BATCH_DEF"'pick | if $max > 0 then .[:$max] else . end
      | batched($cap) | map({number, title, url, priority, size, milestone, due, paths: globs, batch, cp, unblocks, critical})' <<<"$data"
  else
    jq -r --argjson max "${max:-0}" --argjson cap "$cap" "$PICK_DEF$PATHS_DEF$BATCH_DEF"'pick | if $max > 0 then .[:$max] else . end
      | batched($cap)
      | if length == 0 then "No Ready ticket to pick." else .[] | "#\(.number) \(.priority // "no priority") · \(.size // "?") · \(.title)"
        + (if .milestone then " (\(.milestone))" else "" end)
        + (if .batch then " [batch \(.batch | map("#\(.)") | join(" "))]" else "" end) end' <<<"$data"
  fi
}

# The ref a new branch starts from: origin's default branch, else a local main or master.
start_base() {
  local main=$1 base integration
  integration=$(workflow_get integration "$main")
  if [ -n "$integration" ] && base=$(workflow_ref "$main" "$integration"); then
    printf '%s\n' "$base"
    return 0
  fi
  base=$(git -C "$main" symbolic-ref -q --short refs/remotes/origin/HEAD) ||
    base=$(git -C "$main" for-each-ref --format='%(refname:short)' refs/remotes/origin/main refs/remotes/origin/master | head -1)
  [ -n "$base" ] || base=$(git -C "$main" for-each-ref --format='%(refname:short)' refs/heads/main refs/heads/master | head -1)
  [ -n "$base" ] || return 1
  printf '%s\n' "$base"
}

# Every worktree senior-mode makes (a ticket, a framing, the docs session of a run) is
# `${XDG_DATA_HOME:-~/.local/share}/senior-mode/worktrees/<repo>/<name>` (#224): never a sibling of the
# repository, and not under its .git, where Claude Code refuses edits as sensitive files. $1 is the main
# worktree of the repository, $2 the name (`<issue>`, `frame-<slug>`, `run-docs-<stamp>`). <repo> is its
# basename and 8 hex digits of the checksum of its absolute path, so two clones never collide. The same
# path from any worktree. Older worktrees (beside the repository, or under .git/senior-mode/worktrees)
# stay where they are; `branch_worktree` finds them by their branch.
worktree_path() {
  printf '%s/senior-mode/worktrees/%s-%08x/%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}" "$(basename "$1")" \
    "$(printf '%s' "$1" | cksum | cut -d' ' -f1)" "$2"
}

# The path of the worktree of repository $1 that has branch $2 checked out; nothing when there is none.
branch_worktree() {
  git -C "$1" worktree list --porcelain | awk -v b="refs/heads/$2" '$1 == "worktree" {p = substr($0, 10)} $1 == "branch" && $2 == b {print p}'
}

# The worktrees of the tickets in the repository of $1, as `<issue> <path>` lines, wherever they are: any
# worktree on a branch `<type>/<issue>-<slug>` with a type `start` makes (feat, fix, chore).
ticket_worktrees() {
  local p="" b n
  if [ -n "$(workflow_get branch.pattern "$1")" ]; then
    while IFS=$'\t' read -r p b; do
      n=$(workflow_branch_issue "$b" "$1")
      [ -z "$n" ] || echo "$n $p"
    done < <(git -C "$1" worktree list --porcelain | awk '$1 == "worktree" {p = substr($0, 10)} $1 == "branch" {print p "\t" substr($2, 12)}')
    return 0
  fi
  git -C "$1" worktree list --porcelain | awk '$1 == "worktree" {p = substr($0, 10)}
    $1 == "branch" && match($2, /^refs\/heads\/(feat|fix|chore|hotfix)\/[0-9]+(-|$)/) {
      n = substr($2, 12); sub(/^[a-z]+\//, "", n); sub(/[^0-9].*/, "", n); print n, p}'
}

# senior-mode frame start <idea>: the worktree `frame-<slug>` and the branch `docs/<slug>` of a
# framing (spec 0001 §8), from origin's default branch, so parallel framings never share a working tree
# or branch. Refuses when the local default branch holds commits origin lacks: they would ride along in
# the framing's pull request.
frame_start() {
  local name common main base branch path local_branch ahead
  name=$(slugify "${1:-}")
  [ -n "$name" ] || usage
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || die "not inside a git repository"
  main=${common%/.git}
  git -C "$main" fetch -q origin 2>/dev/null || die "cannot fetch origin"
  base=$(start_base "$main") || die "no default branch to frame from"
  local_branch=${base#origin/}
  if git -C "$main" show-ref -q --verify "refs/heads/$local_branch"; then
    ahead=$(git -C "$main" rev-list --count "$base..$local_branch")
    [ "$ahead" -eq 0 ] ||
      die "$local_branch is ahead of $base by $ahead commit(s) (unpushed, such as a setup commit): push or open a pull request for them first, then frame again"
  fi
  branch=docs/$name
  path=$(branch_worktree "$main" "$branch")
  if [ -z "$path" ]; then
    path=$(worktree_path "$main" "frame-$name")
    [ ! -e "$path" ] || die "$path exists and is not the worktree of $branch"
    if git -C "$main" show-ref -q --verify "refs/heads/$branch"; then
      git -C "$main" worktree add -q "$path" "$branch" >/dev/null || die "cannot create the worktree"
    else
      git -C "$main" worktree add -q --no-track -b "$branch" "$path" "$base" >/dev/null || die "cannot create the worktree"
      fresh=true
    fi
  fi
  echo "branch $branch"
  echo "worktree $path"
}

# The decision log merges as a union (#639): two branches that each append a line to the end of docs/decisions.md would
# conflict on the same last lines. Adds `docs/decisions.md merge=union` to the .gitattributes of the root $1, unless the
# attributes already say it.
decisions_attributes() {
  local root=$1 file=$1/.gitattributes
  [ "$(git -C "$root" check-attr merge -- docs/decisions.md | sed 's/.*: //')" != union ] || return 0
  [ ! -s "$file" ] || [ -z "$(tail -c1 "$file")" ] || echo >>"$file"
  echo "docs/decisions.md merge=union" >>"$file"
  echo ".gitattributes: docs/decisions.md merges as a union (parallel framings do not conflict on the log)"
}

# senior-mode frame decide <issue> <question> <answer> (#310): appends the line `- <date> #<issue>: <question> ->
# <answer>` to docs/decisions.md of the repository it runs in (created with its title), the log of what the owner
# chose while framing, comments it on the ticket, and says which branch received it. A line already there is not added
# again, nor a comment, so a rerun is safe; the file is committed with the framing: it refuses the default branch and a
# branch whose pull request is merged (#639).
frame_decide() {
  local root file q a line branch base merged common new marker
  [[ ${1:-} =~ ^[1-9][0-9]*$ ]] || usage
  q=$(tr -s '[:space:]' ' ' <<<"${2:-}" | sed 's/^ //; s/ $//')
  a=$(tr -s '[:space:]' ' ' <<<"${3:-}" | sed 's/^ //; s/ $//')
  [ -n "$q" ] && [ -n "$a" ] || die "frame decide needs a question and an answer"
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repository"
  branch=$(git -C "$root" branch --show-current)
  common=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir)
  base=$(start_base "${common%/.git}") || base=""
  [ -z "$branch" ] || [ "$branch" != "${base#origin/}" ] ||
    die "frame decide: $branch is the default branch; run it in the framing's worktree (senior-mode frame start <idea>)"
  if [ -n "$branch" ]; then
    merged=$(gh_retry pr list --head "$branch" --state merged --json number -q length 2>/dev/null) || merged=0
    [ "${merged:-0}" = 0 ] || die "frame decide: the pull request of $branch is merged; frame again on a new branch (senior-mode frame start <idea>)"
  fi
  file=$root/docs/decisions.md
  line="- $(date -u +%F) #$1: $q -> $a"
  if [ ! -f "$file" ]; then
    mkdir -p "$root/docs"
    printf '%s\n' '# Decision log' '' \
      'What the owner chose when a request was framed, one line per question, oldest first: date, ticket, question, answer.' \
      'Written by `senior-mode frame decide`; an answer taken without the owner ends with "(assumed)".' '' >"$file"
  fi
  decisions_attributes "$root"
  new=false
  if ! grep -qxF -- "$line" "$file"; then
    printf '%s\n' "$line" >>"$file"
    new=true
  fi
  # The ticket gets the decision too (#673): a session that stopped to ask the question reads its answer there. A marker
  # keeps a rerun from commenting twice, and a rerun after a failed comment still posts it.
  marker="<!-- frame-decision: $1 $(printf '%s' "$q|$a" | cksum | cut -d' ' -f1) -->"
  if ! gh_retry issue view "$1" --json comments -q '.comments[].body' 2>/dev/null | grep -qF -- "$marker"; then
    gh_retry issue comment "$1" --body "Decision taken while framing: $q -> $a

- Question: $q
- Answer: $a

$marker" >/dev/null || die "frame decide: the line is in docs/decisions.md but the comment on #$1 could not be written; run it again"
    new=true
  fi
  if [ "$new" = true ]; then
    echo "decision logged: #$1 on branch ${branch:-(detached HEAD)}"
  else
    echo "decision already logged: #$1 on branch ${branch:-(detached HEAD)}"
  fi
}

# Whether `start` is called by a live `run` (#145): `run` keeps a random token in the shell variable
# RUN_TOKEN, which is never exported (and cleared at startup, so a variable set by hand does not survive),
# and writes the same token to a 0600 file of its own, whose path it gives `start` in
# SENIOR_MODE_RUN_TOKEN_FILE. Both must agree. SENIOR_MODE_RUN=1 alone proves nothing: it only tells the
# guard hooks that the session is unattended. The aim is to stop an accidental or hand-set bypass; a
# process of the same user can still read the file, but cannot start a `start` that holds the token.
run_token_ok() {
  local f=${SENIOR_MODE_RUN_TOKEN_FILE:-}
  [ -n "${RUN_TOKEN:-}" ] && [ -n "$f" ] && [ -f "$f" ] && [ ! -L "$f" ] || return 1
  [ "$(file_owner "$f")" = "$(id -u)" ] && [ "$(file_mode "$f")" = 600 ] || return 1
  [ "$(cat "$f" 2>/dev/null)" = "$RUN_TOKEN" ]
}

# Refuses to start <issue> when the open tickets In progress, other than it, already reach `wip`.
# A run is bounded by autonomy.parallel instead, so `start` skips this when run_token_ok.
wip_check() {
  local limit data others
  limit=$(config_get wip)
  [[ $limit =~ ^[1-9][0-9]*$ ]] || die "wip must be a positive whole number, not $limit"
  data=$(board_data false)
  others=$(jq -r --argjson n "$1" --argjson w "$limit" '[.items[] | select(.open and .status == "In progress"
    and .number != $n) | "#\(.number) \(.title)"] | select(length >= $w) | join(", ")' <<<"$data")
  [ -z "$others" ] ||
    die "work in progress is at its limit (wip $limit): $others. Finish it first (merge, or set it back to Ready), or raise wip in .claude/senior-mode.json"
}

# The branch of issue $2 on origin in the repository $1 (`<type>/<issue>-<slug>`, or the project's branch pattern
# when $3 is true, a detected workflow), without `origin/`; fails when there is none.
start_remote_branch() {
  local b
  while IFS= read -r b; do
    b=${b#origin/}
    [ "$b" != HEAD ] && [ "$b" != origin ] || continue
    if [ "$3" = true ]; then
      [ "$(workflow_branch_issue "$b" "$1")" = "$2" ] || continue
    else
      [[ $b =~ ^(feat|fix|chore)/$2(-|$) ]] || continue
    fi
    printf '%s\n' "$b"
    return 0
  done < <(git -C "$1" for-each-ref --format='%(refname:short)' refs/remotes/origin)
  return 1
}

# The lane of a ticket (#485, spec 474 §5): `fast` or `full`, computed by `start` and kept in `.git/senior-mode/lane-<issue>` as
# `<lane> TAB <computed|orchestrator> TAB <rule>`. `full` when the Size is not S, the Paths are empty, or a Paths glob overlaps a
# protected zone or `lanes.full` of the base branch (a branch cannot lift them); `fast` otherwise. In the fast lane the tier 2 checks
# marked `"lane": "full"` move to the heavy run (`check`): every check still runs before the merge. The orchestrator hardens a lane
# with `senior-mode lane`, nothing lightens it: a lane it hardened is kept by every later `start`.
lane_file() {
  local dir
  dir=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
  printf '%s/senior-mode/lane-%s\n' "$dir" "$1"
}

# The recorded lane of the ticket $1 as `<lane> TAB <by> TAB <rule>`, nothing when none (or when the file is not a lane).
lane_recorded() {
  local f line
  f=$(lane_file "$1") && [ -f "$f" ] || return 0
  IFS= read -r line <"$f" || true
  [[ $line == fast$'\t'* || $line == full$'\t'* ]] && printf '%s\n' "$line"
  return 0
}

# Records the lane $2 of the ticket $1, set by $3 (computed or orchestrator), for the rule $4.
lane_record() {
  local f
  f=$(lane_file "$1") && mkdir -p "$(dirname "$f")" || return 1
  printf '%s\t%s\t%s\n' "$2" "$3" "$4" | state_write "$f"
}

# The globs of `lanes.full`, JSON, as the base branch has them, else as the working tree has them (as `ready_zones`).
lane_full_globs() {
  local base globs
  if base=$(default_branch) && git cat-file -e "$base:.claude/senior-mode.json" 2>/dev/null; then
    globs=$(git show "$base:.claude/senior-mode.json" | jq -c '.lanes.full // []') || globs=null
  else
    globs=$(jq -c '.lanes.full // []' "$(config_file)")
  fi
  jq -e 'type == "array" and all(type == "string")' <<<"$globs" >/dev/null || die "lanes.full in .claude/senior-mode.json must be an array of globs"
  printf '%s\n' "$globs"
}

# The lane the board gives the ticket $1, as `<lane> TAB <rule>`; fails when its Size, its Paths or the zones cannot be read.
lane_compute() {
  local size paths zones full g
  size=$(item_get "$1" Size 2>/dev/null) && paths=$(item_get "$1" Paths 2>/dev/null) || return 1
  zones=$(ready_zones 2>/dev/null) && full=$(lane_full_globs 2>/dev/null) || return 1
  if [ "$size" != S ]; then
    printf 'full\t%s\n' "$([ -n "$size" ] && echo "Size $size" || echo "no Size")"
    return 0
  fi
  [ -n "${paths//[[:space:],]/}" ] || { printf 'full\tno Paths\n'; return 0; }
  while IFS= read -r g; do
    [ -n "$g" ] || continue
    if ready_in_zone "$zones" "$g"; then printf 'full\tPaths %s overlaps the protected zone\n' "$g"; return 0; fi
    if ready_in_zone "$full" "$g"; then printf 'full\tPaths %s overlaps lanes.full\n' "$g"; return 0; fi
  done < <(tr ',' '\n' <<<"$paths" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
  printf 'fast\tSize S, Paths miss the protected zones and lanes.full\n'
}

# The lane of the tickets $@ for a prompt: `full` when any of them is, the recorded lane or else the computed one, `full` when it
# cannot be told.
lane_of() {
  local n rec lane="fast" cur
  for n; do
    rec=$(lane_recorded "$n")
    if [ -n "$rec" ]; then
      cur=${rec%%$'\t'*}
    elif rec=$(lane_compute "$n"); then
      cur=${rec%%$'\t'*}
    else
      cur=full
    fi
    [ "$cur" = fast ] || lane=full
  done
  printf '%s\n' "$lane"
}

# `start`'s part: computes the lane of the ticket $1, records it (a lane the orchestrator hardened is kept) and prints `lane: ...`.
lane_start() {
  local rec cur
  rec=$(lane_recorded "$1")
  if [[ $rec == full$'\t'orchestrator$'\t'* ]]; then
    printf 'lane: full (%s)\n' "${rec##*$'\t'}"
  elif cur=$(lane_compute "$1"); then
    lane_record "$1" "${cur%%$'\t'*}" computed "${cur#*$'\t'}" || return 0
    printf 'lane: %s (%s)\n' "${cur%%$'\t'*}" "${cur#*$'\t'}"
  else
    printf 'lane: full (the Size and Paths of #%s cannot be read)\n' "$1"
  fi
}

# senior-mode lane <issue> fast|full: hardens the lane of a ticket, never lightens it. `full` always works; `fast` works only on a
# lane that is fast, and says the rule that made it full otherwise.
lane_cmd() {
  [ $# -eq 2 ] && [[ $2 == fast || $2 == full ]] || usage
  local n rec cur rule
  n=$(ref_here "$1") || exit 1
  rec=$(lane_recorded "$n")
  if [ -z "$rec" ]; then
    cur=$(lane_compute "$n") || die "cannot read the Size and Paths of #$n: its lane is full"
    rec="${cur%%$'\t'*}"$'\t'computed$'\t'"${cur#*$'\t'}"
    lane_record "$n" "${cur%%$'\t'*}" computed "${cur#*$'\t'}" || die "cannot record the lane of #$n"
  fi
  rule=${rec##*$'\t'}
  if [ "$2" = full ]; then
    if [ "${rec%%$'\t'*}" = full ]; then
      echo "lane: full ($rule)"
    else
      lane_record "$n" full orchestrator "raised with senior-mode lane" || die "cannot record the lane of #$n"
      echo "lane: full (raised with senior-mode lane)"
    fi
    return 0
  fi
  [ "${rec%%$'\t'*}" = fast ] || die "the lane of #$n is full, never lightened: $rule"
  echo "lane: fast ($rule)"
}

# senior-mode start <issue> [--base <ref>]: the worktree and the branch `<type>/<issue>-<slug>` of a ticket, then Status
# In progress. Shared by `next` and `run`. The branch type follows the `type:` label (feature: feat, bug:
# fix, task and chore: chore; feat without a label). The branch starts from the default branch, fetched
# first when origin answers; the worktree is `<data dir>/senior-mode/worktrees/<repo>/<issue>` (#224, see `worktree_path`).
# A project with a detected workflow (spec 409 §3) has its own branch name pattern and base: the integration branch,
# a release line named by a `Base:` line, the base for a `hotfix` ticket; a base that is none of those, or a missing
# tracker key the name needs, labels the ticket needs-human or needs-info and stops. `base <branch>` says where
# its pull request goes.
# Rerunning reuses the branch and the worktree, wherever an earlier start put it. A new worktree gets its dependencies (a node one that
# lost them too), installed with the project's install command (#110); a failed install only warns, and
# `check` says what is missing. Prints `branch <name>` and `worktree <path>`. A branch of the ticket on origin and not here comes
# back as a local branch that tracks it. `--base <ref>` starts a new branch from origin/<ref> (a stacked pull request) and prints
# `base origin/<ref>`; a branch of the ticket, local or on origin, wins over it (`base <ref> ignored: ...`).
# SENIOR_MODE_CANDIDATE=<k> (2 or 3, set by serve for best-of-N, #367) starts the k-th candidate of the ticket instead: the
# branch `<branch>-b<k>` in the worktree `<issue>-b<k>`, from the base, whatever other branches the ticket has.
start() {
  local issue="" base_ref="" arg
  while [ $# -gt 0 ]; do
    arg=$1
    shift
    case $arg in
      --base) [ $# -gt 0 ] && [ -n "$1" ] || usage; base_ref=${1#origin/}; shift ;;
      *) [ -z "$issue" ] || usage; issue=$(ref_here "$arg") || exit 1 ;;
    esac
  done
  [ -n "$issue" ] || usage
  local slug info state title labels type common main name base branch path existing created=false cmd dir
  local body target kind="ticket" key="" pat wf=false fresh=false remote ignored="" cand=""
  [[ ${SENIOR_MODE_CANDIDATE:-} =~ ^[2-9]$ ]] && cand=${SENIOR_MODE_CANDIDATE}
  slug=$(repo_slug)
  info=$(gh_retry issue view "$issue" --repo "$slug" --json title,labels,state,body) || die "cannot read issue #$issue"
  state=$(jq -r '.state' <<<"$info")
  [ "$state" = OPEN ] || die "issue #$issue is ${state,,}"
  title=$(jq -r '.title' <<<"$info")
  labels=$(jq -r '.labels[].name' <<<"$info")
  # A hotfix (#322) jumps the queue: the work-in-progress limit does not hold it back.
  run_token_ok || grep -qx hotfix <<<"$labels" || wip_check "$issue"
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || die "not inside a git repository"
  main=${common%/.git}
  ! workflow_active "$main" || wf=true
  if [ "$wf" = true ]; then
    labels=$(workflow_labels_normalize "$main" "$labels")
    body=$(jq -r '.body // ""' <<<"$info")
    if ! target=$(workflow_ticket_base "$main" "$body" "$labels"); then
      workflow_flag "$slug" "$issue" needs-human "$target"
      die "$target: #$issue is needs-human"
    fi
    kind=${target#* }
    target=${target%% *}
    key=$(workflow_tracker_key "$body")
    pat=$(workflow_branch_pattern "$main")
    if [ -z "$key" ] && { [[ $pat == *'{key}'* ]] || [ "$(workflow_get commit.format "$main")" = ticket-prefix ]; }; then
      workflow_flag "$slug" "$issue" needs-info "the project's branch and commit format need a tracker key; add a \`Tracker: ABC-123\` line to the issue"
      die "#$issue has no \`Tracker: KEY-n\` line, which the project's branch and commit format need: it is needs-info"
    fi
  fi
  case $(sed -n 's/^type://p' <<<"$labels" | head -1) in
    bug) type=fix ;;
    task | chore | spike) type=chore ;;
    *) type=feat ;;
  esac
  name=$(slugify "$title")
  if [ "$wf" = true ]; then
    # The branch of an earlier start wins, whatever its slug.
    branch=$(workflow_find_branch "$main" "$issue") || branch=""
    if [ -z "$branch" ] && [ "$kind" = hotfix ]; then
      branch=$(workflow_get release.hotfix "$main")
      branch=${branch%\*}$issue${name:+-$name}
    fi
    [ -n "$branch" ] || branch=$(workflow_branch_name "$main" "$type" "$issue" "$name" "$key")
  else
    # The branch of an earlier start wins, whatever its slug.
    branch=$(git -C "$main" for-each-ref --format='%(refname:short)' "refs/heads/$type/$issue-*" | head -1)
    branch=${branch:-$type/$issue${name:+-$name}}
  fi
  [ -z "$cand" ] || branch=${branch%-b[0-9]}-b$cand
  existing=$(branch_worktree "$main" "$branch")
  if [ -n "$existing" ]; then
    path=$existing
    [ -z "$base_ref" ] || ignored="base $base_ref ignored: the branch $branch exists"
  else
    created=true
    path=$(worktree_path "$main" "$issue${cand:+-b$cand}")
    [ ! -e "$path" ] || die "$path exists and is not the worktree of $branch"
    remote=""
    if ! git -C "$main" show-ref -q --verify "refs/heads/$branch"; then
      git -C "$main" fetch -q origin 2>/dev/null || true
      if [ -n "$cand" ]; then
        git -C "$main" show-ref -q --verify "refs/remotes/origin/$branch" && remote=$branch
      else
        remote=$(start_remote_branch "$main" "$issue" "$wf") || remote=""
      fi
    fi
    if [ -n "$remote" ]; then
      [ -z "$base_ref" ] || ignored="base $base_ref ignored: the branch $remote exists on origin"
      branch=$remote
      git -C "$main" worktree add -q --track -b "$branch" "$path" "origin/$branch" >/dev/null || die "cannot create the worktree"
    elif ! git -C "$main" show-ref -q --verify "refs/heads/$branch"; then
      if [ -n "$base_ref" ]; then
        git -C "$main" rev-parse -q --verify "origin/$base_ref^{commit}" >/dev/null ||
          git -C "$main" fetch -q origin "$base_ref" 2>/dev/null || true
        git -C "$main" rev-parse -q --verify "origin/$base_ref^{commit}" >/dev/null || die "the base origin/$base_ref does not exist: nothing was created"
        base=origin/$base_ref
        target=$base_ref
      elif [ "$wf" = true ]; then
        base=$(workflow_ref "$main" "$target") || die "the branch $target of the project's workflow does not exist: cannot start $branch from it"
      else
        base=$(start_base "$main") || die "no default branch to start $branch from"
      fi
      git -C "$main" worktree add -q --no-track -b "$branch" "$path" "$base" >/dev/null || die "cannot create the worktree"
      # A stacked branch's red tests are computed against its parent (#875, red_base).
      [ -z "$base_ref" ] || git -C "$main" config "branch.$branch.senior-mode-base" "$base"
      fresh=true
    else
      [ -z "$base_ref" ] || ignored="base $base_ref ignored: the branch $branch exists"
      git -C "$main" worktree add -q "$path" "$branch" >/dev/null || die "cannot create the worktree"
    fi
  fi
  if [ "$wf" = true ]; then (cd "$main" && workflow_record_branch "$branch" "$issue"); fi
  echo "branch $branch"
  echo "worktree $path"
  if [ "$wf" = true ]; then echo "base $target"; elif [ "$fresh" = true ] && [ -n "$base_ref" ]; then echo "base $base"; fi
  [ -z "$ignored" ] || echo "$ignored"
  if [ "$created" = true ] || deps_missing "$path"; then
    while IFS=$'\t' read -r dir cmd; do
      echo "senior-mode: installing dependencies: $cmd" >&2
      (cd "$path/$dir" && bash -c "$cmd" </dev/null >&2) ||
        echo "senior-mode: could not install dependencies in $path/$dir; run: $cmd" >&2
    done < <(install_plan "$path")
  fi
  # The criteria of a feature or a fix become failing tests, the first commit of its new branch (#311). A project
  # with its own commit format (a detected workflow) writes its own commits.
  if [ "$fresh" = true ] && [ "$wf" != true ]; then
    case $(sed -n 's/^type://p' <<<"$labels" | head -1) in
      task | chore | spike | docs) ;;
      *) skeleton_commit "$issue" "$(jq -r '.body // ""' <<<"$info")" "$path" ;;
    esac
  fi
  item_set "$issue" Status "In progress"
  characterize_notice "$issue" "$( (item_get "$issue" Paths) 2>/dev/null || true)" "$path" || true
  (cd "$path" && lane_start "$issue") || true
  # A person opening the ticket sees the bar its Paths are held to (#483); a run session has it in its prompt.
  [ -n "${SENIOR_MODE_RUN:-}" ] || (cd "$path" && digest_tickets "$issue") || true
  cycle_start "$issue"
}

# The tools a ticket declares in its body (#632), one a line: the words of its `Needs: tool, tool` lines.
ticket_needs() {
  sed -nE 's/^Needs:[[:space:]]*(.*)$/\1/p' <<<"$1" | tr ', \t' '\n\n\n' | grep -E '^[A-Za-z0-9._+-]+$' || true
}

# senior-mode preflight <issue>...: what a ticket session needs before it works (#632), checked from where it runs: gh
# authenticated, a push of the current branch accepted (`git push --dry-run`) and every tool the tickets declare (`Needs:`)
# on the PATH. The first failure prints `failed: environment: <cause>` and fails; with SENIOR_MODE_RUN_OUTCOME set it is also
# the outcome of the session (a line `#<n> failed: ...` per ticket when there are several), so that it ends at once, before any
# code, instead of finding out at its last step.
preflight() {
  [ $# -gt 0 ] || usage
  local issue branch cause="" err body tool
  for issue; do [[ $issue =~ ^[1-9][0-9]*$ ]] || usage; done
  err=$(SENIOR_MODE_GH_TIMEOUT=${SENIOR_MODE_GH_TIMEOUT:-30} gh_bound auth status 2>&1) ||
    cause="gh cannot authenticate: $(grep -m1 . <<<"$err" || echo "gh auth status failed")"
  if [ -z "$cause" ]; then
    branch=$(git symbolic-ref -q --short HEAD) || cause="git has no branch checked out here, nothing to push"
  fi
  if [ -z "$cause" ]; then
    err=$(git_bound push --dry-run -q origin "HEAD:refs/heads/$branch" 2>&1) ||
      cause="git push to origin is refused for $branch: $(grep -m1 . <<<"$err" || echo "git push --dry-run failed")"
  fi
  if [ -z "$cause" ]; then
    for issue; do
      body=$(SENIOR_MODE_GH_TIMEOUT=${SENIOR_MODE_GH_TIMEOUT:-30} gh_bound issue view "$issue" --repo "$(repo_slug)" --json body --jq '.body // ""' 2>&1) ||
        { cause="cannot read #$issue: $(grep -m1 . <<<"$body")"; break; }
      while IFS= read -r tool; do
        command -v "$tool" >/dev/null 2>&1 || { cause="the tool $tool, declared by #$issue (Needs:), is not installed"; break 2; }
      done < <(ticket_needs "$body")
    done
  fi
  if [ -n "$cause" ]; then
    echo "failed: environment: $cause"
    if [ -n "${SENIOR_MODE_RUN_OUTCOME:-}" ]; then
      if [ $# -eq 1 ]; then
        echo "failed: environment: $cause"
      else
        for issue; do echo "#$issue failed: environment: $cause"; done
      fi | state_write "$SENIOR_MODE_RUN_OUTCOME"
    fi
    return 1
  fi
  echo "preflight ok"
}
