#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

sandbox
expect "no check is a failure" 1 "$SM" check
contains "it says how to declare one" ".senior-mode/check"

mkdir .senior-mode
printf '#!/bin/sh\necho fine\n' >.senior-mode/check
chmod +x .senior-mode/check
expect "a passing project check passes" 0 "$SM" check
contains "it names the check" "ok    project"

printf '#!/bin/sh\necho broken here\nexit 3\n' >.senior-mode/check
expect "a failing project check fails" 1 "$SM" check
contains "it shows the failure output" "broken here"

sandbox
printf '{"scripts":{"lint":"true","test":"false"}}\n' >package.json
touch pnpm-lock.yaml
OUT=$(cd "$PWD" && bash -c ". '$(dirname "$SM")/lib/common.sh'; . '$(dirname "$SM")/lib/check.sh'; check_detect '$PWD'")
contains "package.json scripts are detected" "lint	pnpm run lint"
contains "only the scripts that exist" "test	pnpm run test"
if printf '%s' "$OUT" | grep -q typecheck; then echo "FAIL  absent script detected"; FAILS=$((FAILS + 1)); else echo "ok    an absent script is skipped"; fi

expect "version prints a version" 0 "$SM" version
expect "an unknown command fails" 1 "$SM" nope
contains "with the usage line" "usage: senior-mode"

done_testing
