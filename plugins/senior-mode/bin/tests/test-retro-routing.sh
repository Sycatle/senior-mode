#!/usr/bin/env bash
# Tests for the adaptive routing of `senior-mode retro` (#365): the pure decision on fixtures (the threshold of sessions, a
# cheaper model, a stronger one, the reviewer floor of #304), the stats of the ledger and the reviews, the edit of `models`,
# and the whole pass against a gh stub (the pull request that a human merges). Offline: nothing reaches GitHub.
set -u
cli=$(cd "$(dirname "$0")/.." && pwd)/senior-mode
lib=$(dirname "$cli")/lib
work=$(mktemp -d)
trap '[ -n "${KEEP:-}" ] || rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

# --- The pure parts: no gh, no clock ----------------------------------------------------------------------------
fn() { bash -c 'source "$1/retro.sh"; source "$1/retro-learn.sh"; shift; "$@"' _ "$lib" "$@"; }
decide() { fn routing_decide; }
stats() { # $1 since, $2 until; the input on stdin
  bash -c 'source "$1/retro.sh"; source "$1/retro-learn.sh"; jq -c --arg since "$2" --arg until "$3" "$ROUTING_STATS_JQ"' _ "$lib" "$1" "$2"; }
jqprog() { bash -c 'source "$1/retro.sh"; source "$1/retro-learn.sh"; shift; n=$1; shift; jq -c "$@" "${!n}"' _ "$lib" "$@"; }

# model <name> <n> <firstPass> <cost>
model() { jq -nc --arg m "$1" --argjson n "$2" --argjson p "$3" --argjson c "$4" '{model: $m, n: $n, firstPass: $p, cost: $c}'; }
# group <role> <size> <judged> <models...>
group() { local r=$1 s=$2 j=$3; shift 3; jq -nc --arg r "$r" --arg s "$s" --argjson j "$j" --argjson m "$(printf '%s\n' "$@" | jq -sc .)" \
  '{role: $r, size: $s, judged: $j, models: $m}'; }
# input <groups-json> <current-json> [rateMargin] [costMargin]
input() { jq -nc --argjson g "$1" --argjson c "$2" --argjson r "${3:-0.1}" --argjson k "${4:-0.2}" \
  '{groups: $g, current: $c, minSessions: 10, rateMargin: $r, costMargin: $k}'; }
CUR='{"implementer": {"M": "sonnet"}, "reviewer": {"M": "opus"}}'
res() { jq -c "$1" <<<"$out"; }

# Fewer than 10 sessions for the role and size: no proposal, however good the other model looks.
out=$(input "[$(group implementer M true "$(model sonnet 6 1 1.0)" "$(model haiku 3 3 0.2)")]" "$CUR" | decide)
[ "$(res .proposals)" = '[]' ] || fail "under 10 sessions: $out"
[ "$(res '.groups[0].reason')" = '"fewer than 10 sessions"' ] || fail "under 10 sessions, reason: $out"
[ "$(res '.groups[0].sessions')" = 9 ] || fail "sessions counted: $out"
# 9 sessions of the other model are not enough either, whatever the total.
out=$(input "[$(group implementer M true "$(model sonnet 12 6 1.0)" "$(model haiku 9 9 0.1)")]" "$CUR" | decide)
[ "$(res .proposals)" = '[]' ] || fail "an arm under 10 sessions: $out"

# 10 sessions each, a cheaper model with a first-pass rate no lower: a proposal with the figures.
out=$(input "[$(group implementer M true "$(model sonnet 12 6 1.0)" "$(model haiku 10 8 0.4)")]" "$CUR" | decide)
[ "$(res '.proposals | map([.role, .size, .kind, .from.model, .to.model])')" = '[["implementer","M","cheaper","sonnet","haiku"]]' ] || fail "cheaper model: $out"
[ "$(res '.proposals[0] | [.from.rate, .from.cost, .from.n, .to.rate, .to.cost, .to.n]')" = '[0.5,1,12,0.8,0.4,10]' ] || fail "cheaper figures: $out"
# A cheaper model that is not cheaper by the margin, or whose first-pass rate is lower: none.
out=$(input "[$(group implementer M true "$(model sonnet 12 6 1.0)" "$(model haiku 10 8 0.85)")]" "$CUR" | decide)
[ "$(res .proposals)" = '[]' ] || fail "a saving under the cost margin: $out"
out=$(input "[$(group implementer M true "$(model sonnet 12 9 1.0)" "$(model haiku 10 6 0.1)")]" "$CUR" | decide)
[ "$(res .proposals)" = '[]' ] || fail "a cheaper model that does worse: $out"
[ "$(res '.groups[0].reason')" = '"no other model does better by the margins"' ] || fail "reason of no change: $out"
# The margin is a configuration: 0.5 of saving is not reached by 0.4 of cost against 1.0.
out=$(input "[$(group implementer M true "$(model sonnet 12 6 1.0)" "$(model haiku 10 8 0.6)")]" "$CUR" 0.1 0.5 | decide)
[ "$(res .proposals)" = '[]' ] || fail "the cost margin is read: $out"

# A stronger model: haiku to sonnet when the first-pass rate gains the margin (10 points), not before.
CUR_H='{"implementer": {"M": "haiku"}, "reviewer": {"M": "opus"}}'
out=$(input "[$(group implementer M true "$(model haiku 11 4 0.2)" "$(model sonnet 10 8 1.0)")]" "$CUR_H" | decide)
[ "$(res '.proposals | map([.kind, .from.model, .to.model])')" = '[["stronger","haiku","sonnet"]]' ] || fail "stronger model: $out"
[ "$(res '.proposals[0] | [.from.rate, .to.rate, .to.cost]')" = '[0.364,0.8,1]' ] || fail "stronger figures: $out"
out=$(input "[$(group implementer M true "$(model haiku 10 7 0.2)" "$(model sonnet 10 8 1.0)")]" "$CUR_H" | decide)
[ "$(res '.proposals | map(.kind)')" = '["stronger"]' ] || fail "a gain equal to the margin: $out"
out=$(input "[$(group implementer M true "$(model haiku 10 7 0.2)" "$(model sonnet 10 8 1.0)")]" "$CUR_H" 0.2 | decide)
[ "$(res .proposals)" = '[]' ] || fail "a gain under the rate margin: $out"
# Full model ids count as their family.
out=$(input "[$(group implementer M true "$(model claude-haiku-4-5-20251001 11 4 0.2)" "$(model claude-sonnet-5-5 10 8 1.0)")]" "$CUR_H" | decide)
[ "$(res '.proposals | map([.from.model, .to.model])')" = '[["claude-haiku-4-5-20251001","claude-sonnet-5-5"]]' ] || fail "model ids: $out"

# #304: the implementer is never moved onto the reviewer's model, nor above its tier; the reviewer is never moved onto the
# implementer's model nor below its tier.
out=$(input "[$(group implementer M true "$(model sonnet 12 5 1.0)" "$(model opus 10 9 4.0)")]" "$CUR" | decide)
[ "$(res .proposals)" = '[]' ] || fail "implementer onto the reviewer's model: $out"
[ "$(res '.groups[0].reason | test("reviewer floor")')" = true ] || fail "the floor is named: $out"
out=$(input "[$(group implementer M true "$(model haiku 12 5 0.2)" "$(model opus 10 9 4.0)")]" '{"implementer": {"M": "haiku"}, "reviewer": {"M": "sonnet"}}' | decide)
[ "$(res .proposals)" = '[]' ] || fail "implementer above the reviewer's tier: $out"
out=$(input "[$(group reviewer M true "$(model opus 12 5 3.0)" "$(model sonnet 10 6 1.0)")]" "$CUR" | decide)
[ "$(res .proposals)" = '[]' ] || fail "reviewer onto the implementer's model: $out"
[ "$(res '.groups[0].reason | test("reviewer floor")')" = true ] || fail "the floor is named for the reviewer: $out"
out=$(input "[$(group reviewer M true "$(model opus 12 5 3.0)" "$(model haiku 10 6 0.2)")]" "$CUR" | decide)
[ "$(res .proposals)" = '[]' ] || fail "reviewer below the implementer's tier: $out"
out=$(input "[$(group reviewer M true "$(model opus 12 5 3.0)" "$(model haiku 10 6 0.2)")]" '{"implementer": {"M": "haiku"}, "reviewer": {"M": "opus"}}' | decide)
[ "$(res .proposals)" = '[]' ] || fail "reviewer onto the implementer's model (haiku): $out"
out=$(input "[$(group reviewer M true "$(model opus 12 5 3.0)" "$(model sonnet 10 6 1.0)")]" '{"implementer": {"M": "haiku"}, "reviewer": {"M": "opus"}}' | decide)
[ "$(res '.proposals | map([.role, .to.model])')" = '[["reviewer","sonnet"]]' ] || fail "a reviewer move that keeps the floor: $out"
# A candidate that breaks the floor does not hide one that keeps it.
out=$(input "[$(group implementer M true "$(model sonnet 12 5 1.0)" "$(model opus 10 9 4.0)" "$(model haiku 10 8 0.4)")]" "$CUR" | decide)
[ "$(res '.proposals | map(.to.model)')" = '["haiku"]' ] || fail "the next candidate: $out"
# A role the review does not judge, and a role with no configured model, are measured and left alone.
out=$(input "[$(group reviewer S false "$(model opus 20 10 3.0)")]" "$CUR" | decide)
[ "$(res '.groups[0].reason')" = '"the review does not judge this role"' ] || fail "not judged: $out"

# --- The statistics of sessions and reviews ----------------------------------------------------------------------
now=$(date +%s)
ago() { date -u -d "@$((now - $1))" +%Y-%m-%dT%H:%M:%SZ; }
sess() { jq -nc --argjson t "$1" --arg r "$2" --arg m "$3" --arg at "$4" --argjson u "${5:-0.5}" '{ticket: $t, role: $r, model: $m, at: $at, usd: $u}'; }
rev() { jq -nc --arg b "$1" --argjson n "$2" --arg at "$3" --argjson s "$4" '{number: $n, title: "PR \($n)", headRefName: $b, additions: 1, deletions: 1,
  mergedAt: $at, labels: {nodes: []}, reviews: {nodes: ($s | map({state: ., bodyText: "", author: {login: "bot"}}))}}'; }
{
  sess 1 ticket claude-sonnet-5-5 "$(ago 3000)" 1.0
  sess 2 ticket claude-sonnet-5-5 "$(ago 3000)" 3.0
  sess 2 ticket claude-opus-5-5 "$(ago 2000)" 5.0
  sess 3 ticket claude-sonnet-5-5 "$(ago 3000)" null
  sess 4 ticket claude-sonnet-5-5 "$(ago 3000)" 1.0
  sess 5 ticket claude-sonnet-5-5 "$(ago 3000)" 1.0
  sess 1 reviewer claude-opus-5-5 "$(ago 2500)" 2.0
  sess null framer claude-sonnet-5-5 "$(ago 2500)" 0.1
  sess 6 ticket claude-sonnet-5-5 "$(ago 9999999)" 1.0
} | jq -sc . >"$work/sessions.json"
{
  rev feat/1-a 11 "$(ago 100)" '["APPROVED"]'
  rev feat/2-b 12 "$(ago 100)" '["APPROVED"]'
  rev feat/3-c 13 "$(ago 100)" '["CHANGES_REQUESTED", "APPROVED"]'
  rev feat/4-d 14 "$(ago 100)" '[]'
  rev feat/6-f 16 "$(ago 99999999)" '["APPROVED"]'
} | jq -sc . >"$work/prs.json"
# Tickets 4 (no approval), 5 (no pull request), 6 (merged outside the period) and 7 (no size) never count.
st=$(jq -nc --slurpfile s "$work/sessions.json" --slurpfile p "$work/prs.json" \
  '{sessions: $s[0], prs: $p[0], sizes: {"1": "M", "2": "M", "3": "M", "4": "M", "5": "M", "6": "M"}}' | stats "$(ago 86400)" 9999)
[ "$(jq -c 'map([.role, .size, .judged])' <<<"$st")" = '[["implementer","M",true],["reviewer","M",false]]' ] || fail "stats groups: $st"
# Ticket 1: first-pass on sonnet. Ticket 2: the sonnet session was retried on opus, so only opus is first-pass. Ticket 3: changes
# requested. Ticket 4: never approved.
[ "$(jq -c '.[0].models | map([.model, .n, .firstPass] + (if .model == "opus" then [.cost] else [] end))' <<<"$st")" = '[["opus",1,1,5],["sonnet",4,1]]' ] || fail "stats models: $st"
jq -e '.[0].models[1].cost | (. * 1000 | round) == 1667' <<<"$st" >/dev/null || fail "mean cost ignores the session with no price: $st"

# --- The model of each role today ------------------------------------------------------------------------------
cur() { jqprog ROUTING_CURRENT_JQ --argjson roles '["implementer","reviewer","docs"]' --argjson sizes '["S","M"]'; }
[ "$(echo '[]' | cur)" = '{"docs":{"M":null,"S":null},"implementer":{"M":"sonnet","S":"sonnet"},"reviewer":{"M":"opus","S":"opus"}}' ] ||
  fail "default models: $(echo '[]' | cur)"
rows='[{"role":"implementer","model":"haiku"},{"role":"implementer","size":["M","L"],"model":"opus"},{"role":"*","model":"sonnet"},{"role":"implementer","size":"S","type":"bug","model":"opus"}]'
[ "$(echo "$rows" | cur)" = '{"docs":{"M":"sonnet","S":"sonnet"},"implementer":{"M":"opus","S":"haiku"},"reviewer":{"M":"sonnet","S":"sonnet"}}' ] ||
  fail "rows: $(echo "$rows" | cur)"

# --- The edit of `models` --------------------------------------------------------------------------------------------
apply() { jqprog ROUTING_APPLY_JQ --argjson props "$1"; }
[ "$(echo '{"project": 1}' | apply '[{"role":"implementer","size":"M","to":"haiku"}]')" = '{"project":1,"models":[{"role":"implementer","size":"M","model":"haiku"}]}' ] ||
  fail "a first row: $(echo '{"project": 1}' | apply '[{"role":"implementer","size":"M","to":"haiku"}]')"
got=$(echo '{"models":[{"role":"implementer","size":"M","model":"sonnet","effort":"high"},{"role":"implementer","size":["M","L"],"model":"opus"}]}' |
  apply '[{"role":"implementer","size":"M","to":"haiku"},{"role":"implementer","size":"S","to":"sonnet"}]')
[ "$got" = '{"models":[{"role":"implementer","size":"M","model":"haiku","effort":"high"},{"role":"implementer","size":["M","L"],"model":"opus"},{"role":"implementer","size":"S","model":"sonnet"}]}' ] ||
  fail "an existing row is edited, another is added: $got"

# --- The whole pass, against a gh stub -----------------------------------------------------------------------------
mkdir -p "$work/stub" "$work/fix"
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_LOG"
jqf="" prev=""
for a in "$@"; do [ "$prev" = --jq ] && jqf=$a; prev=$a; done
respond() { if [ -n "$jqf" ]; then jq -r "$jqf"; else cat; fi; }
arg() { local prev=""; for a in "$@"; do [ "$prev" = "$FLAG" ] && echo "$a"; prev=$a; done; }
case "$*" in
  "api graphql --input -")
    body=$(cat)
    if grep -q createProjectV2StatusUpdate <<<"$body"; then echo '{"data": {"createProjectV2StatusUpdate": {"statusUpdate": {"id": "SU_1"}}}}'
    elif grep -q ProjectV2ItemStatusChangedEvent <<<"$body"; then cat "$FIX/history.json"
    else cat "$FIX/board.json"; fi ;;
  "api repos/acme/app/dependabot/alerts"* | "api repos/acme/app/secret-scanning/alerts"* | "api repos/acme/app/git/matching-refs/"*) echo '[]' | respond ;;
  "repo view"*) echo '{"isPrivate": false}' | respond ;;
  "pr list"*--state\ merged*) echo '[]' | respond ;;
  "pr list"*--state\ open*--head\ retro/routing*) if [ -f "$FIX/open-routing.json" ]; then respond <"$FIX/open-routing.json"; else echo '[]' | respond; fi ;;
  "issue list"*) echo '[]' | respond ;;
  "api repos/acme/app/contents/.claude/senior-mode.json?ref=main"*) respond <"$FIX/contents.json" ;;
  "api repos/acme/app/contents/.claude/senior-mode.json?ref=retro/routing"*) echo '{"sha": "branchsha"}' | respond ;;
  "api repos/acme/app/git/ref/heads/main"*) echo '{"object": {"sha": "mainsha"}}' | respond ;;
  "api -X POST repos/acme/app/git/refs"*) ;;
  "api -X PUT repos/acme/app/contents/.claude/senior-mode.json"*)
    FLAG=-f arg "$@" | sed -n 's/^content=//p' | base64 -d >"$FIX/put-content"
    FLAG=-f arg "$@" | grep -E '^(sha|branch)=' >"$FIX/put-fields" ;;
  "pr create"*) cp "$(FLAG=--body-file arg "$@")" "$FIX/pr-body"; echo "https://github.com/acme/app/pull/77" ;;
  "pr edit"*) cp "$(FLAG=--body-file arg "$@")" "$FIX/pr-body" ;;
  "api repos/acme/app/issues/"*"/labels "*) echo "$2 $4" >>"$FIX/labels" ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$work/stub/gh"
export PATH="$work/stub:$PATH" GH_LOG="$work/gh.log" FIX="$work/fix" SENIOR_MODE_RETRY_DELAY=0

repo="$work/repo"
git init -q -b main "$repo"
git -C "$repo" remote add origin git@github.com:acme/app.git
mkdir -p "$repo/.claude" "$repo/.git/senior-mode"
write_config() { printf '%s\n' "$1" >"$repo/.claude/senior-mode.json"; jq -nc --rawfile c "$repo/.claude/senior-mode.json" '{sha: "filesha", content: ($c | @base64)}' >"$FIX/contents.json"; }
write_config '{"project": {"id": "PVT_1", "owner": "acme", "number": 3}}'
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: config"

# The board: tickets 101-112 and 121-130 are Done, size M.
item() {
  jq -nc --argjson n "$1" '{fieldValues: {nodes: [{name: "Done", field: {name: "Status"}}, {name: "M", field: {name: "Size"}}]},
    content: {number: $n, title: "Ticket \($n)", url: "u\($n)", state: "CLOSED", closedAt: null,
      labels: {nodes: []}, milestone: null, blockedBy: {nodes: []}}}'; }
board_items() { for n in "$@"; do item "$n"; done | jq -sc .; }
write_board() { jq -nc --argjson items "$(board_items "$@")" '{data: {node: {items: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: $items}},
  repository: {latestRelease: null, pullRequests: {nodes: []}, closed: {nodes: []}, merged: {nodes: []}}}}' >"$FIX/board.json"; }
usage_line() { jq -nc --argjson n "$1" --arg r "$2" --arg m "$3" --arg at "$(ago 3600)" --argjson o "${4:-2000}" \
  '{ticket: $n, role: $r, model: $m, at: $at, input: 1000, output: $o, cacheRead: 0, cacheWrite5m: 0, cacheWrite1h: 0}'; }
review_pr() { # ticket approved?
  local s='["APPROVED"]'; [ "$2" = yes ] || s='["CHANGES_REQUESTED"]'
  rev "feat/$1-x" "$((1000 + $1))" "$(ago 7200)" "$s"; }
write_history() { jq -nc --argjson m "$(jq -sc . <<<"$1")" '{data: {repository: {issues: {nodes: []}, pullRequests: {nodes: $m}}}}' >"$FIX/history.json"; }

# Twelve sessions on sonnet (six first-pass), ten on haiku (eight first-pass, a lot cheaper), a reviewer session each.
scenario() { # sonnet-tickets haiku-tickets (counts)
  local sonnet=$1 haiku=$2 n prs="" tickets=()
  : >"$repo/.git/senior-mode/usage.jsonl"
  for ((n = 101; n < 101 + sonnet; n++)); do
    usage_line "$n" ticket claude-sonnet-5-5 >>"$repo/.git/senior-mode/usage.jsonl"
    usage_line "$n" reviewer claude-opus-5-5 100 >>"$repo/.git/senior-mode/usage.jsonl"
    prs+=$(review_pr "$n" "$([ $((n % 2)) -eq 1 ] && echo yes || echo no)")$'\n'; tickets+=("$n")
  done
  for ((n = 121; n < 121 + haiku; n++)); do
    usage_line "$n" ticket claude-haiku-4-5 >>"$repo/.git/senior-mode/usage.jsonl"
    prs+=$(review_pr "$n" "$([ $((n % 5)) -ne 0 ] && echo yes || echo no)")$'\n'; tickets+=("$n")
  done
  write_history "$prs"
  write_board "${tickets[@]}"
}
run() { : >"$GH_LOG"; rm -f "$FIX/labels" "$FIX/pr-body" "$FIX/put-content" "$FIX/put-fields"; (cd "$repo" && "$cli" "$@") >"$work/out" 2>"$work/err"; }
json() { jq -c "$1" "$work/out"; }

scenario 12 10
run retro --json || fail "retro --json failed: $(cat "$work/err")"
[ "$(json '.routing.groups | map([.role, .size, .sessions])')" = '[["implementer","M",22],["reviewer","M",12]]' ] || fail "routing groups: $(json .routing)"
[ "$(json '.routing.proposals | map([.role, .size, .kind, .from.model, .to.model])')" = '[["implementer","M","cheaper","sonnet","haiku"]]' ] || fail "proposal: $(json .routing)"
[ "$(json '.routing.proposals[0] | [.from.n, .from.firstPass, .from.rate, .to.n, .to.firstPass, .to.rate]')" = '[12,6,0.5,10,8,0.8]' ] || fail "figures: $(json .routing.proposals)"
[ "$(json '.routing.pullRequest')" = '{"number":77,"created":true}' ] || fail "the pull request: $(json .routing) $(cat "$work/err")"
grep -q '^api -X POST repos/acme/app/git/refs -f ref=refs/heads/retro/routing -f sha=mainsha' "$GH_LOG" || fail "no branch from the base: $(cat "$GH_LOG")"
grep -q '^pr create --repo acme/app --head retro/routing --base main --title chore(config): route models' "$GH_LOG" || fail "no pull request: $(cat "$GH_LOG")"
[ "$(jq -c .models "$FIX/put-content")" = '[{"role":"implementer","size":"M","model":"haiku"}]' ] || fail "the edited config: $(cat "$FIX/put-content")"
[ "$(jq -c .project.number "$FIX/put-content")" = 3 ] || fail "the rest of the config is kept: $(cat "$FIX/put-content")"
{ grep -qx 'sha=filesha' "$FIX/put-fields" && grep -qx 'branch=retro/routing' "$FIX/put-fields"; } || fail "put fields: $(cat "$FIX/put-fields")"
# shellcheck disable=SC2016 # backquotes of Markdown, not shell
for want in '| implementer | M | `sonnet` to `haiku` |' 'cheaper model' '50% to 80%' 'retro-routing: models' 'never merges this pull request' '(#304)'; do
  grep -qF -- "$want" "$FIX/pr-body" || fail "the body lacks '$want': $(cat "$FIX/pr-body")"
done
# Never merged by the daemon: labelled needs-human, on a branch that is no ticket's, and serve never lists it as a candidate.
grep -q 'issues/77/labels labels\[\]=needs-human' "$FIX/labels" || fail "no needs-human on the pull request: $(cat "$FIX/labels" 2>&1)"
grep -qE 'pr merge|--auto' "$GH_LOG" && fail "retro merged something: $(cat "$GH_LOG")"
[ "$(git -C "$repo" status --porcelain | wc -l)" -eq 0 ] || fail "the proposal touched the working tree: $(git -C "$repo" status --porcelain)"
candidates() { # head branch of the pull request 77, its labels
  bash -c 'cd "$1" && source "$2/common.sh" && for m in workflow serve-review; do source "$2/$m.sh"; done
    RUN_ROOT=$1; serve_candidates "$3" "$4"' _ "$repo" "$lib" '{"items": [{"number": 77, "open": true, "status": "In review", "labels": []}]}' \
    "[{\"number\": 77, \"draft\": false, \"head\": {\"ref\": \"$1\", \"sha\": \"abc\"}, \"labels\": $2}]" 2>&1
}
[ -n "$(candidates feat/77-routing '[]')" ] || fail "control: serve does not list a ticket's pull request: $(candidates feat/77-routing '[]')"
[ -z "$(candidates retro/routing '[{"name": "needs-human"}]')" ] || fail "serve lists the routing pull request as a candidate: $(candidates retro/routing '[{"name": "needs-human"}]')"
[ -z "$(candidates retro/routing '[]')" ] || fail "the branch alone is not a ticket's: $(candidates retro/routing '[]')"
run retro || fail "plain retro failed: $(cat "$work/err")"
for want in "Model routing (from 10 sessions of a role and size)" "implementer M: 22 sessions: haiku 10 (first-pass 80%" "sonnet 12 (first-pass 50%" \
  "proposal: sonnet to haiku (cheaper)" "reviewer M: 12 sessions" "no change: the review does not judge this role" "pull request #77 opened, for a human to merge"; do
  grep -qF -- "$want" "$work/out" || fail "plain retro lacks '$want': $(cat "$work/out")"
done

# The next pass updates the open pull request: no second branch, no second pull request.
echo '[{"number": 77, "url": "https://github.com/acme/app/pull/77"}]' >"$FIX/open-routing.json"
run retro --json || fail "second retro failed: $(cat "$work/err")"
[ "$(json '.routing.pullRequest')" = '{"number":77,"created":false}' ] || fail "second pass: $(json .routing.pullRequest) $(cat "$work/err")"
grep -q 'git/refs' "$GH_LOG" && fail "a second branch is created: $(cat "$GH_LOG")"
grep -q '^pr create' "$GH_LOG" && fail "a second pull request is opened: $(cat "$GH_LOG")"
grep -q '^pr edit 77 --repo acme/app --body-file' "$GH_LOG" || fail "the pull request is not updated: $(cat "$GH_LOG")"
grep -qx 'sha=branchsha' "$FIX/put-fields" || fail "the update uses the branch's file: $(cat "$FIX/put-fields")"
rm -f "$FIX/open-routing.json"

# Fewer than 10 sessions of the role and size: nothing is proposed and GitHub is not called for it.
scenario 5 4
run retro --json || fail "retro with few sessions failed: $(cat "$work/err")"
[ "$(json '.routing.proposals')" = '[]' ] || fail "a proposal with 9 sessions: $(json .routing)"
[ "$(json '.routing.pullRequest')" = null ] || fail "a pull request with 9 sessions: $(json .routing)"
[ "$(json '.routing.groups[0].reason')" = '"fewer than 10 sessions"' ] || fail "few sessions, reason: $(json .routing.groups)"
grep -qE '^pr (create|edit)|git/refs|^api -X PUT' "$GH_LOG" && fail "GitHub written with 9 sessions: $(cat "$GH_LOG")"
# Ten sessions of the configured model and nine of the other: not enough to compare.
scenario 12 9
run retro --json || fail "retro with 9 haiku sessions failed: $(cat "$work/err")"
[ "$(json '.routing.proposals')" = '[]' ] || fail "a proposal from 9 sessions of the other model: $(json .routing)"
# No session at all.
rm -f "$repo/.git/senior-mode/usage.jsonl"
run retro --json || fail "retro with no ledger failed: $(cat "$work/err")"
[ "$(json '.routing | [.groups, .proposals, .pullRequest]')" = '[[],[],null]' ] || fail "no ledger: $(json .routing)"

# The reviewer is never put on the implementer's model: the configured reviewer is haiku, so haiku is not an option for the implementer.
write_config '{"project": {"id": "PVT_1", "owner": "acme", "number": 3}, "models": [{"role": "reviewer", "size": "M", "model": "haiku"}]}'
scenario 12 10
run retro --json || fail "retro with a haiku reviewer failed: $(cat "$work/err")"
[ "$(json '.routing.proposals')" = '[]' ] || fail "the implementer is routed onto the reviewer's model: $(json .routing)"
grep -qE '^pr create|git/refs' "$GH_LOG" && fail "a pull request breaks the floor: $(cat "$GH_LOG")"
# A repository row for the implementer is the model to beat, and the proposal edits that row.
write_config '{"project": {"id": "PVT_1", "owner": "acme", "number": 3}, "models": [{"role": "implementer", "size": "M", "model": "claude-sonnet-5-5", "effort": "high"}]}'
run retro --json || fail "retro with an implementer row failed: $(cat "$work/err")"
[ "$(json '.routing.proposals | map(.from.model)')" = '["sonnet"]' ] || fail "the configured model is the one compared: $(json .routing)"
[ "$(jq -c .models "$FIX/put-content")" = '[{"role":"implementer","size":"M","model":"haiku","effort":"high"}]' ] || fail "the row is edited: $(cat "$FIX/put-content")"
# A pull request that cannot be written is said and never stops the retro.
echo '{"project": {"id": "PVT_1", "owner": "acme", "number": 3}}' >"$repo/.claude/senior-mode.json"
rm -f "$FIX/contents.json"
echo "unreadable" >"$FIX/contents.json"
run retro --json || fail "retro fails when the proposal cannot be written: $(cat "$work/err")"
grep -q "could not open the routing pull request" "$work/err" || fail "the failure is not said: $(cat "$work/err")"
[ "$(json '.routing.pullRequest')" = null ] || fail "a pull request after a failure: $(json .routing)"

# The keys have a place in the schema and a default.
[ "$(cd "$repo" && "$cli" config get retro.routing.minSessions)" = 10 ] || fail "retro.routing.minSessions default"
[ "$(cd "$repo" && "$cli" config get retro.routing.rateMargin)" = 0.1 ] || fail "retro.routing.rateMargin default"
[ "$(cd "$repo" && "$cli" config get retro.routing.costMargin)" = 0.2 ] || fail "retro.routing.costMargin default"
printf '%s\n' '{"retro": {"routing": {"minSessions": 5, "rateMargin": 0.3, "typo": 1}}, "models": [{"role": "implementer", "model": "haiku"}, {"role": "reviewer"}]}' >"$repo/.claude/senior-mode.json"
(cd "$repo" && "$cli" config validate) >"$work/out" 2>&1
grep -q "retro.routing.typo" "$work/out" || fail "an unknown routing key is not refused: $(cat "$work/out")"
grep -q "models\[1\].model" "$work/out" || fail "a row with no model is not refused: $(cat "$work/out")"
grep -q "retro.routing.minSessions\|rateMargin" "$work/out" && fail "a valid routing key is refused: $(cat "$work/out")"
printf '%s\n' '{"project": {"id": "PVT_1", "owner": "acme", "number": 3}, "retro": {"routing": {"minSessions": 0}}}' >"$repo/.claude/senior-mode.json"
write_board 101; : >"$repo/.git/senior-mode/usage.jsonl"
run retro --json && fail "a minSessions of 0 is accepted"
grep -q "retro.routing.minSessions must be a positive whole number" "$work/err" || fail "minSessions is not checked: $(cat "$work/err")"

[ "$failures" -eq 0 ] && echo "retro routing: all cases pass"
exit "$failures"
