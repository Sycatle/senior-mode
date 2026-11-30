# shellcheck shell=bash
# Event hooks (#746, spec 330 §3): the payload of an event (`event_build`, schema `schema/hook-event.v1.json`, frozen
# payloads in `schema/fixtures/v1/`), its durable write (`event_emit`), and the validation of the `hooks` of every layer
# (`hooks_findings`, run by `config validate`). The delivery of an event to a hook is not here yet. Definitions only.

EVENTS_ALL='["ticket.starting","ticket.started","pr.opened","review.finished","pr.merging","pr.merged","needs-human","daemon.alert","release.published"]'
# The events whose hooks may block the action (`block: true`, a `run` hook).
EVENTS_BLOCKING='["ticket.starting","pr.merging"]'
# The keys of `data`, by event. A payload carries these and no other: numbers, titles, labels, sizes, paths, URLs and
# `external`, never an issue or pull request body or a comment (ADR 0024).
EVENTS_DATA='{"ticket.starting":[],"ticket.started":["branch"],"pr.opened":["branch"],"review.finished":["verdict","round"],
  "pr.merging":["method"],"pr.merged":["method","sha"],"needs-human":["cause","reason"],"daemon.alert":["kind","message"],
  "release.published":["version","tag","url"]}'

# `event_id <event> <subject> <sequence>`: evt_ and 16 hex digits of the hash of the three, so that a replay of the same
# event for the same subject has the same id.
event_id() {
  printf 'evt_%s\n' "$(printf '%s\0%s\0%s' "$1" "$2" "$3" | sha256sum | cut -c1-16)"
}

# `event_build <event> <sequence> <input>`: the payload, as one JSON line. The input is JSON: `ticket` and `pr` as `gh`
# gives them (only the keys of a payload are kept, so a body or a comment goes nowhere) and `data`. The sequence tells
# two occurrences of an event for one subject apart (the round of a review, say); a replay passes the same one.
event_build() {
  local event=$1 seq=$2 input=$3 subject
  jq -e --arg ev "$event" 'index([$ev])' <<<"$EVENTS_ALL" >/dev/null || {
    echo "senior-mode: unknown event $event" >&2
    return 1
  }
  subject=$(jq -r '(.ticket.number? | numbers | "ticket:\(.)") // (.pr.number? | numbers | "pr:\(.)") // ""' <<<"$input") || return 1
  jq -nc --arg ev "$event" --arg id "$(event_id "$event" "$subject" "$seq")" --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg repo "$(repo_slug 2>/dev/null || true)" --arg worker "$(lease_worker)" --arg plugin "$(plugin_version)" \
    --argjson allowed "$EVENTS_DATA" --argjson in "$input" '
    {version: 1, event: $ev, id: $id, time: $time, repo: $repo, daemon: {worker: $worker, plugin: $plugin}}
    + (if ($in.ticket | type) == "object" then {ticket: ($in.ticket | {number, title: (.title // ""), size: (.size // ""),
        type: (.type // ""), milestone: (.milestone // ""), labels: [.labels[]? | if type == "object" then .name else . end | strings],
        paths: [.paths[]? | strings], url: (.url // ""), external: (.external == true)})} else {} end)
    + (if ($in.pr | type) == "object" then {pr: ($in.pr | {number, url: (.url // ""), head: (.head // ""), base: (.base // ""),
        external: (.external == true)})} else {} end)
    + {data: (($in.data // {}) | with_entries(select(.key as $k | $allowed[$ev] | index($k))))}'
}

# `event_emit <event> <sequence> <input>`: writes the payload to events/pending/<id>.json of the serve dir with
# state_write, then prints the id. It returns once the file is in place and runs no hook: the delivery drains the directory.
event_emit() {
  local payload id dir
  payload=$(event_build "$@") || return 1
  id=$(jq -r .id <<<"$payload")
  dir=${SERVE_DIR:-$(git rev-parse --path-format=absolute --git-common-dir)/senior-mode/serve}/events/pending
  mkdir -p "$dir" || return 1
  printf '%s\n' "$payload" | state_write "$dir/$id.json" || return 1
  printf '%s\n' "$id"
}

# Whether a part of the repository path $1 is a symlink, in the base branch when the daemon reads, else in the tree.
hooks_link() {
  local rel=$1 root base p="" part
  local -a parts
  root=$(git rev-parse --show-toplevel 2>/dev/null) || return 1
  IFS=/ read -ra parts <<<"$rel"
  for part in "${parts[@]}"; do
    p+="${p:+/}$part"
    if config_from_base && base=$(default_branch 2>/dev/null); then
      [ "$(git ls-tree "$base" -- "$p" 2>/dev/null | cut -c1-6)" != 120000 ] || return 0
    else
      [ ! -L "$root/$p" ] || return 0
    fi
  done
  return 1
}

# The findings of the hooks of the layers $1 (config_resolve's), as {level, layer, path, message} lines. The schema has
# already read the shape of a hook; this is what it cannot say: the names, the events, block, run or url, the path of a
# script, and a secret written in place of the name of a variable.
# shellcheck disable=SC2016 # jq programs, not shell
hooks_findings() {
  local entry layer hooks rel i label value kind k
  local -a kinds=() res=()
  # The patterns of the secret scan that read a value alone: tokens and credentialed URLs.
  if [ -f "$(plugin_root)/secret-patterns" ]; then
    while IFS=$'\t' read -r kind value; do
      kinds+=("$kind")
      res+=("$value")
    done < <(awk -F'\t' '$1 !~ /^#/ && ($2 == "token" || $2 == "url") { print $1 "\t" $3 }' "$(plugin_root)/secret-patterns")
  fi
  while IFS= read -r entry; do
    layer=$(jq -r .layer <<<"$entry")
    hooks=$(jq -c '.config.hooks? | objects // {}' <<<"$entry")
    jq -c --arg layer "$layer" --argjson ev "$EVENTS_ALL" --argjson bl "$EVENTS_BLOCKING" '
      ((.on? | arrays) // []) as $on
      | def err($p; $m): {level: "error", layer: $layer, path: $p, message: $m};
        (.env? | arrays | to_entries[] | select((.value | type) == "string" and (.value | test("^[A-Za-z_][A-Za-z0-9_]*$") | not))
          | err("hooks.env[\(.key)]"; "must be the name of an environment variable")),
        (range(0; $on | length) as $i | $on[$i] | select(type == "object") | . as $h
          | (if (.name | type) == "string" and (.name | length) > 0 then .name else "hooks.on[\($i)]" end) as $n
          | "hooks.on[\($i)]" as $p
          | def herr($m): err($p; "hook \($n): \($m)");
            ([range(0; $i) as $k | select(($on[$k] | type) == "object" and $on[$k].name? == $h.name) | $k][0]) as $dup
            | (if (.name | type) == "string" and $dup != null then herr("the name is already used by hooks.on[\($dup)]") else empty end),
              ((if (.event | type) == "string" then [.event] elif (.event | type) == "array" then [.event[] | strings] else [] end) as $evs
               | ($evs[] | select(. as $x | $ev | index([$x]) | not) | herr("unknown event \(tojson)")),
                 (if .block == true then
                    (([$evs[] | select(. as $x | $bl | index([$x]) | not)][0]) as $nb
                     | if $nb != null then herr("block is only for ticket.starting and pr.merging, not \($nb)") else empty end),
                    (if has("url") and (has("run") | not) then herr("block needs run, not url") else empty end)
                  else empty end)),
              (if ([has("run"), has("url")] | map(select(.)) | length) != 1 then herr("exactly one of run and url") else empty end),
              (if (.run | type) == "string" and ((.run | test("^\\.claude/senior-mode/hooks/[A-Za-z0-9._/-]+$") | not) or (.run | contains(".."))) then
                 err("\($p).run"; "hook \($n): \(.run | tojson) is not a path under .claude/senior-mode/hooks/ (no .., no absolute path)")
               else empty end),
              (if (.secretEnv | type) == "string" and (.secretEnv | test("^[A-Za-z_][A-Za-z0-9_]*$") | not) then
                 err("\($p).secretEnv"; "hook \($n): must be the name of an environment variable")
               else empty end))' <<<"$hooks"
    # A well-formed `run` path still must not go through a symlink (in the base branch when the daemon reads).
    while IFS=$'\t' read -r i label rel; do
      ! hooks_link "$rel" || jq -nc --arg l "$layer" --arg p "hooks.on[$i].run" --arg m "hook $label: $rel goes through a symlink" \
        '{level: "error", layer: $l, path: $p, message: $m}'
    done < <(jq -r '(.on? | arrays) // [] | to_entries[] | select((.value | type) == "object" and (.value.run | type) == "string"
      and (.value.run | test("^\\.claude/senior-mode/hooks/[A-Za-z0-9._/-]+$")) and (.value.run | contains("..") | not))
      | [.key, (.value.name // "hooks.on[\(.key)]"), .value.run] | @tsv' <<<"$hooks")
    # A string that looks like a secret. The value is never said.
    [ "${#res[@]}" -gt 0 ] || continue
    while IFS=$'\x1f' read -r rel label value; do
      for k in "${!res[@]}"; do
        grep -qE -- "${res[$k]}" <<<"$value" || continue
        jq -nc --arg l "$layer" --arg p "$rel" --arg k "${kinds[$k]}" --arg n "$label" \
          '{level: "error", layer: $l, path: $p, message: "\(if $n != "" then "hook \($n): " else "" end)looks like a \($k): name an environment variable (hooks.env, secretEnv) and keep the value out of the config"}'
        break
      done
    done < <(jq -r '. as $h | paths(type == "string") as $p
      | [("hooks" + ($p | map(if type == "number" then "[\(.)]" else ".\(.)" end) | join(""))),
         (if $p[0] == "on" and ($p[1] | type) == "number" then ($h.on[$p[1]].name? // "" | strings) else "" end), ($h | getpath($p))] | join("\u001f")' <<<"$hooks")
  done < <(jq -c '.[] | select(.name != "defaults") | {layer: .name, config: (.config // {})}' <<<"$1")
  return 0
}
