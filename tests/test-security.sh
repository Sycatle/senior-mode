#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

# audit, with fake auditors
sandbox
mkdir fake
printf '#!/bin/sh\nexit 0\n' >fake/npm && chmod +x fake/npm
export PATH=$PWD/fake:/usr/bin:/bin
expect "no manifest: nothing to audit" 0 "$SM" audit
contains "and says so" "no dependency manifest"
echo '{}' >package-lock.json
expect "a clean npm audit passes" 0 "$SM" audit
contains "names npm" "ok    npm"
printf '#!/bin/sh\nexit 1\n' >fake/npm
expect "a vulnerable npm audit fails" 1 "$SM" audit
touch Cargo.lock
expect "a missing auditor fails" 1 "$SM" audit
contains "and says which" "cargo is not installed"

# protected zones
sandbox
git config user.email t@t && git config user.name t
mkdir -p .senior-mode src/auth src/ui
printf '# zones\nsrc/auth/*\n.github/*\n' >.senior-mode/protected
git add -A && git commit -q -m "chore: base"
base=$(git rev-parse HEAD)
echo x >src/ui/button.ts && git add -A && git commit -q -m "feat: button"
expect "outside the zones passes" 0 "$SM" protected "$base"
mkdir -p src/auth/session .github
echo x >src/auth/session/token.ts && git add -A && git commit -q -m "feat: token"
expect "inside a zone fails" 1 "$SM" protected "$base"
contains "naming the file and the glob" "src/auth/session/token.ts (src/auth/*)"
echo y >.github/ci.yml
expect "uncommitted changes count without a base" 1 bash -c "git add -A && '$SM' protected"
rm .senior-mode/protected
expect "no zones: nothing protected" 0 "$SM" protected "$base"

# the wider secret scan
sandbox
pw="Zq9m""T4vB8k""R2nW6pL3"
printf 'DB_PASSWORD=%s\n' "$pw" >.env.example && git add .env.example
expect "an assigned secret fails" 1 "$SM" hook pre-commit
contains "as a generic secret" "generic secret"
printf 'DB_PASSWORD=changeme_please_123456\napi_key = process.env.API_KEY_123\n' >.env.example && git add .env.example
expect "placeholders and references pass" 0 "$SM" hook pre-commit
printf 'url = "postgres://app:%s@db:5432/app"\n' "$pw" >conf.py && git add conf.py
expect "a credentialed URL fails" 1 "$SM" hook pre-commit
contains "as a credentialed URL" "credentialed URL"
# shellcheck disable=SC2016 # a literal template
printf 'url = "postgres://app:${DB_PASS}@db/app"\n' >conf.py && git add conf.py
expect "a templated password passes" 0 "$SM" hook pre-commit

done_testing
