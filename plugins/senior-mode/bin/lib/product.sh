# shellcheck shell=bash
# The served set of a Project (spec 329 §3, ADR 0024, #451): the repositories a daemon may start, review or merge in. A Project can
# list an issue of any repository its editors can read, so a repository is served only when it has a non-archived item on the
# Project, its owner is the Project's, its own config names this Project (the handshake) and it passes serve.include and
# serve.exclude. Computed from GitHub at each call, with no clone.

# The repositories of the Project's items, a page of 100 at a time; an item of a draft issue has no repository.
# shellcheck disable=SC2016 # a GraphQL query, not shell
PRODUCT_ITEMS_QUERY='query ServedItems($project: ID!, $after: String) {
  node(id: $project) { ... on ProjectV2 { items(first: 100, after: $after) { pageInfo { hasNextPage endCursor }
    nodes { isArchived content { ... on Issue { repository { nameWithOwner isArchived } } ... on PullRequest { repository { nameWithOwner isArchived } } } } } } }
}'

# Repositories whose config is read in one GraphQL call.
PRODUCT_CHUNK=25

# The repositories that have an item on the Project $1, as a JSON array of {repository, archived}, unique. Fails when GitHub does
# not answer.
product_repositories() {
  local page="" pages="[]" after="" more=true count=0 err
  while [ "$more" = true ]; do
    page=$(jq -nc --arg q "$PRODUCT_ITEMS_QUERY" --arg p "$1" --arg a "$after" '{query: $q, variables: ({project: $p}
      + (if $a == "" then {} else {after: $a} end))}' | gh_retry api graphql --input -) || return 1
    err=$(jq -r '.errors[0].message // empty' <<<"$page" 2>/dev/null) || return 1
    [ -z "$err" ] || { echo "senior-mode: GitHub refused the served set query: $err" >&2; return 1; }
    pages=$(jq -c --argjson p "$page" '. + [$p]' <<<"$pages") || return 1
    more=$(jq -r '.data.node.items.pageInfo.hasNextPage // false' <<<"$page")
    after=$(jq -r '.data.node.items.pageInfo.endCursor // empty' <<<"$page")
    count=$((count + 1))
    [ "$count" -lt 20 ] || break
  done
  jq -c '[.[].data.node.items.nodes[] | select((.isArchived // false) | not) | .content.repository | select(. != null)
    | {repository: .nameWithOwner, archived: (.isArchived // false)}] | unique_by(.repository)' <<<"$pages"
}

# The text of .claude/senior-mode.json on the default branch of each repository of $1 (a JSON array of owner/name), as an
# object owner/name -> text, null for a repository without one. Batched: $PRODUCT_CHUNK repositories per call. Fails when
# GitHub does not answer.
product_configs() {
  local slugs=$1 total i=0 chunk page err out="{}"
  total=$(jq 'length' <<<"$slugs")
  while [ "$i" -lt "$total" ]; do
    chunk=$(jq -c --argjson i "$i" --argjson n "$PRODUCT_CHUNK" '.[$i:$i + $n]' <<<"$slugs")
    # shellcheck disable=SC2016 # a jq program that writes a GraphQL query
    page=$(jq -nc --argjson s "$chunk" '[range(0; $s | length)] as $r
      | {query: ("query ServedAdoption(" + ($r | map("$o\(.): String!, $n\(.): String!") | join(", ")) + ") { "
          + ($r | map("r\(.): repository(owner: $o\(.), name: $n\(.)) { object(expression: \"HEAD:.claude/senior-mode.json\") { ... on Blob { text } } }") | join(" ")) + " }"),
         variables: ($r | map({("o\(.)"): ($s[.] | split("/")[0]), ("n\(.)"): ($s[.] | split("/")[1:] | join("/"))}) | add)}' |
      gh_retry api graphql --input -) || return 1
    err=$(jq -r '.errors[0].message // empty' <<<"$page" 2>/dev/null) || return 1
    [ -z "$err" ] || { echo "senior-mode: GitHub refused the served set query: $err" >&2; return 1; }
    out=$(jq -c --argjson c "$chunk" --argjson p "$page" '. + ([range(0; $c | length)] | map({key: $c[.], value: ($p.data["r\(.)"].object.text // null)}) | from_entries)' <<<"$out") || return 1
    i=$((i + PRODUCT_CHUNK))
  done
  printf '%s\n' "$out"
}

# The served set of the Project of this repository, as {served: [owner/name], unserved: [{repository, reason}]}, both sorted.
# A repository that fails serve.include or serve.exclude is in neither (silent); one that fails the others is unserved, with the
# first of `foreign owner`, `archived`, `not adopted` (no config on its default branch, or none that names a Project) and `names
# another Project`. Fails when GitHub does not answer.
# shellcheck disable=SC2016 # jq programs, not shell
product_served() {
  local file project owner include exclude repos step configs
  file=$(config_file) || return 1
  project=$(jq -r '.project.id // empty' "$file")
  [ -n "$project" ] || die "no Project in .claude/senior-mode.json; run /senior-mode:setup"
  owner=$(jq -r '.project.owner // empty' "$file")
  [ -n "$owner" ] || owner=$(repo_slug)
  owner=${owner%%/*}
  include=$(config_get serve.include) || return 1
  exclude=$(config_get serve.exclude) || return 1
  repos=$(product_repositories "$project") || return 1
  step=$(jq -c --arg owner "$owner" --argjson inc "$include" --argjson exc "$exclude" '
    def glob: gsub("(?<c>[.+^$(){}|\\[\\]\\\\])"; "\\" + .c) | gsub("\\*"; ".*") | gsub("\\?"; ".") | "^" + . + "$";
    def matches($gs): . as $r | any($gs[]; . as $g | $r | test($g | glob; "i"));
    [.[] | select(.repository | (matches($inc) and (matches($exc) | not)))]
    | {unserved: ([.[] | select((.repository | split("/")[0] | ascii_downcase) != ($owner | ascii_downcase)) | {repository, reason: "foreign owner"}]
        + [.[] | select((.repository | split("/")[0] | ascii_downcase) == ($owner | ascii_downcase) and .archived) | {repository, reason: "archived"}]),
       check: [.[] | select((.repository | split("/")[0] | ascii_downcase) == ($owner | ascii_downcase) and (.archived | not)) | .repository]}' <<<"$repos") || return 1
  configs=$(product_configs "$(jq -c .check <<<"$step")") || return 1
  jq -nc --argjson s "$step" --argjson c "$configs" --arg project "$project" '
    ([$s.check[] | . as $r | ($c[$r] | if . == null then null else (try fromjson catch null) end) as $cfg
      | ($cfg | if type == "object" then (try (.project.id // "") catch "") else "" end) as $id
      | if $id == "" then {repository: $r, reason: "not adopted"}
        elif $id != $project then {repository: $r, reason: "names another Project"}
        else {repository: $r} end]) as $checked
    | {served: ([$checked[] | select(.reason == null) | .repository] | sort),
       unserved: (($s.unserved + [$checked[] | select(.reason != null)]) | sort_by(.repository))}'
}

# Text of a ticket of another repository of the Project that reaches a briefing (spec 329 §3): its author must pass `trusted`
# (TRUST_DEF, ADR 0024) with the association of its own repository, else only its ref is kept and `omitted` says so. Input: a
# GraphQL issue node {number, title, state, authorAssociation, labels, repository}; $slug is this repository. It prints nothing
# for a ticket of this repository. `plain` keeps one line of 200 characters.
# shellcheck disable=SC2016 # a jq program, not shell
PRODUCT_SIBLING_DEF='def foreign($slug): ((.repository.nameWithOwner // $slug) | ascii_downcase) != ($slug | ascii_downcase);
  def sibling($slug): select(foreign($slug))
  | {ref: "\(.repository.nameWithOwner)#\(.number)", title: (.title // ""), assoc: .authorAssociation, labels: [.labels.nodes[]?.name]}
  | if trusted then {ref, title: (.title | gsub("[[:cntrl:]]"; " ") | .[:200])} else {ref, omitted: true} end;'
