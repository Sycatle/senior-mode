#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

# A copy of the CLI with a fixture src/: build works on the repository that holds the CLI.
sandbox
cp -R "$(dirname "$SM")" bin
mkdir -p src/senior-mode/skills/frame src/senior-mode/skills/commit src/senior-mode/agents
printf '{"description": "The core.", "tomorrow": {"version": 1, "proofs": ["senior-mode check"]}}\n' >src/senior-mode/plugin.json
cat >src/senior-mode/skills/frame/SKILL.md <<'MD'
---
name: frame
description: Frame a change. Use on "cadrons".
invocation: explicit
---

Frame it.
MD
echo "detail" >src/senior-mode/skills/frame/reference.md
cat >src/senior-mode/skills/commit/SKILL.md <<'MD'
---
name: commit
description: Commit atomically.
invocation: auto
allowed-tools: Bash
---

Commit it.
MD
cat >src/senior-mode/agents/reviewer.md <<'MD'
---
name: reviewer
description: Reviews a diff in a fresh context.
access: read
role: reviewer
---

Review it.
MD

expect "build succeeds" 0 bin/senior-mode build
OUT=$(cat plugins/senior-mode/skills/frame/SKILL.md)
contains "claude: an explicit skill is not model-invoked" "disable-model-invocation: true"
if grep -q '^invocation:' plugins/senior-mode/skills/frame/SKILL.md; then echo "FAIL  invocation leaks"; FAILS=$((FAILS + 1)); else echo "ok    the invocation key is dropped"; fi
OUT=$(cat plugins/senior-mode/skills/commit/SKILL.md)
contains "other keys are kept" "allowed-tools: Bash"
contains "the body is kept" "Commit it."
expect "sibling files are copied" 0 test -f dist/codex/senior-mode/skills/frame/reference.md
OUT=$(cat dist/codex/senior-mode/skills/frame/agents/openai.yaml)
contains "codex: an explicit skill is not implicit" "allow_implicit_invocation: false"
expect "codex: an auto skill has no policy" 1 test -e dist/codex/senior-mode/skills/commit/agents/openai.yaml
OUT=$(cat dist/opencode/senior-mode/command/frame.md)
contains "opencode: an explicit skill gets a command" "Load the \`frame\` skill"
expect "opencode: an auto skill gets none" 1 test -e dist/opencode/senior-mode/command/commit.md
OUT=$(cat plugins/senior-mode/agents/reviewer.md)
contains "claude: a read agent gets read tools" "tools: Read, Grep, Glob, Bash"
contains "claude: the role is tomorrow.role" "  role: reviewer"
OUT=$(cat dist/opencode/senior-mode/agent/reviewer.md)
contains "opencode: an agent is a subagent" "mode: subagent"
if grep -q 'tomorrow' dist/opencode/senior-mode/agent/reviewer.md; then echo "FAIL  opencode: role leaks"; FAILS=$((FAILS + 1)); else echo "ok    opencode: no tomorrow role"; fi
contains "opencode: a read agent cannot edit" "edit: deny"
OUT=$(jq -r '.plugins[0].source, .version // "none"' .claude-plugin/marketplace.json)
contains "the marketplace lists the plugin" "./plugins/senior-mode"
OUT=$(jq -r .version plugins/senior-mode/.claude-plugin/plugin.json)
contains "the plugin carries the version" "$("$SM" version)"
OUT=$(jq -c .tomorrow plugins/senior-mode/.claude-plugin/plugin.json)
contains "claude: the tomorrow block is in the manifest" '"proofs":["senior-mode check"]'
expect "codex: no tomorrow block" 1 jq -e .tomorrow dist/codex/senior-mode/.codex-plugin/plugin.json
expect "the core plugin ships the CLI" 0 test -x plugins/senior-mode/bin/senior-mode

expect "no drift right after a build" 0 bin/senior-mode build --check
echo "edited" >>plugins/senior-mode/skills/commit/SKILL.md
expect "a hand edit is drift" 1 bin/senior-mode build --check
contains "it names the path" "drift: plugins"

sed -i 's/^invocation: auto$/invocation: sometimes/' src/senior-mode/skills/commit/SKILL.md
expect "a bad invocation fails the build" 1 bin/senior-mode build
contains "and says why" "invocation is auto or explicit"

sed -i 's/^invocation: sometimes$/invocation: auto/' src/senior-mode/skills/commit/SKILL.md
printf '{"description": "The core.", "tomorrow": {"version": 2}}\n' >src/senior-mode/plugin.json
expect "an unknown tomorrow version fails the build" 1 bin/senior-mode build
contains "and says which" "tomorrow needs version 1"
printf '{"description": "The core."}\n' >src/senior-mode/plugin.json
sed -i 's/^role: reviewer$/role: judge/' src/senior-mode/agents/reviewer.md
expect "an unknown role fails the build" 1 bin/senior-mode build
contains "and says why" "role is reviewer or security"

done_testing
