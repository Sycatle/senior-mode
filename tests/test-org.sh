#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

sandbox
top=$PWD
for r in api app; do
  mkdir "$r" && git -C "$r" init -q -b main
  mkdir -p "$r/docs" "$r/.senior-mode"
  printf '# Backlog\n\n- [ ] S: %s ticket\n' "$r" >"$r/docs/backlog.md"
  printf '#!/bin/sh\nexit 0\n' >"$r/.senior-mode/check" && chmod +x "$r/.senior-mode/check"
done
mkdir -p product/.senior-mode && git -C product init -q -b main
printf '# repositories\napi\t../api\napp\t../app\n' >product/.senior-mode/product
cd product || exit 1

expect "org list" 0 "$SM" org list
contains "names each repository" "api	main	$top/api"
expect "org tickets" 0 "$SM" org tickets todo
contains "prefixed with the repository" "app	1	todo	S	app ticket"
expect "org check passes" 0 "$SM" org check
contains "per repository" "ok    api"
printf '#!/bin/sh\nexit 1\n' >../app/.senior-mode/check
expect "a red repository fails the product" 1 "$SM" org check
contains "and is named" "FAIL  app"
printf 'web\t../web\n' >>.senior-mode/product
expect "a missing clone fails" 1 "$SM" org list
contains "and says where" "web: no clone at ../web"
rm .senior-mode/product
expect "no product file fails" 1 "$SM" org list
expect "a bad mode fails" 1 "$SM" org deploy

done_testing
