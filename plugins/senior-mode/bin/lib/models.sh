# shellcheck shell=bash
# The model routing table (#759, spec 330 §5.1, §5.2 and the static floors of §5.4): the rows of `models` of every layer
# and the plugin's own, the resolution of a role, size and type to one row, its explanation, and its validation.
# The launch of sessions does not read it yet (escalation, fallback and budgets: #762).
#
# A row matches a ticket when its `role` (absent or `*` is any), `size` and `type` (absent is any; one value or a list) fit.
# The row with the most dimensions that are not wildcards wins; among equal ones the highest layer (local, repository,
# organization, profile, plugin); among rows of one layer with as many dimensions but not the same ones (a role and a type
# against a role and a size) the later row wins, as the author ordered them; two rows of one layer that name the same
# dimensions and both match a ticket are a validation error.
#
# The layers are read one by one: the merge of the configuration replaces the whole `models` list of a lower layer.

# The built-in roles, sizes and ticket types that validation enumerates, besides the ones the rows name.
MODELS_ROLES='["architect","implementer","reviewer","test-author","security","integrator","scout","researcher","ops"]'
MODELS_SIZES='["S","M","L"]'
MODELS_TYPES='["feature","bug","task","chore","spike"]'

# The plugin's rows: what ADR 0004 gives each agent (agents/*.md) and ADR 0014's one retry of the implementer on Opus,
# with the catch-all for the roles that have no agent (`integrator`, a custom role).
MODELS_PLUGIN='[
  {"role": "architect", "model": "opus", "effort": "high"},
  {"role": "reviewer", "model": "opus", "effort": "high"},
  {"role": "security", "model": "opus", "effort": "high"},
  {"role": "implementer", "model": "sonnet", "effort": "medium", "escalate": [{"after": 1, "model": "opus", "effort": "high"}]},
  {"role": "researcher", "model": "sonnet", "effort": "medium"},
  {"role": "test-author", "model": "sonnet", "effort": "medium"},
  {"role": "scout", "model": "haiku", "effort": "low"},
  {"role": "ops", "model": "haiku", "effort": "low"},
  {"role": "*", "model": "sonnet", "effort": "medium"}
]'

# The jq definitions. A "layer list" is [{name, rows: [{i, row}]}], lowest first (the plugin, then the layers of the
# configuration); an entry is {layer, rank, index, row}.
# shellcheck disable=SC2016 # jq programs, not shell
MODELS_JQ='
def lst: if . == null then [] elif type == "array" then . else [.] end;
def inl($v): if . == null then true else lst | any(. == $v) end;
def mtier: if type != "string" then null else ascii_downcase | if test("haiku") then 1 elif test("sonnet") then 2 elif test("opus") then 3 else null end end;
def dims: [((.role // "*") != "*"), ((.size // null) != null), ((.type // null) != null)] | map(select(.)) | length;
def kinds: (if (.role // "*") != "*" then 4 else 0 end) + (if (.size // null) != null then 2 else 0 end) + (if (.type // null) != null then 1 else 0 end);
def dimnames: [(if (.role // "*") != "*" then "role" else empty end), (if (.size // null) != null then "size" else empty end), (if (.type // null) != null then "type" else empty end)];
def entries($L): [$L | to_entries[] | .key as $rank | .value as $l | $l.rows[] | {layer: $l.name, rank: $rank, index: .i, row: .row}];
def lbl: "\(.layer) models[\(.index)] \(.row | tojson)";
def tierof: .row.tier // (.row.model | mtier);
def pick($E; $rl; $sz; $ty):
  [$E[] | select(.row.model | type == "string")
    | select(((.row.role // "*") as $r | $r == "*" or $r == $rl) and (.row.size | inl($sz)) and (.row.type | inl($ty)))
    | . + {dims: (.row | dims), kinds: (.row | kinds)}]
  | sort_by([-.dims, -.rank, -.index]) as $s
  | {winner: ($s[0] // null), shadowed: $s[1:],
     tie: (if ($s | length) == 0 then null
           else ($s | map(select(.dims == $s[0].dims and .rank == $s[0].rank)) | group_by(.kinds) | map(select(length > 1)) | first // null) end)};
'

# The layer list of a configuration, with the blocking reviewer roles (spec 330 §4). $1: the layers of config_resolve, $2: its merged config.
models_layers() {
  jq -nc --argjson p "$MODELS_PLUGIN" --argjson l "$1" --argjson m "$2" '
    def rows: (.config.models? // []) | if type == "array" then to_entries | map(select(.value | type == "object") | {i: .key, row: .value}) else [] end;
    {layers: ([{name: "plugin", rows: ($p | to_entries | map({i: .key, row: .value}))}]
        + [$l[] | select(.name != "defaults") | {name, rows: rows}]),
     reviewers: [($m.roles? // {}) | if type == "object" then to_entries[] | select((.value | type) == "object"
        and .value.kind == "reviewer" and (.value.blocking // true) != false) | .key else empty end]}'
}

# The findings of the table, as {level, layer, path, message} lines: ties and the floors of every role, size and type.
# Nothing when no layer of the configuration has a row: the plugin's own rows stand as ADR 0004 gives them.
# $1 and $2: as models_layers.
# shellcheck disable=SC2016 # a jq program, not shell
models_findings() {
  models_layers "$1" "$2" | jq -c --argjson roles "$MODELS_ROLES" --argjson sizes "$MODELS_SIZES" --argjson types "$MODELS_TYPES" "$MODELS_JQ"'
    def none($x): if $x == "" then "none" else $x end;
    . as $in
    | if ([$in.layers[] | select(.name != "plugin") | .rows | length] | add // 0) == 0 then empty else
      entries($in.layers) as $E
      | ($roles + [$E[].row.role | strings | select(. != "*")] | unique) as $R
      | ($sizes + [$E[].row.size | lst[] | strings] | unique) as $Z
      | ($types + [$E[].row.type | lst[] | strings] | unique) as $T
      | (["reviewer", "security"] + $in.reviewers | unique) as $F
      # Two rows of one layer, the same dimensions, one ticket that both match.
      | ([$R[] as $r | ($Z + [""])[] as $z | ($T + [""])[] as $t | pick($E; $r; $z; $t) | .tie | select(. != null)
          | sort_by(.index) | {a: .[0], b: .[1]}] | unique_by([.a.layer, .a.index, .b.index])[]
        | {level: "error", layer: .a.layer, path: "models[\(.a.index)]",
           message: "two rows of the layer \(.a.layer) have the same dimensions (\(.a.row | dimnames | join(", "))) and both match one ticket: \(.a | lbl) and \(.b | lbl); make one more specific or drop one"}),
      # A model whose tier is unknown, and the floors of the reviewers against the implementer.
      ([($Z + [""])[] as $z | ($T + [""])[] as $t | pick($E; "implementer"; $z; $t).winner as $i | select($i != null)
        | $F[] as $f | pick($E; $f; $z; $t).winner as $v | select($v != null)
        | {f: $f, z: $z, t: $t, v: $v, i: $i}] as $pairs
      | ([$pairs[] | (.v, .i) | select(tierof == null)] | unique_by([.layer, .index])[]
          | {level: "error", layer: .layer, path: "models[\(.index)]",
             message: "the model \(.row.model) of \(. | lbl) has no known tier (haiku 1, sonnet 2, opus 3): declare `tier`, the floors compare the tier of the reviewers with the implementer'"'"'s"}),
        ([$pairs[] | select((.v | tierof) != null and (.i | tierof) != null)
          | select(.v.row.model == .i.row.model or (.v | tierof) < (.i | tierof))] | group_by([.f, .v.layer, .v.index, .i.layer, .i.index])[]
          | . as $g | $g[0] as $p
          | (if $p.v.rank >= $p.i.rank then $p.v else $p.i end) as $at
          | ([$g[].z] | unique | map(none(.))) as $zs | ([$g[].t] | unique) as $ts
          | {level: "error", layer: $at.layer, path: "models[\($at.index)]",
             message: "the model of `\($p.f)` (\($p.v | lbl)) must differ from the implementer'"'"'s (\($p.i | lbl)) and have a tier at least as high, but it is \(if $p.v.row.model == $p.i.row.model then "the same model" else "tier \($p.v | tierof) against \($p.i | tierof)" end), at size \($zs | join(", "))\(if ($ts | length) == (($T | length) + 1) then "" else ", type \($ts | map(none(.)) | join(", "))" end)"})) end'
}

# `model_resolve <role> <size> <type>`: the row that routes the ticket, as JSON: the row's keys and `layer`, `index` (in the
# layer's list) and `dimensions`. An empty size or type matches only the rows that do not name one. Fails on a tie
# (two rows of one layer with the same dimensions) and prints it on stderr.
# shellcheck disable=SC2016 # a jq program, not shell
model_resolve() {
  local res layers out
  [ $# -eq 3 ] || die "usage: model_resolve <role> <size> <type>"
  res=$(config_resolve) || return 1
  layers=$(models_layers "$(jq -c .layers <<<"$res")" "$(jq -c .merged <<<"$res")")
  out=$(jq -c --arg r "$1" --arg s "$2" --arg t "$3" "$MODELS_JQ"'entries(.layers) as $E | pick($E; $r; $s; $t)
    | if .tie != null then {tie: [.tie[] | lbl]}
      else .winner | .row + {layer, index, dimensions: (.row | dimnames)} end' <<<"$layers") || return 1
  if jq -e 'has("tie")' <<<"$out" >/dev/null 2>&1; then
    echo "senior-mode: models: two rows of one layer have the same dimensions and both match role $1, size ${2:-none}, type ${3:-none}: $(jq -r '.tie | join(" and ")' <<<"$out")" >&2
    return 1
  fi
  printf '%s\n' "$out"
}

# `config explain models.<role>.<size>.<type>`: the row that wins, then the rows that match and lose, with their layers.
# shellcheck disable=SC2016 # a jq program, not shell
models_explain() {
  local key=$1 res layers role size type rest
  rest=${key#models.}
  role=${rest%%.*}
  rest=${rest#*.}
  size=${rest%%.*}
  type=${rest#*.}
  res=$(config_resolve --validate)
  layers=$(models_layers "$(jq -c .layers <<<"$res")" "$(jq -c .merged <<<"$res")")
  jq -nr --arg k "$key" --arg r "$role" --arg s "$size" --arg t "$type" --argjson in "$layers" --argjson res "$res" "$MODELS_JQ"'
    def dn: .row | dimnames | if length == 0 then "no dimension" else join(", ") end;
    entries($in.layers) as $E | pick($E; $r; $s; $t) as $p | $p.winner as $w
    | "\($k) = \($w.row | tojson)",
      "winner: \($w.layer) models[\($w.index)] (\($w | dn))",
      (if ($p.shadowed | length) == 0 then "no other row matches"
       else "shadowed rows, from the closest:",
         ($p.shadowed[] | . as $x | "  \($x.layer) models[\($x.index)] \($x.row | tojson)  shadowed by \($w.layer) models[\($w.index)]: "
           + (if $x.dims < $w.dims then "fewer dimensions (\($x | dn) against \($w | dn))"
              elif $x.rank < $w.rank then "lower layer (\($x.layer) under \($w.layer))"
              elif $x.kinds != $w.kinds then "an earlier row of the layer with as many dimensions: the later row wins"
              else "the same dimensions in one layer: a tie, config validate refuses it" end)) end),
      "why: the row with the most dimensions (role, size, type) wins, then the highest layer (local, repository, organization, profile, plugin), then the later row of a layer",
      ($res.findings[] | select(.level == "error" and (.path | startswith("models"))) | "note: the config is invalid: \(.path): \(.message)")'
}
