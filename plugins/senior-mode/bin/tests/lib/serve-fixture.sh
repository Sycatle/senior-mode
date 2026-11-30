# shellcheck shell=bash
# The fixture of the test-serve-<group>.sh files, sourced by each: the stubs, the temporary repository and the helpers.
# Tests for `senior-mode serve` (spec 131, ADR 0017, #149 and #156). Offline: gh, claude, tmux and systemctl are
# stubs on PATH, as in test-run.sh. gh answers the board query and the REST calls from fixtures in $FIX; claude
# plays a ticket session from $FIX/claude-<n>-<model> (line 1: the outcome to write, empty for none; line 2:
# "pr" to open a pull request; line 3: "hang" to never end, with a child process recorded in $FIX/pids-<n>,
# "vanish:<message>" to die with the message on stderr and no exit code, "slow" to end once $FIX/release-<n> exists (the case creates it; bounded at 60 s), "limit" to end on the subscription usage limit with the message in
# $FIX/limit-msg, "flaky:<message>" to die once with the message on stderr (exit 1), then behave; the file claude-<n>-<model>-<role> wins over claude-<n>-<model> for a session with that
# SENIOR_MODE_ROLE, and <file>.<k> wins for the k-th session of that ticket, model and role; line 2 may be "pr:<number>" for another pull request number; line 4: "review:<state>" posts
# senior-mode/review on the head checked out, "commit" commits a test file). A session started with --resume <id> dies with
# "No conversation found" when $FIX/resume-fail-<n> exists; $FIX/args-all-<n> has one line per session, $FIX/meta-at-start-<n> the meta it found. gh serves the open pull requests,
# their statuses and their merge state from $FIX (see the helpers below). systemctl logs its calls to $SYS_LOG. SENIOR_MODE_SERVE_ONCE=1 makes serve poll once, wait for
# its sessions and exit; SENIOR_MODE_NOW is its clock (and the server's, for the leases); SENIOR_MODE_LOADAVG stands in for the load average.
# shellcheck disable=SC2016,SC2034,SC2154 # jq programs and stub bodies; variables read by the files that source this one
set -u
# A file that sets groups=<n> before sourcing this one has its cases in n groups ("if want <k>; then" ... "fi"), run side
# by side, each in its own fixture and its own process: they share nothing but the code under test. TEST_GROUP=<k> runs
# group k alone; SENIOR_MODE_TEST_JOBS=1 runs the groups one after the other.
want() { [ -z "${TEST_GROUP:-}" ] || [ "$TEST_GROUP" = "$1" ]; }
if [ "${groups:-1}" -gt 1 ] && [ -z "${TEST_GROUP:-}" ] && [ "${SENIOR_MODE_TEST_JOBS:-$groups}" -gt 1 ]; then
  outs=$(mktemp -d)
  trap 'rm -rf "$outs"' EXIT
  pids=()
  for ((g = 1; g <= groups; g++)); do TEST_GROUP=$g bash "$0" >"$outs/$g" 2>&1 & pids+=($!); done
  rc=0
  for pid in "${pids[@]}"; do wait "$pid" || rc=1; done
  cat "$outs"/* | grep -v 'all cases pass$'
  [ "$rc" -ne 0 ] || grep -h 'all cases pass$' "$outs/1"
  exit "$rc"
fi
cli=$(cd "$(dirname "$0")/.." && pwd)/senior-mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

mkdir -p "$work/stub" "$work/fix" "$work/home" "$work/lease-server/refs" "$work/lease-server/obj"
# The leases (spec 327, section 8) are refs of the git database: lib/gh-git-stub.sh is that server, shared by every gh call
# of the form `api -i -X <method> repos/.../git/...`; its clock is SENIOR_MODE_NOW unless $GH_SERVER/now says otherwise.
cp "$(dirname "$0")/lib/gh-git-stub.sh" "$work/gh-git"
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
shopt -s extglob
echo "$*" >>"$GH_LOG"
[ ! -f "$FIX/gh-dead" ] || exec sleep 30
jqf="" prev=""
for a in "$@"; do [ "$prev" = --jq ] && jqf=$a; prev=$a; done
respond() { if [ -n "$jqf" ]; then jq -r "$jqf"; else cat; fi; }
case "$*" in
  "api -i -X "*) exec "$work_git_stub" "$@" ;;
  "api graphql --input -")
    cat >"$FIX/graphql-in"
    if grep -q createProjectV2StatusUpdate "$FIX/graphql-in"; then
      cat "$FIX/graphql-in" >>"$FIX/status-updates"
      echo '{"data": {"createProjectV2StatusUpdate": {"statusUpdate": {"id": "SU_1"}}}}'
    elif grep -q '"sha":' "$FIX/graphql-in"; then
      echo '{"data": {"repository": {"object": {"associatedPullRequests": {"nodes": [{"state": "OPEN", "closingIssuesReferences": {"nodes": []}}]}}}}}'
    elif grep -q projectItems "$FIX/graphql-in" && [ -f "$FIX/item-$(jq -r '.variables.number' "$FIX/graphql-in").json" ]; then
      cat "$FIX/item-$(jq -r '.variables.number' "$FIX/graphql-in").json"
    else cat "$FIX/board.json"; fi ;;
  "api repos/acme/app --jq "*) echo "{\"allow_auto_merge\": $(cat "$FIX/allow-auto" 2>/dev/null || echo false)}" | respond ;;
  "api repos/acme/app/commits/"*"/status"*)
    sha=$(sed -E 's#^api repos/acme/app/commits/([^/ ]+)/status.*#\1#' <<<"$*")
    # A line of $FIX/status-<sha> is "<context> <state> [<epoch it was set at>]"; the last line of a context wins.
    { cat "$FIX/status-$sha" 2>/dev/null || true; } | jq -Rn '[inputs | split(" ") | {key: .[0], value: {state: .[1], at: .[2]}}] | from_entries
      | to_entries | {statuses: map({context: .key, state: .value.state, updated_at: (.value.at | if . then tonumber | todate else null end)})}' | respond ;;
  "api repos/acme/app/statuses/"*)
    sha=$(sed -E 's#^api repos/acme/app/statuses/([^ ]+) .*#\1#' <<<"$*")
    st="" cx=""
    for a in "$@"; do case $a in state=*) st=${a#state=} ;; context=*) cx=${a#context=} ;; esac; done
    echo "$cx $st" >>"$FIX/status-$sha" ;;
  "api repos/acme/app/pulls?state=open"*) [ ! -f "$FIX/gh-hang" ] || sleep 30; { cat "$FIX/open-prs.json" 2>/dev/null || echo '[]'; } | respond ;;
  "api repos/acme/app/pulls/"[0-9]*" -X PATCH"*) touch "$FIX/closed-$(sed -E 's#^api repos/acme/app/pulls/([0-9]+).*#\1#' <<<"$*")" ;;
  "pr view "*"--json state --jq .state") cat "$FIX/state-$3" 2>/dev/null || echo OPEN ;;
  "pr merge "*)
    [ ! -f "$FIX/merge-fails" ] || { echo "Pull request is not mergeable" >&2; exit 1; }
    if [[ $* == *--auto* ]]; then
      [ ! -f "$FIX/no-auto" ] || { echo "auto merge is not allowed for this repository" >&2; exit 1; }
      [ -f "$FIX/auto-queues" ] || echo MERGED >"$FIX/state-$3"
    else
      echo MERGED >"$FIX/state-$3"
      jq -c --argjson n "$3" 'map(select(.number != $n))' "$FIX/open-prs.json" >"$FIX/open-prs.tmp" && mv "$FIX/open-prs.tmp" "$FIX/open-prs.json"
    fi ;;
  "pr update-branch "*)
    [ ! -f "$FIX/update-conflict" ] || { echo "merge conflict between base and head" >&2; exit 1; }
    jq -c --arg s "$(cat "$FIX/rebase-$3")" '.head.sha = $s | .mergeable_state = "clean"' "$FIX/pull-$3.json" >"$FIX/pull-$3.tmp"
    mv "$FIX/pull-$3.tmp" "$FIX/pull-$3.json"
    cp "$FIX/pull-$3.json" "$FIX/open.d/$3.json"
    jq -s '.' "$FIX"/open.d/*.json >"$FIX/open-prs.json" ;;
  "issue list"*) { cat "$FIX/issues.json" 2>/dev/null || echo '[]'; } | respond ;;
  "issue create"*)
    # The tickets serve files (#497): kept in $FIX/issues.json, which `issue list` serves back.
    t="" bf="" prev=""
    for a in "$@"; do [ "$prev" = --title ] && t=$a; [ "$prev" = --body-file ] && bf=$a; prev=$a; done
    n=$(jq '[500, (.[].number + 1)] | max' "$FIX/issues.json" 2>/dev/null || echo 500)
    [ -z "$bf" ] || cp "$bf" "$FIX/body-$n"
    jq --argjson n "$n" --arg t "$t" '. + [{number: $n, title: $t, body: "", labels: []}]' "$FIX/issues.json" >"$FIX/i" && mv "$FIX/i" "$FIX/issues.json"
    echo "https://github.com/acme/app/issues/$n" ;;
  "api repos/acme/app/dependabot/alerts"* | "api repos/acme/app/secret-scanning/alerts"*) echo '[]' | respond ;;
  "issue view "*)
    n=$(sed -E 's#^issue view ([0-9]+) .*#\1#' <<<"$*")
    jq -c --argjson n "$n" '.data.node.items.nodes[] | select(.content.number == $n) | .content
      | {title, state, labels: .labels.nodes}' "$FIX/board.json" | respond ;;
  "project item-add"*) echo "ITEM_$(sed -E 's#.*/issues/([0-9]+).*#\1#' <<<"$*")" ;;
  "project item-edit"*) ;;
  "auth status"*) [ ! -f "$FIX/gh-auth-bad" ] ;;
  "api repos/acme/app/compare/"*)
    sha=$(sed -E 's#^api repos/acme/app/compare/[^ ]*\.\.\.([^ ]+) .*#\1#' <<<"$*")
    echo "{\"behind_by\": $(cat "$FIX/behind-$sha" 2>/dev/null || echo 0)}" | respond ;;
  "api repos/acme/app/pulls/"*"/commits"*) cat "$FIX/commits-$(sed -E 's#.*/pulls/([0-9]+)/commits.*#\1#' <<<"$*").json" | respond ;;
  "api repos/acme/app/pulls/"*"/files"*) cat "$FIX/files-$(sed -E 's#.*/pulls/([0-9]+)/files.*#\1#' <<<"$*")" 2>/dev/null || echo src/app.ts ;;
  "api repos/acme/app/pulls -X POST"*)
    # A pull request opened by serve (spec 373, section 2): recorded, and served by the head queries after it.
    echo "$*" >>"$FIX/pr-created"
    br=$(sed -E 's#.* head=([^ ]+) .*#\1#' <<<"${*//$'\n'/ }")
    n=$(sed -E 's#^[a-z]+/([0-9]+)-.*#\1#' <<<"$br")
    echo "[{\"number\": $((n + 100)), \"author_association\": \"OWNER\", \"head\": {\"sha\": \"sha$n\"}, \"labels\": []}]" >"$FIX/pulls-$n"
    echo "{\"number\": $((n + 100))}" | respond ;;
  "api repos/acme/app/pulls/"*"/comments"*) { cat "$FIX/review-comments-$(sed -E 's#.*/pulls/([0-9]+)/comments.*#\1#' <<<"$*").json" 2>/dev/null || echo '[]'; } | respond ;;
  "api repos/acme/app/pulls/"*"/reviews"*) { cat "$FIX/reviews-$(sed -E 's#.*/pulls/([0-9]+)/reviews.*#\1#' <<<"$*")" 2>/dev/null || echo 0; } ;;
  "api repos/acme/app/pulls/"[0-9]*) cat "$FIX/pull-$(sed -E 's#^api repos/acme/app/pulls/([0-9]+).*#\1#' <<<"$*").json" | respond ;;
  "api repos/acme/app/pulls?head="*)
    n=$(sed -E 's#.*head=acme:[a-z]+/([0-9]+)-.*#\1#' <<<"$*")
    { cat "$FIX/pulls-$n" 2>/dev/null || echo '[]'; } | respond ;;
  "api repos/acme/app/issues/"*"/sub_issues"*)
    { cat "$FIX/subs-$(sed -E 's#^api repos/acme/app/issues/([0-9]+)/.*#\1#' <<<"$*").json" 2>/dev/null || echo '[]'; } | respond ;;
  "api -X POST repos/acme/app/issues/"*"/sub_issues"*) echo "$*" >>"$FIX/sub-issues" ;;
  "api repos/acme/app/issues/"[0-9]*" --jq .id") echo 1 ;;
  "api repos/acme/app/issues/"+([0-9])" -X PATCH"*) echo "$*" >>"$FIX/issue-patch" ;;
  "api repos/acme/app/issues/"+([0-9])" --jq "*) { cat "$FIX/issue-$(sed -E 's#^api repos/acme/app/issues/([0-9]+) .*#\1#' <<<"$*").json" 2>/dev/null || true; } | respond ;;
  "api repos/acme/app/issues/"*"/comments"*)
    # The comments of an issue: $FIX/comments-<n>.json holds them (body, author_association); a POST is only logged.
    { cat "$FIX/comments-$(sed -E 's#^api repos/acme/app/issues/([0-9]+)/.*#\1#' <<<"$*").json" 2>/dev/null || echo '{}'; } | respond ;;
  "api repos/acme/app/issues/"*"/labels"*) echo '[]' ;;
  "pr list"*"--state merged"*) cat "$FIX/merged-prs" 2>/dev/null || echo '[]' ;;
  "pr view "*) n=$(sed -E 's#^pr view ([0-9]+) .*#\1#' <<<"$*"); cat "$FIX/pr-$n.json" ;;
  "pr list"*) echo '[]' ;;
  "api repos/acme/app/branches?protected"*) ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
STUB
cat >"$work/stub/claude" <<'STUB'
#!/usr/bin/env bash
# `claude auth status` (serve's health probe before a launch) is no session: it answers and logs nothing.
[ "${1:-}" != auth ] || exit 0
args=("$@")
for ((i = 0; i < $#; i++)); do [ "${args[i]}" != --model ] || model=${args[i + 1]}; done
tag=$(basename "$PWD")
[[ $PWD == */senior-mode/worktrees/* ]] && tag=app-$tag
echo "$tag $model run=${SENIOR_MODE_RUN:-} role=${SENIOR_MODE_ROLE:-}" >>"$CLAUDE_LOG"
if [[ ${!#} == *"guard probe"* ]]; then
  echo '{"type": "user", "message": {"content": "senior-mode: skipping checks is denied (core.hooksPath); fix what the check reports instead."}}'
  exit 0
fi
n=$(sed -nE 's#.*/senior-mode/worktrees/[^/]+/(review-|idea-)?([0-9]+)(-[rb][0-9]+)?$#\2#p' <<<"$PWD")
[ -n "$n" ] || exit 0
printf '%s\n' "${*:1:$#-1}" >"$FIX/args-$n"
# One line per session of the ticket, `<cwd> <arguments>`, and the meta serve had written when the session started (#388).
printf '%s %s\n' "$PWD" "${*:1:$#-1}" >>"$FIX/args-all-$n"
cp "$FIX/../app/.git/senior-mode/serve/$n.meta" "$FIX/meta-at-start-$n" 2>/dev/null || true
# --resume <id>: $FIX/resume-fail-<n> makes the id unknown to claude, as a transcript that is gone is.
for ((i = 0; i < $#; i++)); do [ "${args[i]}" != --resume ] || resume=${args[i + 1]}; done
if [ -n "${resume:-}" ] && [ -f "$FIX/resume-fail-$n" ]; then
  echo "No conversation found with session ID: $resume" >&2
  exit 1
fi
# $FIX/transcript-<n>: the transcript the session writes (#360), where claude keeps it: $CLAUDE_CONFIG_DIR/projects/<cwd>/<--session-id>.jsonl.
for ((i = 0; i < $#; i++)); do [ "${args[i]}" != --session-id ] || sid=${args[i + 1]}; done
if [ -n "${sid:-}" ] && [ -f "$FIX/transcript-$n" ]; then
  mkdir -p "$CLAUDE_CONFIG_DIR/projects/-work-tree"
  cp "$FIX/transcript-$n" "$CLAUDE_CONFIG_DIR/projects/-work-tree/$sid.jsonl"
fi
fx=$FIX/claude-$n-$model-${SENIOR_MODE_ROLE:-}
# The k-th session of that ticket, model and role plays <fixture>.<k> when it exists; the prompt it got is kept.
k=$(($(cat "$FIX/calls-$n-$model-${SENIOR_MODE_ROLE:-}" 2>/dev/null || echo 0) + 1))
echo "$k" >"$FIX/calls-$n-$model-${SENIOR_MODE_ROLE:-}"
printf '%s\n' "${!#}" >"$FIX/prompt-$n-${SENIOR_MODE_ROLE:-}-$k"
if [ -f "$fx.$k" ]; then fx=$fx.$k
elif [ ! -f "$fx" ]; then fx=$FIX/claude-$n-$model; [ -f "$fx.$k" ] && fx=$fx.$k
fi
[ -f "$fx" ] || exit 1
case $(sed -n 3p "$fx") in
  hang)
    sleep 300 &
    echo "$$ $!" >"$FIX/pids-$n"
    wait ;;
  slow) for _ in $(seq 600); do [ -f "$FIX/release-$n" ] && break; sleep 0.1; done ;;
  busy) for i in $(seq 30); do echo "$i" >>busy.txt; sleep 0.3; done; rm -f busy.txt ;;
  spin) end=$((SECONDS + 30)); while [ "$SECONDS" -lt "$end" ]; do :; done ;;
  flaky*:*)
    # flaky:<message> dies once, flaky<k>:<message> k times (the count is in $FIX/flaky-done-<n>-<model>).
    spec=$(sed -n 3p "$fx")
    k=${spec%%:*}
    k=${k#flaky}
    done_=$(cat "$FIX/flaky-done-$n-$model" 2>/dev/null || echo 0)
    if [ "$done_" -lt "${k:-1}" ]; then
      echo $((done_ + 1)) >"$FIX/flaky-done-$n-$model"
      echo "${spec#*:}" >&2
      exit 1
    fi ;;
  vanish:*)
    # vanish:<message> says it on stderr and takes the whole session group down: no exit file (#819).
    echo "$(sed -n 3p "$fx" | cut -d: -f2-)" >&2
    kill -KILL -- "-$(ps -o pgid= -p $$ | tr -d ' ')" ;;
  limit)
    jq -nc --rawfile m "$FIX/limit-msg" '{type: "result", is_error: true, result: $m}'
    exit 1 ;;
esac
outcome=$(sed -n 1p "$fx")
[ -z "$outcome" ] || echo "$outcome" >"$SENIOR_MODE_RUN_OUTCOME"
# #352: the plan file of the session ($SENIOR_MODE_RUN_PLAN): $FIX/plan-<n> holds it ("none": no file), else an approved plan.
if [ ! -f "$FIX/plan-$n" ]; then printf 'plan 1:\nx\narchitect 1: approve\n' >"$SENIOR_MODE_RUN_PLAN"
elif [ "$(cat "$FIX/plan-$n")" != none ]; then cp "$FIX/plan-$n" "$SENIOR_MODE_RUN_PLAN"; fi
# A batch session (#263) writes one outcome line per ticket: $FIX/outcome-<lead> holds them.
[ ! -f "$FIX/outcome-$n" ] || cp "$FIX/outcome-$n" "$SENIOR_MODE_RUN_OUTCOME"
case $(sed -n 2p "$fx") in
  pr) num=$((n + 100)) ;;
  pr:*) num=$(sed -n 2p "$fx"); num=${num#pr:} ;;
  *) num="" ;;
esac
# $FIX/board-after-<n>: the board the session leaves behind it (the ticket moved by something it ran).
[ ! -f "$FIX/board-after-$n" ] || cp "$FIX/board-after-$n" "$FIX/board.json"
# $FIX/pr-body-<n>: the body of the pull request the session opens (#820).
[ -z "$num" ] || jq -nc --argjson num "$num" --arg n "$n" --arg b "$(cat "$FIX/pr-body-$n" 2>/dev/null)" \
  '[{number: $num, author_association: "OWNER", head: {sha: "sha\($n)"}, labels: [], body: $b}]' >"$FIX/pulls-$n"
case $(sed -n 4p "$fx") in
  review:*) echo "senior-mode/review $(sed -n 4p "$fx" | cut -d: -f2)" >>"$FIX/status-$(git rev-parse HEAD)" ;;
  commit)
    tf=tests-$n.txt
    [ "$k" = 1 ] || tf=tests-$n-$k.txt
    echo "red $n" >"$tf"; git add "$tf"; git -c user.name=t -c user.email=t@t commit -q -m "test: red tests" ;;
esac
# $FIX/after-<n>: a shell snippet run when the session is about to end (something it did to the machine).
[ ! -f "$FIX/after-$n" ] || bash "$FIX/after-$n"
echo '{"result": "ok", "modelUsage": {"claude-'"$model"'": {"inputTokens": 1, "outputTokens": 2}}}'
STUB
cat >"$work/stub/curl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$CURL_LOG"
[ ! -f "$FIX/curl-fails" ]
STUB
cat >"$work/stub/tmux" <<'STUB'
#!/usr/bin/env bash
case $1 in
  has-session) [ -f "$FIX/tmux-session" ] ;;
  new-session | new-window)
    touch "$FIX/tmux-session"
    [[ $* == *" -n keeper "* ]] || setsid bash -c "${*: -1}" >/dev/null 2>&1 &
    ;;
esac
STUB
cat >"$work/stub/systemctl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$SYS_LOG"
[ "$*" != "--user show-environment" ] || [ ! -f "$FIX/no-systemd" ]
STUB
cat >"$work/stub/loginctl" <<'STUB'
#!/usr/bin/env bash
echo "Linger=$(cat "$FIX/linger")"
STUB
chmod +x "$work/stub/"*
export work_git_stub="$work/gh-git" GH_SERVER="$work/lease-server"
export PATH="$work/stub:$PATH" GH_LOG="$work/gh.log" CLAUDE_LOG="$work/claude.log" SYS_LOG="$work/sys.log" CURL_LOG="$work/curl.log" FIX="$work/fix" \
  SENIOR_MODE_RETRY_DELAY=0 XDG_DATA_HOME="$work/xdg" SENIOR_MODE_POLL=0.1 CLAUDE_CONFIG_DIR="$work/claude-home" \
  SENIOR_MODE_PROBE_RETRY=0 SENIOR_MODE_MANAGED_SETTINGS="$work/managed-settings.json" XDG_CONFIG_HOME="$work/cfg" USER=tester \
  SENIOR_MODE_CONFIG_MEMO="$work/memo" SENIOR_MODE_NOW=1800000000 SENIOR_MODE_LOADAVG=0 SENIOR_MODE_DISK_FREE_MB=100000 SENIOR_MODE_DISK_FREE_FILE="$work/fix/disk-free" SENIOR_MODE_BACKOFF_JITTER=0
mkdir -p "$CLAUDE_CONFIG_DIR"
echo '{"enabledPlugins": {"senior-mode@senior-mode": true}}' >"$CLAUDE_CONFIG_DIR/settings.json"
echo no >"$FIX/linger"

git init -q --bare -b main "$work/github.com/acme/app.git"
repo="$work/app"
state="$repo/.git/senior-mode/serve"
git init -q -b main "$repo"
git -C "$repo" remote add origin "$work/github.com/acme/app.git"
mkdir -p "$repo/.claude"
fields='{"Status": {"id": "F_S", "options": {"Ready": "o1", "In progress": "o2", "In review": "o3", "Backlog": "o0", "Done": "o4"}},
  "Priority": {"id": "F_P", "options": {"P0 now": "p0", "P1 next": "p1", "P2 later": "p2", "P3 someday": "p3"}},
  "Size": {"id": "F_Z", "options": {"S": "z1", "M": "z2", "L": "z3"}}, "Paths": {"id": "F_Paths"}}'
# config <autonomy json> [<serve json> [<notify json>]]; the daily digest is off unless the notify json turns it on.
config() {
  jq -n --argjson f "$fields" --argjson a "$1" --argjson s "${2:-{\}}" --argjson nt "${3:-{\}}" '{project: {id: "PVT_1", owner: "acme", number: 3, fields: $f},
    autonomy: ({minMemoryMB: 0, parallel: 1, maxConsecutiveFailures: 2, ticketsPerHour: 6, maxWorktrees: 1000} + $a), wip: 1, bestOf: {n: 2}, process: {profile: "strict"},
    serve: $s, notify: ({digest: false} + $nt), github: {protection: "ruleset"}, audit: false,
    checks: [{name: "ok", run: "true"}], protected: ($ENV.PROT // "" | if . == "" then [] else split(",") end)}' >"$repo/.claude/senior-mode.json"
  git -C "$repo" add -A
  git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: config" --allow-empty
  git -C "$repo" push -q origin main
}
# board <number>...: Ready tickets, P1, in number order.
board() {
  local items="[]" n
  for n in "$@"; do
    items=$(jq -c --argjson n "$n" '. + [{fieldValues: {nodes: [{name: "Ready", field: {name: "Status"}},
      {name: "P1 next", field: {name: "Priority"}}, {name: "S", field: {name: "Size"}}]},
      content: {authorAssociation: "OWNER", number: $n, title: "Ticket \($n)", url: "u", state: "OPEN", closedAt: null,
        labels: {nodes: []}, milestone: null, blockedBy: {nodes: []}}}]' <<<"$items")
  done
  jq -nc --argjson i "$items" '{data: {node: {items: {pageInfo: {hasNextPage: false}, nodes: $i}}}}' >"$FIX/board.json"
}
session() { printf '%s\n%s\n%s\n%s\n' "$2" "${3:-}" "${4:-}" "${5:-}" >"$FIX/claude-$1"; }
# fresh: an empty state directory; once: one poll of serve in $repo.
fresh() { rm -rf "$state"; }
once() { : >"$GH_LOG"; : >"$CLAUDE_LOG"; rm -f "$FIX"/calls-*; (cd "$repo" && SENIOR_MODE_SERVE_ONCE=1 "$cli" serve) >"$work/out" 2>&1; }
started() { grep -q "^app-$1 " "$CLAUDE_LOG"; }
# outcome_of <n> <outcome>: the record serve left for the ticket under .git/senior-mode/serve/.
outcome_of() {
  jq -e --arg o "$2" '.outcome == $o' "$state/$1.json" >/dev/null 2>&1 || fail "$3: #$1 not recorded as $2: $(cat "$state/$1.json" 2>&1)"
}
# fitem <number> <status> <labels json> <body>: appends to $items a ticket with a Size, a Priority and Paths.
criteria=$'## Acceptance criteria\n\n- Given a, when b, then c.\n'
# fitem <number> <status> <labels json> <body>: appends to $items a ticket with a Size, a Priority and Paths.
fitem() {
  items=$(jq -c --argjson n "$1" --arg s "$2" --argjson l "$3" --arg b "$4" '. + [{fieldValues: {nodes: [{name: $s, field: {name: "Status"}},
    {name: "P1 next", field: {name: "Priority"}}, {name: "S", field: {name: "Size"}}, {text: "docs/**", field: {name: "Paths"}}]},
    content: {authorAssociation: "OWNER", number: $n, title: "Ticket \($n)", url: "u", state: "OPEN", closedAt: null, body: $b,
      labels: {nodes: ($l | map({name: .}))}, milestone: null, blockedBy: {nodes: []}}}]' <<<"$items")
}
fboard() { jq -nc --argjson i "$items" '{data: {node: {items: {pageInfo: {hasNextPage: false}, nodes: $i}}}}' >"$FIX/board.json"; }
paths_of() { # <ticket> <globs>: Paths of a ticket of the board
  jq -c --argjson n "$1" --arg p "$2" '(.data.node.items.nodes[] | select(.content.number == $n) | .fieldValues.nodes)
    += [{text: $p, field: {name: "Paths"}}]' "$FIX/board.json" >"$work/b" && mv "$work/b" "$FIX/board.json"
}
size_item() { jq -nc --arg s "$2" '{data: {repository: {issue: {projectItems: {nodes: [{project: {id: "PVT_1"},
  fieldValues: {nodes: [{name: $s, field: {name: "Size"}}]}}]}}}}}' >"$FIX/item-$1.json"; }
gd_config() { # <jq filter>: the config on the base branch (it is read from there)
  jq "$1" "$repo/.claude/senior-mode.json" >"$work/cfg.json" && mv "$work/cfg.json" "$repo/.claude/senior-mode.json"
  git -C "$repo" -c user.name=t -c user.email=t@t commit -qam "chore: config" --allow-empty
  git -C "$repo" push -q origin main
}
# The pull request helpers: the remote has real branches (a scratch clone, made at the first use, makes them), gh serves the
# open pull requests, their merge state and their statuses from $FIX.
scratch=$work/scratch
gitx() {
  [ -d "$scratch/.git" ] || git clone -q "$work/github.com/acme/app.git" "$scratch"
  git -C "$scratch" -c user.name=t -c user.email=t@t "$@"
}
# mkbranch <branch> <file>: a commit adding <file> on a branch of the remote, from its main; prints the sha.
mkbranch() {
  gitx fetch -q origin
  gitx checkout -q -B "$1" origin/main
  echo "$1" >"$scratch/$2"
  gitx add "$2"
  gitx commit -q -m "feat: $2"
  gitx push -q -f origin "$1"
  gitx rev-parse HEAD
}
# mkrebased <branch> <old sha> [<file>]: the patch of <old> on the main of the remote, as the server's rebase
# makes it; with <file>, the patch changed. On the branch rebased-<branch>. Prints the sha.
mkrebased() {
  gitx fetch -q origin
  gitx checkout -q -B "rebased-$1" origin/main
  gitx cherry-pick "$2" >/dev/null
  if [ -n "${3:-}" ]; then
    echo changed >"$scratch/$3"
    gitx add "$3"
    gitx commit -q --amend --no-edit
  fi
  gitx push -q -f origin "rebased-$1"
  gitx rev-parse HEAD
}
# boardx <n>:<Status>:<Size>:<Priority>[:<label>]...: the tickets of the board.
boardx() {
  local items="[]" spec n st sz pr lb
  for spec in "$@"; do
    IFS=: read -r n st sz pr lb <<<"$spec"
    items=$(jq -c --argjson n "$n" --arg st "$st" --arg sz "$sz" --arg pr "$pr" --arg lb "$lb" '. + [{fieldValues: {nodes:
      [{name: $st, field: {name: "Status"}}, {name: $pr, field: {name: "Priority"}}, {name: $sz, field: {name: "Size"}}]},
      content: {authorAssociation: "OWNER", number: $n, title: "Ticket \($n)", url: "u", state: "OPEN", closedAt: null,
        labels: {nodes: (if $lb == "" then [] else [{name: $lb}] end)}, milestone: null, blockedBy: {nodes: []}}}]' <<<"$items")
  done
  jq -nc --argjson i "$items" '{data: {node: {items: {pageInfo: {hasNextPage: false}, nodes: $i}}}}' >"$FIX/board.json"
}
prs_reset() { rm -rf "$FIX/open.d" "$FIX/open-prs.json" "$FIX"/pull-*.json "$FIX"/state-* "$FIX"/status-* "$FIX"/closed-* "$FIX/allow-auto" "$FIX/auto-queues" "$FIX/no-auto" "$FIX/merge-fails" "$FIX/update-conflict"; }
# pr <number> <branch> <sha> <mergeable_state> [<label>]: an open pull request (PRBODY: its body, PRBASE: its base branch).
pr() {
  mkdir -p "$FIX/open.d"
  jq -nc --argjson p "$1" --arg b "$2" --arg s "$3" --arg m "$4" --arg l "${5:-}" '{number: $p, draft: false, author_association: "OWNER", head: {ref: $b, sha: $s},
    mergeable_state: $m, labels: (if $l == "" then [] else [{name: $l}] end), body: ($ENV.PRBODY // "")}
    + (if $ENV.PRBASE then {base: {ref: $ENV.PRBASE}} else {} end)' >"$FIX/open.d/$1.json"
  cp "$FIX/open.d/$1.json" "$FIX/pull-$1.json"
  jq -s '.' "$FIX"/open.d/*.json >"$FIX/open-prs.json"
}
# st <sha> <context state>...: the statuses of a commit.
st() { local sha=$1; shift; printf '%s\n' "$@" >"$FIX/status-$sha"; }
green() { st "$1" "senior-mode/ci success" "senior-mode/review success" "senior-mode/security success"; }
status_of() { sed -n "s#^$2 ##p" "$FIX/status-$1" | tail -n 1; }
merged() { echo MERGED >"$FIX/state-$1"; jq -c --argjson n "$1" 'map(select(.number != $n))' "$FIX/open-prs.json" >"$FIX/open-prs.tmp" && mv "$FIX/open-prs.tmp" "$FIX/open-prs.json"; }
done_count() { grep -c 'item-edit.*--single-select-option-id o4' "$GH_LOG" || true; }
