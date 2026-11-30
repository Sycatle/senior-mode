#!/usr/bin/env bash
# Tests for `senior-mode serve` with an invalid customization on the base branch (#444, spec 330 section 2.5): the last valid config
# stays in force, one alert however many polls follow, one `recovered` alert when the fix is merged, the plugin defaults without a
# snapshot, and no launch, merge or board action skipped or counted by the breaker because of it. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

export SENIOR_MODE_NOTIFY_WEBHOOK=https://hooks.example/senior
snap=$repo/.git/senior-mode/config.valid.json
alerts() { sed -n 's/.* -d //p' "$CURL_LOG" | jq -r --arg e "$1" 'select(.event == $e) | .reason'; }

# A: a valid config is saved as the snapshot with its commit; its tickets start.
: >"$CURL_LOG"
config '{"parallel": 2}'
board 10
session 10-sonnet delivered pr
fresh
once || fail "A: serve failed: $(cat "$work/out")"
started 10 || fail "A: no session for #10: $(cat "$CLAUDE_LOG")"
valid=$(git -C "$repo" rev-parse HEAD)
[ "$(jq -r .commit "$snap" 2>/dev/null)" = "$valid" ] || fail "A: the snapshot is not of the base commit $valid: $(cat "$snap" 2>&1)"
[ ! -s "$CURL_LOG" ] || fail "A: an alert for a valid config: $(cat "$CURL_LOG")"

# B: an invalid config merged into the base. Three polls: the last valid config stays in force (parallel 2, so two tickets start in
# one poll), one alert names the key and the error, no launch is skipped, the breaker does not count it, serve never exits.
gd_config '. + {wipp: 1}'
board 11 12 13
for n in 11 12 13; do session "$n-sonnet" delivered pr; done
fresh
once || fail "B: serve exited on an invalid config: $(cat "$work/out")"
started 11 || fail "B: #11 not started: $(cat "$CLAUDE_LOG")"
started 12 || fail "B: the last valid config (parallel 2) is not in force: $(cat "$CLAUDE_LOG")"
started 13 && fail "B: more sessions than the last valid autonomy.parallel"
board 13
once || fail "B: serve exited on the second poll: $(cat "$work/out")"
started 13 || fail "B: a ticket was not launched because of the invalid config: $(cat "$work/out")"
once || fail "B: serve exited on the third poll: $(cat "$work/out")"
[ "$(alerts config | wc -l)" -eq 1 ] || fail "B: not exactly one config alert after 3 polls: $(cat "$CURL_LOG")"
alerts config | grep -q 'wipp' || fail "B: the alert does not name the key: $(alerts config)"
alerts config | grep -q 'unknown' || fail "B: the alert does not name the error: $(alerts config)"
[ "$(jq -r .commit "$snap")" = "$valid" ] || fail "B: the snapshot moved from $valid: $(cat "$snap")"
[ ! -e "$state/breaker" ] && [ ! -e "$state/paused" ] || fail "B: the breaker counted the invalid config: $(cat "$state/breaker" 2>&1)"
[ "$(alerts breaker | wc -l)" -eq 0 ] || fail "B: a breaker alert: $(cat "$CURL_LOG")"

# C: the fix is merged: the next poll uses the new config (parallel 3) and sends one `recovered` alert, once.
config '{"parallel": 3}'
board 14
session 14-sonnet delivered pr
once || fail "C: serve failed: $(cat "$work/out")"
started 14 || fail "C: no session after the fix: $(cat "$work/out")"
[ "$(jq -r '.["autonomy.parallel"]' "$state/config.running")" = 3 ] || fail "C: the new config (parallel 3) is not in use: $(cat "$state/config.running")"
once || fail "C: serve failed: $(cat "$work/out")"
[ "$(alerts recovered | wc -l)" -eq 1 ] || fail "C: not exactly one recovered alert: $(cat "$CURL_LOG")"
[ "$(alerts config | wc -l)" -eq 1 ] || fail "C: a second config alert: $(cat "$CURL_LOG")"
[ "$(jq -r .commit "$snap")" = "$(git -C "$repo" rev-parse HEAD)" ] || fail "C: the snapshot is not the fixed commit: $(cat "$snap")"

# D: an invalid config and an empty serve dir (no snapshot): serve runs on the plugin defaults, says so once in its log, never exits.
: >"$CURL_LOG"
gd_config '. + {wipp: 1}'
rm -f "$snap" "$repo"/.git/senior-mode/config.cache.json "$repo"/.git/senior-mode/config.invalid
board
fresh
once || fail "D: serve exited on an invalid config with no snapshot: $(cat "$work/out")"
[ "$(grep -c 'plugin defaults' "$work/out")" -eq 1 ] || fail "D: the log does not say once that serve runs on the defaults: $(cat "$work/out")"
[ "$(alerts config | wc -l)" -eq 1 ] || fail "D: not exactly one config alert: $(cat "$CURL_LOG")"
once || fail "D: serve exited on the second poll: $(cat "$work/out")"
grep -q 'plugin defaults' "$work/out" && fail "D: the defaults are said again: $(cat "$work/out")"
[ "$(alerts config | wc -l)" -eq 1 ] || fail "D: a second config alert: $(cat "$CURL_LOG")"

# E: an invalid config that parses, no snapshot, a protected glob of the repository: the pull request that touches it does not merge
# (the defaults hold no github.protection, so nothing merges at all; the glob itself is checked in test-serve-config.sh), and serve is not held.
: >"$CURL_LOG"
PROT='src/**' config '{}'
gd_config '. + {wipp: 1}'
rm -f "$snap" "$repo"/.git/senior-mode/config.cache.json "$repo"/.git/senior-mode/config.invalid
boardx "66:In review:S:P1 next"
prs_reset
sha66=$(mkbranch feat/66-x f66.txt)
pr 166 feat/66-x "$sha66" clean
green "$sha66"
fresh
once || fail "E: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "E: merged a pull request that touches the protected zone of an invalid config: $(grep '^pr ' "$GH_LOG")"
[ ! -e "$state/held" ] || fail "E: a config that parses held serve: $(cat "$state/held")"

# F: a config that is not JSON, no snapshot: no session starts and nothing merges, one alert, the hold said once, serve stays up;
# merged fixed, the hold is lifted with one recovered alert and the work goes on.
: >"$CURL_LOG"
printf '{ not json\n' >"$repo/.claude/senior-mode.json"
git -C "$repo" -c user.name=t -c user.email=t@t commit -qam "chore: broken config" && git -C "$repo" push -q origin main
rm -f "$snap" "$repo"/.git/senior-mode/config.cache.json "$repo"/.git/senior-mode/config.invalid "$repo"/.git/senior-mode/config.unusable
boardx "20:Ready:S:P1 next" "66:In review:S:P1 next"
session 20-sonnet delivered pr
fresh
once || fail "F: serve exited on a config that is not JSON: $(cat "$work/out")"
started 20 && fail "F: a session started with an unusable config"
grep -q '^pr merge' "$GH_LOG" && fail "F: a pull request merged with an unusable config: $(grep '^pr ' "$GH_LOG")"
[ "$(jq -r .cause "$state/held" 2>/dev/null)" = config ] || fail "F: no config hold: $(cat "$state/held" 2>&1)"
[ "$(grep -c 'holding all launches' "$work/out")" -eq 1 ] || fail "F: the hold is not said once: $(cat "$work/out")"
once || fail "F: serve exited on the second poll: $(cat "$work/out")"
started 20 && fail "F: a session started at the second poll"
grep -q 'holding all launches' "$work/out" && fail "F: the hold is said again: $(cat "$work/out")"
[ "$(alerts config | wc -l)" -eq 1 ] || fail "F: not exactly one config alert: $(cat "$CURL_LOG")"
PROT='' config '{}'
once || fail "F: serve failed once the config is fixed: $(cat "$work/out")"
[ ! -e "$state/held" ] || fail "F: the hold stands after the fix: $(cat "$state/held")"
started 20 || fail "F: no session once the config is fixed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" || fail "F: no merge once the config is fixed: $(grep '^pr ' "$GH_LOG")"
[ "$(alerts recovered | wc -l)" -eq 1 ] || fail "F: not exactly one recovered alert: $(cat "$CURL_LOG")"

[ "$failures" -eq 0 ] && echo "serve config invalid: all cases pass"
exit "$failures"
