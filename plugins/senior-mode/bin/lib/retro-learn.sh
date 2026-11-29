# shellcheck shell=bash
# What `retro` learns from failures (#364, spec 325 section 8.3): each ticket that needed a second review round, an
# escalation, a stuck stop or a revert gets one label `cause:<x>`, and a cause that repeats on the same paths or
# skill opens one improvement ticket aimed at it.

# The five causes, in the words of the labels.
RETRO_CAUSES='missing-context fuzzy-criterion fragile-test tool weak-model'

# The failures of the period and the causes that repeat. Input: the facts of `retro` (done, runs, reopened, since,
# until). $h is the history, $b the board, $repeat the number of tickets that makes a cause repeat. Prints
# {failures: [{number, title, signals, evidence, cause, labelled, paths, areas}], groups: [{cause, area, tickets}]}.
# A signal is a second review round (a merged pull request with a review after a changes-requested one), an
# escalation, a stuck stop (a run that failed, an outgrown one is a size matter), or a revert (a reopened ticket, a
# merged pull request titled Revert). The cause is read from the words of the evidence, in this order: tool, then
# fragile-test, fuzzy-criterion, missing-context; with none of them, a run that escalated or got stuck is weak-model
# and the rest is fuzzy-criterion. A cause label already on the ticket stays: a human may have corrected it.
# An area is a glob of the Paths field of the ticket, or skill:<name> for a path under skills/<name>/.
# shellcheck disable=SC2016 # a jq program, not shell
RETRO_FAILURES_JQ='def branch_ticket: [capture($ENV.SENIOR_MODE_BRANCH_RE // "^[a-z]+/(?<n>[0-9]+)(-|$)") | .n | tonumber] | first;
  def excerpt: gsub("\\s+"; " ") | gsub("^ | $"; "") | .[:160];
  def classify($sig; $text):
    ($text | ascii_downcase) as $t
    | if ($t | test("\\b(gh|git|npm|pnpm|cli|hook|sandbox|permission|network|rate limit|credentials|environment|install|auth|command not found)\\b")) then "tool"
      elif ($t | test("flak|intermittent|non-?determin|race condition|snapshot|timing|order-dependent")) then "fragile-test"
      elif ($t | test("criteri|ambigu|unclear|requirement|misread|misunderst|not what|wrong behavio|intent|scope")) then "fuzzy-criterion"
      elif ($t | test("context|convention|pitfall|did not know|unaware|already exists|legacy|undocumented|\\bdocs?\\b|knowledge")) then "missing-context"
      elif ($sig | index("escalated") or index("stuck")) then "weak-model"
      else "fuzzy-criterion" end;
  . as $d | ($d.until // "9999") as $until | $h.data.repository.pullRequests.nodes as $prs
  | ($b.items | map({key: (.number | tostring), value: .}) | from_entries) as $byn
  | ([$prs[] | select(.mergedAt >= $d.since and .mergedAt < $until) | . as $p | ($p.headRefName | branch_ticket) as $n | select($n != null)
        | $p.reviews.nodes as $r | ([$r | to_entries[] | select(.value.state == "CHANGES_REQUESTED") | .key] | first) as $i
        | select($i != null and ($r | length) > $i + 1)
        | {number: $n, signal: "second-review",
           line: "pull request #\($p.number) needed a second review round after changes requested by \($r[$i].author.login // "someone")",
           text: ($r[$i].bodyText // "" | excerpt)}]
     + [$prs[] | select(.mergedAt >= $d.since and .mergedAt < $until and (.title | test("^revert"; "i")))
        | {number: (.headRefName | branch_ticket), signal: "revert", line: "pull request #\(.number) reverts", text: .title} | select(.number != null)]
     + [$d.runs.escalated[] | select(.ticket != null) | {number: .ticket, signal: "escalated", line: "escalated to a stronger model", text: (.reason // "")}]
     + [$d.runs.failed[] | select(.ticket != null and .outcome == "failed") | {number: .ticket, signal: "stuck", line: "stopped stuck", text: (.reason // "")}]
     + [$d.reopened[] | {number, signal: "revert", line: "reopened at \(.at)", text: ""}])
    | group_by(.number)
    | map(. as $g | $g[0].number as $n | ($byn[($n | tostring)] // {}) as $i
        | ($i.labels // [] | map(select(startswith("cause:")) | ltrimstr("cause:")) | map(select(IN("missing-context", "fuzzy-criterion", "fragile-test", "tool", "weak-model"))) | first) as $have
        | ([$g[].signal] | unique) as $sig
        | ($i.paths // "" | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""))) as $paths
        | {number: $n, title: ($i.title // ([$h.data.repository.issues.nodes[] | select(.number == $n) | .title] | first) // ""), signals: $sig,
           evidence: [$g[] | .line + (if .text == "" then "" else ": \"\(.text)\"" end)],
           cause: ($have // classify($sig; [$g[].text] | join(" "))), labelled: ($have != null), paths: $paths,
           areas: ($paths + [$paths[] | scan("skills/([^/*]+)") | "skill:" + .[0]] | unique)})
    | . as $f
  | {failures: $f,
     groups: ([$f[] | . as $x | $x.areas[] | {cause: $x.cause, area: ., number: $x.number}] | group_by([.cause, .area])
       | map({cause: .[0].cause, area: .[0].area, tickets: (map(.number) | unique)})
       | map(select((.tickets | length) >= $repeat)) | sort_by([-(.tickets | length), .cause, .area])
       | reduce .[] as $g ([]; if any(.[]; .cause == $g.cause and (($g.tickets - .tickets) | length) == 0) then . else . + [$g] end))}'

# What an improvement ticket proposes for a cause: the action, then its acceptance criterion. $1 cause, $2 area.
retro_proposal() {
  case $1 in
    missing-context)
      printf 'Write a note under `docs/knowledge/` (or an ADR) for `%s` with the facts the sessions lacked, `origin: retro`.\n\n- Given the note is written, when `senior-mode check` runs, then it passes and the note `paths` cover `%s`.\n' "$2" "$2" ;;
    fuzzy-criterion)
      printf 'Make the Definition of Ready stricter for tickets on `%s`: each criterion states an observable result, with its Given/When/Then, before `ready` accepts it.\n\n- Given a new ticket on `%s`, when it is framed, then each criterion states an observable result and `ready` accepts it.\n' "$2" "$2" ;;
    fragile-test)
      printf 'Fix or replace the tests behind the evidence on `%s`.\n\n- Given the tests of `%s` named in the evidence, when they run 10 times in a row, then they pass every time.\n' "$2" "$2" ;;
    tool)
      printf 'Fix the command, hook or permission that failed on `%s` (a CLI ticket).\n\n- Given the failure in the evidence, when the same step runs again on `%s`, then it succeeds or says what to do.\n' "$2" "$2" ;;
    *)
      printf 'Propose a `models` change for tickets on `%s`, as a pull request a human merges.\n\n- Given the tickets of the evidence, when the routing change is proposed, then it names the model and quotes the evidence.\n' "$2" ;;
  esac
}

# The body of the improvement ticket for the group $1 ({cause, area, tickets}) with the failures $2: the tickets and
# their evidence, the proposal, and the line `retro-cause: <cause> <area>` that tells a second pass it is filed.
retro_improvement_body() {
  local cause area
  cause=$(jq -r .cause <<<"$1")
  area=$(jq -r .area <<<"$1")
  printf '## Context\n\n`retro` saw the cause `%s` on %s tickets on `%s`: %s.\n\n## Evidence\n\n' "$cause" "$(jq '.tickets | length' <<<"$1")" "$area" \
    "$(jq -r '.tickets | map("#\(.)") | join(", ")' <<<"$1")"
  jq -r --argjson g "$1" '.[] | select(.number as $n | $g.tickets | index($n)) | "- #\(.number) \(.title): \(.evidence | join("; "))"' <<<"$2"
  printf '\n## Proposal\n\n'
  retro_proposal "$cause" "$area" | sed '/^- Given/,$d'
  printf '## Acceptance criteria\n\n'
  retro_proposal "$cause" "$area" | sed -n '/^- Given/,$p'
  printf '\nretro-cause: %s %s\n' "$cause" "$area"
}

# The label of each failure and the improvement tickets (#364). $1 the facts of `retro`, $2 the history, $3 the board,
# $4 the repository slug. Prints the facts with `failures` and `learning` ({labelled: [numbers labelled now],
# improvements: [{cause, area, tickets, issue, created}]}). A label or a ticket that cannot be written is said on stderr
# and never stops the retro; with nothing that failed, nothing is called.
retro_learn() {
  local data=$1 history=$2 board=$3 slug=$4 repeat out n cause open g marker found title body_file prio filed labelled="" improvements=""
  repeat=$(config_get retro.repeat)
  [[ $repeat =~ ^[1-9][0-9]*$ ]] || die "retro.repeat must be a positive whole number, not $repeat"
  out=$(jq -c --argjson h "$history" --slurpfile b <(printf '%s' "$board") --argjson repeat "$repeat" '$b[0] as $b | '"$RETRO_FAILURES_JQ" <<<"$data") || {
    echo "retro: could not read the failure causes" >&2
    printf '%s\n' "$data"
    return 0
  }
  while IFS=$'\t' read -r n cause; do
    [ -n "$n" ] || continue
    if gh_retry api "repos/$slug/issues/$n/labels" -f "labels[]=cause:$cause" >/dev/null; then
      labelled+="$n"$'\n'
    else
      echo "retro: could not label #$n cause:$cause" >&2
    fi
  done < <(jq -r '.failures[] | select(.labelled | not) | [.number, .cause] | @tsv' <<<"$out")
  if [ "$(jq '.groups | length' <<<"$out")" -gt 0 ]; then
    if open=$(gh_retry issue list --repo "$slug" --state open --limit 1000 --json number,title,body); then
      prio=$(jq -r '.project.fields.Priority.options // {} | keys_unsorted | (map(select(startswith("P2"))) + [last // empty]) | first // empty' "$(config_file)")
      while IFS= read -r g; do
        [ -n "$g" ] || continue
        cause=$(jq -r .cause <<<"$g")
        marker="retro-cause: $cause $(jq -r .area <<<"$g")"
        found=$(jq -r --arg m "$marker" 'first(.[] | select((.body // "") | split("\n") | index($m)) | .number) // empty' <<<"$open")
        if [ -n "$found" ]; then
          improvements+=$(jq -c --argjson n "$found" '. + {issue: $n, created: false}' <<<"$g")$'\n'
          continue
        fi
        title="chore(retro): fix repeated cause:$cause on $(jq -r .area <<<"$g")"
        body_file=$(mktemp)
        retro_improvement_body "$g" "$(jq -c .failures <<<"$out")" >"$body_file"
        if filed=$("$SELF" issue create --title "$title" --body-file "$body_file" --size S ${prio:+--priority "$prio"} --type task </dev/null); then
          improvements+=$(jq -c --argjson n "$(sed -nE 's/^#([0-9]+) .*/\1/p' <<<"$filed" | head -n 1)" '. + {issue: $n, created: true}' <<<"$g")$'\n'
        else
          echo "retro: could not file the improvement ticket for cause:$cause on $(jq -r .area <<<"$g")" >&2
        fi
        rm -f "$body_file"
      done < <(jq -c '.groups[]' <<<"$out")
    else
      echo "retro: could not read the open issues, no improvement ticket filed" >&2
    fi
  fi
  jq -c --argjson o "$out" --argjson l "$(printf '%s' "$labelled" | jq -Rsc 'split("\n") | map(select(. != "") | tonumber)')" \
    --argjson i "$(printf '%s' "$improvements" | jq -sc '.')" '. + {failures: $o.failures, learning: {labelled: $l, improvements: $i}}' <<<"$data"
}

# The failures and the improvement tickets in plain words, a jq program for the text report.
# shellcheck disable=SC2016 # a jq program, not shell
RETRO_LEARN_TEXT_JQ='.learning.labelled as $l
  | "Failure causes (\(.failures | length))",
    (if (.failures | length) == 0 then "  nothing" else
      (.failures[] | "  #\(.number)\(if .title == "" then "" else " " + .title end): cause:\(.cause) (\(.signals | join(", ")))\(if .labelled or (.number | IN($l[])) then "" else ", not labelled" end)",
        (.evidence[] | "    " + .)) end),
    (.learning.improvements[] | "  improvement: #\(.issue) \(if .created then "filed" else "already open" end) for cause:\(.cause) on \(.area) (\(.tickets | map("#\(.)") | join(", ")))")'

# --- Adaptive routing (#365, spec 325 section 8.3) ---------------------------------------------------------------
#
# From at least `retro.routing.minSessions` sessions of a role and a size, `retro` measures each model: the first-pass
# review rate (the share of its sessions whose pull request was approved with no changes requested) and the mean cost
# of a session. When another model of the same role and size, seen at least as often, does better by a margin, it opens
# or updates one pull request that edits `models` in .claude/senior-mode.json, with the figures in its body. The pull
# request is never merged by the daemon: its branch is not a ticket's (serve only reads <type>/<ticket>-...), it carries
# needs-human, and a human merges it. The reviewer never runs on the implementer's model, nor below its tier (#304).

# The branch of the routing pull request: one at a time, updated by the next retro.
RETRO_ROUTING_BRANCH=retro/routing

# The sessions of the ledger in [$since, $until): one per (ticket, role, time), on the model that wrote most, with its cost in
# USD (null when a model of the session has no price). Reads the lines of usage.jsonl on stdin.
# shellcheck disable=SC2016 # a jq program, not shell
ROUTING_SESSIONS_JQ='$prices[0] as $p
  | '"$USAGE_TOTAL_JQ"'
  [.[] | select(.at >= $since and .at < $until and .ticket != null)] | group_by([.ticket, .role, .at])
  | map(. as $g | total as $t | {ticket: $g[0].ticket, role: $g[0].role, at: $g[0].at, model: ($g | max_by(.output).model),
      usd: (if ($t.unpriced | length) > 0 then null else $t.usd end)})'

# The models, per role and size, of the sessions that have a merged pull request in [$since, $until). Input: {sessions, prs
# (the merged pull requests of the history, with their reviews), sizes ({"<ticket>": "M"})}. A session is first-pass when
# it is the last of its role on the ticket (an earlier one was retried or escalated) and the pull request was approved
# with no review that asked for changes. The role `ticket` is the implementer. Prints [{role, size, judged, models: [{model
# (the family: haiku, sonnet, opus, else as written), n, firstPass, cost (mean USD, null with no price)}]}]; only the
# implementer is judged by the review of its pull request.
# shellcheck disable=SC2016 # a jq program, not shell
ROUTING_STATS_JQ='def branch_ticket: [capture($ENV.SENIOR_MODE_BRANCH_RE // "^[a-z]+/(?<n>[0-9]+)(-|$)") | .n | tonumber] | first;
  def fam: ascii_downcase | if test("haiku") then "haiku" elif test("sonnet") then "sonnet" elif test("opus") then "opus" else . end;
  . as $d
  | ([$d.prs[] | select(.mergedAt >= $since and .mergedAt < $until)
      | {n: (.headRefName | branch_ticket), ok: ([(.reviews.nodes // [])[].state] | (index("APPROVED") != null) and (index("CHANGES_REQUESTED") == null))}
      | select(.n != null)] | group_by(.n) | map({key: (.[0].n | tostring), value: all(.[]; .ok)}) | from_entries) as $pass
  | [$d.sessions[] | . + {role: (if .role == "ticket" then "implementer" else .role end), size: $d.sizes[(.ticket | tostring)]}
      | select(.size != null and $pass[(.ticket | tostring)] != null)]
  | group_by([.ticket, .role]) | map(sort_by(.at) | . as $g | [range(0; $g | length) as $i
      | $g[$i] + {passed: ($i == ($g | length) - 1 and $pass[($g[$i].ticket | tostring)])}]) | add // []
  | group_by([.role, .size])
  | map({role: .[0].role, size: .[0].size, judged: (.[0].role == "implementer"),
      models: (group_by(.model | fam) | map({model: (.[0].model | fam), n: length, firstPass: ([.[] | select(.passed)] | length),
        cost: ([.[].usd | select(. != null)] | if length == 0 then null else add / length end)}))})'

# The model that each role gets at each size today. Input: the rows of `models`. $roles and $sizes are the lists to resolve.
# A row of a type is left out (a proposal does not know the type). The row with the role and a size beats one with only
# the role, a role `*` is the least specific, and of two equal rows the last wins; with no row, the plugin's defaults
# (ADR 0004): sonnet implements, opus reviews. A role with no row and no default is null.
# shellcheck disable=SC2016 # a jq program, not shell
ROUTING_CURRENT_JQ='{"implementer": "sonnet", "reviewer": "opus"} as $def
  | . as $rows
  | [$roles | unique[] | . as $r | {key: $r, value: ([$sizes | unique[] | . as $s | {key: $s, value: (
      ([$rows[] | select(type == "object" and (.type // null) == null and (.model | type) == "string"
          and ((.role // "*") == $r or (.role // "*") == "*")
          and ((.size // null) == null or .size == $s or ((.size | type) == "array" and (.size | index($s)) != null)))
        | . + {spec: ((if (.role // "*") == $r then 2 else 0 end) + (if (.size // null) != null then 1 else 0 end))}]
        | to_entries | sort_by([.value.spec, .key]) | last | .value.model) // $def[$r])}] | from_entries)}] | from_entries'

# The decision. Input: {groups (ROUTING_STATS_JQ), current (ROUTING_CURRENT_JQ), minSessions, rateMargin, costMargin}. A pure
# function: no GitHub, no clock. Per group it prints {role, size, sessions, models: [{model, n, firstPass, rate, cost}],
# proposal: null | {from, to, kind}, reason: null | why none}. The configured model needs minSessions sessions of its own,
# so does the model it is compared with. kind `stronger`: a higher tier whose first-pass rate is at least rateMargin higher
# (a fraction, 0.1 = ten points); kind `cheaper`: a mean cost at least costMargin lower (a fraction) with a first-pass rate
# no lower. The strongest gain wins, else the cheapest. The reviewer floor (#304) filters the candidates: an implementer is
# never moved onto the reviewer's model nor above its tier, a reviewer never onto the implementer's nor below its tier.
# Prints {groups, proposals} where proposals is the list of the groups that have one.
# shellcheck disable=SC2016 # a jq program, not shell
ROUTING_DECIDE_JQ='def fam: ascii_downcase | if test("haiku") then "haiku" elif test("sonnet") then "sonnet" elif test("opus") then "opus" else . end;
  def tier: fam | {"haiku": 1, "sonnet": 2, "opus": 3}[.];
  def rate: .firstPass / .n;
  def r3: if . == null then null else . * 1000 | round / 1000 end;
  def r4: if . == null then null else . * 10000 | round / 10000 end;
  def fig: {model, n, firstPass, rate: (rate | r3), cost: (.cost | r4)};
  . as $in
  | def cur($role; $size): (($in.current[$role] // {})[$size] // null) | if . == null then null else fam end;
  def floor_ok($role; $size; $b):
    cur("implementer"; $size) as $impl | cur("reviewer"; $size) as $rev
    | if $role == "reviewer" then ($impl == null or ($b != $impl and ($b | tier) >= ($impl | tier)))
      elif $role == "implementer" then ($rev == null or ($b != $rev and ($b | tier) <= ($rev | tier)))
      else true end;
  [$in.groups[] | . as $g | ([.models[].n] | add // 0) as $total | cur($g.role; $g.size) as $cur
    | (.models | map(select((.model | fam) == $cur)) | first) as $c
    | (.models | map(select((.model | fam) != $cur and .n >= $in.minSessions and (.model | tier) != null))) as $others
    | def pick($l): ([$l[] | select(($cur | tier) != null and (.model | tier) > ($cur | tier) and rate - ($c | rate) >= $in.rateMargin - 1e-9)
          | . + {kind: "stronger", gain: (rate - ($c | rate))}] | sort_by(-.gain, (.cost // 0)) | first) as $up
        | ([$l[] | select(.cost != null and $c.cost != null and $c.cost > 0 and .cost <= $c.cost * (1 - $in.costMargin) + 1e-9
            and rate >= ($c | rate) - 1e-9) | . + {kind: "cheaper"}] | sort_by(.cost) | first) as $down
        | $up // $down;
    (if $total < $in.minSessions then {reason: "fewer than \($in.minSessions) sessions"}
     elif ($g.judged | not) then {reason: "the review does not judge this role"}
     elif $cur == null then {reason: "no model configured for it"}
     elif $c == null or $c.n < $in.minSessions then {reason: "the configured model \($cur) has fewer than \($in.minSessions) sessions"}
     else
       pick($others) as $any | pick($others | map(select(floor_ok($g.role; $g.size; .model)))) as $ok
       | if $ok != null then {proposal: {from: ($c | fig), to: ($ok | fig), kind: $ok.kind}}
         elif $any != null then {reason: "\($any.model) would break the reviewer floor (#304): never the implementer'"'"'s model, never below its tier"}
         else {reason: "no other model does better by the margins"} end
     end) as $r
    | {role: $g.role, size: $g.size, sessions: $total, models: ($g.models | map(fig)), proposal: ($r.proposal // null), reason: ($r.reason // null)}]
  | {groups: ., proposals: [.[] | select(.proposal != null) | {role, size} + .proposal]}'

# The `models` of a config document (stdin) with the proposals $props ([{role, size, to}]) applied: the row with that role
# and exactly that size and no type changes its model, else a row is appended (the most specific one wins).
# shellcheck disable=SC2016 # a jq program, not shell
ROUTING_APPLY_JQ='reduce $props[] as $p (.; .models = (.models // [])
  | def same: (.role // null) == $p.role and (.size // null) == $p.size and (.type // null) == null;
    if any(.models[]; same) then .models |= map(if same then .model = $p.to else . end)
    else .models += [{role: $p.role, size: $p.size, model: $p.to}] end)'

routing_decide() { jq -c "$ROUTING_DECIDE_JQ"; }

# The body of the routing pull request. $1 the proposals ({role, size, from, to, kind}), $2 and $3 the period.
# shellcheck disable=SC2016 # a jq program, not shell
retro_route_body() {
  printf '`retro` proposes this change of `models` (period %s to %s). First-pass is the share of sessions whose pull request was approved with no changes requested; cost is the mean API-equivalent USD of a session (#299). Each side has at least the minimum number of sessions of its role and size (`retro.routing`).\n\n' "$2" "${3:-now}"
  printf '| Role | Size | Change | Why | First-pass | Cost per session | Sessions |\n| --- | --- | --- | --- | --- | --- | --- |\n'
  jq -r 'def pct: if . == null then "n/a" else "\(. * 100 | round)%" end; def usd: if . == null then "n/a" else "$\(.)" end;
    .[] | "| \(.role) | \(.size) | `\(.from.model)` to `\(.to.model)` | \(if .kind == "stronger" then "stronger model: first-pass \(.from.rate | pct) to \(.to.rate | pct)" else "cheaper model: cost \(.from.cost | usd) to \(.to.cost | usd) with no lower first-pass" end) | \(.from.rate | pct) to \(.to.rate | pct) | \(.from.cost | usd) to \(.to.cost | usd) | \(.from.n) and \(.to.n) |"' <<<"$1"
  printf '\nThe daemon never merges this pull request: its branch is not a ticket'"'"'s and it is labelled `needs-human`. A person reads the figures and merges it, or closes it. The reviewer is never routed onto the implementer'"'"'s model, nor below its tier (#304).\n\nretro-routing: models\n'
}

# Opens or updates the routing pull request. $1 the repository, $2 the proposals, $3 and $4 the period. Writes the config
# file of the default branch with the proposals through the contents API (the working tree is never touched), on
# retro/routing. Prints {number, created}. Fails, saying why on stderr, when GitHub refuses a step.
retro_route_propose() {
  local slug=$1 props=$2 base cfg=.claude/senior-mode.json pr="" open old new text base_sha file_sha body_file url number created=true
  base=$(default_branch) || { echo "retro: no default branch for the routing pull request" >&2; return 1; }
  base=${base#origin/}
  old=$(gh_retry api "repos/$slug/contents/$cfg?ref=$base") || return 1
  jq -e '(.sha | type) == "string" and (.content | type) == "string"' <<<"$old" >/dev/null || { echo "retro: cannot read $cfg on $base" >&2; return 1; }
  file_sha=$(jq -r .sha <<<"$old")
  text=$(jq -r '.content' <<<"$old" | base64 -d) && jq -e type <<<"$text" >/dev/null || { echo "retro: $cfg on $base is not JSON" >&2; return 1; }
  new=$(jq --argjson props "$(jq -c '[.[] | {role, size, to: .to.model}]' <<<"$props")" "$ROUTING_APPLY_JQ" <<<"$text") || return 1
  open=$(gh_retry pr list --repo "$slug" --state open --head "$RETRO_ROUTING_BRANCH" --json number,url) || return 1
  pr=$(jq -r '.[0].number // empty' <<<"$open")
  if [ -n "$pr" ]; then
    created=false
    file_sha=$(gh_retry api "repos/$slug/contents/$cfg?ref=$RETRO_ROUTING_BRANCH" --jq .sha) || return 1
  else
    base_sha=$(gh_retry api "repos/$slug/git/ref/heads/$base" --jq .object.sha) || return 1
    gh_retry api -X POST "repos/$slug/git/refs" -f "ref=refs/heads/$RETRO_ROUTING_BRANCH" -f "sha=$base_sha" >/dev/null || return 1
  fi
  gh_retry api -X PUT "repos/$slug/contents/$cfg" -f "message=chore(config): route models from the retro figures" \
    -f "content=$(printf '%s\n' "$new" | base64 -w0)" -f "sha=$file_sha" -f "branch=$RETRO_ROUTING_BRANCH" >/dev/null || return 1
  body_file=$(mktemp)
  retro_route_body "$props" "$3" "${4:-}" >"$body_file"
  if [ "$created" = true ]; then
    url=$(gh_retry pr create --repo "$slug" --head "$RETRO_ROUTING_BRANCH" --base "$base" --title "chore(config): route models from the retro figures" \
      --body-file "$body_file") || { rm -f "$body_file"; return 1; }
    number=$(sed -nE 's|.*/pull/([0-9]+).*|\1|p' <<<"$url" | head -n 1)
    [ -n "$number" ] || { rm -f "$body_file"; echo "retro: cannot read the number of the routing pull request from: $url" >&2; return 1; }
  else
    number=$pr
    gh_retry pr edit "$number" --repo "$slug" --body-file "$body_file" >/dev/null || { rm -f "$body_file"; return 1; }
  fi
  rm -f "$body_file"
  # needs-human is the mark that keeps every path of serve away from it; a pull request that lacks it is said, not left silent.
  gh_retry api "repos/$slug/issues/$number/labels" -f 'labels[]=needs-human' >/dev/null ||
    echo "retro: could not label pull request #$number needs-human; do not let it merge by itself" >&2
  jq -nc --argjson n "$number" --argjson c "$created" '{number: $n, created: $c}'
}

# The routing of the period (#365). $1 the facts of `retro`, $2 the history, $3 the board, $4 the repository slug, $5 the git
# common dir. Prints the facts with `routing` ({minSessions, groups, proposals, pullRequest: {number, created} or null}). A
# proposal that cannot be written is said on stderr and never stops the retro; with no proposal, GitHub is not called.
retro_route() {
  local data=$1 history=$2 board=$3 slug=$4 root=$5 min rate cost start_iso end_iso sessions groups out current rows props pr=null
  min=$(config_get retro.routing.minSessions)
  [[ $min =~ ^[1-9][0-9]*$ ]] || die "retro.routing.minSessions must be a positive whole number, not $min"
  rate=$(config_get retro.routing.rateMargin)
  cost=$(config_get retro.routing.costMargin)
  jq -en --argjson r "$rate" --argjson c "$cost" '($r | type) == "number" and $r > 0 and $r <= 1 and ($c | type) == "number" and $c > 0 and $c <= 1' >/dev/null ||
    die "retro.routing.rateMargin and costMargin must be fractions above 0 and up to 1, not $rate and $cost"
  start_iso=$(jq -r .since <<<"$data")
  end_iso=$(jq -r '.until // "9999"' <<<"$data")
  sessions=$(retro_sessions "$root" "$start_iso" "$end_iso") || sessions='[]'
  groups=$(jq -nc --slurpfile h <(printf '%s' "$history") --slurpfile b <(printf '%s' "$board") --slurpfile s <(printf '%s' "$sessions") \
    '{sessions: $s[0], prs: ($h[0].data.repository.pullRequests.nodes // []),
      sizes: ([$b[0].items[] | select(.size != null) | {key: (.number | tostring), value: .size}] | from_entries)}' |
    jq -c --arg since "$start_iso" --arg until "$end_iso" "$ROUTING_STATS_JQ") || {
    echo "retro: could not measure the models" >&2
    printf '%s\n' "$data"
    return 0
  }
  rows=$(config_get models)
  current=$(jq -c --argjson roles "$(jq -c '[.[].role] + ["implementer", "reviewer"]' <<<"$groups")" \
    --argjson sizes "$(jq -c '[.[].size]' <<<"$groups")" "$ROUTING_CURRENT_JQ" <<<"$rows") || current='{}'
  out=$(jq -nc --argjson g "$groups" --argjson c "$current" --argjson m "$min" --argjson r "$rate" --argjson k "$cost" \
    '{groups: $g, current: $c, minSessions: $m, rateMargin: $r, costMargin: $k}' | routing_decide) || {
    echo "retro: could not decide the routing" >&2
    printf '%s\n' "$data"
    return 0
  }
  props=$(jq -c .proposals <<<"$out")
  if [ "$props" != '[]' ]; then
    pr=$(retro_route_propose "$slug" "$props" "$start_iso" "$(jq -r '.until // empty' <<<"$data")") || {
      echo "retro: could not open the routing pull request" >&2
      pr=null
    }
  fi
  jq -c --argjson o "$out" --argjson pr "$pr" --argjson m "$min" '. + {routing: ($o + {minSessions: $m, pullRequest: $pr})}' <<<"$data"
}

# The sessions of the period from the ledger: one JSON array (see ROUTING_SESSIONS_JQ).
retro_sessions() {
  local f=$1/senior-mode/usage.jsonl
  { [ ! -f "$f" ] || jq -cR 'fromjson? | select(type == "object" and (.at | type) == "string")' "$f" 2>/dev/null || true; } |
    jq -sc --slurpfile prices "$LIB/prices.json" --arg since "$2" --arg until "${3:-9999}" "$ROUTING_SESSIONS_JQ"
}

# The routing in plain words, a jq program for the text report.
# shellcheck disable=SC2016 # a jq program, not shell
RETRO_ROUTE_TEXT_JQ='def pct: if . == null then "n/a" else "\(. * 100 | round)%" end; def usd: if . == null then "no price" else "$\(.)" end;
  .routing as $r
  | "", "Model routing (from \($r.minSessions) sessions of a role and size)",
    (if ($r.groups | length) == 0 then "  no session with a merged pull request in the period" else
      ($r.groups[] | "  \(.role) \(.size): \(.sessions) session\(if .sessions == 1 then "" else "s" end): "
        + ([.models[] | "\(.model) \(.n) (first-pass \(.rate | pct), \(.cost | usd))"] | join(", "))
        + (if .proposal then "; proposal: \(.proposal.from.model) to \(.proposal.to.model) (\(.proposal.kind))" else "; no change: \(.reason)" end)) end),
    (if $r.pullRequest then "  pull request #\($r.pullRequest.number) \(if $r.pullRequest.created then "opened" else "updated" end), for a human to merge" else empty end)'
