#!/usr/bin/env bash
# Tests for serve's config reload (lib/serve-config.sh, #681): the step serve_step_05_config_reload and the status section
# serveconfig. Offline: a repository whose main branch carries .claude/senior-mode.json, the step called as serve_loop calls it.
# shellcheck disable=SC1090,SC2034 # the modules are sourced by name, and the variables are read by the step, as serve_loop's locals
set -u
here=$(cd "$(dirname "$0")" && pwd)
LIB=$here/../lib
SELF=$here/../senior-mode
work=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

set -e
for m in common config models roles org workflow state guard serve serve-launch serve-hold serve-config; do . "$LIB/$m.sh"; done
set +e
# shellcheck disable=SC1091
. "$LIB/status.d/serveconfig.sh"

# The alerts serve sends (notify, #444): one line per call, "<event> <reason>".
notify() { printf '%s %s\n' "$1" "$3" >>"$work/alerts"; }
RUN_SLUG=acme/app
project_post_update() { :; }
repo=$work/repo
mkdir -p "$repo/.claude"
cd "$repo" || exit 1
export HOME=$work SENIOR_MODE_CONFIG_SOURCE=base
git init -q -b main . && git config user.email t@t && git config user.name t
setcfg() { printf '%s\n' "$1" >.claude/senior-mode.json && git add -A && git commit -qm "$2"; }
setcfg '{"autonomy": {"parallel": 4, "maxConsecutiveFailures": 3}, "serve": {"interval": 60}}' base
common=$(git rev-parse --path-format=absolute --git-common-dir)
SERVE_DIR=$common/senior-mode/serve
mkdir -p "$SERVE_DIR"

# What serve_loop holds, as the step sees it.
SERVE_TERM=false
RUN_MAXFAIL=3 SERVE_PARALLEL=4 SERVE_PER_HOUR=24 interval=60 RUN_FAILS=0 SERVE_HELD="" RUN_ESCALATE=true RUN_MERGE=true RUN_GLOBS='[]'
running=()

# The first turn only records what serve runs with, and says nothing.
out=$(serve_step_05_config_reload 2>&1)
[ -z "$out" ] || fail "first turn: said $out"
serve_step_05_config_reload >/dev/null 2>&1 # the first turn must run in this shell: the trap and the table live here
[ "$(jq -r '.["autonomy.parallel"]' "$SERVE_DIR/config.running")" = 4 ] || fail "first turn: config.running holds $(cat "$SERVE_DIR/config.running")"

# A merged change of maxConsecutiveFailures is in force at the next poll, and the log names the key, the old and the new value.
setcfg '{"autonomy": {"parallel": 4, "maxConsecutiveFailures": 5}, "serve": {"interval": 60}}' failures
serve_step_05_config_reload >"$work/out" 2>&1
[ "$RUN_MAXFAIL" = 5 ] || fail "reload: RUN_MAXFAIL is $RUN_MAXFAIL"
grep -qx 'serve: config reloaded: autonomy.maxConsecutiveFailures 3 -> 5' "$work/out" || fail "reload: log is $(cat "$work/out")"
[ "$(wc -l <"$work/out")" -eq 1 ] || fail "reload: more than the one key logged: $(cat "$work/out")"
serve_step_05_config_reload >"$work/out" 2>&1
[ ! -s "$work/out" ] || fail "no change: said $(cat "$work/out")"

# parallel 4 -> 2 with 3 sessions running: they are left alone, and nothing starts until fewer than 2 run.
running=(11 12 13)
setcfg '{"autonomy": {"parallel": 2, "maxConsecutiveFailures": 5}, "serve": {"interval": 60}}' parallel
serve_step_05_config_reload >"$work/out" 2>&1
[ "$SERVE_PARALLEL" = 2 ] || fail "parallel: SERVE_PARALLEL is $SERVE_PARALLEL"
[ "${#running[@]}" -eq 3 ] || fail "parallel: the running sessions changed"
serve_can_launch 2>/dev/null && fail "parallel: a session may start with 3 running of 2"
running=(11 12)
serve_can_launch 2>/dev/null && fail "parallel: a session may start with 2 running of 2"
# A key that applies at the next sleep: the interval.
setcfg '{"autonomy": {"parallel": 2, "maxConsecutiveFailures": 5}, "serve": {"interval": 30}}' interval
serve_step_05_config_reload >"$work/out" 2>&1
[ "$interval" = 30 ] || fail "interval: $interval"

# SIGHUP ends the sleep at once, and the reload says why.
SECONDS=0
sleep 30 &
sleeper=$!
(sleep 1; kill -HUP $$) &
wait "$sleeper"
kill "$sleeper" 2>/dev/null
[ "$SECONDS" -lt 10 ] || fail "SIGHUP: the sleep went on for $SECONDS s"
[ "$SERVE_HUP" = true ] || fail "SIGHUP: not noted"
setcfg '{"autonomy": {"parallel": 2, "maxConsecutiveFailures": 6}, "serve": {"interval": 30}}' hup
serve_step_05_config_reload >"$work/out" 2>&1
grep -qx 'serve: config reloaded (SIGHUP): autonomy.maxConsecutiveFailures 5 -> 6' "$work/out" || fail "SIGHUP: log is $(cat "$work/out")"
[ "$SERVE_HUP" = false ] || fail "SIGHUP: still noted after the reload"

# status: the running settings against the default branch's. Nothing differs, then a merged change not yet read.
bash -c 'exec -a senior-mode-serve-stub sleep 60' &
printf '%s\n' "$!" >"$SERVE_DIR/serve.pid"
sleep 0.2
res=$(status_section_serveconfig_json)
[ "$(jq -c .serveConfig <<<"$res")" = '{"differs":false,"keys":[],"invalid":false,"lastValid":null}' ] || fail "status: differs with nothing changed: $res"
setcfg '{"autonomy": {"parallel": 3, "maxConsecutiveFailures": 6}, "serve": {"interval": 20}}' later
res=$(status_section_serveconfig_json)
[ "$(jq -c .serveConfig <<<"$res")" = '{"differs":true,"keys":["autonomy.parallel","serve.interval"],"invalid":false,"lastValid":null}' ] || fail "status: $res"

[ ! -e "$work/alerts" ] || fail "valid config: an alert was sent: $(cat "$work/alerts")"
snap=$common/senior-mode/config.valid.json
[ "$(jq -r .commit "$snap")" = "$(git rev-parse HEAD)" ] || fail "valid: the snapshot is not of the base commit: $(cat "$snap")"
res=$(status_section_serveconfig_json 2>/dev/null)
jq -r "$STATUS_SECTION_SERVECONFIG_TEXT_JQ" <<<"$res" | grep -q '^config:' && fail "status: a config line on a valid config: $res"

# #444, an invalid config merged into the base: the settings stand, nothing is said as reloaded, one alert names the key and
# the error however many polls follow, the snapshot keeps the commit of the last valid config, and status says so.
valid=$(git rev-parse HEAD)
setcfg '{"autonomy": {"parallel": "many"}}' invalid
for _ in 1 2 3; do
  serve_step_05_config_reload >"$work/out" 2>&1 || fail "invalid: the step failed"
done
grep -q 'config reloaded' "$work/out" && fail "invalid: reloaded: $(cat "$work/out")"
[ "$SERVE_PARALLEL" = 2 ] && [ "$RUN_MAXFAIL" = 6 ] || fail "invalid: the settings moved: $SERVE_PARALLEL $RUN_MAXFAIL"
[ "$(wc -l <"$work/alerts")" -eq 1 ] || fail "invalid: not exactly one alert after 3 polls: $(cat "$work/alerts")"
grep -q '^config .*autonomy.parallel' "$work/alerts" || fail "invalid: the alert does not name the key: $(cat "$work/alerts")"
grep -q '^config .*autonomy.parallel.*\(integer\|type\|number\|many\)' "$work/alerts" || fail "invalid: the alert does not name the error: $(cat "$work/alerts")"
[ "$(jq -r .commit "$snap")" = "$valid" ] || fail "invalid: the snapshot moved from $valid: $(cat "$snap")"
[ "$(jq -r .config.autonomy.parallel "$snap")" = 3 ] || fail "invalid: the snapshot is not the last valid config: $(cat "$snap")"
res=$(status_section_serveconfig_json 2>/dev/null)
[ "$(jq -c .serveConfig.differs <<<"$res")" = false ] || fail "status: differs on an invalid config: $res"
[ "$(jq -r "$STATUS_SECTION_SERVECONFIG_TEXT_JQ" <<<"$res")" = "config: last valid ${valid:0:7}" ] || fail "status: the line is $(jq -r "$STATUS_SECTION_SERVECONFIG_TEXT_JQ" <<<"$res")"

# The fix merged: the next poll uses the new config and sends one `recovered` alert, once.
setcfg '{"autonomy": {"parallel": 5, "maxConsecutiveFailures": 6}, "serve": {"interval": 20}}' fixed
for _ in 1 2; do
  serve_step_05_config_reload >"$work/out" 2>&1
done
[ "$SERVE_PARALLEL" = 5 ] || fail "fixed: the new config is not in use: $SERVE_PARALLEL"
[ "$(grep -c '^recovered ' "$work/alerts")" -eq 1 ] && [ "$(wc -l <"$work/alerts")" -eq 2 ] || fail "fixed: not exactly one recovered alert: $(cat "$work/alerts")"
[ "$(jq -r .commit "$snap")" = "$(git rev-parse HEAD)" ] || fail "fixed: the snapshot is not the new commit: $(cat "$snap")"
res=$(status_section_serveconfig_json 2>/dev/null)
[ "$(jq -c '[.serveConfig.invalid, .serveConfig.lastValid]' <<<"$res")" = '[false,null]' ] || fail "fixed: status still says invalid: $res"

# Invalid again with an empty serve dir (no snapshot, no alert state): serve runs on the plugin defaults, says so once, never exits.
: >"$work/alerts"
rm -f "$snap" "$common"/senior-mode/config.cache.json "$common"/senior-mode/config.invalid "$SERVE_DIR/config.alerted"
setcfg '{"autonomy": {"parallel": "many"}, "serve": {"interval": 7}}' invalid-again
for _ in 1 2 3; do
  (serve_step_05_config_reload) >"$work/out" 2>&1 || fail "no snapshot: the step failed ($?)"
done
[ "$(wc -l <"$work/alerts")" -eq 1 ] || fail "no snapshot: not exactly one alert: $(cat "$work/alerts")"
grep -q '^config .*autonomy.parallel' "$work/alerts" || fail "no snapshot: the alert does not name the key: $(cat "$work/alerts")"
[ "$(config_get autonomy.parallel)" = 3 ] && [ "$(config_get serve.interval)" = 60 ] || fail "no snapshot: not the plugin defaults: $(config_get autonomy.parallel) $(config_get serve.interval)"
grep -c 'plugin defaults' "$work/out" | grep -qx 0 || fail "no snapshot: said again after the first poll: $(cat "$work/out")"
rm -f "$common"/senior-mode/config.cache.json "$common"/senior-mode/config.invalid
config_effective 2>&1 >/dev/null | grep -q 'plugin defaults' || fail "no snapshot: the log does not say it runs on the defaults"
res=$(status_section_serveconfig_json 2>/dev/null)
[ "$(jq -r "$STATUS_SECTION_SERVECONFIG_TEXT_JQ" <<<"$res")" = "config: invalid, running on the plugin defaults" ] || fail "no snapshot: status says $(jq -r "$STATUS_SECTION_SERVECONFIG_TEXT_JQ" <<<"$res")"

# #444, the plugin defaults never drop the repository's guards. A config that parses but is invalid, with no snapshot: the effective
# config is the defaults plus the guard lists of every layer that parses (repository and local), an entry that is not a string
# dropped on its own, never the whole list.
nosnap() { rm -f "$snap" "$common"/senior-mode/config.cache.json "$common"/senior-mode/config.invalid "$common"/senior-mode/config.unusable "$SERVE_DIR/config.alerted" "$SERVE_DIR/held"; : >"$work/alerts"; }
nosnap
setcfg '{"autonomy": {"parallel": "many"}, "protected": ["auth/**", 3, null, ["x"], ""], "secrets": ["*.pem", {"a": 1}], "envGuard": {"forbidden": ["AWS_*", 5]}}' guards
printf '{"protected": ["local/**"]}\n' >"$repo/.claude/senior-mode.local.json"
serve_step_05_config_reload >"$work/out" 2>&1
[ "$(config_get autonomy.parallel)" = 3 ] || fail "guards: not the plugin defaults: $(config_get autonomy.parallel)"
[ "$(config_get protected)" = '["auth/**","local/**"]' ] || fail "guards: protected is $(config_get protected)"
[ "$(protected_match "$(config_get protected)" <<<"auth/session.ts")" = auth/session.ts ] || fail "guards: the glob of the repository is not enforced by the check of the zones"
[ "$(config_get secrets)" = '["*.pem"]' ] || fail "guards: secrets is $(config_get secrets)"
[ "$(config_get envGuard.forbidden)" = '["AWS_*"]' ] || fail "guards: envGuard.forbidden is $(config_get envGuard.forbidden)"
[ "$(config_get process.profile)" = strict ] || fail "guards: the process is not strict: $(config_get process.profile)"
config_unusable >/dev/null && fail "guards: a config that parses is unusable"
[ ! -s "$SERVE_DIR/held" ] || fail "guards: serve holds on a config that parses: $(cat "$SERVE_DIR/held")"

# A layer that is not JSON, with no snapshot: the guards are unknown. serve holds with cause config (one alert, said once, the
# daemon stays up), whatever the step does again; the hold is lifted once the config parses.
nosnap
printf '{ not json\n' >.claude/senior-mode.json && git add .claude/senior-mode.json && git commit -qm "garbage"
serve_step_05_config_reload >"$work/out" 2>&1 || fail "unparseable: the step failed"
[ "$(serve_held cause)" = config ] || fail "unparseable: no config hold: $(cat "$SERVE_DIR/held" 2>&1)"
[ "$(grep -c 'holding all launches' "$work/out")" -eq 1 ] || fail "unparseable: the hold is not said once: $(cat "$work/out")"
config_unusable | grep -q 'repository layer.*not a JSON object' || fail "unparseable: no reason: $(config_unusable)"
for _ in 1 2; do serve_step_05_config_reload >"$work/out" 2>&1; done
grep -q 'holding all launches' "$work/out" && fail "unparseable: the hold is said again: $(cat "$work/out")"
[ "$(grep -c '^config ' "$work/alerts")" -eq 1 ] && [ "$(wc -l <"$work/alerts")" -eq 1 ] || fail "unparseable: not exactly one alert: $(cat "$work/alerts")"
[ "$(config_get protected)" = '["local/**"]' ] || fail "unparseable: the guards of the layers that parse are lost: $(config_get protected)"
serve_probe config >/dev/null && fail "unparseable: the probe of the hold is green"
res=$(status_section_serveconfig_json 2>/dev/null)
[ "$(jq -r "$STATUS_SECTION_SERVECONFIG_TEXT_JQ" <<<"$res")" = "config: invalid, running on the plugin defaults" ] || fail "unparseable: status says $(jq -r "$STATUS_SECTION_SERVECONFIG_TEXT_JQ" <<<"$res")"
setcfg '{"autonomy": {"parallel": "many"}, "protected": ["auth/**"]}' parses-again
serve_step_05_config_reload >"$work/out" 2>&1
[ ! -s "$SERVE_DIR/held" ] || fail "unparseable: the hold stands once the config parses: $(cat "$SERVE_DIR/held")"
setcfg '{"autonomy": {"parallel": 5}}' valid-again
serve_step_05_config_reload >"$work/out" 2>&1
[ "$(grep -c '^recovered ' "$work/alerts")" -eq 1 ] || fail "unparseable: not one recovered alert: $(cat "$work/alerts")"
rm -f "$repo/.claude/senior-mode.local.json"

[ "$failures" -eq 0 ] && echo "ok: serve config" || exit 1
