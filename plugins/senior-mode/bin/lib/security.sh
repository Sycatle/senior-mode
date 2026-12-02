# shellcheck shell=bash
# The mechanical side of senior-security (ADR 0035 point 8): the dependency audit and the protected zones.
# Its skill and agent live in src/senior-security.

# audit_run: the known vulnerabilities of the project's dependencies, high and critical, with the auditor of
# each ecosystem found. Exit 1 when one is found, or when an ecosystem has no auditor installed.
audit_run() {
  [ $# -eq 0 ] || die "usage: senior-mode audit"
  local root ran=0 failed=0
  root=$(repo_root)
  # audit_one <name> <command...>
  audit_one() {
    local name=$1
    shift
    ran=1
    if ! command -v "$1" >/dev/null; then
      echo "FAIL  $name: $1 is not installed, so nothing proves the dependencies are clean"
      failed=1
    elif (cd "$root" && "$@") >/dev/null 2>&1; then
      echo "ok    $name"
    else
      echo "FAIL  $name ($*): run it to see the vulnerable packages"
      failed=1
    fi
  }
  if [ -f "$root/pnpm-lock.yaml" ]; then
    audit_one pnpm pnpm audit --audit-level high
  elif [ -f "$root/yarn.lock" ]; then
    audit_one yarn yarn npm audit --severity high
  elif [ -f "$root/package-lock.json" ]; then
    audit_one npm npm audit --audit-level=high
  fi
  [ -f "$root/Cargo.lock" ] && audit_one cargo cargo audit
  [ -f "$root/go.sum" ] && audit_one go govulncheck ./...
  { [ -f "$root/requirements.txt" ] || [ -f "$root/poetry.lock" ] || [ -f "$root/uv.lock" ]; } &&
    audit_one python pip-audit
  [ "$ran" -eq 1 ] || echo "no dependency manifest found"
  return "$failed"
}

# protected_paths [base]: the changed files (base...HEAD, else the staged and unstaged ones) that match a
# glob of .senior-mode/protected. A change there needs a human (the decision boundary).
protected_run() {
  local root base=${1:-} globs changed f g hit=0
  root=$(repo_root)
  [ -f "$root/.senior-mode/protected" ] || return 0
  globs=$(grep -v '^[[:space:]]*\(#\|$\)' "$root/.senior-mode/protected") || return 0
  if [ -n "$base" ]; then
    changed=$(git -C "$root" diff --name-only "$base"...HEAD) || die "unknown base: $base"
  else
    changed=$( (git -C "$root" diff --name-only HEAD; git -C "$root" diff --name-only --cached) | sort -u)
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    while IFS= read -r g; do
      # shellcheck disable=SC2053 # $g is a glob on purpose
      if [[ $f == $g ]]; then
        echo "$f ($g)"
        hit=1
        break
      fi
    done <<<"$globs"
  done <<<"$changed"
  [ "$hit" -eq 0 ]
}
