#!/usr/bin/env bash
# Tests for the plugin version of `senior-mode serve` (spec 373 section 6, #782 and #784): the snapshot of the plugin per
# run and the switch to a newer installed version. The harness (stubs for gh, claude and the rest, the repository, config,
# board, session, once) is lib/serve-fixture.sh; the plugin that serve runs is a copy of this one,
# standing for the installed plugin.
# shellcheck disable=SC2154,SC2016 # variables and helpers of the harness, stub bodies
groups=2
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$here/lib/serve-fixture.sh"

installed=$work/installed
cp -a "$here/../.." "$installed"
cli=$installed/bin/senior-mode
common=$(readlink -f "$repo/.git")
sd=$common/senior-mode/serve
# The snapshot directories under serve/plugin/.
snaps() { find "$sd/plugin" -mindepth 1 -maxdepth 1 -type d ! -name '.tmp.*' -printf '%f\n' 2>/dev/null | sort; }
# daemon <out>: serve in the background in $repo, its pid in $pid, until it has recorded its version.
daemon() {
  (cd "$repo" && exec "$cli" serve) >"$1" 2>&1 &
  pid=$!
  for _ in $(seq 200); do [ -s "$sd/version" ] && break; sleep 0.1; done
}
stop() {
  kill -TERM "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
}

config '{"parallel": 1}' '{"interval": 1, "grace": 30}'
board

if want 1; then
# S1: at start the plugin is copied to serve/plugin/<version>-<sha>/, the daemon runs from the copy, version names it.
fresh
daemon "$work/out"
id=$(snaps)
[ "$(snaps | wc -l)" -eq 1 ] || fail "S1: not one snapshot: $(snaps)"
[[ $id == "$(jq -r .version "$installed/.claude-plugin/plugin.json")"-* ]] || fail "S1: the snapshot is not <version>-<sha>: $id"
[ "$(cat "$sd/version" 2>/dev/null)" = "$id" ] || fail "S1: version does not name the snapshot: $(cat "$sd/version" 2>&1)"
diff -r "$sd/plugin/$id" "$installed" >/dev/null || fail "S1: the snapshot is not a copy of the plugin"
cmd=$(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null)
[[ $cmd == *"$sd/plugin/$id/bin/senior-mode"* ]] || fail "S1: the daemon does not run from the copy: $cmd"

# S2: the daemon already in the copy does not copy and execute again: same process, one snapshot, one start.
kill -0 "$pid" 2>/dev/null || fail "S2: the daemon is gone: $(cat "$work/out")"
[ "$(snaps | wc -l)" -eq 1 ] || fail "S2: more than one snapshot: $(snaps)"
[ "$(grep -c '^serve: polling every' "$work/out")" -eq 1 ] || fail "S2: serve started more than once: $(cat "$work/out")"
[ "$(cat "$sd/serve.pid" 2>/dev/null)" = "$pid" ] || fail "S2: the pid file does not name the daemon: $(cat "$sd/serve.pid" 2>&1)"

# S3: the installed plugin rewritten during the run: the session launches with --plugin-dir on the snapshot, unchanged.
cp -a "$installed" "$work/orig"
echo 'if then fi (' >>"$installed/bin/lib/doctor.sh"
board 60
session 60-sonnet delivered pr
for _ in $(seq 200); do [ -f "$FIX/args-60" ] && break; sleep 0.1; done
[ -f "$FIX/args-60" ] || fail "S3: no session started: $(cat "$work/out")"
grep -q -- "--plugin-dir $sd/plugin/$id\$" "$FIX/args-60" || fail "S3: the session is not on the snapshot: $(cat "$FIX/args-60" 2>&1)"
diff -r "$sd/plugin/$id" "$work/orig" >/dev/null || fail "S3: the snapshot changed with the installed plugin"
stop
rm -rf "$installed" && cp -a "$work/orig" "$installed"

# S4: the same installed version restarted reuses its directory.
touch "$sd/plugin/$id/marker"
board
once || fail "S4: serve failed: $(cat "$work/out")"
[ "$(snaps)" = "$id" ] && [ -f "$sd/plugin/$id/marker" ] || fail "S4: the snapshot was not reused: $(snaps)"

# S5: a snapshot directory that cannot be written: serve does not start and says why.
fresh
mkdir -p "$sd"
: >"$sd/plugin"
once && fail "S5: serve started without a snapshot"
grep -q 'cannot write the plugin snapshot' "$work/out" || fail "S5: not said why: $(cat "$work/out")"
[ ! -e "$sd/serve.pid" ] || fail "S5: serve left a pid file"

fi

if want 2; then
orig=$work/orig-installed
cp -a "$installed" "$orig"
hook=https://hooks.example/senior
config '{"parallel": 2}' '{"interval": 1, "grace": 30}' '{"webhook": "'"$hook"'"}'
# update <version>: the installed plugin updated to that version (a new id).
update() { jq --arg v "$1" '.version = $v' "$orig/.claude-plugin/plugin.json" >"$installed/.claude-plugin/plugin.json"; }
# reset: a fresh installed plugin, a fresh state directory, no alert sent.
reset() {
  rm -rf "$installed" && cp -a "$orig" "$installed"
  fresh
  : >"$CURL_LOG"
  rm -f "$FIX"/args-* "$FIX"/pids-* "$FIX"/release-* "$FIX"/claude-* "$FIX/break"
  board
}
# await <tenths of a second> <command>: waits for the command to succeed.
await() {
  for _ in $(seq "$1"); do eval "$2" && return 0; sleep 0.1; done
  return 1
}
runs_from() { [[ $(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null) == *"$sd/plugin/$1/bin/senior-mode"* ]]; }
alerts() { grep -c '"event":"environment"' "$CURL_LOG" || true; }
newid() { snaps | grep "^$1-" || true; }

# W1: the installed plugin updated while a session runs: the poll launches nothing, the session finishes, then serve
# runs on the new version (version names it), and the next ticket's session is on it.
reset
board 61
session 61-sonnet delivered pr slow
daemon "$work/out"
oldid=$(cat "$sd/version")
await 200 '[ -f "$FIX/args-61" ]' || fail "W1: no session started: $(cat "$work/out")"
update 9.9.9
board 61 62
session 62-sonnet delivered pr
await 100 '[ -n "$(newid 9.9.9)" ]' || fail "W1: the new version was not snapshotted: $(snaps)"
sleep 3
[ ! -f "$FIX/args-62" ] || fail "W1: a session launched while the old ones were draining"
runs_from "$oldid" || fail "W1: serve left the old version before its session ended: $(cat "$work/out")"
touch "$FIX/release-61"
await 300 'runs_from "$(newid 9.9.9)"' || fail "W1: serve did not move to the new version: $(cat "$work/out")"
await 100 '[ "$(cat "$sd/version")" = "$(newid 9.9.9)" ]' || fail "W1: version does not name the new version: $(cat "$sd/version")"
await 100 '[ "$(cat "$sd/serve.pid" 2>/dev/null)" = "$pid" ]' || fail "W1: the pid file does not name the daemon: $(cat "$sd/serve.pid" 2>&1)"
await 300 '[ -f "$FIX/args-62" ]' || fail "W1: the next ticket did not run: $(cat "$work/out")"
grep -q -- "--plugin-dir $sd/plugin/$(newid 9.9.9)\$" "$FIX/args-62" || fail "W1: the next ticket is not on the new version: $(cat "$FIX/args-62" 2>&1)"
[ "$(alerts)" -eq 0 ] || fail "W1: an alert went out for a green switch: $(cat "$CURL_LOG")"
stop

# W2: `senior-mode --version` fails: the old version keeps running, one alert goes out and none repeats; an hour later with
# the check green, serve switches and version names the new version.
reset
touch "$FIX/break"
daemon "$work/out"
oldid=$(cat "$sd/version")
update 9.9.9
echo '[ ! -f "$FIX/break" ] || print_version() { return 1; }' >>"$installed/bin/lib/doctor.sh"
await 100 '[ "$(alerts)" -ge 1 ]' || fail "W2: no alert for a version whose --version fails: $(cat "$work/out")"
sleep 3
[ "$(alerts)" -eq 1 ] || fail "W2: the alert was repeated: $(cat "$CURL_LOG")"
grep -q "$oldid" "$CURL_LOG" || fail "W2: the alert does not name the version kept: $(cat "$CURL_LOG")"
grep -q -- '--version' "$CURL_LOG" || fail "W2: the alert does not say what failed: $(cat "$CURL_LOG")"
runs_from "$oldid" && [ "$(cat "$sd/version")" = "$oldid" ] || fail "W2: the old version does not keep running"
[ -z "$(newid 9.9.9)" ] || fail "W2: the failed version stays in plugin/: $(snaps)"
[ "$(jq -r .retryAt "$sd/plugin-switch")" -eq $((SENIOR_MODE_NOW + 3600)) ] || fail "W2: no retry in an hour: $(cat "$sd/plugin-switch" 2>&1)"
rm -f "$FIX/break"
sleep 3
runs_from "$oldid" || fail "W2: serve switched before the retry"
jq -c '.retryAt = 0' "$sd/plugin-switch" >"$work/sw" && cp "$work/sw" "$sd/plugin-switch"
await 300 'runs_from "$(newid 9.9.9)"' || fail "W2: serve did not switch at the retry: $(cat "$work/out")"
await 100 '[ "$(cat "$sd/version")" = "$(newid 9.9.9)" ]' || fail "W2: version does not name the new version: $(cat "$sd/version")"
[ "$(alerts)" -eq 1 ] || fail "W2: an alert went out at the switch: $(cat "$CURL_LOG")"
stop

# W3: a script that does not parse (`bash -n`), or a check that fails on the scratch repository: the old version keeps
# running, one alert that says what failed.
reset
daemon "$work/out"
oldid=$(cat "$sd/version")
update 9.9.9
echo 'if then fi (' >>"$installed/bin/lib/doctor.sh"
await 100 '[ "$(alerts)" -ge 1 ]' || fail "W3: no alert for a version that does not parse: $(cat "$work/out")"
sleep 2
[ "$(alerts)" -eq 1 ] || fail "W3: not one alert: $(cat "$CURL_LOG")"
runs_from "$oldid" || fail "W3: the old version is gone"
grep -q 'bash -n' "$CURL_LOG" || fail "W3: the alert does not say what failed: $(cat "$CURL_LOG")"
stop
reset
daemon "$work/out"
oldid=$(cat "$sd/version")
update 9.9.8
echo 'check() { echo "FAIL  scratch"; return 1; }' >>"$installed/bin/lib/check.sh"
await 100 '[ "$(alerts)" -ge 1 ]' || fail "W3: no alert for a version whose check fails: $(cat "$work/out")"
runs_from "$oldid" || fail "W3: the old version is gone"
grep -q 'scratch repository' "$CURL_LOG" || fail "W3: the alert does not say what failed: $(cat "$CURL_LOG")"
stop

# W4: sessions still running after serve.grace are killed as at a stop (their ticket needs a human), then serve switches.
reset
config '{"parallel": 2}' '{"interval": 1, "grace": 1}' '{"webhook": "'"$hook"'"}'
board 65
session 65-sonnet "" "" hang
daemon "$work/out"
await 200 '[ -f "$FIX/pids-65" ]' || fail "W4: the hanging session did not start: $(cat "$work/out")"
update 9.9.9
await 300 'runs_from "$(newid 9.9.9)"' || fail "W4: serve did not switch after the grace: $(cat "$work/out")"
read -r -a pids <"$FIX/pids-65"
for p in "${pids[@]}"; do
  ! kill -0 "$p" 2>/dev/null || fail "W4: the session is still running on the old version (pid $p)"
done
grep -q 'issues/65/labels' "$GH_LOG" || fail "W4: no needs-human on the ticket killed at the end of the grace: $(cat "$GH_LOG")"
stop

# W5: the same version installed again (a copy, a touch): nothing drains, the launches go on.
reset
config '{"parallel": 2}' '{"interval": 1, "grace": 30}' '{"webhook": "'"$hook"'"}'
board 63
session 63-sonnet delivered pr slow
daemon "$work/out"
oldid=$(cat "$sd/version")
await 200 '[ -f "$FIX/args-63" ]' || fail "W5: no session started: $(cat "$work/out")"
rm -rf "$installed" && cp -a "$orig" "$installed"
touch "$installed/bin/senior-mode"
board 63 64
session 64-sonnet delivered pr
await 200 '[ -f "$FIX/args-64" ]' || fail "W5: no launch while a session runs on the same version: $(cat "$work/out")"
[ "$(snaps)" = "$oldid" ] && runs_from "$oldid" && [ ! -e "$sd/plugin-switch" ] || fail "W5: serve drained or switched: $(snaps)"
touch "$FIX/release-63"
stop

# W6: a plugin installed in the cache of Claude Code: the new version is a new directory, found in installed_plugins.json.
reset
cache=$CLAUDE_CONFIG_DIR/plugins/cache/senior-mode/senior-mode
mkdir -p "$cache"
cp -a "$orig" "$cache/0.0.1"
jq --arg v 0.0.1 '.version = $v' "$orig/.claude-plugin/plugin.json" >"$cache/0.0.1/.claude-plugin/plugin.json"
cli=$cache/0.0.1/bin/senior-mode
daemon "$work/out"
oldid=$(cat "$sd/version")
cp -a "$cache/0.0.1" "$cache/0.0.2"
jq --arg v 0.0.2 '.version = $v' "$orig/.claude-plugin/plugin.json" >"$cache/0.0.2/.claude-plugin/plugin.json"
jq -n --arg p "$cache/0.0.2" '{plugins: {"senior-mode@senior-mode": [{installPath: $p}]}}' >"$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
await 300 'runs_from "$(newid 0.0.2)"' || fail "W6: serve did not follow the install path: $(cat "$work/out")"
stop
fi

[ "$failures" -eq 0 ] && echo "serve plugin: all cases pass"
exit "$failures"
