#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

# hotspots
sandbox
git config user.email t@t && git config user.name t
seq 1 50 >big.txt && echo a >small.txt && git add -A && git commit -q -m "chore: base"
for i in 1 2 3; do echo "$i" >>big.txt && git commit -qam "fix: big $i"; done
echo b >>small.txt && git commit -qam "fix: small"
git rm -q small.txt && git commit -qm "chore: drop small"
expect "hotspots" 0 "$SM" hotspots
contains "the busiest file first, with its size" "4        53       big.txt"
if grep -q small.txt <<<"$OUT"; then echo "FAIL  a deleted file is listed"; FAILS=$((FAILS + 1)); else echo "ok    deleted files are left out"; fi
expect "a bad option fails" 1 "$SM" hotspots --period

# ratchet
sandbox
mkdir -p .senior-mode
# shellcheck disable=SC2016 # the ratchet command expands later, in its own shell
printf 'warnings\tcat warnings.txt\ncoverage\techo "coverage: $(cat cov.txt)%%"\tup\n' >.senior-mode/ratchet
echo 12 >warnings.txt && echo 61.5 >cov.txt
expect "check without a baseline fails" 1 "$SM" ratchet check
contains "and says how to start" "no baseline"
expect "update locks the baseline" 0 "$SM" ratchet update
OUT=$(cat .senior-mode/ratchet-baseline)
contains "with each value" "coverage	61.5"
expect "unchanged passes" 0 "$SM" ratchet check
echo 14 >warnings.txt
expect "more warnings fail" 1 "$SM" ratchet check
contains "naming both values" "warnings: 14, worse than 12"
expect "update refuses a worse value" 1 "$SM" ratchet update
OUT=$(cat .senior-mode/ratchet-baseline)
contains "and keeps the old one" "warnings	12"
echo 9 >warnings.txt && echo 60 >cov.txt
expect "lower coverage fails" 1 "$SM" ratchet check
contains "up means higher is better" "coverage: 60, worse than 61.5"
echo 70 >cov.txt
expect "both better pass" 0 "$SM" ratchet check
contains "and suggest locking" "better than 12"
expect "update locks the gain" 0 "$SM" ratchet update
OUT=$(cat .senior-mode/ratchet-baseline)
contains "at the new value" "warnings	9"
printf '{"scripts": {"test": "true"}}\n' >package.json
expect "check runs the ratchet" 0 "$SM" check
contains "as a check of its own" "ok    ratchet"
echo 10 >warnings.txt
expect "and fails with it" 1 "$SM" check
printf 'broken\tfalse\n' >>.senior-mode/ratchet
echo 9 >warnings.txt
expect "a failing command fails" 1 "$SM" ratchet check
contains "and says so" "broken: \`false\` failed"

done_testing
