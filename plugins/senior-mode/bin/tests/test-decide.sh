#!/usr/bin/env bash
# Tests for the decision marker (lib/decide.sh, spec 328 section 6.1, #799). Offline: gh is a stub of the issue comments
# (a file per issue in $FIX, grown by every comment posted), of the label lists and of the Project board, which is built
# from those same comments, so what `notify` wrote is what `status` reads.
#
# Interface under test:
#   notify <event> <n> <reason> [--option key=label]... [--recommended key]   the comment ends with the marker, id d<n>-<seq>
#   notify_plain <text>                                                       plain text, 300 characters at most
#   serve_step_25_decision_expiry                                             one "decision expired" comment per decision
#   status --json                                                             decisions[]: options, recommended, id, expired
#   decide_answer <id> <key> <by> <via>                                       the one act: answer comment, then needs-human off, Ready (#800)
#   serve_step_24_decision_answers                                            reads the /decide comments of collaborators
#   decide_briefing <n>, decide_owner_line <n>                                the answer, for the briefing and for a resumed session
#   status --json                                                             ignoredAnswers: the answers that changed nothing
# shellcheck disable=SC2329 # mk_board is called through board
set -u
bin=$(cd "$(dirname "$0")/.." && pwd)
cli=$bin/senior-mode
lib=$bin/lib
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

mkdir -p "$work/stub" "$work/fix"
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_LOG"
jqf="" prev=""
for a in "$@"; do [ "$prev" = --jq ] && jqf=$a; prev=$a; done
respond() { if [ -n "$jqf" ]; then jq -rc "$jqf"; else cat; fi; }
case "$*" in
  "api graphql --input -")
    body=$(cat)
    if grep -q 'milestones(first' <<<"$body"; then echo '{"data": {"repository": {"milestones": {"nodes": []}}}}'; else cat "$FIX/board.json"; fi ;;
  "api repos/acme/app/issues?labels=needs-human"*) respond <"$FIX/needs-human.json" ;;
  "api repos/acme/app/issues?labels=needs-decision"*) respond <"$FIX/needs-decision.json" ;;
  "api repos/acme/app/issues/"*"/comments"*" -f body="*)
    n=${2#repos/acme/app/issues/}
    n=${n%%/*}
    for a in "$@"; do case $a in body=*) text=${a#body=} ;; esac; done
    f=$FIX/comments-$n.json
    [ -f "$f" ] || echo '[]' >"$f"
    jq -c --arg b "$text" --arg at "$(date -u -d "@${SENIOR_MODE_NOW:-$(date +%s)}" +%Y-%m-%dT%H:%M:%SZ)" \
      '. + [{id: (length + 1), user: {login: "owner"}, body: $b, author_association: "OWNER", created_at: $at}]' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
    echo POST "$n" >>"$FIX/posts"
    echo '{}' ;;
  "api repos/acme/app/issues/"*"/comments"*)
    n=${2#repos/acme/app/issues/}
    n=${n%%/*}
    [ -f "$FIX/comments-$n.json" ] || echo '[]' >"$FIX/comments-$n.json"
    [ ! -f "$FIX/comments-fail" ] || { echo "HTTP 500" >&2; exit 1; }
    respond <"$FIX/comments-$n.json" ;;
  "api repos/acme/app/issues/"*"/labels"*) echo POST-LABEL "$*" >>"$FIX/posts" ;;
  "api -X DELETE"*)
    echo "$*" >>"$FIX/deletes"
    case "$*" in
      *"/issues/"*"/labels/needs-human")
        n=${4#repos/acme/app/issues/}
        n=${n%%/*}
        jq -c --argjson n "$n" 'map(select(.number != $n))' "$FIX/needs-human.json" >"$FIX/nh.tmp" && mv "$FIX/nh.tmp" "$FIX/needs-human.json" ;;
    esac ;;
  "api repos/acme/app/issues/"[0-9]*)
    n=${2#repos/acme/app/issues/}
    jq -c --argjson n "$n" '{state: "open", labels: (if any(.[]; .number == $n) then [{name: "needs-human"}] else [] end),
      pull_request: ([.[] | select(.number == $n) | .pull_request][0] // null)}' "$FIX/needs-human.json" | respond ;;
  "project item-add"*) echo ITEM ;;
  "project item-edit"*) echo "$*" >>"$FIX/edits" ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$work/stub/gh"
export PATH="$work/stub:$PATH" GH_LOG="$work/gh.log" FIX="$work/fix" SENIOR_MODE_RETRY_DELAY=0 XDG_DATA_HOME="$work/xdg"
: >"$GH_LOG"

repo=$work/repo
git init -q -b main "$repo"
git -C "$repo" remote add origin git@github.com:acme/app.git
mkdir -p "$repo/.claude"
echo '{"project": {"id": "PVT_1", "owner": "acme", "number": 3, "fields": {"Status": {"id": "F_S", "options": {"Ready": "O_R", "Backlog": "O_B"}}}}}' >"$repo/.claude/senior-mode.json"
echo '{"org": {"inherit": false}}' >"$repo/.claude/senior-mode.local.json"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: config"

# fn <function> <args...>: runs a function of the modules in the repository, the way the daemon has them loaded.
fn() {
  (cd "$repo" && bash -c 'LIB=$1 SELF=$1/../senior-mode
    for m in common config org state workflow models board run serve serve-duties decide; do . "$1/$m.sh"; done
    shift; RUN_SLUG=acme/app; unset RUN_TOKEN; "$@"' _ "$lib" "$@") >"$work/out" 2>"$work/err"
}
posts() { [ -f "$FIX/posts" ] && wc -l <"$FIX/posts" | tr -d ' ' || echo 0; }
last_body() { jq -r '.[-1].body' "$FIX/comments-$1.json"; }
now=$(date +%s)
echo '[{"number": 12}, {"number": 13}, {"number": 14}]' >"$FIX/needs-human.json"
echo '[]' >"$FIX/needs-decision.json"

# 1. The marker (#799): the comment ends with it, the id is d<ticket>-<sequence>, a second question gets the next one.
fn notify needs-human 12 "Which store?" --option a="Keep SQLite" --option b="Move to Postgres" --recommended a ||
  fail "A: notify with options failed: $(cat "$work/err")"
want='<!-- senior-mode:decision {"id":"d12-1","options":[{"key":"a","label":"Keep SQLite","recommended":true},{"key":"b","label":"Move to Postgres"}]} -->'
[ "$(last_body 12 | tail -n 1)" = "$want" ] || fail "A: the comment does not end with the marker: $(last_body 12)"
last_body 12 | head -n 1 | grep -q '^@acme this needs a human (needs-human): Which store?$' || fail "A: the first line is not the question: $(last_body 12)"
grep -q 'issues/12/labels.*needs-human' "$GH_LOG" || fail "A: the ticket is not labelled needs-human"
fn notify needs-human 12 "And the cache?" --option y=Yes --option n=No || fail "A: second question failed: $(cat "$work/err")"
last_body 12 | tail -n 1 | grep -q '"id":"d12-2"' || fail "A: second question is not d12-2: $(last_body 12)"
last_body 12 | tail -n 1 | grep -q 'recommended' && fail "A: no option was recommended: $(last_body 12)"
# A label cannot end the comment of the marker early.
fn notify needs-human 15 "Arrow?" --option a='x --> y' || fail "A: a label with an arrow failed: $(cat "$work/err")"
[ "$(last_body 15 | grep -c -- '-->$')" -ge 1 ] || fail "A: no marker: $(last_body 15)"
[ "$(last_body 15 | tail -n 1 | sed -E 's/^<!-- senior-mode:decision (.*) -->$/\1/' | jq -r '.options[0].label')" = 'x --> y' ] ||
  fail "A: the label did not survive the marker: $(last_body 15)"
# Without options the comment is what it was.
fn notify needs-human 16 "just a question" || fail "A: notify without options failed: $(cat "$work/err")"
[ "$(last_body 16)" = '@acme this needs a human (needs-human): just a question' ] || fail "A: plain notify changed: $(last_body 16)"

# 2. Six options, or two recommended: it fails with a message and posts nothing.
before=$(posts)
: >"$GH_LOG"
if fn notify needs-human 12 "Too many?" --option a=A --option b=B --option c=C --option d=D --option e=E --option f=F; then
  fail "B: six options were accepted"
fi
grep -q 'at most 5' "$work/err" || fail "B: six options: no message: $(cat "$work/err")"
if fn notify needs-human 12 "Two?" --option a=A --option b=B --recommended a --recommended b; then
  fail "B: two recommended were accepted"
fi
grep -q 'one recommended' "$work/err" || fail "B: two recommended: no message: $(cat "$work/err")"
if fn notify needs-human 12 "Unknown?" --option a=A --recommended z; then
  fail "B: a recommended key that is not an option was accepted"
fi
[ "$(posts)" = "$before" ] || fail "B: a refused call posted something: $(tail -n 3 "$FIX/posts")"
! grep -q 'comments\|labels' "$GH_LOG" || fail "B: a refused call reached the comments or the labels: $(cat "$GH_LOG")"

# 3. notify_plain: no markup, no control character, 300 characters at most.
long=$(printf 'a%.0s' $(seq 1 400))
fn notify_plain "$(printf 'Fix <b>x</b> \033[31mred\033[0m\a bell\nnext %s' "$long")" || fail "C: notify_plain failed: $(cat "$work/err")"
out=$(cat "$work/out")
[[ $out == "Fix x red bell next "* ]] || fail "C: not plain: $out"
[ "${#out}" -le 300 ] || fail "C: ${#out} characters"
[[ $out != *[[:cntrl:]]* ]] || fail "C: a control character is left: $out"
[[ $out != *'<'* ]] || fail "C: markup is left: $out"
[ "${#out}" -eq 300 ] || fail "C: a long text is not cut at 300: ${#out}"

# The board, from the comments the stub holds: item <n> <labels json>.
ago() { date -u -d "@$(($(date +%s) - $1))" +%Y-%m-%dT%H:%M:%SZ; }
item() {
  local c='[]'
  [ ! -f "$FIX/comments-$1.json" ] || c=$(jq -c 'map({body, authorAssociation: .author_association, createdAt: .created_at})' "$FIX/comments-$1.json")
  jq -nc --argjson n "$1" --argjson l "$2" --argjson c "$c" --arg at "$(ago 7200)" '{
    fieldValues: {nodes: [{}, {name: "Backlog", field: {name: "Status"}}]},
    content: {authorAssociation: "OWNER", number: $n, title: "Ticket \($n)", url: "https://github.com/acme/app/issues/\($n)", state: "OPEN",
      closedAt: null, updatedAt: $at, labels: {nodes: ($l | map({name: .}))}, milestone: null, blockedBy: {nodes: []}, comments: {nodes: $c}}}'
}
board() {
  local items
  items=$(jq -sc '.' < <("$@"))
  jq -nc --argjson items "$items" '{data: {node: {items: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: $items}},
    repository: {latestRelease: null, pullRequests: {nodes: []}, branches: {nodes: [{name: "main"}]}, closed: {nodes: []}, merged: {nodes: []}}}}' >"$FIX/board.json"
}
json() { jq -c "$1" "$work/out"; }
status_json() { (cd "$repo" && "$cli" status --json) >"$work/out" 2>"$work/err"; }

# 4. The old marker (#363) and the plain alert are read as before; the alerts of 13, 14, 17, 18 are by hand.
old='<!-- senior-mode:decision -->
An autonomous senior-mode session needs a decision.

**Question:** Keep SQLite or move to Postgres?

**Recommended option:** Keep SQLite

**Checkpoint:** none given.'
jq -nc --arg old "$old" '[{body: $old, author_association: "OWNER", created_at: "2026-11-01T00:00:00Z"}]' >"$FIX/comments-17.json"
jq -nc '[{body: "@acme this needs a human (needs-human): the first line\nsecond line", author_association: "OWNER", created_at: "2026-11-01T00:00:00Z"}]' >"$FIX/comments-13.json"
# 14: a marker of an older question, then a plain alert: the item is the plain alert.
jq -c '. + [{body: "@acme this needs a human (failed): the session failed", author_association: "OWNER", created_at: "2026-11-02T00:00:00Z"}]' \
  "$FIX/comments-12.json" >"$FIX/comments-14.json"
# 18: a marker written by someone who is not a collaborator is not read.
jq -c 'map(.author_association = "NONE")' "$FIX/comments-15.json" >"$FIX/comments-18.json"
mk_board() {
  item 12 '["needs-human"]'
  item 13 '["needs-human"]'
  item 14 '["needs-human"]'
  item 17 '["needs-decision", "needs-human"]'
  item 18 '["needs-human"]'
}
board mk_board
status_json || fail "D: status --json failed: $(cat "$work/err")"
[ "$(json '.decisions | map(.number) | sort')" = "[12,13,14,17,18]" ] || fail "D: decisions: $(json '.decisions')"
for k in number kind age question options recommended id; do
  [ "$(jq -c ".decisions | all(has(\"$k\"))" "$work/out")" = true ] || fail "D: a decision has no $k: $(json '.decisions')"
done
[ "$(json '.decisions[] | select(.number == 12) | [.id, .question, .recommended, (.options | length), .expired]')" = '["d12-2","And the cache?",null,2,false]' ] ||
  fail "D: ticket 12: $(json '.decisions[] | select(.number == 12)')"
[ "$(json '.decisions[] | select(.number == 12) | .options')" = '[{"key":"y","label":"Yes","recommended":false},{"key":"n","label":"No","recommended":false}]' ] ||
  fail "D: options of 12: $(json '.decisions[] | select(.number == 12) | .options')"
[ "$(json '.decisions[] | select(.number == 13) | [.question, .options, .recommended, .id]')" = '["the first line",[],null,null]' ] ||
  fail "D: a decision with no marker: $(json '.decisions[] | select(.number == 13)')"
[ "$(json '.decisions[] | select(.number == 14) | [.question, .options, .id]')" = '["the session failed",[],null]' ] ||
  fail "D: an older marker came back: $(json '.decisions[] | select(.number == 14)')"
[ "$(json '.decisions[] | select(.number == 17) | [.kind, .question, .recommended, .options, .id]')" = '["needs-decision","Keep SQLite or move to Postgres?","Keep SQLite",[],null]' ] ||
  fail "D: the decision of #363 changed: $(json '.decisions[] | select(.number == 17)')"
[ "$(json '.decisions[] | select(.number == 18) | [.options, .id]')" = '[[],null]' ] || fail "D: a stranger's marker was read: $(json '.decisions[] | select(.number == 18)')"
# The recommended option is the key; the text says its label.
fn notify needs-human 19 "Which store?" --option a="Keep SQLite" --option b="Move to Postgres" --recommended a || fail "D: notify failed: $(cat "$work/err")"
mk_board() { item 19 '["needs-human"]'; }
board mk_board
status_json || fail "D: status --json failed: $(cat "$work/err")"
[ "$(json '.decisions[0] | [.id, .recommended, (.options | map(.key)), (.options | map(.recommended))]')" = '["d19-1","a",["a","b"],[true,false]]' ] ||
  fail "D: ticket 19: $(json '.decisions')"
(cd "$repo" && "$cli" status) >"$work/out" 2>"$work/err" || fail "D: status failed: $(cat "$work/err")"
grep -q 'Which store? (recommended: Keep SQLite)' "$work/out" || fail "D: the text does not say the recommended label: $(grep -n 'Which store' "$work/out")"

# 5. The expiry: after decision.ttl, one comment, not repeated; needs-human stays; status marks it expired.
fn serve_steps || fail "E: serve_steps failed"
grep -qx serve_step_25_decision_expiry "$work/out" || fail "E: the serve loop does not run the expiry: $(cat "$work/out")"
echo '[{"number": 12}, {"number": 13}, {"number": 19}]' >"$FIX/needs-human.json"
: >"$FIX/deletes"
rm -f "$FIX/posts"
SENIOR_MODE_NOW=$((now + 167 * 3600)) fn serve_step_25_decision_expiry || fail "E: the step failed: $(cat "$work/err")"
[ "$(posts)" = 0 ] || fail "E: expired before decision.ttl: $(cat "$FIX/posts")"
SENIOR_MODE_NOW=$((now + 169 * 3600)) fn serve_step_25_decision_expiry || fail "E: the step failed: $(cat "$work/err")"
[ "$(grep -c '^POST' "$FIX/posts")" = 2 ] || fail "E: wanted one comment for each of 12 and 19: $(cat "$FIX/posts")"
last_body 12 | grep -q '^decision expired: d12-2 ' || fail "E: the comment on 12: $(last_body 12)"
last_body 19 | grep -q '^decision expired: d19-1 ' || fail "E: the comment on 19: $(last_body 19)"
last_body 13 | grep -q 'decision expired' && fail "E: a ticket with no marker expired"
SENIOR_MODE_NOW=$((now + 200 * 3600)) fn serve_step_25_decision_expiry || fail "E: the step failed: $(cat "$work/err")"
[ "$(grep -c '^POST' "$FIX/posts")" = 2 ] || fail "E: the expiry was repeated: $(cat "$FIX/posts")"
[ "$(grep -c 'decision expired' "$FIX/comments-12.json")" = 1 ] || fail "E: more than one comment on 12"
[ ! -s "$FIX/deletes" ] || fail "E: a label was removed: $(cat "$FIX/deletes")"
! grep -q 'POST-LABEL' "$FIX/posts" || fail "E: a label was posted by the expiry"
mk_board() { item 12 '["needs-human"]'; item 19 '["needs-human"]'; }
board mk_board
status_json || fail "E: status --json failed: $(cat "$work/err")"
[ "$(json '[.decisions[] | [.number, .expired]]')" = "[[12,true],[19,true]]" ] || fail "E: expired in status: $(json '.decisions')"
# A new question on an expired ticket is a new decision, open again.
fn notify needs-human 12 "Again?" --option a=A || fail "E: notify failed: $(cat "$work/err")"
board mk_board
status_json || fail "E: status --json failed: $(cat "$work/err")"
[ "$(json '.decisions[] | select(.number == 12) | [.id, .expired]')" = '["d12-3",false]' ] || fail "E: a new question is not open: $(json '.decisions')"
# A ttl that is not a duration does not stop the daemon.
echo '{"decision": {"ttl": "soon"}}' >"$repo/.claude/senior-mode.local.json"
SENIOR_MODE_NOW=$((now + 999 * 3600)) fn serve_step_25_decision_expiry || fail "E: a bad ttl failed the step: $(cat "$work/err")"
echo '{"org": {"inherit": false}}' >"$repo/.claude/senior-mode.local.json"

# 6. The older decision of #363 is answered as before.
echo '[{"number": 17}, {"number": 20}]' >"$FIX/needs-decision.json"
jq -c '. + [{body: "use SQLite", author_association: "OWNER", created_at: "2026-11-02T00:00:00Z"}]' "$FIX/comments-17.json" >"$FIX/c" && mv "$FIX/c" "$FIX/comments-17.json"
# 20: its only comment after the old marker is a new-style decision of senior-mode: not an answer.
jq -nc --arg old "$old" '[{body: $old, author_association: "OWNER", created_at: "2026-11-01T00:00:00Z"}]' >"$FIX/comments-20.json"
fn notify needs-human 20 "Another?" --option a=A || fail "F: notify failed: $(cat "$work/err")"
: >"$FIX/deletes"
fn run_decisions || fail "F: run_decisions failed: $(cat "$work/err")"
grep -q 'issues/17/labels/needs-decision' "$FIX/deletes" || fail "F: the answered decision of #363 was not released: $(cat "$FIX/deletes")"
! grep -q 'issues/20/' "$FIX/deletes" || fail "F: a decision of senior-mode counted as an answer: $(cat "$FIX/deletes")"

# 8. The answer (#800, spec 328 section 6.2): `/decide <id> <key>` by a collaborator, from the comments, at each poll; decide_answer is the
# one act. needs-human is the open decision: the list of the stub (nh) is the label, and a DELETE of it takes the ticket out.
mkdir -p "$work/fault"
: >"$FIX/edits"
: >"$FIX/deletes"
cm() { # cm <n> <login> <association> <body>: a comment of someone, with an id, now
  local f=$FIX/comments-$1.json
  [ -f "$f" ] || echo '[]' >"$f"
  jq -c --arg b "$4" --arg l "$2" --arg a "$3" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson n "$1" \
    '. + [{id: ($n * 1000 + length + 1), user: {login: $l}, body: $b, author_association: $a, created_at: $at}]' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
}
ask() { fn notify needs-human "$1" "Keep SQLite or Postgres?" --option a="Keep SQLite" --option b="Move to Postgres" --recommended a || fail "H: notify $1 failed: $(cat "$work/err")"; }
nh() { printf '%s\n' "$@" | jq -Rsc 'split("\n") | map(select(. != "") | split(":") | {number: (.[0] | tonumber)} + (if .[1] == "pr" then {pull_request: {}} else {} end))' >"$FIX/needs-human.json"; }
nh_has() { jq -e --argjson n "$1" 'any(.[]; .number == $n)' "$FIX/needs-human.json" >/dev/null; }
answers() { jq '[.[] | select(.body | contains("<!-- senior-mode:answer {"))] | length' "$FIX/comments-$1.json"; }
ncomments() { jq length "$FIX/comments-$1.json"; }

# H: a collaborator answers: the comment (via github, by the login), needs-human gone, Status Ready.
ask 40
cm 40 alice COLLABORATOR "/decide d40-1 a"
nh 40
fn serve_step_24_decision_answers || fail "H: the step failed: $(cat "$work/err")"
fn serve_steps || fail "H: serve_steps failed"
grep -qx serve_step_24_decision_answers "$work/out" || fail "H: the serve loop does not run the answers: $(cat "$work/out")"
[ "$(answers 40)" = 1 ] || fail "H: wanted one answer comment on #40: $(last_body 40)"
[ "$(last_body 40 | head -n 1)" = "Decision d40-1: Keep SQLite (by @alice)" ] || fail "H: the answer text: $(last_body 40)"
last_body 40 | grep -qF '<!-- senior-mode:answer {"id":"d40-1","key":"a","by":"alice","via":"github"} -->' || fail "H: the answer marker: $(last_body 40)"
grep -q 'issues/40/labels/needs-human' "$FIX/deletes" || fail "H: needs-human was not removed from #40: $(cat "$FIX/deletes")"
! nh_has 40 || fail "H: #40 is still needs-human"
grep -q 'item-edit.*--field-id F_S.*O_R' "$FIX/edits" || fail "H: the Status is not Ready: $(cat "$FIX/edits")"

# The briefing of the next session starts with the decision; a session resumed for the ticket is told "The owner decided".
fn decide_briefing 40 || fail "H: decide_briefing failed: $(cat "$work/err")"
[ "$(cat "$work/out")" = "Decision d40-1: Keep SQLite (by @alice)" ] || fail "H: briefing line: $(cat "$work/out")"
fn decide_owner_line 40 || fail "H: decide_owner_line failed: $(cat "$work/err")"
[ "$(cat "$work/out")" = "The owner decided: Keep SQLite" ] || fail "H: owner line: $(cat "$work/out")"
mkdir -p "$work/rundir"
printf '%s\n' "claude-opus" "the usage limit" "log" >"$work/rundir/40.interrupted"
echo 123e4567-e89b-12d3-a456-426614174000 >"$work/rundir/40.sid"
RUN_DIR=$work/rundir fn run_relaunch 40 || fail "H: run_relaunch failed: $(cat "$work/err")"
grep -qx 'resume 123e4567-e89b-12d3-a456-426614174000' "$work/out" || fail "H: not resumed: $(cat "$work/out")"
grep -qx 'The owner decided: Keep SQLite' "$work/rundir/40.relaunch" || fail "H: the resume prompt lacks the decision: $(cat "$work/rundir/40.relaunch")"
grep -qx 'The session was interrupted by the usage limit; continue where you stopped.' "$work/rundir/40.relaunch" || fail "H: the resume prompt changed: $(cat "$work/rundir/40.relaunch")"
fn decide_briefing 41 && [ ! -s "$work/out" ] || fail "H: a briefing line for a ticket with no answer: $(cat "$work/out")"
fn decide_owner_line 41 && [ ! -s "$work/out" ] || fail "H: an owner line for a ticket with no answer: $(cat "$work/out")"

# I: nothing changes, no reply, one count each: an outsider (NONE, CONTRIBUTOR), an unknown key, an unknown id, an expired id, a second answer.
for n in 41 42 43; do ask "$n"; done
cm 41 mallory NONE "/decide d41-1 a"
cm 41 carol CONTRIBUTOR "/decide d41-1 b"
cm 41 alice COLLABORATOR "/decide d41-1 z"
cm 41 alice COLLABORATOR "/decide d41-7 a"
nh 42
SENIOR_MODE_NOW=$((now + 169 * 3600)) fn serve_step_25_decision_expiry || fail "I: the expiry failed: $(cat "$work/err")"
nh 41 42 43
cm 42 alice OWNER "/decide d42-1 a"
cm 43 bob OWNER "/decide d43-1 a"
cm 43 alice COLLABORATOR "/decide d43-1 b"
before=(0 0 0 0)
for n in 41 42 43; do before[n - 40]=$(ncomments "$n"); done
fn serve_step_24_decision_answers || fail "I: the step failed: $(cat "$work/err")"
for n in 41 42; do
  [ "$(answers "$n")" = 0 ] || fail "I: #$n got an answer: $(last_body "$n")"
  [ "$(ncomments "$n")" = "${before[n - 40]}" ] || fail "I: a comment was posted on #$n: $(last_body "$n")"
  nh_has "$n" || fail "I: #$n lost needs-human"
done
[ "$(answers 43)" = 1 ] && [ "$(ncomments 43)" = "$((before[3] + 1))" ] || fail "I: #43 wanted one answer: $(last_body 43)"
last_body 43 | grep -qF '"key":"a","by":"bob"' || fail "I: #43 is not answered by the first comment: $(last_body 43)"
! nh_has 43 || fail "I: #43 is still needs-human"
mk_board() { item 41 '["needs-human"]'; }
board mk_board
status_json || fail "I: status --json failed: $(cat "$work/err")"
[ "$(json '.ignoredAnswers')" = 6 ] || fail "I: ignoredAnswers: $(json '.ignoredAnswers')"
fn serve_step_24_decision_answers || fail "I: the step failed: $(cat "$work/err")"
status_json || fail "I: status --json failed: $(cat "$work/err")"
[ "$(json '.ignoredAnswers')" = 6 ] || fail "I: the same comments were counted again: $(json '.ignoredAnswers')"
[ "$(ncomments 41)" = "${before[1]}" ] || fail "I: the second poll posted on #41"
(cd "$repo" && "$cli" status) >"$work/out" 2>"$work/err" || fail "I: status failed: $(cat "$work/err")"
grep -q 'Ignored answers.*: 6' "$work/out" || fail "I: the text does not count them: $(grep -n -i ignored "$work/out")"

# J: decide_answer, the act of every transport: the same effect with another via; refused for an unknown key or id, an expired id, a second call.
ask 44
nh 44
for bad in "d44-1 z owner ntfy" "d44-9 a owner ntfy" "x44-1 a owner ntfy" "d44-1 a owner n/t/fy" "d44-1 a own%er ntfy"; do
  # shellcheck disable=SC2086 # the words of the case
  if fn decide_answer $bad; then fail "J: decide_answer $bad was accepted"; fi
done
[ "$(ncomments 44)" = 1 ] || fail "J: a refused answer posted: $(last_body 44)"
nh_has 44 || fail "J: a refused answer removed needs-human"
fn decide_answer d44-1 b owner ntfy || fail "J: decide_answer failed: $(cat "$work/err")"
[ "$(last_body 44 | head -n 1)" = "Decision d44-1: Move to Postgres (by owner via ntfy)" ] || fail "J: the answer text: $(last_body 44)"
last_body 44 | grep -qF '<!-- senior-mode:answer {"id":"d44-1","key":"b","by":"owner","via":"ntfy"} -->' || fail "J: the answer marker: $(last_body 44)"
! nh_has 44 || fail "J: #44 is still needs-human"
grep -c 'item-edit' "$FIX/edits" | grep -qx 3 || fail "J: wanted the Status of #40, #43 and #44 set, got: $(cat "$FIX/edits")"
if fn decide_answer d44-1 a owner ntfy; then fail "J: a second answer was accepted"; fi
nh 44
if fn decide_answer d44-1 a owner telegram; then fail "J: an answered decision was answered again while needs-human was back"; fi
[ "$(ncomments 44)" = 2 ] && [ "$(answers 44)" = 1 ] || fail "J: the second answer posted: $(last_body 44)"
nh

# K: a pull request (external, protected zone): the answer is there, needs-human goes, nothing else happens to it.
ask 45
nh 45:pr
cm 45 alice OWNER "/decide d45-1 b"
: >"$GH_LOG"
fn serve_step_24_decision_answers || fail "K: the step failed: $(cat "$work/err")"
[ "$(answers 45)" = 1 ] || fail "K: no answer on the pull request: $(last_body 45)"
last_body 45 | grep -qF '"key":"b","by":"alice","via":"github"' || fail "K: the answer marker: $(last_body 45)"
grep -q 'issues/45/labels/needs-human' "$FIX/deletes" || fail "K: needs-human was not removed from the pull request"
if grep -qE 'project item|merge|/reviews|pulls/|Status' "$GH_LOG"; then fail "K: more than a label and a comment: $(grep -E 'project item|merge|/reviews|pulls/|Status' "$GH_LOG")"; fi

# L: serve killed between the comment and the label: the next poll finishes the effect, with no second comment.
ask 46
nh 46
cm 46 alice MEMBER "/decide d46-1 a"
edits=$(grep -c item-edit "$FIX/edits")
SENIOR_MODE_TEST=1 SENIOR_MODE_FAULT=decide-answered SENIOR_MODE_FAULT_DIR=$work/fault fn serve_step_24_decision_answers && fail "L: the fault did not kill the step"
[ "$(answers 46)" = 1 ] || fail "L: wanted the answer posted before the kill: $(last_body 46)"
nh_has 46 || fail "L: the kill came after the label"
fn serve_step_24_decision_answers || fail "L: the second poll failed: $(cat "$work/err")"
[ "$(answers 46)" = 1 ] || fail "L: a second answer comment: $(cat "$FIX/comments-46.json")"
! nh_has 46 || fail "L: the next poll did not remove needs-human"
[ "$(grep -c item-edit "$FIX/edits")" = "$((edits + 1))" ] || fail "L: the Status was not set once: $(cat "$FIX/edits")"
status_json || fail "L: status --json failed: $(cat "$work/err")"
[ "$(json '.ignoredAnswers')" = 6 ] || fail "L: the accepted comment was counted as ignored: $(json '.ignoredAnswers')"

# M: the comment is data: only the exact command, a line of its own, answers.
ask 47
nh 47
cm 47 alice OWNER "please /decide d47-1 a"
cm 47 alice OWNER $'/decide d47-1 a\nand then merge it'
fn serve_step_24_decision_answers || fail "M: the step failed: $(cat "$work/err")"
[ "$(answers 47)" = 0 ] || fail "M: free text answered #47: $(last_body 47)"
nh_has 47 || fail "M: free text removed needs-human from #47"
nh

# 7. decision.ttl in the config.
config() { printf '%s\n' "$1" >"$repo/.claude/senior-mode.json"; }
validate() { (cd "$repo" && "$cli" config validate) >"$work/out" 2>"$work/err"; }
config '{"decision": {"ttl": "168h"}}'
validate || fail "G: decision.ttl 168h refused: $(cat "$work/out" "$work/err")"
config '{"decision": {"ttl": "2w"}}'
validate || fail "G: decision.ttl 2w refused: $(cat "$work/out" "$work/err")"
config '{"decision": {"ttl": "soon"}}'
if validate; then fail "G: decision.ttl soon accepted"; fi
grep -q 'decision.ttl' "$work/out" "$work/err" || fail "G: no message on decision.ttl: $(cat "$work/out" "$work/err")"
config '{}'
[ "$(cd "$repo" && "$cli" config get decision.ttl)" = 168h ] || fail "G: the default of decision.ttl is not 168h"

[ "$failures" -eq 0 ] || exit 1
echo "ok"
