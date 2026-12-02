#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

# Without gh: files only, the ruleset is skipped.
sandbox
mkdir nogh
for t in git jq awk sed grep cat mkdir dirname basename printf sort cut head tr env bash readlink; do
  ln -s "$(command -v $t)" "nogh/$t"
done
expect "plan without gh" 0 env PATH="$PWD/nogh" "$SM" devops plan
contains "plans the workflow" "create  .github/workflows/senior-mode.yml"
contains "skips CODEOWNERS" "skip    CODEOWNERS"
contains "plans release-please" "create  release-please-config.json"
contains "skips the ruleset" "skip    ruleset"
expect "plan writes nothing" 1 test -e .github

# With a fake gh that logs its calls.
sandbox
mkdir fake
cat >fake/gh <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$GH_LOG"
case "$*" in
  "repo view"*) echo acme/app ;;
  "api user"*) echo octo ;;
  "api repos/acme/app/rulesets -q"*) [ -f "$GH_LOG.has" ] && echo 42 ;;
  *"--input -") cat >>"$GH_LOG.body" ;;
esac
SH
chmod +x fake/gh
export PATH=$PWD/fake:$PATH GH_LOG=$PWD/gh.log
echo '{"name": "app", "version": "1.2.0"}' >package.json
expect "apply succeeds" 0 "$SM" devops apply
OUT=$(cat .github/workflows/senior-mode.yml)
contains "the workflow runs check" '/bin/senior-mode" check'
contains "pinned to this version" "senior-mode--v$("$SM" version)"
OUT=$(cat .github/CODEOWNERS)
contains "CODEOWNERS names the user" "* @octo"
OUT=$(jq -c . release-please-config.json .release-please-manifest.json)
contains "a node project gets a node release" '"release-type":"node"'
contains "from its current version" '{".":"1.2.0"}'
OUT=$(cat gh.log)
contains "creates the ruleset" "api -X POST repos/acme/app/rulesets --input -"
OUT=$(jq -c '[.rules[].type]' gh.log.body)
contains "pull request, no force push, the check" '["deletion","non_fast_forward","pull_request","required_status_checks"]'
OUT=$(jq -c '.rules[2].parameters.required_approving_review_count' gh.log.body)
contains "no required approval" "0"

: >gh.log.has
rm gh.log.body
expect "a second apply keeps the files" 0 "$SM" devops apply --local
contains "keeps CODEOWNERS" "keep    CODEOWNERS"
contains "keeps the release tool" "keep    release: release-please"
contains "local skips the CI" "skip    CI"
OUT=$(cat gh.log)
contains "updates the ruleset" "api -X PUT repos/acme/app/rulesets/42 --input -"
OUT=$(jq -c '[.rules[].type]' gh.log.body)
contains "local requires no check" '["deletion","non_fast_forward","pull_request"]'

sandbox
mkdir .changeset
expect "another release tool is kept" 0 env PATH="$PATH" "$SM" devops plan --local
contains "and named" "keep    release: changesets"
expect "a bad mode fails" 1 "$SM" devops deploy

done_testing
