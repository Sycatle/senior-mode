# shellcheck shell=bash
# The model routing table (#759, spec 330 §5.1, §5.2 and the static floors of §5.4): the rows of `models` of every layer
# and the plugin's own, the resolution of a role, size and type to one row, its explanation, and its validation.
# The launch of sessions reads it (#762, spec 330 §5.3, §5.4 and §5.6): the model of a session, the escalation, the fallback
# and the budget of its row, the floors again, and a model the CLI rejects.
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
  models_layers "$1" "$2" | jq -c --slurpfile prices "$LIB/prices.json" --argjson roles "$MODELS_ROLES" --argjson sizes "$MODELS_SIZES" --argjson types "$MODELS_TYPES" "$MODELS_JQ"'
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
             message: "the model of `\($p.f)` (\($p.v | lbl)) must differ from the implementer'"'"'s (\($p.i | lbl)) and have a tier at least as high, but it is \(if $p.v.row.model == $p.i.row.model then "the same model" else "tier \($p.v | tierof) against \($p.i | tierof)" end), at size \($zs | join(", "))\(if ($ts | length) == (($T | length) + 1) then "" else ", type \($ts | map(none(.)) | join(", "))" end)"})),
      # A cost budget on a model that has no price cannot be enforced (the ledger has no dollars for it): sessions and minutes still are.
      ($prices[0].perMTok | keys) as $priced
      | ($E[] | select(.layer != "plugin" and ((.row.budget.cost? // null) | type) == "number" and (.row.model | strings) != null)
        | select(. as $e | any($priced[]; . == $e.row.model or . == "claude-\($e.row.model)" or startswith("claude-\($e.row.model)-")) | not)
        | {level: "warning", layer: .layer, path: "models[\(.index)]",
           message: "the model \(.row.model) of \(. | lbl) has no price: budget.cost is not enforced (budget.sessions and budget.minutes are)"}) end'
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

# --- The launch of a session (#762) ---------------------------------------------------------------------------------------
# A row of the plugin's layer does not choose a model: the caller's own choice (ADR 0004 and 0014, `today`) stands, so that with
# no `models` key every session runs as it did. Only a row of a layer above it does. Counts live in the run dir, `<n>.<kind>.<role>`.

# The CLI's words for a model it rejects (spec 330 §5.6).
MODELS_REJECT_RE='issue with the selected model|model_not_found'

# The role of the session of ticket $1 as the routing table names it: the ticket session is the implementer, a framing session the architect's.
model_role() {
  case ${RUN_ROLE[$1]:-ticket} in
    ticket) echo implementer ;;
    framer) echo architect ;;
    *) echo "${RUN_ROLE[$1]}" ;;
  esac
}

# Does a layer above the plugin's have a row of `models`?
models_any() {
  config_resolve | jq -e '[.layers[] | select(.name != "defaults") | (.config.models? // []) | if type == "array" then length else 0 end] | add > 0' >/dev/null 2>&1
}

# The type of ticket $1 (feature, bug...), read once from its `type:` label, and only when a row names a type. Nothing otherwise.
model_type() {
  local f=$RUN_DIR/$1.type t
  config_resolve | jq -e 'any(.layers[]; (.config.models? // []) | if type == "array" then any(.[]?; type == "object" and (.type // null) != null) else false end)' >/dev/null 2>&1 || return 0
  if [ ! -e "$f" ]; then
    t=$(gh_retry issue view "$1" --repo "$RUN_SLUG" --json labels --jq '[.labels[].name | select(startswith("type:")) | ltrimstr("type:")][0] // ""' 2>/dev/null) || t=""
    state_put "$f" "$t"
  fi
  cat "$f"
}

# `models_plugin_row <role> <size> <type>`: the role's row among the plugin's own, as model_resolve prints it.
# shellcheck disable=SC2016 # a jq program, not shell
models_plugin_row() {
  jq -nc --argjson p "$MODELS_PLUGIN" --arg r "$1" --arg s "$2" --arg t "$3" "$MODELS_JQ"'
    [{name: "plugin", rows: ($p | to_entries | map({i: .key, row: .value}))}] as $L
    | pick(entries($L); $r; $s; $t).winner | .row + {layer, index, dimensions: (.row | dimnames)}'
}

# `model_row <n> <role>`: the row that routes the role on ticket $1 (model_resolve), the plugin's default row once the CLI
# rejected the role's row on that ticket.
model_row() {
  local size type
  size=$(run_size "$1")
  type=$(model_type "$1")
  if [ -e "$RUN_DIR/$1.rejected.$2" ]; then models_plugin_row "$2" "$size" "$type"; else model_resolve "$2" "$size" "$type"; fi
}

# `model_configured <n> <role>`: the model of a row that a layer above the plugin's sets for the role on ticket $1. Fails with none.
model_configured() {
  local row
  row=$(model_row "$1" "$2" 2>/dev/null) || return 1
  jq -e '.layer != "plugin"' <<<"$row" >/dev/null || return 1
  jq -r .model <<<"$row"
}

# The counts of the role on the ticket: `model_count <n> <role> <kind>` (fails: ticket-class failed sessions; sessions: sessions
# that were not the resumption of a transient end) and `model_count_add`.
model_count() { state_num "$RUN_DIR/$1.$3.$2"; }
model_count_add() { state_update state_counter_add "$RUN_DIR/$1.$3.$2" >/dev/null || true; }

# The transient ends in a row of sessions on model $1, across tickets (`fallback-<model>` in the serve dir): `model_streak`,
# `model_streak_add` and, once a session on that model ended for its ticket's own reasons, `model_streak_reset`.
model_streak_file() { [[ $1 =~ ^[a-z0-9.-]+$ ]] && printf '%s/fallback-%s' "$(ledger_dir)" "$1"; }
model_streak() { local f; f=$(model_streak_file "$1") && state_num "$f" || echo 0; }
model_streak_add() { local f; f=$(model_streak_file "$1") && { state_update state_counter_add "$f" >/dev/null || true; }; return 0; }
model_streak_reset() { local f; f=$(model_streak_file "$1") && [ -e "$f" ] && rm -f "$f"; return 0; }

# The escalation step of a row after $2 failed sessions: `model|effort`, the last step whose `after` is reached and that does not
# lower the tier. Nothing when none. $1 the row.
# shellcheck disable=SC2016 # a jq program, not shell
model_step() {
  jq -r --argjson f "$2" "$MODELS_JQ"'. as $row
    | def t: .tier // (.model | mtier);
    [(.escalate // [])[] | select(.after <= $f and ((t) == null or ($row | t) == null or (t) >= ($row | t)))] | sort_by(.after) | last // empty
    | "\(.model)|\(.effort // "")"' <<<"$1"
}

# `model_pick <n> <today>`: the model of the next session of ticket $1 when its caller would have chosen $2. Sets MODEL_PICK, MODEL_EFFORT
# (the row's `--effort`, none for the plugin's row) and MODEL_MINUTES (`budget.minutes`). A row of a layer above the plugin's gives
# its model, then the step of its `escalate` that the ticket's failed sessions reached (not under autonomy.escalate: false), then
# its `fallback` when the model ended transient serve.fallbackAfter times in a row and the ticket is one of those that ended so.
model_pick() {
  local n=$1 role row step fb after
  MODEL_PICK=$2 MODEL_EFFORT="" MODEL_MINUTES=""
  role=$(model_role "$n")
  row=$(model_row "$n" "$role" 2>/dev/null) || return 0
  MODEL_MINUTES=$(jq -r '.budget.minutes // empty' <<<"$row")
  jq -e '.layer != "plugin"' <<<"$row" >/dev/null || return 0
  MODEL_PICK=$(jq -r .model <<<"$row")
  MODEL_EFFORT=$(jq -r '.effort // empty' <<<"$row")
  if [ "${RUN_ESCALATE:-true}" = true ] && step=$(model_step "$row" "$(model_count "$n" "$role" fails)") && [ -n "$step" ]; then
    MODEL_PICK=${step%%|*}
    [ -z "${step#*|}" ] || MODEL_EFFORT=${step#*|}
  fi
  fb=$(jq -r '.fallback.model // empty' <<<"$row")
  after=$(config_get serve.fallbackAfter)
  if [ -n "$fb" ] && [ "$(model_streak "$MODEL_PICK")" -ge "$after" ] && [ "$(state_num "$RUN_DIR/$n.transient")" -gt 0 ]; then
    echo "#$n: fallback: $MODEL_PICK ended on a transient error $(model_streak "$MODEL_PICK") times in a row; this session runs on $fb" >&2
    MODEL_PICK=$fb
    MODEL_EFFORT=$(jq -r '.fallback.effort // empty' <<<"$row")
  fi
}

# `model_retry <n>`: a ticket session just failed as the ticket's: counted, then, unless autonomy.escalate is false, does the
# ticket go on? It does on the step its failures reached when that is not the model that just failed, or on the same model while a
# later step is still to come. Sets MODEL_NEXT; fails when the ticket is given up. The plugin's implementer row is ADR 0014: one retry on Opus.
# shellcheck disable=SC2016 # a jq program, not shell
model_retry() {
  local n=$1 role row fails
  role=$(model_role "$n")
  model_count_add "$n" "$role" fails
  [ "${RUN_ESCALATE:-}" = true ] || return 1
  row=$(model_row "$n" "$role" 2>/dev/null) || return 1
  # A role the plugin's row has no escalation for keeps its one retry on Opus after a Sonnet session (ADR 0014).
  if [ "$role" != implementer ] && jq -e '.layer == "plugin"' <<<"$row" >/dev/null; then
    [ "${RUN_MODEL[$n]:-}" = sonnet ] || return 1
    MODEL_NEXT=opus
    return 0
  fi
  fails=$(model_count "$n" "$role" fails)
  MODEL_NEXT=$(jq -r --argjson f "$fails" --arg cur "${RUN_MODEL[$n]:-}" "$MODELS_JQ"'. as $row
    | def t: .tier // (.model | mtier);
    [(.escalate // [])[] | select((t) == null or ($row | t) == null or (t) >= ($row | t))] as $s
    | ([$s[] | select(.after <= $f)] | sort_by(.after) | last | .model // $row.model) as $next
    | if $next != $cur or any($s[]; .after > $f) then $next else empty end' <<<"$row") && [ -n "$MODEL_NEXT" ]
}

# `model_budget <n>`: prints why and fails when the budget of the row of the role on ticket $1 is used up: `sessions` (the sessions
# of the role on the ticket, transient ends not counted) or `cost` (API-equivalent dollars of the ledger, none known: not enforced).
# Checked between sessions.
model_budget() {
  local n=$1 role row lim have usd
  role=$(model_role "$n")
  row=$(model_row "$n" "$role" 2>/dev/null) || return 0
  jq -e '(.budget | type) == "object"' <<<"$row" >/dev/null || return 0
  lim=$(jq -r '.budget.sessions // empty' <<<"$row")
  if [ -n "$lim" ] && [ ! -e "$RUN_DIR/$n.retry" ] && [ ! -s "$RUN_DIR/$n.interrupted" ]; then
    have=$(model_count "$n" "$role" sessions)
    if [ "$have" -ge "$lim" ]; then
      echo "budget: $have of $lim sessions of the $role used on #$n (row $(jq -c . <<<"$row"))"
      return 1
    fi
  fi
  lim=$(jq -r '.budget.cost // empty' <<<"$row")
  if [ -n "$lim" ]; then
    usd=$(ledger_sum 0 "$n" "${RUN_ROLE[$n]:-ticket}" | jq -r '.usd // empty')
    if [ -n "$usd" ] && jq -ne --argjson u "$usd" --argjson l "$lim" '$u >= $l' >/dev/null; then
      echo "budget: $(printf '$%.2f' "$usd") of $(printf '$%.2f' "$lim") spent by the $role on #$n (row $(jq -c . <<<"$row"))"
      return 1
    fi
  fi
}

# `model_hold <n> <reason>`: the role of ticket $1 stops: needs-human with the reason (it begins with its cause, `budget` or
# `config`), the ticket back to Backlog unless the role is one that has no status of its own. Not a failure: RUN_FAILS stays.
model_hold() {
  local n=$1
  notify needs-human "$n" "$2"
  case ${RUN_ROLE[$n]:-ticket} in
    reviewer | integrator | framer) ;;
    *) (item_set "$n" Status Backlog) >/dev/null || echo "#$n: could not set the Status Backlog" >&2 ;;
  esac
  RUN_WAITING+=("#$n ${RUN_TITLE[$n]:-}: $2")
}

# The floors of §5.4 again for the role of ticket $1 that is about to launch: the reviewer's and the security's rows must differ from
# the implementer's and be of a tier at least as high, as `config validate` checks them for every size and type. Prints the reason and
# fails when one is not. Nothing is checked while no layer above the plugin's has a row.
# shellcheck disable=SC2016 # a jq program, not shell
model_floor() {
  local n=$1 role=$2 roles i f v why
  models_any || return 0
  case $role in
    reviewer | security) roles=$role ;;
    implementer) roles="reviewer security" ;;
    *) return 0 ;;
  esac
  i=$(model_row "$n" implementer 2>/dev/null) || return 0
  for f in $roles; do
    v=$(model_row "$n" "$f" 2>/dev/null) || continue
    why=$(jq -rn --arg f "$f" --argjson v "$v" --argjson i "$i" "$MODELS_JQ"'
      def t: .tier // (.model | mtier);
      if $v.model == $i.model or (($v | t) != null and ($i | t) != null and ($v | t) < ($i | t))
      then "config: the model of `\($f)` (\($v.layer) models[\($v.index)] \($v | tojson)) must differ from the implementer'"'"'s (\($i.layer) models[\($i.index)] \($i | tojson)) and have a tier at least as high"
      else empty end')
    if [ -n "$why" ]; then
      echo "$why"
      return 1
    fi
  done
  return 0
}

# `model_gate <n> <role>`: may the role of ticket $1 launch? When the floors are broken the launch is refused with the cause `config`:
# one `config` alert, once per ticket and role, and for a role that is not the implementer's the ticket is needs-human; the ticket
# of an implementer stays Ready. The refusal ends when the floors hold again. A floor broken by an invalid config is already
# alerted by serve_config_watch (#444): no second alert.
model_gate() {
  local n=$1 role=$2 why mark=$RUN_DIR/$1.confighold.$2
  if why=$(model_floor "$n" "$role"); then
    rm -f "$mark"
    return 0
  fi
  if [ ! -e "$mark" ]; then
    state_put "$mark" "$why"
    echo "#$n: the $role does not launch: $why" >&2
    [ -s "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/senior-mode/config.invalid" ] ||
      notify config "" "#$n: the $role does not launch: $why"
    [ "$role" = implementer ] || notify needs-human "$n" "$why"
  fi
  return 1
}

# A session of ticket $1 that the CLI rejected the model of ($2 its words): the role's plugin default row is used for the ticket from
# now on (model_row), and one alert names the row. Returns 1 when that cannot be: the default row is the one that was rejected, or it
# breaks a floor; the role is held and the ticket is needs-human with the cause `config`.
model_rejected() {
  local n=$1 why=$2 role row layer
  role=$(model_role "$n")
  row=$(model_row "$n" "$role" 2>/dev/null) || row='{}'
  layer=$(jq -r '.layer // "plugin"' <<<"$row")
  if [ "$layer" = plugin ]; then
    notify config "" "#$n: the CLI rejects the default row of the $role ($(jq -c . <<<"$row")): $why"
    model_hold "$n" "config: the CLI rejects the default model of the $role ($why)"
    return 1
  fi
  jq -nc --argjson t "$n" --arg r "$role" --argjson row "$row" --arg why "$why" '{ticket: $t, role: $r, model: $row.model, row: $row, why: $why}' |
    state_write "$RUN_DIR/$n.rejected.$role"
  echo "#$n: the CLI rejects the model of $(jq -c . <<<"$row"): $why; the default row of the $role is used for this ticket" >&2
  notify config "" "#$n: the CLI rejects the model $(jq -r .model <<<"$row") of the row $(jq -r '"\(.layer) models[\(.index)]"' <<<"$row") ($(jq -c . <<<"$row")): $why; the default row of the $role is used for this ticket"
  if why=$(model_floor "$n" "$role"); then return 0; fi
  notify config "" "#$n: the default row of the $role breaks a floor: $why"
  model_hold "$n" "$why"
  return 1
}

# The session of ticket $1 that just ended (plain `run`; serve classifies the end itself, serve_classify): did the CLI reject its
# model? Returns 0 when it did not; 1 when the ticket goes on with a session on the role's default row; 2 when it is held.
model_rejected_end() {
  local n=$1 text why
  [ ! -s "$RUN_DIR/$n.outcome" ] && [ "$(cat "$RUN_DIR/$n.exit" 2>/dev/null)" != 0 ] || return 0
  text=$({
    tail -c 8000 "$RUN_DIR/$n-${RUN_MODEL[$n]}.json" 2>/dev/null
    tail -c 8000 "$RUN_DIR/$n-${RUN_MODEL[$n]}.log" 2>/dev/null
  } || true)
  grep -qiE "$MODELS_REJECT_RE" <<<"$text" || return 0
  why=$(grep -iE "$MODELS_REJECT_RE" <<<"$text" | head -n 1 | cut -c1-200)
  model_rejected "$n" "$why" || return 2
  run_launch "$n" sonnet || return 2
  return 1
}
