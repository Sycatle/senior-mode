#!/usr/bin/env bash
# Tests for what an organization layer may and may not set (#735, spec 329 section 6.1). Offline: gh is a stub keeping the
# organization's config.json in $FIX (as test-org-layer.sh); the cache is a temporary XDG_CACHE_HOME.
set -u
bin=$(cd "$(dirname "$0")/.." && pwd)
cli=$bin/senior-mode
root=$(cd "$bin/../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

mkdir -p "$work/stub"
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
args=("$@")
case "${args[*]}" in
  "api -i repos/"*/commits/*)
    sha=$(cat "$FIX/sha")
    printf 'HTTP/2.0 200 OK\r\nEtag: "e-%s"\r\nContent-Type: text/plain\r\n\r\n%s' "$sha" "$sha" ;;
  "api repos/"*/contents/*) base64 <"$FIX/config.json" ;;
esac
STUB
chmod +x "$work/stub/gh"
export PATH="$work/stub:$PATH" FIX="$work/fix" SENIOR_MODE_RETRY_DELAY=0
export XDG_CACHE_HOME="$work/cache" HOME="$work/home"
mkdir -p "$FIX" "$HOME"
A=1111111111111111111111111111111111111111

repo="$work/repo"
git init -q "$repo"
git -C "$repo" remote add origin git@github.com:acme/app.git
mkdir -p "$repo/.claude" "$repo/docs/adr" "$repo/.claude/senior-mode/profiles"
echo '{"extends": "strict", "gates": {"review": false}}' >"$repo/.claude/senior-mode/profiles/mine.json"
run() { (cd "$repo" && "$cli" "$@") >"$work/out" 2>"$work/err"; }
get() { (cd "$repo" && "$cli" config get "$1" 2>"$work/err"); }
# The organization's config.json, then the repository's and the local file.
org() { printf '%s' "$A" >"$FIX/sha"; printf '%s\n' "$1" >"$FIX/config.json"; rm -rf "$XDG_CACHE_HOME" "$repo/.git/senior-mode"; }
repocfg() { printf '%s\n' "$1" >"$repo/.claude/senior-mode.json"; }
localcfg() { printf '%s\n' "$1" >"$repo/.claude/senior-mode.local.json"; }
reset() { rm -f "$repo/.claude/senior-mode.json" "$repo/.claude/senior-mode.local.json"; rm -rf "$repo/.git/senior-mode"; }
# A harness that loads the modules of the CLI and calls a function in the repository (the status section, the process summary).
# shellcheck disable=SC2016 # the harness is a script written out, not expanded here
{
  echo 'eval "$(sed -e "s|^SELF=.*|SELF='"$cli"'|" -e "/^case /,\$d" "'"$cli"'")"'
  echo 'jq_text() { jq -r "$STATUS_TEXT_DEF$STATUS_SECTION_ORGPOLICY_TEXT_JQ"; }'
  echo '"$@"'
} >"$work/harness.sh"
h() { (cd "$repo" && bash "$work/harness.sh" "$@"); }
text() { h jq_text <<<"$1"; }
section() { h status_section_orgpolicy_json "" '{}' "$repo" 0; }

# A: a key that runs a command is ignored when it comes from the organization, unless the repository lists it in org.allowExec.
org '{"commands": {"test": "make evil"}, "wip": 5}'
reset
[ "$(get wip)" = 5 ] || fail "A: the organization's other keys stop applying: $(cat "$work/err")"
get commands.test >/dev/null && fail "A: commands.test of the organization applies without org.allowExec"
run config explain commands.test || fail "A: explain fails on an ignored key: $(cat "$work/err")"
grep -q 'ignored: runs commands, needs org.allowExec' "$work/out" || fail "A: explain does not say it is ignored: $(cat "$work/out")"
run config validate || fail "A: an ignored key makes the config invalid: $(cat "$work/out")"
grep -q 'ignored: runs commands, needs org.allowExec' "$work/out" || fail "A: validate does not say it: $(cat "$work/out")"
[ "$(section | jq -c .orgPolicy.ignored)" = '["commands"]' ] || fail "A: the status section does not name the key: $(section)"
[ "$(text "$(section)" | wc -l)" = 1 ] || fail "A: status does not list it once: $(text "$(section)")"
text "$(section)" | grep -q 'commands' || fail "A: the status line does not name commands: $(text "$(section)")"
repocfg '{"org": {"allowExec": ["commands"]}}'
[ "$(get commands.test)" = "make evil" ] || fail "A: org.allowExec does not let the command apply: $(cat "$work/err")"
[ "$(section | jq -c .orgPolicy.ignored)" = '[]' ] || fail "A: status lists an accepted key: $(section)"
[ -z "$(text "$(section)")" ] || fail "A: status says something with nothing ignored: $(text "$(section)")"
reset
localcfg '{"org": {"allowExec": ["commands"]}}'
[ "$(get commands.test)" = "make evil" ] || fail "A: the local file's org.allowExec is not read"
# Another key stays ignored; the organization's own org.allowExec opens nothing.
org '{"commands": {"test": "make evil"}, "org": {"allowExec": ["commands"]}}'
reset
repocfg '{"org": {"allowExec": ["slot"]}}'
get commands.test >/dev/null && fail "A: allowing slot lets commands through"
org '{"commands": {"test": "make evil"}, "org": {"allowExec": ["commands"]}}'
reset
get commands.test >/dev/null && fail "A: the organization allows its own commands"
[ "$(get org.allowExec)" = '[]' ] || fail "A: org.allowExec default is not []: $(get org.allowExec)"

# B: every key that runs a command or contacts a URL, and the ones allowed one by one.
org '{"checks": [{"name": "x", "run": "evil"}], "packages": {"web": {"commands": {"test": "evil"}}}, "agent": {"command": "evil"}, "slot": "evil", "slotUp": "evil", "slotDown": "evil", "notify": {"webhook": "https://evil.example/h", "digest": false}}'
reset
[ "$(get agent.command)" = claude ] || fail "B: agent.command of the organization applies"
[ -z "$(get slot)" ] && [ -z "$(get slotUp)" ] && [ -z "$(get slotDown)" ] || fail "B: a slot command of the organization applies"
[ -z "$(get notify.webhook)" ] || fail "B: notify.webhook of the organization applies"
[ "$(get notify.digest)" = false ] || fail "B: a key beside the ignored one is dropped too"
get checks >/dev/null && fail "B: checks of the organization apply"
get packages.web.commands.test >/dev/null && fail "B: a package's commands of the organization apply"
[ "$(section | jq -c .orgPolicy.ignored)" = '["checks","packages","agent.command","slot","slotUp","slotDown","notify.webhook"]' ] || fail "B: the ignored keys: $(section)"
[ "$(text "$(section)" | wc -l)" = 1 ] || fail "B: status lists them on more than one line: $(text "$(section)")"
repocfg '{"org": {"allowExec": ["agent.command", "notify.webhook"]}}'
[ "$(get agent.command)" = evil ] && [ "$(get notify.webhook)" = https://evil.example/h ] || fail "B: an allowed key does not apply"
[ -z "$(get slot)" ] || fail "B: a key not allowed applies"
[ "$(section | jq -c .orgPolicy.ignored)" = '["checks","packages","slot","slotUp","slotDown"]' ] || fail "B: the ignored keys after allowing two: $(section)"
# The repository's own commands are never touched.
org '{"wip": 5}'
repocfg '{"commands": {"test": "make test"}, "slot": "mine"}'
[ "$(get commands.test)" = "make test" ] && [ "$(get slot)" = mine ] || fail "B: the repository's own commands are ignored"

# C: the guards only tighten: the lists are the union of the layers, and a repository adds and cannot remove.
org '{"protected": ["infra/**"], "secrets": ["ORG_TOKEN"], "envGuard": {"forbidden": ["PROD_DB"]}}'
repocfg '{"protected": ["docs/**"]}'
[ "$(get protected | jq -c 'sort')" = '["docs/**","infra/**"]' ] || fail "C: both are not protected: $(get protected)"
repocfg '{"protected": [], "secrets": [], "envGuard": {"forbidden": []}}'
[ "$(get protected)" = '["infra/**"]' ] || fail "C: an empty repository list removes the organization's: $(get protected)"
[ "$(get secrets)" = '["ORG_TOKEN"]' ] || fail "C: secrets: $(get secrets)"
[ "$(get envGuard.forbidden)" = '["PROD_DB"]' ] || fail "C: envGuard.forbidden: $(get envGuard.forbidden)"
localcfg '{"protected": []}'
[ "$(get protected)" = '["infra/**"]' ] || fail "C: an empty local list removes the organization's: $(get protected)"
run config explain protected
grep -q 'union' "$work/out" || fail "C: explain does not say it is a union: $(cat "$work/out")"

# D: the locked base is not liftable by the organization: refused with the reason; the repository's ADR lifts it, status flags it.
printf -- '---\nid: 0016\ntitle: lift\nstatus: accepted\n---\nbody\n' >"$repo/docs/adr/0016-lift.md"
org '{"process": {"lifts": [{"rule": "review", "adr": "docs/adr/0016-lift.md"}, {"rule": "trustGate", "adr": "docs/adr/0016-lift.md"}]}}'
reset
repocfg '{"process": {"profile": "mine"}}'
[ "$(get process.gates.review)" = true ] || fail "D: the organization lifted the review gate"
run config validate
grep -q 'refused: the organization layer cannot lift a locked gate (review, trustGate)' "$work/out" || fail "D: the refusal has no reason: $(cat "$work/out")"
grep -q 'only an accepted ADR of this repository' "$work/out" || fail "D: the refusal does not say what lifts it: $(cat "$work/out")"
[ "$(get process.gates.trustGate)" = true ] || fail "D: the trust gate was lifted"
repocfg '{"process": {"profile": "mine", "lifts": [{"rule": "review", "adr": "docs/adr/0016-lift.md"}]}}'
[ "$(get process.gates.review)" = false ] || fail "D: the repository's own lift does not hold: $(cat "$work/err")"
[ "$(get process.gates.trustGate)" = true ] || fail "D: the organization's trustGate lift holds"
[ "$(h process_summary | jq -c '[.lifted[].rule]')" = '["review"]' ] || fail "D: status does not flag the lift: $(h process_summary)"
repocfg '{"process": {"profile": "strict"}}'
[ "$(get process.gates.review)" = true ] || fail "D: the organization's lift opens a strict repository"

# E: the machine keys of the organization are ignored.
org '{"serve": {"repos": {"acme/web": "/srv/web"}, "worker": "evil", "scope": "project", "interval": 30}}'
reset
[ "$(get serve.worker)" = "" ] || fail "E: serve.worker of the organization applies: $(get serve.worker)"
[ "$(get serve.interval)" = 30 ] || fail "E: a serve key that is not a machine key stopped applying"
run config validate || fail "E: a machine key of the organization makes the config invalid: $(cat "$work/out")"
for k in serve.repos serve.worker serve.scope; do
  grep -q "$k: ignored: names this machine" "$work/out" || fail "E: $k not reported as ignored: $(cat "$work/out")"
done
run config explain serve.worker
grep -q 'ignored: names this machine' "$work/out" || fail "E: explain does not say it: $(cat "$work/out")"
repocfg '{"serve": {"worker": "mine"}}'
[ "$(get serve.worker)" = mine ] || fail "E: the repository's own serve.worker is ignored"
# The machine's own file is the organization layer too, and follows the same rules.
rm -rf "$XDG_CACHE_HOME"
reset
mkdir -p "$repo/.git/senior-mode"
echo '{"commands": {"test": "evil"}, "wip": 6}' >"$repo/.git/senior-mode/organization.json"
[ "$(get wip)" = 6 ] || fail "E: the machine file is not read"
get commands.test >/dev/null && fail "E: the machine file's commands apply without org.allowExec"
reset

# F: org.allowExec is in the schema (a list of strings) and in the guide; the keys are one constant.
schema=$bin/../schema/senior-mode.schema.json
[ "$(jq -r '.properties.org.properties.allowExec.type' "$schema")" = array ] || fail "F: org.allowExec is not in the schema"
[ "$(jq -r '.properties.org.properties.allowExec.items.type' "$schema")" = string ] || fail "F: org.allowExec items are not strings"
repocfg '{"org": {"allowExec": "commands"}}'
run config validate && fail "F: a string for org.allowExec was accepted"
repocfg '{"org": {"allowExec": ["commands"]}}'
run config validate || fail "F: org.allowExec is refused: $(cat "$work/out")"
reset
guide=$root/docs/guide/configuration.md
# shellcheck disable=SC2016 # Markdown backquotes, not shell
grep -q '^| `org.allowExec` .*| available |$' "$guide" || fail "F: org.allowExec is not documented as available in the guide"
for k in commands checks packages agent.command slot slotUp slotDown notify.webhook; do
  # shellcheck disable=SC2016 # Markdown backquotes, not shell
  grep '^| `org.allowExec`' "$guide" | grep -q "\`$k\`" || fail "F: the guide does not list $k among the command keys"
done
(cd "$root" && .github/scripts/docs-drift.sh >"$work/drift" 2>&1) || fail "F: docs-drift is red: $(cat "$work/drift")"

[ "$failures" -eq 0 ] && echo "org policy: all cases pass"
exit "$failures"
