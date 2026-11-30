# shellcheck shell=bash
# Custom roles (#770, spec 330 §4.1 and §4.2): the validation of the `roles` of every layer (the name, the trigger, the agent
# file read from the base branch, the tools of a reviewer) and `role_select`, the roles that a ticket and a diff select.
# Their sessions are not launched here yet. Definitions only: the schema (shape of a role) is walked by config.sh.

# The agents of the plugin: a role is never named as one (replacing one is an override file, #307).
ROLES_BUILTIN='["architect","implementer","ops","researcher","reviewer","scout","security","test-author"]'

# The value of the key $2 in the front matter of the agent file $1 (empty when the key or the front matter is absent).
roles_fm() {
  tr -d '\r' <<<"$1" | awk -v k="$2" '
    NR == 1 && $0 != "---" { exit }
    NR > 1 && $0 == "---" { exit }
    NR > 1 && index($0, k ":") == 1 { sub(/^[^:]*:[ \t]*/, ""); gsub(/^["\047]|["\047]$/, ""); print; exit }'
}

# Whether the agent file $1 opens with a front matter that it closes.
roles_has_fm() {
  tr -d '\r' <<<"$1" | awk 'NR == 1 { if ($0 != "---") exit 1; next } $0 == "---" { ok = 1; exit 0 } END { exit ok ? 0 : 1 }'
}

# One error finding of the role $2 of the layer $1, at its key $3 when there is one.
roles_err() {
  jq -nc --arg l "$1" --arg p "roles.$2${3:+.$3}" --arg m "$4" '{level: "error", layer: $l, path: $p, message: $m}'
}

# The findings of the roles of the layers $1 (config_resolve's), as {level, layer, path, message} lines. The schema has
# already read the shape of a role; this is what it cannot say: the name, a trigger, and the agent file.
# shellcheck disable=SC2016 # jq programs, not shell
roles_findings() {
  local entry layer name kind agent text k missing tools allowed bad
  local reviewer
  reviewer=$(roles_fm "$(<"$(plugin_root)/agents/reviewer.md")" tools)
  while IFS= read -r entry; do
    layer=$(jq -r .layer <<<"$entry")
    name=$(jq -r .name <<<"$entry")
    jq -c --argjson b "$ROLES_BUILTIN" '
      . as $e | .name as $n | .role as $r
      | def err($m): {level: "error", layer: $e.layer, path: "roles.\($n)", message: $m};
      (if ($n | test("^[a-z0-9-]+$") | not) then err("the name must match [a-z0-9-]+")
       elif ($b | index($n)) then err("\($n) is a built-in agent: replacing one is an override file (.claude/senior-mode/overrides), not a role")
       else empty end),
      (if $r.always == true or ([$r.when? | objects | (.paths, .labels, .sizes, .types) | arrays | select(length > 0)] | length) > 0 then empty
       else err("needs `when` with at least one of paths, labels, sizes and types, or `always: true`") end)' <<<"$entry"
    agent=$(jq -r '.role.agent // empty | strings' <<<"$entry")
    [ -n "$agent" ] || continue
    if ! [[ $agent =~ ^[A-Za-z0-9._/-]+$ ]] || [[ $agent == /* || $agent == *..* ]]; then
      roles_err "$layer" "$name" agent "$agent is not a path inside the repository"
      continue
    fi
    text=$(repo_read "$agent") || {
      roles_err "$layer" "$name" agent "$agent not found (the daemon reads the base branch)"
      continue
    }
    roles_has_fm "$text" || {
      roles_err "$layer" "$name" agent "$agent has no front matter (--- name, description and tools ---)"
      continue
    }
    missing=""
    for k in name description tools; do
      [ -n "$(roles_fm "$text" "$k")" ] || missing+="${missing:+, }$k"
    done
    if [ -n "$missing" ]; then
      roles_err "$layer" "$name" agent "$agent: front matter lacks $missing"
      continue
    fi
    kind=$(jq -r '.role.kind // empty' <<<"$entry")
    [ "$kind" = reviewer ] || continue
    tools=$(roles_fm "$text" tools)
    bad=$(jq -nr --arg t "$tools" --arg a "$reviewer" '
      def tl: gsub("^\\s*\\[|\\]\\s*$"; "") | [splits(",\\s*(?![^(]*\\))")] | map(gsub("^\\s+|\\s+$"; "") | gsub("^[\"\u0027]|[\"\u0027]$"; "")) | map(select(length > 0));
      def base: sub("\\(.*$"; "");
      ($a | tl | map(base)) as $ok | [$t | tl[] | select(base as $b | $ok | index($b) | not)] | join(", ")')
    [ -z "$bad" ] || roles_err "$layer" "$name" agent "$agent: a reviewer's tools can only narrow the built-in reviewer's ($reviewer), and it has $bad"
  done < <(jq -c '.[] | select(.name != "defaults") | .name as $l | (.config.roles? // {}) | select(type == "object")
    | to_entries[] | select(.value | type == "object") | {layer: $l, name: .key, role: .value}' <<<"$1")
  return 0
}

# `role_select <ticket> [<diff file>]...`: the roles that the ticket (JSON: size, labels, type, paths) and the files of the
# diff select, one JSON line each {name, kind, blocking, position, matched}, in the order of the configuration. `matched` are the
# dimensions of `when` that fit (`always` for a role with `always: true`). A pure function of its arguments and the config.
# The `paths` of a step before the work are matched against the ticket's Paths (globs: they may reach the role's), those of a
# reviewer or an after-implement step (the default) against the files of the diff, as `protected` reads them.
# shellcheck disable=SC2016 # a jq program, not shell
role_select() {
  [ $# -ge 1 ] || die "usage: role_select <ticket json> [<diff file>]..."
  local ticket=$1 cfg files entry globs pm p
  shift
  jq -e 'type == "object"' <<<"$ticket" >/dev/null 2>&1 || die "role_select: the ticket must be a JSON object {size, labels, type, paths}"
  files=$(printf '%s\n' "$@" | sed '/^$/d')
  cfg=$(config_effective) || return 1
  while IFS= read -r entry; do
    globs=$(jq -c '.when.paths? // [] | arrays' <<<"$entry")
    pm=null
    if [ "$globs" != "[]" ]; then
      pm=false
      if jq -e '.kind == "step" and .position == "before-implement"' <<<"$entry" >/dev/null; then
        while IFS= read -r p; do
          if ready_in_zone "$globs" "$p"; then
            pm=true
            break
          fi
        done < <(jq -r '.paths[]? | strings' <<<"$ticket")
      elif [ -n "$files" ] && [ -n "$(protected_match "$globs" <<<"$files")" ]; then
        pm=true
      fi
    fi
    jq -c --argjson t "$ticket" --argjson pm "$pm" '
      def w: .when | if type == "object" then . else {} end;
      . as $r
      | ([("paths", "labels", "sizes", "types") as $d | ($r | w | .[$d]) | select(type == "array" and length > 0) | {d: $d, v: .}]) as $dims
      | ($dims | map(. as $x | if $x.d == "paths" then $pm == true
          elif $x.d == "labels" then any(($t.labels // [])[]; . as $l | $x.v | any(. == $l))
          elif $x.d == "sizes" then $x.v | any(. == $t.size)
          else $x.v | any(. == $t.type) end)) as $hits
      | def out($m): {name, kind, blocking: (if $r.blocking == null then $r.kind == "reviewer" else $r.blocking end),
          position: (if $r.kind == "step" then ($r.position // "after-implement") else null end), matched: $m};
      if $r.always == true then out(["always"])
      elif ($dims | length) > 0 and ($hits | all) then out($dims | map(.d))
      else empty end' <<<"$entry"
  done < <(jq -c '(.roles // {}) | if type == "object" then to_entries[] | select(.value | type == "object") | .value + {name: .key} else empty end' <<<"$cfg")
}

# The `## Roles` block of a pull request body (spec 330 §4.2): the selected roles of `role_select` on stdin and the dimensions
# that matched, so that a review shows why a role ran. Nothing when no role is selected.
# shellcheck disable=SC2016 # a jq program, not shell
roles_block() {
  jq -rs 'if length == 0 then empty else "## Roles\n", (.[] | "- `\(.name)` (\(.kind)): \(.matched | join(", "))") end'
}
