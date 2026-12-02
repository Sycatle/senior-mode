#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

sandbox
cp -R "$(dirname "$SM")" bin
mkdir -p dist/opencode/senior-mode/skills/frame dist/opencode/senior-mode/command dist/codex/senior-mode/skills/frame
touch dist/opencode/senior-mode/command/frame.md
export HOME=$PWD/home XDG_CONFIG_HOME='' CODEX_HOME='' XDG_BIN_HOME=''

expect "install opencode" 0 bin/senior-mode install opencode
contains "says when the CLI's directory is not on the PATH" "is not on your PATH"
expect "links the skill" 0 test -L home/.config/opencode/skills/frame
expect "links the command" 0 test -L home/.config/opencode/command/frame.md
expect "links the CLI onto the PATH" 0 test -L home/.local/bin/senior-mode
expect "the linked CLI runs" 0 home/.local/bin/senior-mode version
expect "install is idempotent" 0 bin/senior-mode install opencode

mkdir -p home/.codex/skills/frame
expect "install codex keeps a real directory" 0 bin/senior-mode install codex
contains "and says so" "skip"
expect "the directory is untouched" 1 test -L home/.codex/skills/frame

mkdir proj && cd proj || exit 1
expect "install codex --project" 0 ../bin/senior-mode install codex --project
expect "links into the project" 0 test -L .codex/skills/frame
expect "an unknown harness fails" 1 ../bin/senior-mode install vim

done_testing
