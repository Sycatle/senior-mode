#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

sandbox
git config user.email t@t && git config user.name t
git commit -q --allow-empty -m "chore: start"

# commit-msg
echo "feat(check): detect Go modules" >msg
expect "a Conventional Commit passes" 0 "$SM" hook commit-msg msg
printf '# comment\n\nfix!: drop the old flag\n' >msg
expect "comments and blank lines are skipped" 0 "$SM" hook commit-msg msg
echo "Merge branch 'x'" >msg
expect "a merge subject passes" 0 "$SM" hook commit-msg msg
echo "updated stuff" >msg
expect "a free subject fails" 1 "$SM" hook commit-msg msg
contains "it says the format" "<type>(<scope>)?: <what>"

# pre-push
z=0000000000000000000000000000000000000000
expect "a push to a branch passes" 0 bash -c "echo 'refs/heads/x abc refs/heads/x $z' | '$SM' hook pre-push origin"
expect "a push to main fails" 1 bash -c "echo 'refs/heads/x abc refs/heads/main $z' | '$SM' hook pre-push origin"
expect "deleting a branch named main is not a push" 0 bash -c "echo '(delete) $z refs/heads/main abc' | '$SM' hook pre-push origin"

# pre-commit: the secret scan. Secrets are built at run time so this file holds none.
key="AKIA$(printf 'ABCD%.0s' 1 2 3 4)"
echo "aws = $key" >config.txt && git add config.txt
expect "a staged secret fails" 1 "$SM" hook pre-commit
contains "it names file, line and kind" "secret: config.txt:1: AWS access key"
if printf '%s' "$OUT" | grep -qF "$key"; then echo "FAIL  the value is printed"; FAILS=$((FAILS + 1)); else echo "ok    the value is never printed"; fi
echo "aws = $key # senior-mode: allow-secret" >config.txt && git add config.txt
expect "the allow marker lifts it" 0 "$SM" hook pre-commit
echo "nothing secret" >config.txt && git add config.txt
expect "a clean commit passes" 0 "$SM" hook pre-commit

# guard bash
expect "a plain command passes" 0 "$SM" guard bash --command "ls -la && git status"
expect "--no-verify is refused" 2 "$SM" guard bash --command "git commit --no-verify -m 'feat: x'"
expect "commit -n is refused" 2 "$SM" guard bash --command "npm test && git commit -n -m 'feat: x'"
expect "a push to main is refused" 2 "$SM" guard bash --command "git push origin main"
expect "a refspec to main is refused" 2 "$SM" guard bash --command "git push origin HEAD:main"
expect "a plain push from main is refused" 2 "$SM" guard bash --command "git push"
git switch -q -c feat/x
expect "a plain push from a branch passes" 0 "$SM" guard bash --command "git push -u origin feat/x"
expect "the Claude payload is read from stdin" 2 bash -c "echo '{\"tool_input\":{\"command\":\"git push origin main\"}}' | '$SM' guard bash"
contains "with the reason" "no direct push to main"
expect "an empty payload passes" 0 bash -c "echo '{}' | '$SM' guard bash"

# setup, then real git
expect "setup writes the hooks" 0 "$SM" setup
expect "a bad subject is refused by git" 1 git commit -q --allow-empty -m "stuff"
expect "a good one is accepted" 0 git commit -q --allow-empty -m "test: a good subject"
echo "#!/bin/sh" >.git/hooks/pre-push
expect "setup again keeps a foreign hook" 0 "$SM" setup
contains "and says so" "skip"

done_testing
