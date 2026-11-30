#!/usr/bin/env bash
# Tests for `senior-mode config validate` and the schema of .claude/senior-mode.json (#317). Offline.
set -u
bin=$(cd "$(dirname "$0")/.." && pwd)
cli=$bin/senior-mode
schema=$bin/../schema/senior-mode.schema.json
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

repo="$work/repo"
git init -q -b main "$repo"
mkdir -p "$repo/.claude"
config() { printf '%s\n' "$1" >"$repo/.claude/senior-mode.json"; }
run() { (cd "$repo" && "$cli" "$@") >"$work/out" 2>"$work/err"; }

# The schema is JSON, and every key of the plugin's defaults is in it.
jq empty "$schema" || fail "the schema is not valid JSON"
defaults=$(bash -c '. "$1"; printf "%s" "$DEFAULTS"' _ "$bin/lib/common.sh")
missing=$(jq -nr --argjson d "$defaults" --slurpfile s "$schema" '
  [$d | paths(scalars or type == "array") | select(map(type) | index("number") | not) | map(tostring)] as $leaves
  | $leaves[] | . as $p
  | select(reduce $p[] as $k ($s[0]; if .properties[$k] then .properties[$k] else {} end) == {})
  | join(".")')
[ -z "$missing" ] || fail "defaults keys missing from the schema: $missing"

# A valid configuration is silent and passes; the own file of this repository too.
# shellcheck disable=SC2016
config '{"$schema":"x","language":"fr","preset":"node","checks":[{"name":"lint","run":"true"}],"autonomy":{"maxTickets":5,"merge":true,"sessionTimeout":90,"schedule":"02:30","ticketsPerHour":6,"userSettings":false},"ci":{"mode":"actions"},"protected":["a/**"],"project":{"owner":"a","number":3,"id":"P","fields":{"Status":{"id":"F","options":{"Ready":"O"}},"Paths":{"id":"T"},"Iteration":{"id":"I","iteration":true},"Start":{"id":"S","date":true}}}}'
run config validate || fail "a valid config is refused: $(cat "$work/out")"
[ ! -s "$work/out" ] || fail "a valid config prints something: $(cat "$work/out")"
(cd "$bin/../../.." && "$cli" config validate) >"$work/out" 2>&1 || fail "the config of this repository is invalid: $(cat "$work/out")"

# An unknown key names the closest known one, at any depth.
config '{"autonomy":{"maxTicket":5},"langauge":"fr","wipp":2,"completely":1}'
run config validate && fail "unknown keys pass"
grep -q '^error: autonomy.maxTicket: unknown key, did you mean maxTickets$' "$work/out" || fail "nested typo: $(cat "$work/out")"
grep -q '^error: langauge: unknown key, did you mean language$' "$work/out" || fail "top-level typo: $(cat "$work/out")"
grep -q '^error: wipp: unknown key, did you mean wip$' "$work/out" || fail "short typo: $(cat "$work/out")"
grep -q '^error: completely: unknown key$' "$work/out" || fail "a key with no near match gets a guess: $(cat "$work/out")"

# A value out of its domain says what was expected.
config '{"ci":{"mode":"remote"},"autonomy":{"sessionTimeout":0,"maxTickets":"3","schedule":"2am","merge":"yes"},"wip":1.5,"language":"de","protected":"a/**","checks":[{"name":"x","runs":"y"}],"notify":{"webhook":"ftp://x"}}'
run config validate && fail "out-of-domain values pass"
grep -q '^error: ci.mode: "remote" is not one of "local", "actions", "existing"$' "$work/out" || fail "enum: $(cat "$work/out")"
grep -q '^error: autonomy.sessionTimeout: 0 is below the minimum 1$' "$work/out" || fail "minimum: $(cat "$work/out")"
grep -q '^error: autonomy.maxTickets: expected integer, got string ("3")$' "$work/out" || fail "type: $(cat "$work/out")"
grep -q '^error: autonomy.schedule: "2am" does not match' "$work/out" || fail "pattern: $(cat "$work/out")"
grep -q '^error: autonomy.merge: expected boolean, got string' "$work/out" || fail "boolean: $(cat "$work/out")"
grep -q '^error: wip: expected integer, got number (1.5)$' "$work/out" || fail "integer: $(cat "$work/out")"
grep -q '^error: language: "de" is not one of "en", "fr"$' "$work/out" || fail "language: $(cat "$work/out")"
grep -q '^error: protected: expected array, got string' "$work/out" || fail "array: $(cat "$work/out")"
grep -q '^error: checks\[0\].runs: unknown key, did you mean run$' "$work/out" || fail "item key: $(cat "$work/out")"
grep -q '^error: notify.webhook: "ftp://x" does not match' "$work/out" || fail "webhook: $(cat "$work/out")"
config '{"ci":{"mode":"actoins"}}'
run config validate && fail "a misspelt enum value passes"
grep -q 'did you mean "actions"' "$work/out" || fail "closest enum value missing: $(cat "$work/out")"

# A deprecated value is a warning: it passes and is shown.
config '{"preset":"typescript"}'
run config validate || fail "a deprecated value fails: $(cat "$work/out")"
grep -q '^warning: preset: "typescript" is deprecated, use "node"$' "$work/out" || fail "deprecated value: $(cat "$work/out")"

# A deprecated key, from a schema that marks one.
cat >"$work/old.schema.json" <<'EOF'
{"type":"object","additionalProperties":false,"properties":{
  "old":{"type":"string","deprecated":true,"x-replacedBy":"new"},"new":{"type":"string"}}}
EOF
echo '{"old":"a","new":"b"}' >"$work/old.json"
out=$(bash -c '. "$1"; SELF=$2; config_findings "$3" "$4"' _ "$bin/lib/config.sh" "$cli" "$work/old.json" "$work/old.schema.json")
[ "$(jq -r '"\(.level) \(.path) \(.message)"' <<<"$out")" = "warning old deprecated, use new" ] || fail "deprecated key: $out"

# --json carries the same findings.
config '{"wipp":2,"preset":"typescript"}'
run config validate --json && fail "--json hides the failure"
jq -e '.valid == false and (.findings | length == 2) and (.findings | any(.level == "error" and .path == "wipp"))' "$work/out" >/dev/null ||
  fail "--json: $(cat "$work/out")"
config '{"wip":2}'
run config validate --json || fail "--json fails on a valid config"
jq -e '.valid == true and .findings == []' "$work/out" >/dev/null || fail "--json valid: $(cat "$work/out")"
run config validate --bogus && fail "an unknown option is accepted"

# check runs it: an unknown key fails the config step, a deprecated value is shown under its ok.
config '{"checks":[{"name":"t","run":"true"}],"autonomy":{"maxTicket":5}}'
run check && fail "check passes with an unknown key"
grep -q '^FAIL  config' "$work/out" || fail "check does not report the config step: $(cat "$work/out")"
grep -q 'autonomy.maxTicket: unknown key, did you mean maxTickets' "$work/out" || fail "check lacks the closest key: $(cat "$work/out")"
config '{"checks":[{"name":"t","run":"true"}],"preset":"typescript"}'
run check || fail "check fails on a deprecated value: $(cat "$work/out")"
grep -q '^ok    config' "$work/out" || fail "config step not ok: $(cat "$work/out")"
grep -q 'warning: preset: "typescript" is deprecated' "$work/out" || fail "warning not shown under ok: $(cat "$work/out")"

# setup repo writes $schema, pointing at the file that ships with the plugin; the config it writes validates.
fresh="$work/fresh"
git init -q -b main "$fresh"
mkdir -p "$fresh/.claude"
echo '{"language":"en"}' >"$fresh/.claude/senior-mode.json"
(cd "$fresh" && "$cli" setup repo --command test=true >/dev/null 2>&1) || fail "setup repo failed"
url=$(jq -r '."$schema"' "$fresh/.claude/senior-mode.json")
case $url in
  *"/plugins/senior-mode/schema/senior-mode.schema.json") ;;
  *) fail "setup repo wrote \$schema '$url'" ;;
esac
[ "$(jq -r '.["$id"]' "$schema")" = "$url" ] || fail "\$schema is not the \$id of the shipped schema"
(cd "$fresh" && "$cli" config validate) >"$work/out" 2>&1 || fail "the config written by setup is invalid: $(cat "$work/out")"
(cd "$fresh" && "$cli" setup repo >/dev/null 2>&1)
[ "$(jq '[paths | select(.[0] == "$schema")] | length' "$fresh/.claude/senior-mode.json")" -eq 1 ] || fail "\$schema written twice"

# setup repo records minVersion, the plugin version that writes the file (#666): raised, never lowered.
installed=$(jq -r .version "$bin/../.claude-plugin/plugin.json")
[ "$(jq -r '.minVersion // empty' "$fresh/.claude/senior-mode.json")" = "$installed" ] || fail "setup repo did not record minVersion $installed: $(jq -c .minVersion "$fresh/.claude/senior-mode.json")"
jq '.minVersion = "0.0.1"' "$fresh/.claude/senior-mode.json" >"$work/mv.json" && cp "$work/mv.json" "$fresh/.claude/senior-mode.json"
(cd "$fresh" && "$cli" setup repo >/dev/null 2>&1)
[ "$(jq -r .minVersion "$fresh/.claude/senior-mode.json")" = "$installed" ] || fail "setup repo did not raise an older minVersion"
jq '.minVersion = "99.0.0"' "$fresh/.claude/senior-mode.json" >"$work/mv.json" && cp "$work/mv.json" "$fresh/.claude/senior-mode.json"
(cd "$fresh" && "$cli" setup repo >/dev/null 2>&1)
[ "$(jq -r .minVersion "$fresh/.claude/senior-mode.json")" = "99.0.0" ] || fail "setup repo lowered a newer minVersion"

# A config that records a newer minVersion is one version mismatch, not one error per key it does not know (#606).
installed=$(jq -r .version "$bin/../.claude-plugin/plugin.json")
config '{"minVersion":"99.0.0","lsp":true,"autonomyy":1,"project":{"protection":"local"},"language":"xx"}'
run config validate && fail "a newer config passes"
[ "$(wc -l <"$work/out")" -eq 1 ] || fail "a newer config gives more than one finding: $(cat "$work/out")"
grep -q "^error: minVersion: this config needs senior-mode >= 99.0.0, installed $installed: update the plugin (claude plugin update senior-mode@senior-mode)\$" "$work/out" || fail "version mismatch not said: $(cat "$work/out")"
run config validate --json
[ "$(jq -r '.findings | length' "$work/out")" -eq 1 ] || fail "--json: more than one finding: $(cat "$work/out")"
config "{\"minVersion\":\"$installed\"}"
run config validate || fail "a minVersion that is installed is refused: $(cat "$work/out")"
config "{\"minVersion\":\"$installed\",\"nobodyknowsthis\":1}"
run config validate && fail "an unknown key passes with a satisfied minVersion"
grep -q '^error: nobodyknowsthis: unknown key$' "$work/out" || fail "the unknown key message changed: $(cat "$work/out")"
config '{"minVersion":"latest"}'
run config validate && fail "a minVersion that is not a version passes"

# Event hooks (#746, spec 330 §3.1 and §2.3): the key is in the schema and the defaults, a valid set passes and what the
# schema cannot say fails naming the hook.
mkdir -p "$repo/.claude/senior-mode/hooks" "$work/outside"
printf '#!/bin/sh\n' >"$repo/.claude/senior-mode/hooks/slack.sh"
printf '#!/bin/sh\n' >"$work/outside/evil.sh"
ln -s "$work/outside/evil.sh" "$repo/.claude/senior-mode/hooks/evil.sh"
ln -s "$work/outside" "$repo/.claude/senior-mode/hooks/dir"
hooks() { config "{\"hooks\": $1}"; }
H_SLACK='{"name":"slack","event":["needs-human","release.published"],"run":".claude/senior-mode/hooks/slack.sh"}'
hooks "{\"timeout\":30,\"maxConcurrent\":4,\"maxAge\":3600,\"env\":[\"SLACK_WEBHOOK_URL\"],\"enable\":[\"slack\"],\"on\":[$H_SLACK,
  {\"name\":\"freeze\",\"event\":\"pr.merging\",\"run\":\".claude/senior-mode/hooks/freeze.sh\",\"block\":true,\"timeout\":10,\"onError\":\"ignore\"},
  {\"name\":\"audit\",\"event\":\"pr.merged\",\"url\":\"https://hooks.example.com/sm\",\"secretEnv\":\"AUDIT_SECRET\",\"version\":1,\"when\":{\"sizes\":[\"M\",\"L\"],\"labels\":[\"ui\"]}},
  {\"name\":\"local\",\"event\":\"daemon.alert\",\"url\":\"http://localhost:8080/sm\"}]}"
run config validate || fail "valid hooks are refused: $(cat "$work/out")"
[ ! -s "$work/out" ] || fail "valid hooks print something: $(cat "$work/out")"
config '{}'
run config validate || fail "no hooks key: validate fails: $(cat "$work/out")"
[ "$(jq -c '.hooks | keys' <<<"$defaults")" = '["enable","env","maxAge","maxConcurrent","on","timeout"]' ] || fail "DEFAULTS hooks: $(jq -c .hooks <<<"$defaults")"

# A misspelt key of a hook names the closest one, with its place in the list.
hooks '{"on":[{"name":"slack","evnet":"needs-human","run":".claude/senior-mode/hooks/slack.sh"}]}'
run config validate && fail "a misspelt hook key passes"
grep -q '^error: hooks.on\[0\].evnet: unknown key, did you mean event$' "$work/out" || fail "hook key typo: $(cat "$work/out")"
hooks '{"timoeut":3,"on":[]}'
run config validate && fail "a misspelt hooks key passes"
grep -q '^error: hooks.timoeut: unknown key, did you mean timeout$' "$work/out" || fail "hooks key typo: $(cat "$work/out")"

# Two hooks with one name.
hooks "{\"on\":[$H_SLACK,{\"name\":\"slack\",\"event\":\"pr.merged\",\"url\":\"https://example.com/x\"}]}"
run config validate && fail "two hooks with one name pass"
grep -q '^error: hooks.on\[1\]: hook slack: the name is already used by hooks.on\[0\]$' "$work/out" || fail "duplicate name: $(cat "$work/out")"
hooks '{"on":[{"name":"Slack Out","event":"pr.merged","url":"https://example.com/x"}]}'
run config validate && fail "a name outside [a-z0-9-]+ passes"
grep -q '^error: hooks.on\[0\].name: "Slack Out" does not match' "$work/out" || fail "name pattern: $(cat "$work/out")"

# block: only on a blocking event, and only with run.
hooks '{"on":[{"name":"late","event":"pr.merged","run":".claude/senior-mode/hooks/slack.sh","block":true}]}'
run config validate && fail "block on pr.merged passes"
grep -q '^error: hooks.on\[0\]: hook late: block is only for ticket.starting and pr.merging, not pr.merged$' "$work/out" || fail "block on a non-blocking event: $(cat "$work/out")"
hooks '{"on":[{"name":"mixed","event":["pr.merging","pr.merged"],"run":".claude/senior-mode/hooks/slack.sh","block":true}]}'
run config validate && fail "block on a list with a non-blocking event passes"
grep -q 'hook mixed: block is only for ticket.starting and pr.merging, not pr.merged' "$work/out" || fail "block on a mixed list: $(cat "$work/out")"
hooks '{"on":[{"name":"gate","event":"pr.merging","url":"https://example.com/x","block":true}]}'
run config validate && fail "a blocking url hook passes"
grep -q '^error: hooks.on\[0\]: hook gate: block needs run, not url$' "$work/out" || fail "blocking url: $(cat "$work/out")"
hooks '{"on":[{"name":"ok","event":["ticket.starting","pr.merging"],"run":".claude/senior-mode/hooks/slack.sh","block":true},{"name":"off","event":"pr.merged","run":".claude/senior-mode/hooks/slack.sh","block":false}]}'
run config validate || fail "block on blocking events, block false elsewhere: $(cat "$work/out")"

# Exactly one of run and url; a known event.
hooks '{"on":[{"name":"both","event":"pr.merged","run":".claude/senior-mode/hooks/slack.sh","url":"https://example.com/x"},{"name":"none","event":"pr.merged"}]}'
run config validate && fail "run with url, or neither, passes"
grep -q 'hook both: exactly one of run and url' "$work/out" || fail "run and url: $(cat "$work/out")"
grep -q 'hook none: exactly one of run and url' "$work/out" || fail "neither run nor url: $(cat "$work/out")"
hooks '{"on":[{"name":"typo","event":"pr.merge","url":"https://example.com/x"},{"name":"wild","event":"*","url":"https://example.com/x"}]}'
run config validate && fail "an unknown event passes"
grep -q 'hook typo: unknown event "pr.merge"' "$work/out" || fail "unknown event: $(cat "$work/out")"
grep -q 'hook wild: unknown event "\*"' "$work/out" || fail "a wildcard event: $(cat "$work/out")"

# A run path stays under .claude/senior-mode/hooks/: no .., no absolute path, no symlink out.
for bad in '.claude/senior-mode/hooks/../../evil.sh' '../outside.sh' '/usr/bin/env' 'scripts/hook.sh' '.claude/senior-mode/hooks/a b.sh'; do
  hooks "{\"on\":[{\"name\":\"esc\",\"event\":\"pr.merged\",\"run\":\"$bad\"}]}"
  run config validate && fail "the run path $bad passes"
  grep -q '^error: hooks.on\[0\].run: hook esc: .* is not a path under .claude/senior-mode/hooks/' "$work/out" || fail "run path $bad: $(cat "$work/out")"
done
hooks '{"on":[{"name":"link","event":"pr.merged","run":".claude/senior-mode/hooks/evil.sh"}]}'
run config validate && fail "a run path that is a symlink passes"
grep -q '^error: hooks.on\[0\].run: hook link: .*evil.sh goes through a symlink' "$work/out" || fail "symlink: $(cat "$work/out")"
hooks '{"on":[{"name":"dirlink","event":"pr.merged","run":".claude/senior-mode/hooks/dir/evil.sh"}]}'
run config validate && fail "a run path through a symlinked directory passes"
grep -q 'hook dirlink: .*dir/evil.sh goes through a symlink' "$work/out" || fail "symlinked directory: $(cat "$work/out")"

# A url is https, or http for localhost.
hooks '{"on":[{"name":"plain","event":"pr.merged","url":"http://hooks.example.com/sm"},{"name":"ftp","event":"pr.merged","url":"ftp://x"}]}'
run config validate && fail "a plain http url passes"
grep -q '^error: hooks.on\[0\].url: "http://hooks.example.com/sm" does not match' "$work/out" || fail "plain http: $(cat "$work/out")"
grep -q '^error: hooks.on\[1\].url: "ftp://x" does not match' "$work/out" || fail "ftp: $(cat "$work/out")"

# A secret is named by variable, never written: a literal that looks like one is refused, and its value is not printed.
tok="ghp_$(printf 'a1B2%.0s' 1 2 3 4 5 6 7 8 9)"
hooks "{\"env\":[\"$tok\"],\"on\":[{\"name\":\"sec\",\"event\":\"pr.merged\",\"url\":\"https://example.com/x\",\"secretEnv\":\"$tok\"}]}"
run config validate && fail "a secret literal in secretEnv passes"
grep -q '^error: hooks.on\[0\].secretEnv: hook sec: looks like a GitHub token' "$work/out" || fail "secret literal: $(cat "$work/out")"
grep -q '^error: hooks.env\[0\]: looks like a GitHub token' "$work/out" || fail "secret literal in env: $(cat "$work/out")"
grep -q "$tok" "$work/out" "$work/err" && fail "the secret is printed"
hooks '{"on":[{"name":"cred","event":"pr.merged","url":"https://bot:hunter2x@hooks.example.com/sm"}]}'
run config validate && fail "a url with credentials passes"
grep -q '^error: hooks.on\[0\].url: hook cred: looks like a credentialed URL' "$work/out" || fail "credentialed url: $(cat "$work/out")"
grep -q 'hunter2x' "$work/out" && fail "the password of a url is printed"
hooks '{"on":[{"name":"low","event":"pr.merged","url":"https://example.com/x","secretEnv":"not a name"}]}'
run config validate && fail "secretEnv that is not a variable name passes"
grep -q '^error: hooks.on\[0\].secretEnv: hook low: must be the name of an environment variable' "$work/out" || fail "secretEnv name: $(cat "$work/out")"

[ "$failures" -eq 0 ] && echo "config validate: all cases pass"
exit "$failures"
