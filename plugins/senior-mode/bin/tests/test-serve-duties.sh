#!/usr/bin/env bash
# Tests for `senior-mode serve`: the duties of the daemon. Dependency freshness, the gardening of the notes and of docs/architecture.md, the debt
# tickets, the framing of the raw ideas. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
groups=2
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

gd_epic='{"number": 7, "title": "Maintenance", "body": "", "labels": [{"name": "maintenance"}]}'
if want 1; then
# DF: dependency freshness (#497, spec 471 section 8). Once a week serve reads the outdated list of the ecosystem
# (`npm outdated --json` here, a stub) and files one `chore(deps): <package> <from> to <to>` ticket per major, reusing
# an open one of the same title. The time of the pass is kept in <serve dir>/deps-at, as the digest keeps its own.
cat >"$work/stub/npm" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$NPM_LOG"
[ "$1 $2" = "outdated --json" ] || exit 0
cat "$FIX/npm-outdated.json" 2>/dev/null || echo '{}'
exit 1
STUB
chmod +x "$work/stub/npm"
export NPM_LOG="$work/npm.log"
echo '{"name": "app", "dependencies": {"next": "^14.2.0", "react": "^18.2.0"}}' >"$repo/package.json"
echo '{"next": {"current": "14.2.0", "wanted": "14.2.5", "latest": "15.0.0", "dependent": "app"},
  "react": {"current": "18.2.0", "wanted": "18.3.1", "latest": "18.3.1", "dependent": "app"}}' >"$FIX/npm-outdated.json"
echo '[]' >"$FIX/issues.json"
config '{}'
board
dep_tickets() { jq -r '[.[] | select(.title | startswith("chore(deps): "))] | length' "$FIX/issues.json"; }
fresh
: >"$NPM_LOG"
SENIOR_MODE_NOW=1800000000 once || fail "DF: serve failed: $(cat "$work/out")"
grep -q '^outdated --json' "$NPM_LOG" || fail "DF: the outdated list was not read: $(cat "$NPM_LOG")"
[ "$(dep_tickets)" = 1 ] || fail "DF: not one ticket for the major of next: $(cat "$FIX/issues.json")"
jq -e 'any(.[]; .title == "chore(deps): next 14.2.0 to 15.0.0")' "$FIX/issues.json" >/dev/null ||
  fail "DF: the ticket is not titled for next 14.2.0 to 15.0.0: $(cat "$FIX/issues.json")"
jq -e 'any(.[]; .title | test("react"))' "$FIX/issues.json" >/dev/null && fail "DF: a minor of react became a ticket: $(cat "$FIX/issues.json")"
[ -s "$state/deps-at" ] || fail "DF: the pass is not kept in $state/deps-at"
# The same week: no new pass.
: >"$NPM_LOG"
SENIOR_MODE_NOW=1800086400 once || fail "DF: serve failed: $(cat "$work/out")"
grep -q '^outdated' "$NPM_LOG" && fail "DF: a second pass within the week: $(cat "$NPM_LOG")"
[ "$(dep_tickets)" = 1 ] || fail "DF: a second ticket within the week: $(cat "$FIX/issues.json")"
# The next week, the ticket still open: the pass runs again and files nothing more.
: >"$NPM_LOG"
SENIOR_MODE_NOW=1800700000 once || fail "DF: serve failed: $(cat "$work/out")"
grep -q '^outdated --json' "$NPM_LOG" || fail "DF: no pass a week later: $(cat "$NPM_LOG")"
[ "$(dep_tickets)" = 1 ] || fail "DF: the weekly pass run twice filed $(dep_tickets) tickets: $(cat "$FIX/issues.json")"
# A restart that lost the mark does not file a second one either.
rm -f "$state/deps-at"
SENIOR_MODE_NOW=1800700100 once || fail "DF: serve failed: $(cat "$work/out")"
[ "$(dep_tickets)" = 1 ] || fail "DF: a lost mark filed a second ticket: $(cat "$FIX/issues.json")"
# A newer major of the same package is another title, hence another ticket.
echo '{"next": {"current": "14.2.0", "wanted": "14.2.5", "latest": "16.0.0"}}' >"$FIX/npm-outdated.json"
rm -f "$state/deps-at"
SENIOR_MODE_NOW=1801400000 once || fail "DF: serve failed: $(cat "$work/out")"
jq -e 'any(.[]; .title == "chore(deps): next 14.2.0 to 16.0.0")' "$FIX/issues.json" >/dev/null || fail "DF: no ticket for 16.0.0: $(cat "$FIX/issues.json")"
# Nothing outdated, no ticket; no package.json, no pass.
echo '[]' >"$FIX/issues.json"
echo '{}' >"$FIX/npm-outdated.json"
rm -f "$state/deps-at"
SENIOR_MODE_NOW=1802000000 once || fail "DF: serve failed: $(cat "$work/out")"
[ "$(dep_tickets)" = 0 ] || fail "DF: a ticket with nothing outdated: $(cat "$FIX/issues.json")"
rm -f "$repo/package.json"
config '{}'
echo '{"next": {"current": "14.2.0", "wanted": "14.2.5", "latest": "15.0.0"}}' >"$FIX/npm-outdated.json"
rm -f "$state/deps-at"
: >"$NPM_LOG"
SENIOR_MODE_NOW=1802700000 once || fail "DF: serve failed: $(cat "$work/out")"
[ ! -s "$NPM_LOG" ] || fail "DF: npm asked in a project with no package.json: $(cat "$NPM_LOG")"
[ "$(dep_tickets)" = 0 ] || fail "DF: a ticket for a project with no package.json: $(cat "$FIX/issues.json")"

# GD: gardening of the knowledge notes (#357, spec 325 section 5). Once a day serve files one `chore(knowledge): re-verify <slug>`
# ticket (S, P2, labelled gardening, under the open epic labelled maintenance, the note as Paths) for a note on the base branch
# with more than knowledge.churnCommits commits on its paths since `verified`, or verified more than knowledge.staleMonths ago.
# Real dates here (a commit date is the real clock): the notes are verified relative to today.
note() { # <slug> <verified> <paths json>
  mkdir -p "$repo/docs/knowledge"
  printf -- '---\npaths: %s\nverified: %s\norigin: retro\nkind: pitfall\n---\nBody of %s.\n' "$3" "$2" "$1" >"$repo/docs/knowledge/$1.md"
}
churn() { # <dir> <commits>
  local i
  mkdir -p "$repo/src/$1"
  for i in $(seq "$2"); do
    echo "$i" >>"$repo/src/$1/f.txt"
    git -C "$repo" add -A
    git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "feat: change $1 $i"
  done
}
gd_tickets() { jq -r '[.[] | select(.title | startswith("chore(knowledge): re-verify "))] | map(.title | sub("^chore.*verify "; "")) | sort | join(" ")' "$FIX/issues.json"; }
config '{}'
board
churn hot 16
churn warm 15
churn today 16
churn calm 3
note hot "$(date -u -d '20 days ago' +%F)" '["src/hot/**"]'
note warm "$(date -u -d '20 days ago' +%F)" '["src/warm/**"]'
note calm "$(date -u -d '20 days ago' +%F)" '["src/calm/**"]'
note today "$(date -u +%F)" '["src/today/**"]'
note old "$(date -u -d '400 days ago' +%F)" '["src/none/**"]'
note cold "$(date -u -d '500 days ago' +%F)" '["src/none/**"]'
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "docs(knowledge): notes"
git -C "$repo" push -q origin main
now=$(date +%s)
echo "[$gd_epic]" >"$FIX/issues.json"
rm -f "$FIX/sub-issues"
fresh
SENIOR_MODE_NOW=$now once || fail "GD: serve failed: $(cat "$work/out")"
[ "$(gd_tickets)" = "cold hot old" ] || fail "GD: wrong notes ticketed ($(gd_tickets)): more than 15 commits since verified, or older than 6 months, only: $(cat "$work/out")"
grep -q 'F_Paths.*docs/knowledge/hot.md' "$GH_LOG" || fail "GD: the note is not the Paths of its ticket: $(grep -c . "$GH_LOG") calls"
grep -q 'issues/7/sub_issues' "$FIX/sub-issues" 2>/dev/null || fail "GD: the tickets are not under the maintenance epic: $(cat "$FIX/sub-issues" 2>&1)"
[ "$(wc -l <"$FIX/sub-issues")" = 3 ] || fail "GD: not three tickets under the epic: $(cat "$FIX/sub-issues")"
for n in 500 501 502; do
  grep -q "issues/$n/labels.*labels\[\]=gardening" "$GH_LOG" || fail "GD: #$n is not labelled gardening"
done
grep -q 'Given the note `docs/knowledge/cold.md`' "$FIX/body-500" || fail "GD: no acceptance criterion on the note: $(cat "$FIX/body-500" 2>&1)"
grep -q 'bumps `verified`.*or deletes it, in one pull request' "$FIX/body-500" || fail "GD: the body does not say what the session does: $(cat "$FIX/body-500")"
grep -q 'filed-by: agent' "$FIX/body-500" || fail "GD: the ticket is not filed as an agent's, so ready would not take it: $(cat "$FIX/body-500")"
grep -q 'size-option z1\|--single-select-option-id z1' "$GH_LOG" || fail "GD: the ticket is not size S"
[ -s "$state/gardening-at" ] || fail "GD: the pass is not kept in $state/gardening-at"
# The same day: no second pass, nothing filed.
echo "[$gd_epic]" >"$FIX/issues.json"
SENIOR_MODE_NOW=$((now + 3600)) once || fail "GD: serve failed: $(cat "$work/out")"
[ -z "$(gd_tickets)" ] || fail "GD: a second pass within the day: $(gd_tickets)"
# A day later, a ticket open for a note: it is not filed again; the others are.
echo "[$gd_epic, {\"number\": 8, \"title\": \"chore(knowledge): re-verify hot\", \"body\": \"\", \"labels\": [{\"name\": \"gardening\"}]}]" >"$FIX/issues.json"
SENIOR_MODE_NOW=$((now + 86400)) once || fail "GD: serve failed: $(cat "$work/out")"
[ "$(gd_tickets)" = "cold hot old" ] || fail "GD: with hot open, the pass should file cold and old once more ($(gd_tickets))"
[ "$(jq '[.[] | select(.title == "chore(knowledge): re-verify hot")] | length' "$FIX/issues.json")" = 1 ] || fail "GD: a second ticket for a note that has one open"
# maintenance.maxOpen caps the open gardening tickets: 3 open, a cap of 4, one more filed (cold, the first in order).
gd_config '.maintenance = {maxOpen: 4}'
echo "[$gd_epic$(printf ', {"number": %s, "title": "chore(architecture): v%s", "body": "", "labels": [{"name": "gardening"}]}' 11 1 12 2 13 3)]" >"$FIX/issues.json"
SENIOR_MODE_NOW=$((now + 2 * 86400)) once || fail "GD: serve failed: $(cat "$work/out")"
[ "$(gd_tickets)" = "cold" ] || fail "GD: with 3 open and maxOpen 4, exactly one ticket (cold) was expected, got: $(gd_tickets)"
gd_config '.maintenance = {maxOpen: 3}'
echo "[$gd_epic$(printf ', {"number": %s, "title": "chore(architecture): v%s", "body": "", "labels": [{"name": "gardening"}]}' 11 1 12 2 13 3)]" >"$FIX/issues.json"
SENIOR_MODE_NOW=$((now + 3 * 86400)) once || fail "GD: serve failed: $(cat "$work/out")"
[ -z "$(gd_tickets)" ] || fail "GD: a ticket filed with maxOpen reached: $(gd_tickets)"
# No epic labelled maintenance: nothing is filed, and it is said.
gd_config 'del(.maintenance)'
echo '[]' >"$FIX/issues.json"
SENIOR_MODE_NOW=$((now + 4 * 86400)) once || fail "GD: serve failed: $(cat "$work/out")"
[ -z "$(gd_tickets)" ] || fail "GD: tickets filed with no maintenance epic: $(gd_tickets)"
grep -q 'no open epic labelled maintenance' "$work/out" || fail "GD: the missing epic is not said: $(cat "$work/out")"
# knowledge.churnCommits: 2 makes the 3 commits of calm one too many, and warm and today the same as before.
gd_config '.knowledge = {churnCommits: 2}'
echo "[$gd_epic]" >"$FIX/issues.json"
SENIOR_MODE_NOW=$((now + 5 * 86400)) once || fail "GD: serve failed: $(cat "$work/out")"
[ "$(gd_tickets)" = "calm cold hot old warm" ] || fail "GD: churnCommits 2 not applied ($(gd_tickets)); today has no commit after its verified day"
# No docs/knowledge on the base branch: no pass, no issue list.
git -C "$repo" rm -rq docs/knowledge src
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: drop notes"
git -C "$repo" push -q origin main
gd_config 'del(.knowledge)'
rm -f "$state/gardening-at"
echo "[$gd_epic]" >"$FIX/issues.json"
SENIOR_MODE_NOW=$((now + 6 * 86400)) once || fail "GD: serve failed: $(cat "$work/out")"
[ -z "$(gd_tickets)" ] || fail "GD: tickets filed with no notes: $(gd_tickets)"
[ ! -e "$state/gardening-at" ] || fail "GD: a pass kept with no notes"

# GA: gardening of docs/architecture.md (#347, spec 325 section 6.4). When the generated block on the base branch is out of date,
# the daily pass files one `chore(architecture): regenerate docs/architecture.md` ticket (S, P2, labelled gardening, under the
# maintenance epic, docs/architecture.md as Paths) for the docs skill, within the same budget and dedup as the knowledge notes.
ga_title="chore(architecture): regenerate docs/architecture.md"
ga_tickets() { jq -r --arg t "$ga_title" '[.[] | select(.title == $t)] | length' "$FIX/issues.json"; }
ga_push() { # <message>
  git -C "$repo" add -A
  git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "$1"
  git -C "$repo" push -q origin main
}
config '{}'
board
mkdir -p "$repo/docs"
printf '# Architecture\n\nIntro written by hand.\n' >"$repo/docs/architecture.md"
(cd "$repo" && "$cli" architecture --write >/dev/null) || fail "GA: architecture --write failed"
ga_push "docs: architecture"
echo "[$gd_epic]" >"$FIX/issues.json"
fresh
once || fail "GA: serve failed: $(cat "$work/out")"
[ "$(ga_tickets)" = 0 ] || fail "GA: a ticket for an architecture.md that is current: $(cat "$work/out")"
# A new directory: the map drifts, one ticket is filed.
mkdir -p "$repo/src/newmod"
echo x >"$repo/src/newmod/a.txt"
ga_push "feat: newmod"
rm -f "$FIX/sub-issues"
fresh
once || fail "GA: serve failed: $(cat "$work/out")"
[ "$(ga_tickets)" = 1 ] || fail "GA: no ticket for the drifting architecture.md: $(cat "$work/out")"
n=$(jq -r --arg t "$ga_title" '.[] | select(.title == $t) | .number' "$FIX/issues.json")
grep -q 'docs` skill runs `senior-mode architecture --write`' "$FIX/body-$n" || fail "GA: the body does not name the docs skill and the command: $(cat "$FIX/body-$n" 2>&1)"
grep -q 'filed-by: agent' "$FIX/body-$n" || fail "GA: the ticket is not filed as an agent's: $(cat "$FIX/body-$n")"
grep -q "issues/$n/labels.*labels\[\]=gardening" "$GH_LOG" || fail "GA: #$n is not labelled gardening"
grep -q 'F_Paths.*docs/architecture.md' "$GH_LOG" || fail "GA: docs/architecture.md is not the Paths of the ticket"
grep -q 'issues/7/sub_issues' "$FIX/sub-issues" 2>/dev/null || fail "GA: the ticket is not under the maintenance epic: $(cat "$FIX/sub-issues" 2>&1)"
! git -C "$repo" worktree list | grep -q '/tree ' || fail "GA: a worktree is left: $(git -C "$repo" worktree list)"
# The next day, the ticket still open: no duplicate.
rm -f "$state/gardening-at"
once || fail "GA: serve failed: $(cat "$work/out")"
[ "$(ga_tickets)" = 1 ] || fail "GA: a second ticket while one is open: $(ga_tickets)"
# At the cap of maintenance.maxOpen (one open gardening ticket, a cap of one): none is filed.
gd_config '.maintenance = {maxOpen: 1}'
echo "[$gd_epic, {\"number\": 9, \"title\": \"chore(deps): x\", \"body\": \"\", \"labels\": [{\"name\": \"gardening\"}]}]" >"$FIX/issues.json"
rm -f "$state/gardening-at"
once || fail "GA: serve failed: $(cat "$work/out")"
[ "$(ga_tickets)" = 0 ] || fail "GA: a ticket filed with maintenance.maxOpen reached"
# After `architecture --write` the map is current: nothing is filed, and no pass is kept for a repository with neither notes nor a drift.
gd_config 'del(.maintenance)'
(cd "$repo" && "$cli" architecture --write >/dev/null) || fail "GA: architecture --write failed"
ga_push "docs: architecture"
echo "[$gd_epic]" >"$FIX/issues.json"
rm -f "$state/gardening-at"
once || fail "GA: serve failed: $(cat "$work/out")"
[ "$(ga_tickets)" = 0 ] || fail "GA: a ticket for a current architecture.md"
# No docs/architecture.md, no block: no pass.
git -C "$repo" rm -q docs/architecture.md
ga_push "docs: drop architecture"
rm -f "$state/gardening-at"
once || fail "GA: serve failed: $(cat "$work/out")"
[ ! -e "$state/gardening-at" ] || fail "GA: a pass kept with no architecture.md and no notes"

fi
if want 2; then
now=$(date +%s)
# DB: debt tickets (#424, spec 409 section 7). With maintenance.debt and adopt.kind legacy on the base branch, serve files the next
# ranked ticket of the baselines when the open gardening tickets leave room under maintenance.maxOpen, none for an open fingerprint;
# a pass that files nothing waits an hour. Real dates: the churn of src/db<i> is its i commits.
db_titles() { jq -r '[.[] | select(.number >= 500) | .title | sub("^chore\\(lint\\): fix no-var findings in src/"; "")] | join(" ")' "$FIX/issues.json"; }
db_baseline() { # <last directory number>
  jq -nc --argjson n "$1" '{version: 1, lint: {total: ($n * 3), files: ([range(1; $n + 1)] | map({key: "src/db\(.)/a.ts", value: {"no-var": 3}}) | from_entries)}}' >"$repo/.claude/ratchet-baseline.json"
  git -C "$repo" add -A
  git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: ratchet baseline" --allow-empty
  git -C "$repo" push -q origin main
}
config '{}'
board
for i in 1 2 3; do
  mkdir -p "$repo/src/db$i"
  for k in $(seq "$i"); do
    echo "export const v$k = $i" >>"$repo/src/db$i/a.ts"
    git -C "$repo" add -A
    git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "feat: db$i $k"
  done
done
db_baseline 3
echo "[$gd_epic]" >"$FIX/issues.json"
fresh
# Not turned on: nothing is filed.
SENIOR_MODE_NOW=$now once || fail "DB: serve failed: $(cat "$work/out")"
[ -z "$(db_titles)" ] || fail "DB: debt tickets without maintenance.debt: $(db_titles)"
# Turned on, a legacy project, room for two: the two most findings times churn, db3 then db2, under the epic, as agent's tickets.
gd_config '.maintenance = {maxOpen: 2, debt: true} | .adopt = {kind: "legacy"}'
rm -f "$FIX/sub-issues"
SENIOR_MODE_NOW=$now once || fail "DB: serve failed: $(cat "$work/out")"
[ "$(db_titles)" = "db3 db2" ] || fail "DB: expected db3 db2, got: $(db_titles): $(cat "$work/out")"
[ "$(wc -l <"$FIX/sub-issues")" = 2 ] || fail "DB: the tickets are not under the maintenance epic: $(cat "$FIX/sub-issues" 2>&1)"
grep -qx 'debt-id: debt:lint:src/db3' "$FIX/body-500" || fail "DB: no fingerprint in the first ticket: $(cat "$FIX/body-500" 2>&1)"
grep -q 'filed-by: agent' "$FIX/body-500" || fail "DB: the ticket is not an agent's, so ready would not take it: $(cat "$FIX/body-500")"
! git -C "$repo" worktree list | grep -q '/tree ' || fail "DB: a worktree is left: $(git -C "$repo" worktree list)"
# db3 is fixed and merged (its entry left the baseline), db2 is still open: the next ranked ticket, db1, is filed on the next poll.
db_baseline 2
jq -nc --argjson e "$gd_epic" '[$e, {number: 501, title: "chore(lint): fix no-var findings in src/db2", body: "debt-id: debt:lint:src/db2\n", labels: [{name: "gardening"}]}]' >"$FIX/issues.json"
SENIOR_MODE_NOW=$((now + 60)) once || fail "DB: serve failed: $(cat "$work/out")"
[ "$(db_titles)" = "db2 db1" ] || fail "DB: expected db1 filed next, within maxOpen: $(db_titles)"
# Nothing left to file waits an hour: a debt that appears meanwhile is filed after it.
jq -nc '{version: 1, lint: {total: 0, files: {}}}' >"$repo/.claude/ratchet-baseline.json"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -qm "chore: empty baseline"
git -C "$repo" push -q origin main
echo "[$gd_epic]" >"$FIX/issues.json"
SENIOR_MODE_NOW=$((now + 120)) once || fail "DB: serve failed: $(cat "$work/out")"
[ -z "$(db_titles)" ] || fail "DB: a ticket with no debt left: $(db_titles)"
[ "$(cat "$state/debt-at")" = $((now + 120)) ] || fail "DB: the empty pass is not kept: $(cat "$state/debt-at" 2>&1)"
db_baseline 3
SENIOR_MODE_NOW=$((now + 180)) once || fail "DB: serve failed: $(cat "$work/out")"
[ -z "$(db_titles)" ] || fail "DB: a pass within the hour: $(db_titles)"
SENIOR_MODE_NOW=$((now + 120 + 3600)) once || fail "DB: serve failed: $(cat "$work/out")"
[ "$(db_titles)" = "db3 db2" ] || fail "DB: the pass after the hour did not file db3 db2: $(db_titles)"
# An evergreen project, or maintenance.debt turned off: none.
gd_config '.adopt = {kind: "evergreen"}'
echo "[$gd_epic]" >"$FIX/issues.json"
rm -f "$state/debt-at"
SENIOR_MODE_NOW=$((now + 9000)) once || fail "DB: serve failed: $(cat "$work/out")"
[ -z "$(db_titles)" ] || fail "DB: debt tickets for an evergreen project: $(db_titles)"

# FR: framing of raw ideas (#585). A raw idea (Backlog, by a collaborator, no acceptance criteria) is framed by one
# framer session on Opus at medium effort once no Ready ticket waits for a slot; the in-place and the split paths end
# with the issue framed (criteria, or an epic); the reply of a collaborator starts a session on the tickets that wait for an
# answer; an epic whose sub-issues are all closed is closed.
# ritem <number> <status> <labels json> <body> [<association>]: a board item with no Size, Priority or Paths.
ritem() {
  items=$(jq -c --argjson n "$1" --arg s "$2" --argjson l "$3" --arg b "$4" --arg a "${5:-OWNER}" '. + [{fieldValues: {nodes: [{name: $s, field: {name: "Status"}}]},
    content: {authorAssociation: $a, number: $n, title: "Ticket \($n)", url: "u", state: "OPEN", closedAt: null, body: $b,
      labels: {nodes: ($l | map({name: .}))}, milestone: null, blockedBy: {nodes: []}}}]' <<<"$items")
}
# rparent <number> <epic>: the ticket is a sub-issue of the epic.
rparent() {
  items=$(jq -c --argjson n "$1" --argjson e "$2" 'map(if .content.number == $n then .content.parent = {number: $e, labels: {nodes: [{name: "epic"}]}, milestone: null} else . end)' <<<"$items")
}
# rready <number> [<paths>]: a Ready S ticket (with no Paths, it runs alone).
rready() {
  items=$(jq -c --argjson n "$1" --arg p "${2:-}" '. + [{fieldValues: {nodes: ([{name: "Ready", field: {name: "Status"}}, {name: "P1 next", field: {name: "Priority"}},
    {name: "S", field: {name: "Size"}}] + (if $p == "" then [] else [{text: $p, field: {name: "Paths"}}] end))}, content: {authorAssociation: "OWNER", number: $n, title: "Ticket \($n)", url: "u", state: "OPEN", closedAt: null,
    body: "", labels: {nodes: []}, milestone: null, blockedBy: {nodes: []}}}]' <<<"$items")
}
framed_started() { grep -q "^app-idea-$1 opus run=1 role=framer$" "$CLAUDE_LOG"; }
frame_reset() { rm -f "$FIX"/claude-* "$FIX"/after-* "$FIX"/issue-*.json "$FIX"/comments-*.json "$FIX"/subs-*.json "$FIX"/prompt-* "$FIX"/args-* "$FIX/issue-patch"; }
frame_reset
config '{"parallel": 3}'
idea=$'Help page:\n1. add an FAQ\n2. add a contact form'
# Selection: none of these is a raw idea to frame.
items="[]"
ritem 201 Backlog '[]' "$criteria"
ritem 202 Backlog '[]' $'No criteria\n\nfiled-by: agent\n'
ritem 203 Backlog '["needs-human"]' "$idea"
ritem 204 Backlog '["later"]' "$idea"
ritem 205 Backlog '["needs-decision"]' "$idea"
ritem 206 Backlog '["needs-info"]' "$idea"
ritem 207 Backlog '["epic"]' "$idea"
ritem 208 "In review" '[]' "$idea"
ritem 209 Backlog '[]' "$idea" NONE
ritem 210 Backlog '[]' $'Already framed\n\nframed-by: serve\n'
fboard
fresh
once || fail "FR: serve failed: $(cat "$work/out")"
grep -q 'role=framer' "$CLAUDE_LOG" && fail "FR: a session framed what is no raw idea: $(cat "$CLAUDE_LOG")"
# A raw idea starts one framer session on Opus, at medium effort, in a worktree of the base that is gone afterwards; its prompt holds the idea,
# the titles of the open tickets and the role. A second idea waits: one framing at a time.
ritem 200 Backlog '[]' "$idea"
ritem 211 Backlog '[]' "$idea"
fboard
session 200-opus-framer "framed: rewritten in place" "" ""
cat >"$FIX/after-200" <<'AFTER'
printf '{"body": "Help page\\n\\n## Acceptance criteria\\n\\n- Given a, when b, then c.\\n\\nframed-by: serve\\n", "labels": []}\n' >"$FIX/issue-200.json"
AFTER
fresh
once || fail "FR: serve failed: $(cat "$work/out")"
framed_started 200 || fail "FR: no framer session on the idea: $(cat "$CLAUDE_LOG")"
framed_started 211 && fail "FR: two framings at once: $(cat "$CLAUDE_LOG")"
grep -q -- '--effort medium' "$FIX/args-200" || fail "FR: the framer is not at medium effort: $(cat "$FIX/args-200" 2>&1)"
grep -q 'add a contact form' "$FIX/prompt-200-framer-1" || fail "FR: the idea is not in the prompt"
grep -q '^#201 Ticket 201$' "$state/200.tickets" || fail "FR: the titles of the open tickets are not given to the session: $(cat "$state/200.tickets" 2>&1)"
grep -q 'SENIOR_MODE_ROLE=framer' "$FIX/prompt-200-framer-1" || fail "FR: the prompt does not name the role"
[ -z "$(find "$XDG_DATA_HOME/senior-mode/worktrees" -name idea-200 2>/dev/null)" ] || fail "FR: the framing worktree is left"
# The in-place path: criteria are in the issue, so it is framed; nothing is labelled.
outcome_of 200 framed FR
grep -q 'issues/200/labels' "$GH_LOG" && fail "FR: a framed idea is labelled: $(grep 'issues/200' "$GH_LOG")"
grep -q '^#200: framed: rewritten in place' "$work/out" || fail "FR: the framing is not said: $(cat "$work/out")"
jq -se 'any(.[]; .ticket == 200 and .role == "framer" and .model == "claude-opus")' "$repo/.git/senior-mode/usage.jsonl" >/dev/null ||
  fail "FR: the framer's tokens are not in the ledger"
# The split path: the original is an epic now.
frame_reset
session 200-opus-framer "framed: 3 tickets under #200" "" ""
cat >"$FIX/after-200" <<'AFTER'
printf '{"body": "Help page", "labels": [{"name": "epic"}]}\n' >"$FIX/issue-200.json"
AFTER
fresh
once || fail "FR: serve failed: $(cat "$work/out")"
outcome_of 200 framed FR
grep -q 'issues/200/labels' "$GH_LOG" && fail "FR: a split idea is labelled needs-human: $(grep 'issues/200' "$GH_LOG")"
# A framing that left the issue as it was, or that failed, is a person's: needs-human and a comment, never framed again at each poll.
frame_reset
session 200-opus-framer "framed: nothing to do" "" ""
printf '{"body": "Help page", "labels": []}\n' >"$FIX/issue-200.json"
fresh
once || fail "FR: serve failed: $(cat "$work/out")"
outcome_of 200 failed FR
grep -q 'issues/200/labels.*needs-human' "$GH_LOG" || fail "FR: an idea left as it was is not labelled: $(cat "$GH_LOG")"
grep -q 'issues/200/comments' "$GH_LOG" || fail "FR: no comment on the idea that could not be framed"
frame_reset
session 200-opus-framer "failed: too vague" "" ""
fresh
once || fail "FR: serve failed: $(cat "$work/out")"
grep -q 'issues/200/labels.*needs-human' "$GH_LOG" || fail "FR: a failed framing is not labelled: $(cat "$GH_LOG")"
# A Ready ticket that waits (a ticket with no Paths runs alone) goes before the idea: it is not framed. When none waits,
# the idea is framed in the same poll, next to the running ticket, and counted in the slots (parallel 2: no third session).
frame_reset
items="[]"
rready 212 "a/**"
rready 213
ritem 200 Backlog '[]' "$idea"
fboard
session 212-sonnet delivered "" ""
session 213-sonnet delivered "" ""
fresh
once || fail "FR: serve failed: $(cat "$work/out")"
started 212 || fail "FR: the Ready ticket did not start: $(cat "$CLAUDE_LOG")"
started 213 && fail "FR: a ticket with no Paths ran next to another: $(cat "$CLAUDE_LOG")"
framed_started 200 && fail "FR: an idea was framed while a Ready ticket waited: $(cat "$CLAUDE_LOG")"
config '{"parallel": 2}'
items="[]"
rready 212 "a/**"
ritem 200 Backlog '[]' "$idea"
ritem 214 Backlog '[]' "$idea"
fboard
printf '%s\n' "framed: ok" >"$FIX/claude-200-opus-framer"
fresh
once || fail "FR: serve failed: $(cat "$work/out")"
{ started 212 && framed_started 200; } || fail "FR: a Ready ticket and a framing do not share the slots: $(cat "$CLAUDE_LOG")"
framed_started 214 && fail "FR: a third session started with 2 slots: $(cat "$CLAUDE_LOG")"
config '{"parallel": 3}'

# The reply path: a collaborator answered the questions of the framing comment of epic 220; the session runs on the tickets
# that wait for an answer (221), once, and only after a collaborator's reply that is not senior-mode's own.
frame_reset
frame_comment=$'<!-- senior-mode:frame -->\n1. Which provider? Recommended: A.'
items="[]"
ritem 220 Backlog '["epic"]' "Questions epic"
ritem 221 Backlog '["needs-decision"]' $'## Acceptance criteria\n\n- Given a, when b, then c.\n\nfiled-by: agent\nframed-by: serve\n'
ritem 222 Backlog '[]' $'## Acceptance criteria\n\n- Given a, when b, then c.\n\nfiled-by: agent\nframed-by: serve\n'
rparent 221 220
rparent 222 220
fboard
jq -nc --arg c "$frame_comment" '[{body: $c, author_association: "OWNER"}]' >"$FIX/comments-220.json"
fresh
once || fail "FR: serve failed: $(cat "$work/out")"
framed_started 220 && fail "FR: a reply session without a reply: $(cat "$CLAUDE_LOG")"
jq -nc --arg c "$frame_comment" '[{body: $c, author_association: "OWNER"}, {body: "stranger", author_association: "NONE"}, {body: "<!-- senior-mode:other -->", author_association: "OWNER"}]' >"$FIX/comments-220.json"
once || fail "FR: serve failed: $(cat "$work/out")"
framed_started 220 && fail "FR: a reply session on the reply of a stranger or of senior-mode: $(cat "$CLAUDE_LOG")"
jq -nc --arg c "$frame_comment" '[{body: $c, author_association: "OWNER"}, {body: "A is fine", author_association: "COLLABORATOR"}]' >"$FIX/comments-220.json"
session 220-opus-framer "framed: answers written into #221" "" ""
cat >"$FIX/after-220" <<AFTER
jq -c '. + [{body: "<!-- senior-mode:frame -->\\nanswers in #221", author_association: "OWNER"}]' "$FIX/comments-220.json" >"$FIX/c" && mv "$FIX/c" "$FIX/comments-220.json"
AFTER
once || fail "FR: serve failed: $(cat "$work/out")"
framed_started 220 || fail "FR: no reply session after the reply of a collaborator: $(cat "$CLAUDE_LOG")"
grep -q 'wait for an answer are: 221\.' "$FIX/prompt-220-framer-1" || fail "FR: the reply prompt does not name the ticket that waits: $(cat "$FIX/prompt-220-framer-1")"
grep -q '222' "$FIX/prompt-220-framer-1" && fail "FR: the reply prompt names a ticket that waits for nothing"
outcome_of 220 framed FR
grep -q 'issues/220/labels' "$GH_LOG" && fail "FR: an answered epic is labelled: $(grep 'issues/220' "$GH_LOG")"
# The session that wrote no answer (no new framing comment) leaves the epic to a person instead of running at each poll.
rm -f "$FIX/after-220"
jq -nc --arg c "$frame_comment" '[{body: $c, author_association: "OWNER"}, {body: "A is fine", author_association: "COLLABORATOR"}]' >"$FIX/comments-220.json"
once || fail "FR: serve failed: $(cat "$work/out")"
grep -q 'issues/220/labels.*needs-human' "$GH_LOG" || fail "FR: a reply session that answered nothing is not labelled: $(cat "$GH_LOG")"

# An epic whose sub-issues are all closed is closed, once framed by senior-mode; one with an open sub-issue, one that senior-mode did not
# frame and the maintenance epic stay open.
frame_reset
items="[]"
ritem 230 Backlog '["epic"]' "Done epic"
ritem 231 Backlog '["epic"]' "Open sub-issue"
ritem 232 Backlog '["epic"]' "Not framed"
ritem 233 Backlog '["epic", "maintenance"]' "Maintenance"
fboard
for e in 230 231 232 233; do printf '[{"number": 1, "state": "closed"}, {"number": 2, "state": "%s"}]\n' "$([ "$e" = 231 ] && echo open || echo closed)" >"$FIX/subs-$e.json"; done
for e in 230 231 233; do jq -nc --arg c "$frame_comment" '[{body: $c, author_association: "OWNER"}]' >"$FIX/comments-$e.json"; done
fresh
once || fail "FR: serve failed: $(cat "$work/out")"
grep -q 'issues/230 -X PATCH.*state=closed' "$GH_LOG" || fail "FR: the finished epic is not closed: $(cat "$GH_LOG")"
grep -q 'issues/23[123] -X PATCH' "$GH_LOG" && fail "FR: an epic that is not finished or not framed was closed: $(grep PATCH "$GH_LOG")"
grep -q '^#230: all its sub-issues are closed' "$work/out" || fail "FR: the closing is not said: $(cat "$work/out")"
frame_reset
fi
[ "$failures" -eq 0 ] && echo "serve duties: all cases pass"
exit "$failures"
