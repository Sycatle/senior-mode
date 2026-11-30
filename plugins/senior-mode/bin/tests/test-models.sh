#!/usr/bin/env bash
# Tests for the model routing table (#759, spec 330 §5.1, §5.2 and the static floors of §5.4): the schema of a row, the
# resolution of a role, size and type over the layers, `config explain models.<role>.<size>.<type>`, and the validation
# of ties and floors. Offline; nothing is launched.
set -u
bin=$(cd "$(dirname "$0")/.." && pwd)
cli=$bin/senior-mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

repo="$work/repo"
git init -q -b main "$repo"
mkdir -p "$repo/.claude" "$repo/.git/senior-mode"
config() { printf '%s\n' "$1" >"$repo/.claude/senior-mode.json"; }
run() { (cd "$repo" && "$cli" "$@") >"$work/out" 2>"$work/err"; }
reset_layers() { rm -rf "$repo/.git/senior-mode" "$repo/.claude/senior-mode.local.json" "$repo/.claude/senior-mode"; mkdir -p "$repo/.git/senior-mode"; }
# resolve <role> <size> <type>: the winning row, as JSON with its layer and index.
resolve() {
  (cd "$repo" && bash -c '. "$1/lib/common.sh"; . "$1/lib/config.sh"; . "$1/lib/org.sh"; . "$1/lib/models.sh"; SELF=$2; LIB=$1/lib; model_resolve "$3" "$4" "$5"' _ "$bin" "$cli" "$@") 2>"$work/rerr"
}
pick() { resolve "$@" | jq -r '[.model, .effort, .layer, (.index | tostring)] | join(" ")'; }

# The table of the spec, §5.1.
TABLE='[
  { "role": "implementer", "size": "S", "model": "sonnet", "effort": "medium" },
  { "role": "implementer", "size": ["M", "L"], "model": "sonnet", "effort": "high",
    "escalate": [{ "after": 1, "model": "opus", "effort": "high" }], "fallback": { "model": "sonnet" },
    "budget": { "sessions": 3, "cost": 8.0 } },
  { "role": "reviewer", "model": "opus", "effort": "high" },
  { "role": "*", "type": "chore", "model": "haiku", "effort": "low" },
  { "role": "implementer", "type": "chore", "provider": "local", "model": "qwen3-coder", "tier": 1, "effort": "low" }
]'

# --- No `models` key: every role, size and type resolves as ADR 0004 and 0014 give today. --------------------------
config '{}'
bad=""
for size in S M L ""; do
  for type in bug chore ""; do
    for spec in architect:opus:high reviewer:opus:high security:opus:high implementer:sonnet:medium researcher:sonnet:medium \
      test-author:sonnet:medium scout:haiku:low ops:haiku:low integrator:sonnet:medium designer:sonnet:medium; do
      IFS=: read -r role model effort <<<"$spec"
      got=$(pick "$role" "$size" "$type")
      [ "${got% *}" = "$model $effort plugin" ] || bad="$bad $role/$size/$type=$got"
    done
  done
done
[ -z "$bad" ] || fail "no models key: some routes differ from ADR 0004: $bad"
[ "$(resolve implementer M bug | jq -c '.escalate')" = '[{"after":1,"model":"opus","effort":"high"}]' ] || fail "the implementer's plugin row does not carry ADR 0014's escalation"
run config validate || fail "no models key: validate fails: $(cat "$work/out")"
[ ! -s "$work/out" ] || fail "no models key: validate prints: $(cat "$work/out")"

# --- The table of the spec: the most specific row wins. ---------------------------------------------------------
config "$(jq -nc --argjson t "$TABLE" '{models: $t}')"
run config validate || fail "the table of the spec is refused: $(cat "$work/out")"
[ "$(pick implementer M bug)" = "sonnet high repository 1" ] || fail "implementer M bug is not the second row: $(pick implementer M bug)"
[ "$(pick implementer L feature)" = "sonnet high repository 1" ] || fail "implementer L feature: $(pick implementer L feature)"
[ "$(pick implementer S chore)" = "qwen3-coder low repository 4" ] || fail "implementer S chore is not the last row: $(pick implementer S chore)"
[ "$(pick implementer S bug)" = "sonnet medium repository 0" ] || fail "implementer S bug: $(pick implementer S bug)"
[ "$(resolve implementer S chore | jq -r .provider)" = local ] || fail "the provider of the last row is lost"
# As many dimensions, not the same ones, in one layer: the later row wins (the row of the type is after the row of the role).
[ "$(pick reviewer M chore)" = "haiku low repository 3" ] || fail "reviewer chore: the later row of the layer must win: $(pick reviewer M chore)"
[ "$(pick implementer M chore)" = "qwen3-coder low repository 4" ] || fail "implementer M chore: $(pick implementer M chore)"
# A role that no row names takes the row of its type, then the plugin's.
[ "$(pick scout M chore)" = "haiku low repository 3" ] || fail "scout chore: $(pick scout M chore)"
[ "$(pick scout M bug | cut -d' ' -f1,2,3)" = "haiku low plugin" ] || fail "scout bug: $(pick scout M bug)"
[ "$(pick designer M bug | cut -d' ' -f1,2,3)" = "sonnet medium plugin" ] || fail "a custom role falls on the plugin's catch-all: $(pick designer M bug)"

# --- config explain names the winner and the shadowed rows with their layers. ------------------------------------
run config explain models.implementer.M.bug || fail "explain failed: $(cat "$work/err")"
grep -q '^models.implementer.M.bug = {' "$work/out" || fail "explain does not print the row: $(cat "$work/out")"
grep -q '^winner: repository models\[1\]' "$work/out" || fail "explain does not name the winner: $(cat "$work/out")"
[ "$(grep -c 'shadowed' "$work/out")" -ge 3 ] || fail "explain does not list the shadowed rows: $(cat "$work/out")"
grep -Eq '^  plugin models\[[0-9]+\].*"role":"implementer".*(fewer|less)' "$work/out" || fail "the plugin's implementer row is not shown shadowed: $(cat "$work/out")"
grep -Eq '^  plugin models\[[0-9]+\].*"role":"\*".*(fewer|less)' "$work/out" || fail "the plugin's catch-all is not shown shadowed: $(cat "$work/out")"
run config explain models.implementer.S.chore
grep -q '^winner: repository models\[4\]' "$work/out" || fail "explain S chore: $(cat "$work/out")"
grep -Eq '^  repository models\[3\]' "$work/out" || fail "explain S chore: the row of the type is not shadowed: $(cat "$work/out")"
run config explain models.reviewer.M && fail "an incomplete models key was explained"
run config explain models || fail "explain models failed: $(cat "$work/err")"
grep -q '^models = \[' "$work/out" || fail "explain models: $(cat "$work/out")"

# --- Layers: repository over organization over profile over plugin; local over all. --------------------------------
reset_layers
mkdir -p "$repo/.claude/senior-mode/profiles"
echo '{"extends": "fast", "config": {"models": [{"role": "implementer", "size": "M", "model": "haiku", "effort": "low"}]}}' >"$repo/.claude/senior-mode/profiles/cheap.json"
config '{"process": {"profile": "cheap"}}'
[ "$(pick implementer M bug)" = "haiku low profile 0" ] || fail "a profile row does not beat the plugin's: $(pick implementer M bug)"
echo '{"models": [{"role": "implementer", "size": "M", "model": "sonnet", "effort": "high"}]}' >"$repo/.git/senior-mode/organization.json"
[ "$(pick implementer M bug)" = "sonnet high organization 0" ] || fail "an organization row does not beat the profile's: $(pick implementer M bug)"
config '{"process": {"profile": "cheap"}, "models": [{"role": "implementer", "size": "M", "model": "opus", "effort": "high"}]}'
[ "$(pick implementer M bug)" = "opus high repository 0" ] || fail "a repository row does not beat the profile's and the organization's: $(pick implementer M bug)"
run config explain models.implementer.M.bug
grep -q '^winner: repository models\[0\]' "$work/out" || fail "explain: the repository does not win: $(cat "$work/out")"
grep -Eq '^  organization models\[0\].*lower layer' "$work/out" || fail "explain: the organization's row is not shadowed by layer: $(cat "$work/out")"
grep -Eq '^  profile models\[0\].*lower layer' "$work/out" || fail "explain: the profile's row is not shadowed by layer: $(cat "$work/out")"
# More dimensions beat a higher layer.
config '{"process": {"profile": "cheap"}, "models": [{"role": "implementer", "model": "opus", "effort": "high"}]}'
[ "$(pick implementer M bug)" = "sonnet high organization 0" ] || fail "a more specific row of a lower layer must win: $(pick implementer M bug)"
echo '{"models": [{"role": "implementer", "size": "M", "model": "sonnet", "effort": "medium"}]}' >"$repo/.claude/senior-mode.local.json"
[ "$(pick implementer M bug | cut -d' ' -f3)" = local ] || fail "the local file does not win: $(pick implementer M bug)"
reset_layers

# --- Two equal rows of one layer: a validation error that names both. ---------------------------------------------
config '{"models": [{"role": "implementer", "size": "M", "model": "sonnet"}, {"role": "implementer", "size": ["M", "L"], "model": "opus"}]}'
run config validate && fail "two equal rows of one layer pass"
grep -q '^error: .*models\[0\]' "$work/out" || fail "the tie is not named at its first row: $(cat "$work/out")"
grep -Fq 'models[1]' "$work/out" || fail "the tie does not name the second row: $(cat "$work/out")"
grep -Fq '"model":"opus"' "$work/out" || fail "the tie does not show the rows: $(cat "$work/out")"
resolve implementer M bug >/dev/null && fail "model_resolve picks between two equal rows"
grep -Fq 'models[1]' "$work/rerr" || fail "model_resolve does not name the rows of the tie: $(cat "$work/rerr")"
# Rows of the same specificity that never match the same ticket are not a tie.
config '{"models": [{"role": "implementer", "size": "S", "model": "sonnet"}, {"role": "implementer", "size": "M", "model": "haiku"}]}'
run config validate || fail "disjoint rows are refused: $(cat "$work/out")"
# The same row in two layers is not a tie: the higher layer wins.
echo '{"models": [{"role": "implementer", "size": "M", "model": "sonnet"}]}' >"$repo/.git/senior-mode/organization.json"
config '{"models": [{"role": "implementer", "size": "M", "model": "sonnet", "effort": "high"}]}'
run config validate || fail "the same row in two layers is refused: $(cat "$work/out")"
reset_layers

# --- Floors: the reviewer differs from the implementer and has at least its tier. ---------------------------------
config '{"models": [{"role": "implementer", "size": "L", "model": "opus"}, {"role": "reviewer", "model": "sonnet"}]}'
run config validate && fail "reviewer on sonnet against an implementer on opus passes"
grep -E '^error: .*size L' "$work/out" | grep -Fq 'models[0]' || fail "the floor error names no row 0 and size L: $(cat "$work/out")"
grep -E '^error: .*size L' "$work/out" | grep -Fq 'models[1]' || fail "the floor error names no row 1 and size L: $(cat "$work/out")"
config '{"models": [{"role": "reviewer", "model": "sonnet"}]}'
run config validate && fail "the reviewer on the implementer's model passes"
grep -q '^error: .*reviewer' "$work/out" || fail "the reviewer floor is not named: $(cat "$work/out")"
config '{"models": [{"role": "security", "model": "haiku"}]}'
run config validate && fail "security below the implementer passes"
config '{"models": [{"role": "reviewer", "size": "L", "model": "opus"}, {"role": "implementer", "size": "L", "model": "sonnet"}]}'
run config validate || fail "a reviewer above the implementer is refused: $(cat "$work/out")"
# A model with no tier: the family name inside a full id counts, another family needs `tier`.
config '{"models": [{"role": "reviewer", "model": "claude-opus-4-1-20250805"}]}'
run config validate || fail "a full model id with a family name is refused: $(cat "$work/out")"
config '{"models": [{"role": "reviewer", "model": "gpt-9"}]}'
run config validate && fail "a reviewer on a model with no tier passes"
grep -q '^error: .*tier' "$work/out" || fail "the missing tier is not named: $(cat "$work/out")"
config '{"models": [{"role": "reviewer", "model": "gpt-9", "tier": 3}]}'
run config validate || fail "a reviewer on a custom model with its tier is refused: $(cat "$work/out")"
config '{"models": [{"role": "reviewer", "model": "gpt-9", "tier": 1}]}'
run config validate && fail "a custom reviewer of tier 1 passes against a sonnet implementer"
# An implementer on a model with no tier cannot be compared either.
config '{"models": [{"role": "implementer", "model": "qwen3-coder"}]}'
run config validate && fail "an implementer on a model with no tier passes"

# --- The schema of a row. -------------------------------------------------------------------------------------------
config '{"models": [{"role": "implementer", "size": "M", "modle": "opus", "model": "sonnet"}]}'
run config validate && fail "an unknown key in a row passes"
grep -q '^error: models\[0\].modle: unknown key, did you mean model$' "$work/out" || fail "the typo has no closest key: $(cat "$work/out")"
config '{"models": [{"role": "implementer", "model": "sonnet", "escalate": [{"after": 1, "model": "opus", "effort": "high", "provider": "p"}], "fallback": {"model": "haiku", "effort": "low", "provider": "p"}, "budget": {"sessions": 3, "minutes": 60, "cost": 8.5}, "provider": "p"}]}'
run config validate || fail "a row with every key is refused: $(cat "$work/out")"
config '{"models": [{"role": "implementer", "model": "sonnet", "escalate": [{"model": "opus"}]}]}'
run config validate && fail "an escalation step with no after passes"
grep -q 'models\[0\].escalate\[0\].after: missing required key' "$work/out" || fail "the missing after is not named: $(cat "$work/out")"
config '{"models": [{"role": "implementer", "model": "sonnet", "budget": {"session": 3}}]}'
run config validate && fail "an unknown budget key passes"
grep -q 'models\[0\].budget.session: unknown key, did you mean sessions' "$work/out" || fail "the budget typo is not corrected: $(cat "$work/out")"
config '{"models": [{"role": "implementer", "model": "sonnet", "fallback": {"effort": "low"}}]}'
run config validate && fail "a fallback with no model passes"
config '{"models": [{"role": "implementer", "model": "sonnet", "budget": {"cost": -1}}]}'
run config validate && fail "a negative budget passes"

# --- A cost budget needs a price (#762). ---------------------------------------------------------------------------------
config '{"models": [{"role": "implementer", "model": "qwen3-coder", "tier": 2, "budget": {"cost": 5, "sessions": 3}}]}'
run config validate || fail "a cost budget on an unpriced model is refused: $(cat "$work/out")"
grep -q '^warning: .*qwen3-coder.*no price: budget.cost is not enforced' "$work/out" || fail "the missing price is not warned: $(cat "$work/out")"
config '{"models": [{"role": "implementer", "model": "sonnet", "budget": {"cost": 5}}]}'
run config validate || fail "a cost budget on sonnet is refused: $(cat "$work/out")"
grep -q 'no price' "$work/out" && fail "a priced model is warned about: $(cat "$work/out")"
config '{"models": [{"role": "implementer", "model": "qwen3-coder", "tier": 2, "budget": {"sessions": 3}}]}'
run config validate || fail "a session budget on an unpriced model is refused: $(cat "$work/out")"
grep -q 'no price' "$work/out" && fail "a budget with no cost is warned about: $(cat "$work/out")"

[ "$failures" -eq 0 ] && echo "test-models: all passed"
exit "$failures"
