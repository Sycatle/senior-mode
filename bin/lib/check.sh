# shellcheck shell=bash
# check: run the project's checks. The proof a change works is their exit codes (ADR 0035).
#
# The checks come from, in order:
#   1. `.senior-mode/check`, an executable the project owns: when present, it replaces detection;
#   2. detection: package.json scripts (lint, typecheck, test), Cargo, Go, a Makefile `check` target;
# plus `senior-mode ratchet check` when the project declares metrics in `.senior-mode/ratchet`.
# No check found is a failure: nothing would prove the change.

# One check per line: "<name>\t<command>".
check_detect() {
  local root=$1 pm=npm
  [ -f "$root/.senior-mode/ratchet" ] && printf 'ratchet\t"%s" ratchet check\n' "$SELF"
  if [ -x "$root/.senior-mode/check" ]; then
    printf 'project\t%s\n' "./.senior-mode/check"
    return
  fi
  if [ -f "$root/package.json" ]; then
    [ -f "$root/pnpm-lock.yaml" ] && pm=pnpm
    [ -f "$root/yarn.lock" ] && pm=yarn
    { [ -f "$root/bun.lockb" ] || [ -f "$root/bun.lock" ]; } && pm=bun
    local s
    for s in lint typecheck test; do
      jq -e --arg s "$s" '.scripts[$s] // empty' "$root/package.json" >/dev/null 2>&1 &&
        printf '%s\t%s run %s\n' "$s" "$pm" "$s"
    done
  fi
  if [ -f "$root/Cargo.toml" ]; then
    printf 'fmt\tcargo fmt --all --check\n'
    printf 'clippy\tcargo clippy --workspace --all-targets -- -D warnings\n'
    printf 'test\tcargo test --workspace\n'
  fi
  if [ -f "$root/go.mod" ]; then
    printf 'vet\tgo vet ./...\n'
    printf 'test\tgo test ./...\n'
  fi
  if [ -f "$root/Makefile" ] && grep -q '^check:' "$root/Makefile"; then
    printf 'make\tmake check\n'
  fi
  return 0
}

check_run() {
  [ $# -eq 0 ] || die "usage: senior-mode check"
  local root checks name cmd log failed=0
  root=$(repo_root)
  checks=$(check_detect "$root")
  [ -n "$checks" ] || die "no check found in $root: add an executable .senior-mode/check"
  log=$(mktemp)
  # shellcheck disable=SC2064 # expand now: $log is local
  trap "rm -f '$log'" RETURN
  while IFS=$'\t' read -r name cmd; do
    if (cd "$root" && bash -c "$cmd") </dev/null >"$log" 2>&1; then
      echo "ok    $name"
    else
      echo "FAIL  $name ($cmd)"
      tail -n 40 "$log" | sed 's/^/      /'
      failed=1
    fi
  done <<<"$checks"
  return "$failed"
}
