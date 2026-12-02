#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

sandbox
git config user.email t@t && git config user.name t
git commit -q --allow-empty -m "chore: base"
base=$(git rev-parse HEAD)
echo "x" >file && git add file && git commit -q -m "feat: add file"
mkdir fake
for h in claude opencode codex; do
  printf '#!/bin/sh\necho "%s $*"\n' "$h" >"fake/$h"
  chmod +x "fake/$h"
done
export PATH=$PWD/fake:/usr/bin:/bin

expect "review runs the first harness found" 0 "$SM" review "$base"
contains "claude, read-only tools" "claude -p"
contains "with the reviewer's instructions" "Two axes"
contains "and the change" "git diff $base...HEAD"
contains "and its commits" "feat: add file"
expect "a named harness" 0 "$SM" review "$base" --harness codex
contains "codex in a read-only sandbox" "codex exec --sandbox read-only"
expect "opencode" 0 "$SM" review "$base" --harness opencode
contains "opencode run" "opencode run"
expect "an empty change fails" 1 "$SM" review HEAD
contains "and says so" "nothing to review"
expect "an unknown agent fails" 1 "$SM" review "$base" --agent nobody
expect "an unknown base fails" 1 "$SM" review nope
rm fake/claude fake/opencode fake/codex
expect "no harness fails" 1 "$SM" review "$base"
contains "and says which it looked for" "claude, opencode or codex"

done_testing
