#!/usr/bin/env bash
# Tests for custom roles (#770, spec 330 §4.1 and §4.2): the schema and the validation of a role in `config validate`, the
# agent file read from the base branch, and `role_select` (the triggers, config order, the `## Roles` block). Offline;
# no session is started.
set -u
bin=$(cd "$(dirname "$0")/.." && pwd)
cli=$bin/senior-mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

repo="$work/repo"
git init -q -b main "$repo"
git -C "$repo" config user.email t@t
git -C "$repo" config user.name t
mkdir -p "$repo/.claude/senior-mode/roles"
config() { printf '%s\n' "$1" >"$repo/.claude/senior-mode.json"; }
run() { (cd "$repo" && "$cli" "$@") >"$work/out" 2>"$work/err"; }
# agent <name> <body>: the agent file .claude/senior-mode/roles/<name>.md.
agent() { printf '%s\n' "$2" >"$repo/.claude/senior-mode/roles/$1.md"; }
# select <ticket json> [file]...: role_select over the config of the repository.
select_roles() {
  (cd "$repo" && bash -c '. "$1/lib/common.sh"; . "$1/lib/config.sh"; . "$1/lib/org.sh"; . "$1/lib/guard.sh"; . "$1/lib/board.sh"; . "$1/lib/roles.sh"; SELF=$2; LIB=$1/lib; shift 2; role_select "$@"' _ "$bin" "$cli" "$@") 2>"$work/rerr"
}
names() { jq -r '.name' | paste -sd, -; }

REVIEWER_AGENT='---
name: designer
description: Reviews the design of a pull request.
tools: Read, Grep, Glob
---
Check the contrast.'
STEP_AGENT='---
name: legal
description: Checks the privacy impact.
tools: Read, Grep, Glob, Edit, Write, Bash
---
Check the privacy.'
agent designer "$REVIEWER_AGENT"
agent legal "$STEP_AGENT"
DESIGNER='{"agent": ".claude/senior-mode/roles/designer.md", "kind": "reviewer", "blocking": true, "checklist": "docs/review/design.md",
  "model": "opus", "effort": "medium", "when": {"paths": ["src/ui/**", "**/*.css"], "labels": ["ui"], "sizes": ["M", "L"]},
  "budget": {"sessions": 2, "minutes": 30}}'
LEGAL='{"agent": ".claude/senior-mode/roles/legal.md", "kind": "step", "position": "after-implement", "when": {"labels": ["privacy"]}, "blocking": false}'

# --- A role with agent, kind, checklist, model and when passes; the key is in the schema and the defaults. -----------
config "$(jq -nc --argjson d "$DESIGNER" --argjson l "$LEGAL" '{roles: {designer: $d, legal: $l}}')"
run config validate || fail "a valid role is refused: $(cat "$work/out")"
[ ! -s "$work/out" ] || fail "a valid role prints something: $(cat "$work/out")"
config '{}'
run config validate || fail "no roles key: validate fails: $(cat "$work/out")"
[ "$(bash -c '. "$1"; jq -c .roles <<<"$DEFAULTS"' _ "$bin/lib/common.sh")" = '{}' ] || fail "DEFAULTS has no empty roles"

# --- A role needs `when` with a dimension, or `always: true`. ------------------------------------------------------
for w in '' '"when": {},' '"when": {"paths": []},' '"when": {"labels": ["ui"]}, "always": false,'; do
  config "{\"roles\": {\"designer\": {\"agent\": \".claude/senior-mode/roles/designer.md\", \"kind\": \"reviewer\", $w \"model\": \"opus\"}}}"
  if [ "$w" = '"when": {"labels": ["ui"]}, "always": false,' ]; then
    run config validate || fail "a role with a dimension and always false is refused: $(cat "$work/out")"
  else
    run config validate && fail "a role with no trigger passes ($w)"
    grep -q '^error: roles.designer: .*when' "$work/out" || fail "the missing trigger does not name the role: $(cat "$work/out")"
  fi
done
config '{"roles": {"designer": {"agent": ".claude/senior-mode/roles/designer.md", "kind": "reviewer", "always": true}}}'
run config validate || fail "a role with always: true is refused: $(cat "$work/out")"

# --- The name: [a-z0-9-]+ and not a built-in agent. ----------------------------------------------------------------
for n in reviewer implementer security test-author architect ops researcher scout; do
  config "{\"roles\": {\"$n\": {\"agent\": \".claude/senior-mode/roles/designer.md\", \"kind\": \"reviewer\", \"always\": true}}}"
  run config validate && fail "a role named $n passes"
  grep -q "^error: roles.$n: .*built-in" "$work/out" || fail "the built-in name $n is not named: $(cat "$work/out")"
done
config '{"roles": {"Design_er": {"agent": ".claude/senior-mode/roles/designer.md", "kind": "reviewer", "always": true}}}'
run config validate && fail "a role name outside [a-z0-9-]+ passes"
grep -q '^error: roles.Design_er: .*\[a-z0-9-\]' "$work/out" || fail "the bad name is not named: $(cat "$work/out")"

# --- kind: reviewer or step, required. -----------------------------------------------------------------------------
config '{"roles": {"designer": {"agent": ".claude/senior-mode/roles/designer.md", "kind": "auditor", "always": true}}}'
run config validate && fail "a kind outside the two passes"
grep -q '^error: roles.designer.kind: "auditor" is not one of "reviewer", "step"' "$work/out" || fail "the kind is not named: $(cat "$work/out")"
config '{"roles": {"designer": {"agent": ".claude/senior-mode/roles/designer.md", "always": true}}}'
run config validate && fail "a role with no kind passes"
grep -q '^error: roles.designer.kind: missing required key' "$work/out" || fail "the missing kind is not named: $(cat "$work/out")"

# --- The schema of a role: unknown keys, the dimensions, the position. -------------------------------------------------
config '{"roles": {"designer": {"agnet": "x", "agent": ".claude/senior-mode/roles/designer.md", "kind": "reviewer", "always": true}}}'
run config validate && fail "an unknown key in a role passes"
grep -q '^error: roles.designer.agnet: unknown key, did you mean agent$' "$work/out" || fail "the typo has no closest key: $(cat "$work/out")"
config '{"roles": {"designer": {"agent": ".claude/senior-mode/roles/designer.md", "kind": "reviewer", "when": {"sizes": ["XL"]}}}}'
run config validate && fail "a size outside S, M, L passes"
config '{"roles": {"legal": {"agent": ".claude/senior-mode/roles/legal.md", "kind": "step", "position": "during", "always": true}}}'
run config validate && fail "a position outside the two passes"
config '{"roles": {"designer": {"agent": ".claude/senior-mode/roles/designer.md", "kind": "reviewer", "always": true, "budget": {"session": 2}}}}'
run config validate && fail "an unknown budget key passes"
grep -q 'roles.designer.budget.session: unknown key, did you mean sessions' "$work/out" || fail "the budget typo is not corrected: $(cat "$work/out")"

# --- A reviewer's tools can only narrow the built-in reviewer's read-only set. ---------------------------------------------
role='{"roles": {"designer": {"agent": ".claude/senior-mode/roles/designer.md", "kind": "reviewer", "always": true}}}'
config "$role"
for t in 'Read, Grep, Glob, Bash' 'Read' 'Read, Bash(git diff:*), Bash(git log:*)' '[Read, Grep]'; do
  agent designer "---
name: designer
description: d
tools: $t
---
x"
  run config validate || fail "a reviewer with tools '$t' is refused: $(cat "$work/out")"
done
for t in 'Read, Edit' 'Write, Read' 'Read, Grep, MultiEdit' 'Read, WebFetch'; do
  agent designer "---
name: designer
description: d
tools: $t
---
x"
  run config validate && fail "a reviewer with tools '$t' passes"
  grep -q '^error: roles.designer.agent: .*\(Edit\|Write\|MultiEdit\|WebFetch\)' "$work/out" || fail "the wide tool of '$t' is not named: $(cat "$work/out")"
done
# A step may write: its tools are not narrowed.
config "$(jq -nc --argjson l "$LEGAL" '{roles: {legal: $l}}')"
run config validate || fail "a step with Edit and Write is refused: $(cat "$work/out")"
agent designer "$REVIEWER_AGENT"

# --- The agent file: present, a front matter with name, description and tools. -------------------------------------------
config "$role"
rm "$repo/.claude/senior-mode/roles/designer.md"
run config validate && fail "a missing agent file passes"
grep -q '^error: roles.designer.agent: .claude/senior-mode/roles/designer.md not found' "$work/out" || fail "the missing file is not named: $(cat "$work/out")"
agent designer 'No front matter here.'
run config validate && fail "an agent file with no front matter passes"
grep -q '^error: roles.designer.agent: .claude/senior-mode/roles/designer.md has no front matter' "$work/out" || fail "the missing front matter is not named: $(cat "$work/out")"
for k in name description tools; do
  agent designer "$(printf '%s\n' "$REVIEWER_AGENT" | grep -v "^$k:")"
  run config validate && fail "an agent file with no $k passes"
  grep -q "^error: roles.designer.agent: .claude/senior-mode/roles/designer.md: front matter lacks $k" "$work/out" || fail "the missing $k is not named: $(cat "$work/out")"
done
agent designer "$REVIEWER_AGENT"
for p in /etc/passwd ../outside.md .claude/../x.md; do
  config "{\"roles\": {\"designer\": {\"agent\": \"$p\", \"kind\": \"reviewer\", \"always\": true}}}"
  run config validate && fail "the agent path $p passes"
  grep -q '^error: roles.designer.agent: .*not a path inside the repository' "$work/out" || fail "the path $p is not refused as outside: $(cat "$work/out")"
done

# --- The agent file is read from the base branch when the daemon reads. ------------------------------------------------------
config '{"roles": {"designer": {"agent": ".claude/senior-mode/roles/ghost.md", "kind": "reviewer", "always": true}}}'
git -C "$repo" add -A >/dev/null
git -C "$repo" commit -q -m base
agent ghost "$REVIEWER_AGENT"
run config validate || fail "an agent file of the working tree is refused: $(cat "$work/out")"
(cd "$repo" && SENIOR_MODE_CONFIG_SOURCE=base "$cli" config validate) >"$work/out" 2>&1 && fail "an agent file missing from the base branch passes"
grep -q '^error: roles.designer.agent: .claude/senior-mode/roles/ghost.md not found' "$work/out" || fail "the base-branch read is not named: $(cat "$work/out")"
git -C "$repo" add -A >/dev/null
git -C "$repo" commit -q -m ghost
(cd "$repo" && SENIOR_MODE_CONFIG_SOURCE=base "$cli" config validate) >"$work/out" 2>&1 || fail "an agent file on the base branch is refused: $(cat "$work/out")"

# --- role_select: the triggers. ----------------------------------------------------------------------------------------------------
config "$(jq -nc --argjson d "$DESIGNER" --argjson l "$LEGAL" '{roles: {designer: $d, legal: $l}}')"
agent designer "$REVIEWER_AGENT"
T_M='{"size": "M", "labels": ["ui", "feature"], "type": "feature", "paths": ["src/ui/**"]}'
T_S='{"size": "S", "labels": ["ui"], "type": "feature", "paths": ["src/ui/**"]}'
got=$(select_roles "$T_M" src/ui/Button.tsx) || fail "role_select failed: $(cat "$work/rerr")"
[ "$(names <<<"$got")" = designer ] || fail "size M, label ui, src/ui/Button.tsx: designer is not the only role: $got"
[ "$(jq -r '.matched | join(", ")' <<<"$got")" = "paths, labels, sizes" ] || fail "designer does not list its dimensions: $got"
[ "$(jq -r '.kind' <<<"$got")" = reviewer ] || fail "the kind of the selected role is lost: $got"
block=$(cd "$repo" && bash -c '. "$1/lib/common.sh"; . "$1/lib/roles.sh"; roles_block' _ "$bin" <<<"$got")
[ "$(head -n 1 <<<"$block")" = "## Roles" ] || fail "the block has no ## Roles heading: $block"
grep -q 'designer.*paths, labels, sizes' <<<"$block" || fail "the block does not list designer with its dimensions: $block"
[ -z "$(select_roles "$T_S" src/ui/Button.tsx)" ] || fail "size S selects a role"
[ -z "$(cd "$repo" && bash -c '. "$1/lib/common.sh"; . "$1/lib/roles.sh"; roles_block' _ "$bin" </dev/null)" ] || fail "no role still prints a block"
# Dimensions are ANDed: each one missing deselects.
[ -z "$(select_roles "$T_M" src/api/users.ts)" ] || fail "a diff outside src/ui selects designer"
[ -z "$(select_roles '{"size": "M", "labels": ["api"], "paths": []}' src/ui/Button.tsx)" ] || fail "a ticket without the label selects designer"
[ -z "$(select_roles "$T_M")" ] || fail "an empty diff selects a reviewer by its paths"
# The values of one dimension are ORed: a css file anywhere, size L, any listed label.
[ "$(select_roles '{"size": "L", "labels": ["x", "ui"]}' a/b/site.css | names)" = designer ] || fail "the OR of values: a css file at depth, size L"
# An absent dimension matches anything: legal has only labels.
[ "$(select_roles '{"size": "S", "labels": ["privacy"]}' | names)" = legal ] || fail "a role with only labels does not match on the label alone"
[ -z "$(select_roles '{"size": "S", "labels": []}' src/x.ts)" ] || fail "no label selects legal"
# types.
config "$(jq -nc '{roles: {typed: {agent: ".claude/senior-mode/roles/designer.md", kind: "reviewer", when: {types: ["bug", "chore"]}}}}')"
[ "$(select_roles '{"type": "bug"}' | names)" = typed ] || fail "types: a bug is not selected"
[ -z "$(select_roles '{"type": "feature"}')" ] || fail "types: a feature is selected"
[ "$(select_roles '{"type": "bug"}' | jq -r '.matched | join(", ")')" = types ] || fail "types is not listed as the matched dimension"
# always.
config "$(jq -nc '{roles: {every: {agent: ".claude/senior-mode/roles/designer.md", kind: "reviewer", always: true}}}')"
[ "$(select_roles '{}' | names)" = every ] || fail "always: true does not select on an empty ticket"
[ "$(select_roles '{}' | jq -r '.matched | join(", ")')" = always ] || fail "always is not listed as the match"

# --- Paths of a step: the ticket's Paths before the work, the diff after it. ----------------------------------------------------
config "$(jq -nc '{roles: {
  pre: {agent: ".claude/senior-mode/roles/legal.md", kind: "step", position: "before-implement", when: {paths: ["src/ui/**"]}},
  post: {agent: ".claude/senior-mode/roles/legal.md", kind: "step", position: "after-implement", when: {paths: ["src/ui/**"]}},
  dflt: {agent: ".claude/senior-mode/roles/legal.md", kind: "step", when: {paths: ["src/ui/**"]}}}}')"
[ "$(select_roles '{"paths": ["src/ui/**"]}' | names)" = pre ] || fail "with no diff, only the before-implement step reads the ticket's Paths: $(select_roles '{"paths": ["src/ui/**"]}' | names)"
[ "$(select_roles '{"paths": ["src/api/**"]}' src/ui/a.ts | names)" = post,dflt ] || fail "the diff selects the after-implement steps, the position defaulting to after: $(select_roles '{"paths": ["src/api/**"]}' src/ui/a.ts | names)"
[ "$(select_roles '{"paths": ["src/ui/Button.tsx"]}' src/api/a.ts | names)" = pre ] || fail "a ticket path inside the glob selects the before step"
[ "$(select_roles '{"paths": ["src/**"]}' src/api/a.ts | names)" = pre ] || fail "a ticket glob that may reach the zone selects the before step"
[ -z "$(select_roles '{"paths": ["docs/**"]}' docs/a.md)" ] || fail "an unrelated ticket and diff select a step"

# --- A pure function, in config order. ----------------------------------------------------------------------------------------------
config "$(jq -nc '{roles: {zeta: {agent: "a.md", kind: "reviewer", always: true}, alpha: {agent: "a.md", kind: "reviewer", always: true},
  mid: {agent: "a.md", kind: "step", always: true}}}')"
one=$(select_roles "$T_M" src/ui/Button.tsx)
two=$(select_roles "$T_M" src/ui/Button.tsx)
[ "$one" = "$two" ] || fail "the same inputs give two selections"
[ "$(names <<<"$one")" = zeta,alpha,mid ] || fail "the selection is not in config order: $(names <<<"$one")"
two=$(select_roles "$T_M" $'src/ui/Button.tsx\n')
[ "$one" = "$two" ] || fail "a newline-separated diff changes the selection"
select_roles 'not json' src/a.ts && fail "a ticket that is not JSON is accepted"

[ "$failures" -eq 0 ] && echo "test-roles: all passed"
exit "$failures"
