#!/usr/bin/env bash
# Tests for the shape of a cross-repo epic (#457, spec 329 §5.1): `## Contract` with four keys, sub-issues labelled
# contract:produce, contract:consume and contract:remove with the edges produce, then every consume, then remove, every
# repository served; `ready` refuses an epic whose shape is wrong and `status` lists it. Offline: gh is a stub that serves
# the Project (the epic and its sub-issues), the served set and the comments it is given.
# shellcheck disable=SC2016,SC2119,SC2120 # jq programs and stub bodies; ready takes no argument here
set -u
root=$(cd "$(dirname "$0")/../../../.." && pwd)
plugin=$root/plugins/senior-mode
cli=$plugin/bin/senior-mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

mkdir -p "$work/stub" "$work/fix/cfg"
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_LOG"
case "$*" in
  "api graphql --input -")
    q=$(cat)
    if grep -q ServedItems <<<"$q"; then echo served >>"$FIX/served-asked"; cat "$FIX/served-items.json"
    elif grep -q ServedAdoption <<<"$q"; then
      out="{\"data\": {"
      i=0
      while o=$(jq -r --arg k "o$i" '.variables[$k] // empty' <<<"$q") && [ -n "$o" ]; do
        n=$(jq -r --arg k "n$i" '.variables[$k]' <<<"$q")
        f=$FIX/cfg/$o--$n
        [ "$i" -eq 0 ] || out+=","
        if [ -f "$f" ]; then out+="\"r$i\": {\"object\": {\"text\": $(jq -Rs . <"$f")}}"; else out+="\"r$i\": {\"object\": null}"; fi
        i=$((i + 1))
      done
      echo "$out}}"
    elif grep -q 'issues(states: OPEN' <<<"$q"; then echo '{"data": {"repository": {"issues": {"pageInfo": {"hasNextPage": false}, "nodes": []}}}}'
    elif grep -q 'milestones(first' <<<"$q"; then echo '{"data": {"repository": {"milestones": {"nodes": []}}}}'
    else cat "$FIX/board.json"; fi ;;
  "project item-add"*) echo "ITEM_$(sed -E 's#.*/issues/([0-9]+).*#\1#' <<<"$*")" ;;
  "project item-edit"*) ;;
  "api repos/acme/app/issues/"*"/labels"*) echo '[]' ;;
  "api repos/acme/app/issues/"*"/comments"*) echo '{}' ;;
  "api repos/acme/app/branches"* | "pr list"*) echo '[]' ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$work/stub/gh"
export PATH="$work/stub:$PATH" GH_LOG="$work/gh.log" FIX="$work/fix" SENIOR_MODE_RETRY_DELAY=0 XDG_DATA_HOME="$work/xdg"

repo="$work/repo"
git init -q "$repo"
git -C "$repo" remote add origin git@github.com:acme/app.git
mkdir -p "$repo/.claude"
echo '{"project": {"id": "PVT_1", "owner": "acme", "number": 3, "fields": {"Status": {"id": "F_S", "options": {"Backlog": "o1", "Ready": "o2"}}}}}' >"$repo/.claude/senior-mode.json"
echo '{"org": {"inherit": false}}' >"$repo/.claude/senior-mode.local.json"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: config"

# The Project holds acme/app, acme/api, acme/web and acme/worker, adopted; acme/legacy is on it but names no Project.
adopt() { printf '{"project": {"id": "PVT_1", "owner": "acme"}}\n' >"$FIX/cfg/acme--$1"; }
for r in app api web worker; do adopt "$r"; done
jq -nc '[("acme/app", "acme/api", "acme/web", "acme/worker", "acme/legacy")] | map({isArchived: false, content: {repository: {nameWithOwner: ., isArchived: false}}})
  | {data: {node: {items: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: .}}}}' >"$FIX/served-items.json"

criteria=$'## Context\n\nx\n\n## Acceptance criteria\n\n- Given a, when b, then c.\n'
contract=$'## Contract\nName: invoice-api\nVersion: v2 adds `POST /v2/invoices`; v1 keeps working until the removal step\nCompatible: v1 clients are unaffected while both paths exist\nRemove when: every consumer ticket is merged and released\n'
agent=$'\nfiled-by: agent\n'

# sub <repository> <number> <state> <role|-> <blocked-by refs, space separated>: a sub-issue as the Project query reads it.
subs="[]"
sub() {
  local labels='[]' blk='[]' ref
  [ "$4" = - ] || labels=$(jq -nc --arg r "contract:$4" '[$r]')
  for ref in $5; do
    blk=$(jq -c --arg r "${ref%#*}" --argjson n "${ref#*#}" '. + [{number: $n, state: "OPEN", repository: {nameWithOwner: $r}}]' <<<"$blk")
  done
  subs=$(jq -c --arg r "$1" --argjson n "$2" --arg s "$3" --argjson l "$labels" --argjson b "$blk" \
    '. + [{number: $n, state: $s, repository: {nameWithOwner: $r}, labels: {nodes: ($l | map({name: .}))}, blockedBy: {nodes: $b}}]' <<<"$subs")
}
# The right shape: produce api#1, consumes web#3 and worker#4 (blocked by api#1), remove api#5 (blocked by both).
good() {
  subs="[]"
  sub acme/api 1 OPEN produce ""
  sub acme/web 3 OPEN consume "acme/api#1"
  sub acme/worker 4 OPEN consume "acme/api#1"
  sub acme/api 5 OPEN remove "acme/web#3 acme/worker#4"
}
# board <epic body>: one Backlog epic #20 filed by an agent, M, with Paths and criteria, and the sub-issues in $subs.
board() {
  jq -nc --arg b "$1$criteria$agent" --argjson s "$subs" '{data: {node: {items: {pageInfo: {hasNextPage: false}, nodes: [{
    id: "I20", updatedAt: "2026-11-01T00:00:00Z", isArchived: false,
    fieldValues: {nodes: [{name: "Backlog", field: {name: "Status"}}, {name: "P1 next", field: {name: "Priority"}}, {name: "M", field: {name: "Size"}},
      {text: "docs/**", field: {name: "Paths"}}]},
    content: {authorAssociation: "OWNER", number: 20, title: "Invoice API v2", url: "https://github.com/acme/app/issues/20", state: "OPEN", closedAt: null,
      body: $b, labels: {nodes: [{name: "epic"}]}, milestone: null, blockedBy: {nodes: []}, subIssues: {nodes: $s}}}]}}}}' >"$FIX/board.json"
}
ready() { : >"$GH_LOG"; : >"$FIX/served-asked"; (cd "$repo" && "$cli" ready "$@") >"$work/out" 2>"$work/err"; }
sm() { (cd "$repo" && "$cli" "$@") >"$work/out" 2>"$work/err"; }
comment() { grep -F 'issues/20/comments' "$GH_LOG"; }
held() { grep -qF "api repos/acme/app/issues/20/labels -f labels[]=needs-human" "$GH_LOG"; }
made_ready() { grep -q 'item-edit.*--single-select-option-id o2' "$GH_LOG"; }

# A: criterion 1, the framing prompts say how a cross-repo idea is filed: the contract, the four keys, the three roles, the edges,
# `issue create --repo`, each Paths in its own repository, the version each consume moves to.
for f in skills/frame/reference.md skills/frame/SKILL.md agents/architect.md; do
  [ -f "$plugin/$f" ] || fail "A: $f missing"
done
ref=$plugin/skills/frame/reference.md
for want in '## Contract' 'Name:' 'Version:' 'Compatible:' 'Remove when:' 'contract:produce' 'contract:consume' 'contract:remove' \
  '--repo' '--parent' '--blocked-by' 'Paths' 'blocked by every produce' 'blocked by every consume'; do
  grep -qF -- "$want" "$ref" || fail "A: skills/frame/reference.md does not say '$want'"
done
grep -qiE 'version.*(moves|migrate)' "$ref" || fail "A: the reference does not say a consume states the version it moves to"
grep -q 'cross-repo' "$plugin/skills/frame/SKILL.md" || fail "A: the frame skill does not mention a cross-repo epic"
grep -q 'cross-repo' "$plugin/agents/architect.md" || fail "A: the architect does not know the cross-repo epic"
grep -q 'contract:' "$plugin/agents/architect.md" || fail "A: the architect does not know the contract labels"
grep -q 'contract:produce' "$root/docs/guide/skills.md" || fail "A: docs/guide/skills.md does not describe it"

# B: the labels are created by setup github with the others.
for l in contract:produce contract:consume contract:remove; do
  grep -qE "^$l\|[0-9a-f]{6}\|" "$plugin/bin/lib/setup.sh" || fail "B: setup.sh does not define the label $l"
done

# C: a well-formed epic across three repositories, all served, is Ready; the served set was read.
good
board "$contract"
ready || fail "C: ready failed: $(cat "$work/err")"
made_ready || fail "C: a well-formed epic is not Ready: $(cat "$work/out") $(cat "$work/err")"
held && fail "C: a well-formed epic got needs-human: $(comment)"
[ -s "$FIX/served-asked" ] || fail "C: the served set was not read for an epic across repositories"

# D: no remove ticket: not Ready, the comment says it.
subs="[]"
sub acme/api 1 OPEN produce ""
sub acme/web 3 OPEN consume "acme/api#1"
sub acme/worker 4 OPEN consume "acme/api#1"
board "$contract"
ready || fail "D: ready failed: $(cat "$work/err")"
made_ready && fail "D: an epic with no remove ticket was set Ready"
held || fail "D: no needs-human on an epic with no remove ticket"
comment | grep -qF 'no contract:remove ticket' || fail "D: the comment does not say 'no contract:remove ticket': $(comment)"
grep -qF '#20 needs-human: ' "$work/out" || fail "D: ready does not report it: $(cat "$work/out")"

# E: a consume that is not blocked by the produce, a remove not blocked by a consume: each is named.
subs="[]"
sub acme/api 1 OPEN produce ""
sub acme/web 3 OPEN consume ""
sub acme/worker 4 OPEN consume "acme/api#1"
sub acme/api 5 OPEN remove "acme/web#3"
board "$contract"
ready || fail "E: ready failed: $(cat "$work/err")"
made_ready && fail "E: a consume not blocked by the produce was set Ready"
comment | grep -qF 'consume acme/web#3 is not blocked by produce acme/api#1' || fail "E: the consume is not named: $(comment)"
comment | grep -qF 'remove acme/api#5 is not blocked by consume acme/worker#4' || fail "E: the remove is not named: $(comment)"
comment | grep -qF 'acme/worker#4 is not blocked' && fail "E: a consume that is blocked is named: $(comment)"

# F: an edge from a consume or a remove to the produce.
good
subs=$(jq -c '(.[] | select(.repository.nameWithOwner == "acme/api" and .number == 1) | .blockedBy.nodes) = [{number: 3, state: "OPEN", repository: {nameWithOwner: "acme/web"}}]' <<<"$subs")
board "$contract"
ready || fail "F: ready failed: $(cat "$work/err")"
made_ready && fail "F: an edge from a consume to the produce was set Ready"
comment | grep -qF 'produce acme/api#1 is blocked by consume acme/web#3' || fail "F: the edge is not named: $(comment)"

# G: a key of the contract missing, or the section.
good
board "${contract/Compatible:/Compat:}"
ready || fail "G: ready failed: $(cat "$work/err")"
made_ready && fail "G: an epic with an incomplete contract was set Ready"
comment | grep -qF 'Compatible' || fail "G: the missing key is not named: $(comment)"
comment | grep -qE 'Name|Version|Remove when' && fail "G: a key that is there is named: $(comment)"
board "${contract/Remove when: every*/Remove when:}"$'\n'
ready || fail "G: ready failed: $(cat "$work/err")"
comment | grep -qF 'Remove when' || fail "G: an empty key is not named: $(comment)"
board $'Just prose.\n'
ready || fail "G: ready failed: $(cat "$work/err")"
made_ready && fail "G: an epic with no contract was set Ready"
comment | grep -qF '## Contract' || fail "G: the missing section is not named: $(comment)"

# H: a sub-issue in a repository outside the served set: needs-human, the comment names the repository.
good
sub acme/legacy 9 OPEN consume "acme/api#1"
board "$contract"
ready || fail "H: ready failed: $(cat "$work/err")"
made_ready && fail "H: an epic with a sub-issue in an unadopted repository was set Ready"
held || fail "H: no needs-human"
comment | grep -qF 'acme/legacy' || fail "H: the repository is not named: $(comment)"
comment | grep -qF 'not adopted' || fail "H: the reason is not given: $(comment)"

# I: status flags the epics of D and H and lists the unserved one as waiting on a human; a good epic is not listed.
sm status --json || fail "I: status failed: $(cat "$work/err")"
jq -e '.epicShape | length == 1 and .[0].number == 20 and .[0].waiting == true and (.[0].problems | any(contains("acme/legacy")))' "$work/out" >/dev/null ||
  fail "I: status --json does not flag the epic with an unserved sub-issue: $(jq -c .epicShape "$work/out")"
sm status || fail "I: status text failed: $(cat "$work/err")"
grep -E '^  #20 .*acme/legacy.*waiting on a human' "$work/out" >/dev/null || fail "I: status text does not list it as waiting on a human: $(cat "$work/out")"
subs="[]"
sub acme/api 1 OPEN produce ""
sub acme/web 3 OPEN consume "acme/api#1"
board "$contract"
sm status --json || fail "I: status failed: $(cat "$work/err")"
jq -e '.epicShape[0].problems | any(contains("no contract:remove ticket"))' "$work/out" >/dev/null || fail "I: status does not say the shape: $(jq -c .epicShape "$work/out")"
jq -e '.epicShape[0].waiting == false' "$work/out" >/dev/null || fail "I: an epic with a served shape error is waiting on a human by its unserved repository"
good
board "$contract"
sm status --json || fail "I: status failed: $(cat "$work/err")"
jq -e '(.epicShape // []) | length == 0' "$work/out" >/dev/null || fail "I: status flags a well-formed epic: $(jq -c .epicShape "$work/out")"

# J: criterion 6, an epic whose tickets are all in one repository is ordinary: no shape, no contract needed, the served set unread.
subs="[]"
sub acme/api 1 OPEN - ""
sub acme/api 2 OPEN - ""
board $'No contract here.\n'
ready || fail "J: ready failed: $(cat "$work/err")"
made_ready || fail "J: an ordinary epic is not Ready: $(cat "$work/out") $(cat "$work/err")"
held && fail "J: an ordinary epic got needs-human: $(comment)"
[ -s "$FIX/served-asked" ] && fail "J: the served set was read for an ordinary epic"
sm status --json || fail "J: status failed: $(cat "$work/err")"
jq -e '(.epicShape // []) | length == 0' "$work/out" >/dev/null || fail "J: status flags an ordinary epic: $(jq -c .epicShape "$work/out")"
subs="[]"
board $'No sub-issue.\n'
ready || fail "J: ready failed: $(cat "$work/err")"
made_ready || fail "J: an epic with no sub-issue is not Ready: $(cat "$work/out") $(cat "$work/err")"

[ "$failures" -eq 0 ] && echo "epic shape: all cases pass"
exit "$((failures > 0))"
