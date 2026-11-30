#!/usr/bin/env bash
# Tests for `senior-mode serve`: the machine's self-health before a launch (#392, spec 373 section 6). The worktree count under
# autonomy.maxWorktrees (clean and prune first, then a hold), a full disk (logs cleaned, `git gc --auto`, then a hold), the Claude auth
# (probed every 30 minutes) and `gh auth status` (every 5), a clock that jumped (one line, the timers moved), and a healthy machine that
# gets no cleaning. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

t0=1800000000
REAL_GIT=$(command -v git)
export REAL_GIT

# git logs its `gc` and `worktree prune` calls; claude answers `auth status` and the one-word probe, and logs them (a red one when
# $FIX/claude-auth-bad exists); gh sees the tickets in $FIX/closed-tickets as closed once the poll has begun (after the cleaning of
# serve's start), so that the cleaning of the launch gate has something to remove.
cat >"$work/stub/git" <<'STUB'
#!/usr/bin/env bash
case " $* " in *" gc "* | *" worktree prune "*) echo "$*" >>"$FIX/git-calls" ;; esac
exec "$REAL_GIT" "$@"
STUB
mv "$work/stub/claude" "$work/stub/claude.real"
cat >"$work/stub/claude" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = auth ] || [[ ${!#} == "Reply with the single word ok." ]]; then
  echo "$*" >>"$FIX/claude-probes"
  if [ -f "$FIX/claude-auth-bad" ]; then echo "Please run /login" >&2; exit 1; fi
  exit 0
fi
exec "$(dirname "$0")/claude.real" "$@"
STUB
mv "$work/stub/gh" "$work/stub/gh.real"
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "api repos/acme/app/pulls?state=open"*) touch "$FIX/polling" ;;
  "issue view "*)
    n=$(sed -E 's#^issue view ([0-9]+) .*#\1#' <<<"$*")
    if [ -f "$FIX/polling" ] && grep -qx "$n" "$FIX/closed-tickets" 2>/dev/null; then
      echo "$*" >>"$GH_LOG"
      echo '{"title": "t", "state": "CLOSED", "labels": []}'
      exit 0
    fi ;;
esac
exec "$(dirname "$0")/gh.real" "$@"
STUB
chmod +x "$work/stub/"*

poll() { rm -f "$FIX/polling"; once; }
wt_reset() {
  local p
  while read -r p; do git -C "$repo" worktree remove --force "$p"; done < <(git -C "$repo" worktree list --porcelain | sed -n 's/^worktree //p' | tail -n +2)
  git -C "$repo" branch --list 'feat/*' | xargs -r git -C "$repo" branch -D -q
  rm -rf "$work/wt" "$FIX/git-calls" "$FIX/closed-tickets"
}
wt_add() { git -C "$repo" worktree add -q -b "feat/$1-x" "$work/wt/$1" main; }
wt_count() { git -C "$repo" worktree list --porcelain | grep -c '^worktree ' | awk '{ print $1 - 1 }'; }
# The tickets of the worktrees are Done on the board (the open ones stay open on GitHub), #60 is Ready.
wt_board() { boardx "60:Ready:S:P1 next" "41:Done:S:P1 next" "42:Done:S:P1 next" "43:Done:S:P1 next" "51:Done:S:P1 next" "52:Done:S:P1 next" "53:Done:S:P1 next" "54:Done:S:P1 next"; }
calls() { grep -c "$1" "$FIX/git-calls" 2>/dev/null || true; }

# W1: 6 worktrees, autonomy.maxWorktrees 4: clean and `git worktree prune` run before the launch; the 3 of closed tickets go, 3 are left,
# the launch starts with no hold.
config '{"maxWorktrees": 4}'
wt_board
session 60-sonnet delivered pr
for n in 41 42 43 51 52 53; do wt_add "$n"; done
printf '%s\n' 41 42 43 >"$FIX/closed-tickets"
fresh
poll || fail "W1: serve failed: $(cat "$work/out")"
grep -q 'serve: 6 worktrees, over autonomy.maxWorktrees 4' "$work/out" || fail "W1: the cleaning is not said: $(cat "$work/out")"
for n in 41 42 43; do [ ! -d "$work/wt/$n" ] || fail "W1: the worktree of the closed #$n is still there"; done
for n in 51 52 53; do [ -d "$work/wt/$n" ] || fail "W1: the worktree of #$n went"; done
[ "$(calls 'worktree prune')" -ge 1 ] || fail "W1: no git worktree prune: $(cat "$FIX/git-calls" 2>&1)"
[ ! -s "$state/held" ] || fail "W1: held after the cleaning: $(cat "$state/held")"
started 60 || fail "W1: the launch did not start: $(cat "$work/out")"

# W2: 6 worktrees that clean keeps, limit 4: the launch is held, the hold names the count and the limit, nothing is removed.
wt_reset
for n in 51 52 53 54 41 42; do wt_add "$n"; done
fresh
poll || fail "W2: serve failed: $(cat "$work/out")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = worktrees ] || fail "W2: no hold on the worktrees: $(cat "$state/held" 2>&1) $(cat "$work/out")"
jq -e '.detail | test("6 worktrees") and test("autonomy.maxWorktrees 4")' "$state/held" >/dev/null || fail "W2: the hold does not name the count and the limit: $(cat "$state/held")"
grep -q 'environment problem (worktrees)' "$work/out" || fail "W2: the hold is not said: $(cat "$work/out")"
started 60 && fail "W2: a launch started while held"
[ "$(wt_count)" = 6 ] || fail "W2: worktrees removed that clean must keep: $(wt_count)"
[ "$(calls 'worktree prune')" -ge 1 ] || fail "W2: no git worktree prune before the hold: $(cat "$FIX/git-calls" 2>&1)"

# W2b: the hold lifts on its own once the count is back under the limit.
for n in 41 42; do git -C "$repo" worktree remove --force "$work/wt/$n"; done
SENIOR_MODE_NOW=$((t0 + 600)) poll || fail "W2b: serve failed: $(cat "$work/out")"
[ ! -s "$state/held" ] || fail "W2b: still held with 4 worktrees: $(cat "$state/held")"
grep -q 'probe for worktrees is green' "$work/out" || fail "W2b: the recovery is not said: $(cat "$work/out")"

# W3: autonomy.maxWorktrees 0 (the default; the fixture sets a high one): 4 times autonomy.parallel. 5 worktrees hold one slot, not two.
config '{"maxWorktrees": 0}'
wt_reset
for n in 51 52 53 54 41; do wt_add "$n"; done
fresh
poll || fail "W3: serve failed: $(cat "$work/out")"
jq -e '.cause == "worktrees" and (.detail | test("autonomy.maxWorktrees 4"))' "$state/held" >/dev/null || fail "W3: parallel 1 should allow 4 worktrees: $(cat "$state/held" 2>&1)"
config '{"maxWorktrees": 0, "parallel": 2}'
fresh
poll || fail "W3: serve failed: $(cat "$work/out")"
[ ! -s "$state/held" ] || fail "W3: parallel 2 should allow 8 worktrees: $(cat "$state/held")"
started 60 || fail "W3: no launch with parallel 2: $(cat "$work/out")"

# W4: all green (2 worktrees, room, both auths signed in): the launch starts with no hold and no extra cleaning, no `git gc`.
config '{"maxWorktrees": 4}'
wt_reset
for n in 51 52; do wt_add "$n"; done
board
fresh
poll || fail "W4: serve failed: $(cat "$work/out")"
base=$(calls 'worktree prune')
wt_board
rm -f "$FIX/git-calls"
fresh
poll || fail "W4: serve failed: $(cat "$work/out")"
started 60 || fail "W4: no launch: $(cat "$work/out")"
[ ! -s "$state/held" ] || fail "W4: held on a healthy machine: $(cat "$state/held")"
[ "$(calls 'worktree prune')" = "$base" ] || fail "W4: extra pruning: $(cat "$FIX/git-calls" 2>&1)"
[ "$(calls ' gc ')" = 0 ] || fail "W4: git gc on a healthy machine: $(cat "$FIX/git-calls" 2>&1)"
grep -q 'cleaning' "$work/out" && fail "W4: cleaning on a healthy machine: $(cat "$work/out")"

# D1: 500 MB free, autonomy.minDiskMB 2048: the logs over 7 days go, `git gc --auto` runs, still under the limit the launch is held
# with the disk named.
config '{}'
wt_reset
wt_board
fresh
mkdir -p "$state"
touch -d '10 days ago' "$state/old-session.log"
touch "$state/new-session.log"
rm -f "$FIX/git-calls"
SENIOR_MODE_DISK_FREE_MB=500 poll || fail "D1: serve failed: $(cat "$work/out")"
[ ! -e "$state/old-session.log" ] || fail "D1: the old log is still there"
[ -e "$state/new-session.log" ] || fail "D1: a recent log was removed"
grep -q 'gc --auto' "$FIX/git-calls" 2>/dev/null || fail "D1: no git gc --auto: $(cat "$FIX/git-calls" 2>&1)"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = disk ] || fail "D1: no hold on the disk: $(cat "$work/out")"
jq -e '.detail | test("disk full, 500 MB free of autonomy.minDiskMB 2048")' "$state/held" >/dev/null || fail "D1: the hold does not name the disk: $(cat "$state/held")"
started 60 && fail "D1: a launch started on a full disk"

# D2: room for the files: no `git gc`.
rm -f "$FIX/git-calls"
fresh
poll || fail "D2: serve failed: $(cat "$work/out")"
[ "$(calls ' gc ')" = 0 ] || fail "D2: git gc with room on the disk: $(cat "$FIX/git-calls" 2>&1)"

# A1: the Claude auth probe is red: the launch is held with cause claude-auth.
rm -f "$FIX/claude-probes"
touch "$FIX/claude-auth-bad"
fresh
poll || fail "A1: serve failed: $(cat "$work/out")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = claude-auth ] || fail "A1: no hold on the Claude auth: $(cat "$state/held" 2>&1) $(cat "$work/out")"
started 60 && fail "A1: a launch started with Claude signed out"
rm -f "$FIX/claude-auth-bad"

# A2: green once, the Claude auth is not probed again for 30 minutes: 10 minutes later no probe, a launch starts; 31 minutes after the
# first one it is probed again.
rm -f "$FIX/claude-probes"
fresh
board 61
session 61-sonnet delivered pr
poll || fail "A2: serve failed: $(cat "$work/out")"
[ "$(awk 'END { print NR }' "$FIX/claude-probes")" = 1 ] || fail "A2: expected one probe: $(cat "$FIX/claude-probes" 2>&1)"
board 62
session 62-sonnet delivered pr
SENIOR_MODE_NOW=$((t0 + 600)) poll || fail "A2: serve failed: $(cat "$work/out")"
started 62 || fail "A2: no launch at +10 minutes: $(cat "$work/out")"
[ "$(awk 'END { print NR }' "$FIX/claude-probes")" = 1 ] || fail "A2: probed again within 30 minutes: $(cat "$FIX/claude-probes")"
board 63
session 63-sonnet delivered pr
SENIOR_MODE_NOW=$((t0 + 1860)) poll || fail "A2: serve failed: $(cat "$work/out")"
started 63 || fail "A2: no launch at +31 minutes: $(cat "$work/out")"
[ "$(awk 'END { print NR }' "$FIX/claude-probes")" = 2 ] || fail "A2: not probed after 30 minutes: $(cat "$FIX/claude-probes")"

# A3: `gh auth status` green once is not asked again for 5 minutes: 2 minutes later no call, 6 minutes later one.
board
fresh
poll || fail "A3: serve failed: $(cat "$work/out")"
[ "$(grep -c '^auth status' "$GH_LOG")" = 1 ] || fail "A3: expected one gh auth status: $(cat "$GH_LOG")"
SENIOR_MODE_NOW=$((t0 + 120)) poll || fail "A3: serve failed: $(cat "$work/out")"
[ "$(grep -c '^auth status' "$GH_LOG")" = 0 ] || fail "A3: gh auth status asked again after 2 minutes: $(cat "$GH_LOG")"
SENIOR_MODE_NOW=$((t0 + 360)) poll || fail "A3: serve failed: $(cat "$work/out")"
[ "$(grep -c '^auth status' "$GH_LOG")" = 1 ] || fail "A3: gh auth status not asked after 6 minutes: $(cat "$GH_LOG")"
# A3b: once the 5 minutes are over, a gh that is signed out holds the launches.
touch "$FIX/gh-auth-bad"
SENIOR_MODE_NOW=$((t0 + 720)) poll || fail "A3b: serve failed: $(cat "$work/out")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = gh-auth ] || fail "A3b: no hold on gh: $(cat "$state/held" 2>&1) $(cat "$work/out")"
rm -f "$FIX/gh-auth-bad"

# C1: a clock that jumped 2 hours between two polls, a minute apart for the machine (SENIOR_MODE_UPTIME stands in for its uptime): one
# line, and every timer moves by the jump: the usage limit, the transient and startup backoffs, a ticket's retry, the pause, the hold,
# the hourly counts of launches and starts, the last ping.
config '{}'
board
fresh
SENIOR_MODE_UPTIME=5000 poll || fail "C1: serve failed: $(cat "$work/out")"
grep -q 'clock jumped' "$work/out" && fail "C1: a jump said at the first poll: $(cat "$work/out")"
jump=$((7200 - 60))
echo $((t0 + 1800)) >"$state/limit-until"
echo $((t0 + 900)) >"$state/transient-until"
echo $((t0 + 600)) >"$state/launch-backoff-until"
echo $((t0 + 300)) >"$state/70.retry"
echo $((t0 + 100)) >"$state/heartbeat-at"
printf '%s\n%s\n' $((t0 + 1800)) "the breaker tripped" >"$state/paused"
printf '%s ticket\n' $((t0 - 600)) >"$state/launches"
printf '%s 70\n' $((t0 - 600)) >"$state/ticket-starts"
jq -nc --argjson s "$t0" '{cause: "deps", since: $s, probe: "expensive", nextProbe: ($s + 300), detail: "x"}' >"$state/held"
SENIOR_MODE_UPTIME=5060 SENIOR_MODE_NOW=$((t0 + 7200)) poll || fail "C1: serve failed: $(cat "$work/out")"
[ "$(grep -c 'clock jumped' "$work/out")" = 1 ] || fail "C1: expected one line about the jump: $(cat "$work/out")"
grep -q 'clock jumped by 7140 seconds' "$work/out" || fail "C1: the line does not give the jump: $(cat "$work/out")"
for f in limit-until:1800 transient-until:900 launch-backoff-until:600 70.retry:300 heartbeat-at:100; do
  [ "$(cat "$state/${f%%:*}" 2>/dev/null)" = "$((t0 + ${f##*:} + jump))" ] || fail "C1: ${f%%:*} did not move: $(cat "$state/${f%%:*}" 2>&1)"
done
[ "$(sed -n 1p "$state/paused")" = "$((t0 + 1800 + jump))" ] && [ "$(sed -n 2p "$state/paused")" = "the breaker tripped" ] || fail "C1: paused did not move: $(cat "$state/paused")"
[ "$(cat "$state/launches")" = "$((t0 - 600 + jump)) ticket" ] || fail "C1: launches did not move: $(cat "$state/launches")"
[ "$(cat "$state/ticket-starts")" = "$((t0 - 600 + jump)) 70" ] || fail "C1: ticket-starts did not move: $(cat "$state/ticket-starts")"
jq -e --argjson s "$((t0 + jump))" '.since == $s and .nextProbe == ($s + 300)' "$state/held" >/dev/null || fail "C1: the hold did not move: $(cat "$state/held")"
[ "$(cat "$state/clock-at")" = "$((t0 + 7200)) 5060" ] || fail "C1: the poll time is not kept: $(cat "$state/clock-at")"

# C2: the usage limit that the clock jumped over still holds the launches (unmoved it would be over): nothing starts.
board 60
fresh
SENIOR_MODE_UPTIME=5000 poll || fail "C2: serve failed: $(cat "$work/out")"
echo $((t0 + 1800)) >"$state/limit-until"
SENIOR_MODE_UPTIME=5060 SENIOR_MODE_NOW=$((t0 + 7200)) poll || fail "C2: serve failed: $(cat "$work/out")"
started 60 && fail "C2: a launch started while the usage limit had time left"
grep -q 'usage limit reached' "$work/out" || fail "C2: the limit is not said: $(cat "$work/out")"

# C3: a gap of under an hour between the clock and the uptime is no jump: nothing said, nothing moved.
fresh
board
SENIOR_MODE_UPTIME=5000 poll || fail "C3: serve failed: $(cat "$work/out")"
echo $((t0 + 1800)) >"$state/limit-until"
SENIOR_MODE_UPTIME=5060 SENIOR_MODE_NOW=$((t0 + 1200)) poll || fail "C3: serve failed: $(cat "$work/out")"
grep -q 'clock jumped' "$work/out" && fail "C3: a jump said for a 20 minute gap: $(cat "$work/out")"
[ "$(cat "$state/limit-until")" = "$((t0 + 1800))" ] || fail "C3: limit-until moved: $(cat "$state/limit-until")"

# C4: a clock set back by 2 hours: one line, the timers move back too.
fresh
SENIOR_MODE_UPTIME=5000 poll || fail "C4: serve failed: $(cat "$work/out")"
echo $((t0 + 1800)) >"$state/limit-until"
SENIOR_MODE_UPTIME=5060 SENIOR_MODE_NOW=$((t0 - 7200)) poll || fail "C4: serve failed: $(cat "$work/out")"
[ "$(grep -c 'clock jumped' "$work/out")" = 1 ] || fail "C4: expected one line about the jump: $(cat "$work/out")"
[ "$(cat "$state/limit-until")" = "$((t0 + 1800 - 7200 - 60))" ] || fail "C4: limit-until did not move back: $(cat "$state/limit-until")"

# C5: serve stopped for 2 hours (or the machine suspended): the clock and the uptime agree, no jump, no timer moved.
fresh
SENIOR_MODE_UPTIME=5000 poll || fail "C5: serve failed: $(cat "$work/out")"
echo $((t0 + 1800)) >"$state/limit-until"
SENIOR_MODE_UPTIME=12200 SENIOR_MODE_NOW=$((t0 + 7200)) poll || fail "C5: serve failed: $(cat "$work/out")"
grep -q 'clock jumped' "$work/out" && fail "C5: a stopped serve is no jump: $(cat "$work/out")"

# C6: a reboot (the uptime went down) between two polls: nothing to compare, no jump said.
SENIOR_MODE_UPTIME=30 SENIOR_MODE_NOW=$((t0 + 14400)) poll || fail "C6: serve failed: $(cat "$work/out")"
grep -q 'clock jumped' "$work/out" && fail "C6: a reboot is no jump: $(cat "$work/out")"

wt_reset
[ "$failures" -eq 0 ] && echo "serve health: all cases pass"
exit "$failures"
