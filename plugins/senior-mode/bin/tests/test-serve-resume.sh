#!/usr/bin/env bash
# Tests for `senior-mode serve`: the resume of an interrupted session (#388, spec 373 section 5, ADR 0021). The id recorded at launch, `claude
# --resume <id>` after a transient end, a usage limit or a restart, the fallback (a fresh session with a checkpoint of the branch), the
# counts, and a live group. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

# sid_of <n> <k>: the id the k-th session of the ticket was given (--session-id) or asked to resume (--resume).
sid_of() { sed -nE "$2s/.* --(session-id|resume) ([0-9a-f-]{36}).*/\2/p" "$FIX/args-all-$1"; }
cause='getaddrinfo EAI_AGAIN api.anthropic.com'
msg="The session was interrupted by $cause; continue where you stopped."

# A: a launch records the id of its session: the stub is given --session-id <uuid>, and <n>.meta holds the same uuid, written
# before the session ran (the copy of the meta the stub found when it started).
config '{}'
board 70
rm -f "$FIX"/args-all-* "$FIX"/meta-at-start-* "$FIX"/flaky-done-*
session 70-sonnet delivered pr "flaky:$cause"
fresh
once || fail "A: serve failed: $(cat "$work/out")"
sid=$(sid_of 70 1)
[[ $sid =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || fail "A: the stub got no --session-id uuid: $(cat "$FIX/args-all-70" 2>&1)"
[ "$(jq -r .session "$state/70.meta" 2>&1)" = "$sid" ] || fail "A: <n>.meta does not hold the id: $(cat "$state/70.meta" 2>&1)"
[ "$(jq -r .session "$FIX/meta-at-start-70" 2>&1)" = "$sid" ] || fail "A: the meta had no id when the session started: $(cat "$FIX/meta-at-start-70" 2>&1)"

# B: the session was killed mid-work (a transient end) with its id recorded: after the backoff serve resumes it, `--resume <id>`, in its worktree, on
# its model and role, with the interruption as prompt; the ticket ends delivered.
SENIOR_MODE_NOW=1800000031 once || fail "B: serve failed: $(cat "$work/out")"
[ "$(sid_of 70 2)" = "$sid" ] || fail "B: the second session does not resume $sid: $(cat "$FIX/args-all-70")"
sed -n 2p "$FIX/args-all-70" | grep -q -- '--session-id' && fail "B: a resume is given a new --session-id: $(cat "$FIX/args-all-70")"
[ "$(cat "$FIX/prompt-70-ticket-1")" = "$msg" ] || fail "B: the resume prompt is not the interruption: $(cat "$FIX/prompt-70-ticket-1")"
[ "$(sed -n 1p "$FIX/args-all-70" | cut -d' ' -f1)" = "$(sed -n 2p "$FIX/args-all-70" | cut -d' ' -f1)" ] || fail "B: not the same worktree: $(cat "$FIX/args-all-70")"
[ "$(cat "$CLAUDE_LOG")" = "app-70 sonnet run=1 role=ticket" ] || fail "B: not the same model and role environment: $(cat "$CLAUDE_LOG")"
outcome_of 70 delivered B
[ ! -e "$state/70.interrupted" ] && [ ! -e "$state/70.resuming" ] || fail "B: the interruption outlived the delivery: $(ls "$state")"

# C: a usage limit: once reset, the session resumes with the limit as cause; the ticket ends delivered.
board 71
rm -f "$FIX"/args-all-*
printf 'Claude AI usage limit reached|1800005000' >"$FIX/limit-msg"
session 71-sonnet "" "" limit
fresh
once || fail "C: serve failed: $(cat "$work/out")"
sid=$(sid_of 71 1)
[ -n "$sid" ] || fail "C: no id at launch: $(cat "$FIX/args-all-71" 2>&1)"
session 71-sonnet delivered pr
SENIOR_MODE_NOW=1800005061 once || fail "C: serve failed: $(cat "$work/out")"
[ "$(sid_of 71 2)" = "$sid" ] || fail "C: not resumed after the reset: $(cat "$FIX/args-all-71")"
[ "$(cat "$FIX/prompt-71-ticket-1")" = "The session was interrupted by the usage limit; continue where you stopped." ] || fail "C: the prompt does not name the limit: $(cat "$FIX/prompt-71-ticket-1")"
outcome_of 71 delivered C

# D: the resume fails (`No conversation found`): the session starts again, fresh, on its branch, with its original prompt and a checkpoint
# of the commits ahead of the base, the pull request and its statuses, the review comments, the files touched and the end of the log.
board 72
rm -f "$FIX"/args-all-* "$FIX"/flaky-done-* "$FIX"/review-comments-*
session 72-sonnet delivered pr "flaky:$cause"
: >"$FIX/resume-fail-72"
fresh
once || fail "D: serve failed: $(cat "$work/out")"
sid=$(sid_of 72 1)
orig=$(cat "$state/72.prompt")
wt=$(git -C "$repo" worktree list --porcelain | sed -n 's/^worktree //p' | grep '/72$')
git -C "$wt" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "feat: half of 72"
echo wip >"$wt/untracked-72.txt"
echo '[{"number": 172, "head": {"sha": "sha72"}, "author_association": "OWNER", "labels": []}]' >"$FIX/pulls-72"
st sha72 "senior-mode/ci failure"
echo '[{"path": "src/a.ts", "body": "rename this helper"}]' >"$FIX/review-comments-172.json"
SENIOR_MODE_NOW=1800000031 once || fail "D: serve failed: $(cat "$work/out")"
[ "$(sid_of 72 2)" = "$sid" ] || fail "D: the second session does not try to resume: $(cat "$FIX/args-all-72")"
[ ! -e "$state/72.json" ] || fail "D: a failed resume was recorded as the ticket's outcome: $(cat "$state/72.json")"
grep 'issues/72/' "$GH_LOG" | grep -vq 'comments?per_page' && fail "D: a failed resume made the ticket needs-human"
SENIOR_MODE_NOW=1800000032 once || fail "D: serve failed: $(cat "$work/out")"
[ "$(wc -l <"$FIX/args-all-72")" -eq 3 ] || fail "D: no third session: $(cat "$FIX/args-all-72")"
sed -n 3p "$FIX/args-all-72" | grep -q -- '--resume' && fail "D: resumed again after the transcript was not found: $(cat "$FIX/args-all-72")"
[ "$(sid_of 72 3)" != "$sid" ] && [ -n "$(sid_of 72 3)" ] || fail "D: the fresh session has no new id: $(cat "$FIX/args-all-72")"
p=$(cat "$FIX/prompt-72-ticket-1")
[[ $p == "$orig"* ]] || fail "D: the fresh prompt does not start with the original: $p"
for want in 'feat: half of 72' '#172' 'senior-mode/ci' 'failure' 'rename this helper' 'untracked-72.txt' 'EAI_AGAIN'; do
  [[ $p == *"$want"* ]] || fail "D: the checkpoint lacks '$want': $p"
done
outcome_of 72 delivered D

# E: two resumes failed in a row (here, two that died at startup): the third launch is the fallback and does not try --resume.
board 73
rm -f "$FIX"/args-all-* "$FIX"/flaky-done-* "$FIX"/review-comments-*
session 73-sonnet delivered pr "flaky3:Claude Code is still loading your organization's settings."
fresh
now=1800000000
for _ in 1 2 3 4; do
  SENIOR_MODE_NOW=$now once || fail "E: serve failed: $(cat "$work/out")"
  now=$((now + 1000))
done
[ "$(wc -l <"$FIX/args-all-73")" -eq 4 ] || fail "E: not four sessions: $(cat "$FIX/args-all-73")"
sid=$(sid_of 73 1)
{ [ "$(sid_of 73 2)" = "$sid" ] && [ "$(sid_of 73 3)" = "$sid" ]; } || fail "E: the second and third sessions do not resume: $(cat "$FIX/args-all-73")"
sed -n 4p "$FIX/args-all-73" | grep -q -- '--resume' && fail "E: the fourth launch tried --resume after two failed ones: $(cat "$FIX/args-all-73")"
[ "$(cat "$state/73.resumefail" 2>/dev/null)" = 2 ] || [ -s "$state/73.json" ] || fail "E: the failed resumes are not counted: $(ls "$state")"
outcome_of 73 delivered E

# F: a resumed session is a session, not a ticket: it counts for autonomy.sessionsPerHour (one more line in launches) and not for
# autonomy.ticketsPerHour (ticket-starts is as it was, and the cap does not hold it back).
config '{"ticketsPerHour": 1}'
board 74
rm -f "$FIX"/args-all-*
fresh
mkdir -p "$state"
sid=0f0e0d0c-0b0a-4908-8706-050403020100
echo '1799999990 74' >"$state/ticket-starts"
echo sonnet >"$state/74.model"
echo 'the prompt of 74' >"$state/74.prompt"
echo "$sid" >"$state/74.sid"
printf 'sonnet\n%s\n' "$cause" >"$state/74.interrupted"
session 74-sonnet delivered pr
once || fail "F: serve failed: $(cat "$work/out")"
{ [ "$(sid_of 74 1)" = "$sid" ] && grep -q -- "--resume $sid" "$FIX/args-all-74"; } || fail "F: not resumed: $(cat "$FIX/args-all-74" 2>&1)"
[ "$(cat "$state/ticket-starts")" = '1799999990 74' ] || fail "F: the resume counted as a ticket start: $(cat "$state/ticket-starts")"
[ "$(awk 'END { print NR }' "$state/launches")" -eq 1 ] || fail "F: the resume is not in launches: $(cat "$state/launches" 2>&1)"

# G: a live process group of the ticket: no resume, no session at all.
config '{}'
board 75
rm -f "$FIX"/args-all-*
fresh
mkdir -p "$state"
setsid sleep 60 &
live=$!
echo "$live" >"$state/75.pgid"
echo sonnet >"$state/75.model"
echo 'the prompt of 75' >"$state/75.prompt"
echo 0f0e0d0c-0b0a-4908-8706-050403020101 >"$state/75.sid"
printf 'sonnet\n%s\n' "$cause" >"$state/75.interrupted"
session 75-sonnet delivered pr
once || fail "G: serve failed: $(cat "$work/out")"
kill "$live" 2>/dev/null
{ [ ! -e "$FIX/args-all-75" ] && ! started 75; } || fail "G: a session was launched over a live group: $(cat "$FIX/args-all-75" 2>&1)"
grep -q 'still running' "$work/out" || fail "G: not said: $(cat "$work/out")"
[ -s "$state/75.interrupted" ] || fail "G: the interruption was dropped"

# H: a restart of serve: the ticket of a session that was lost goes back to Ready, and its next session resumes the one that was lost.
config '{"maxConsecutiveFailures": 3}'
items="[]"
fitem 76 "In progress" '[]' "x"
fboard
rm -f "$FIX"/args-all-*
fresh
mkdir -p "$state"
sid=0f0e0d0c-0b0a-4908-8706-050403020102
echo '#!/usr/bin/env bash' >"$state/76.sh"
echo 4999994 >"$state/76.pgid"
echo 'the prompt of 76' >"$state/76.prompt"
echo "$sid" >"$state/76.sid"
jq -nc '{ticket: 76, role: "ticket", model: "sonnet", branch: "", worktree: "", cwd: "", batch: "", started: 1799999000, session: "0f0e0d0c-0b0a-4908-8706-050403020102"}' >"$state/76.meta"
once || fail "H: serve failed: $(cat "$work/out")"
[ "$(sed -n 1p "$state/76.interrupted" 2>&1)" = sonnet ] || fail "H: the lost session is not marked interrupted: $(ls "$state")"
board 76
session 76-sonnet delivered pr
once || fail "H: serve failed: $(cat "$work/out")"
grep -q -- "--resume $sid" "$FIX/args-all-76" 2>/dev/null || fail "H: the lost session is not resumed: $(cat "$FIX/args-all-76" 2>&1)"
grep -q 'a restart of serve' "$FIX/prompt-76-ticket-1" || fail "H: the prompt does not name the restart: $(cat "$FIX/prompt-76-ticket-1" 2>&1)"

[ "$failures" -eq 0 ] && echo "serve resume: all cases pass"
exit "$failures"
