# shellcheck shell=bash
# Test helpers, sourced by tests/test-*.sh.

SM=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/senior-mode
FAILS=0
DIRS=()
trap 'rm -rf "${DIRS[@]}"' EXIT

# A throwaway git repository; the test runs inside it.
sandbox() {
  local dir
  dir=$(mktemp -d)
  DIRS+=("$dir")
  git -C "$dir" init -q
  cd "$dir" || exit 1
}

# expect <name> <expected exit code> <command...>: runs it, keeps its output in $OUT.
expect() {
  local name=$1 code=$2 got=0
  shift 2
  OUT=$("$@" 2>&1) || got=$?
  if [ "$got" -eq "$code" ]; then
    echo "ok    $name"
  else
    echo "FAIL  $name: exit $got, expected $code"
    printf '%s\n' "$OUT" | sed 's/^/      /'
    FAILS=$((FAILS + 1))
  fi
}

# contains <name> <text>: $OUT holds the text.
contains() {
  if printf '%s' "$OUT" | grep -qF -- "$2"; then
    echo "ok    $1"
  else
    echo "FAIL  $1: output lacks '$2'"
    printf '%s\n' "$OUT" | sed 's/^/      /'
    FAILS=$((FAILS + 1))
  fi
}

done_testing() {
  [ "$FAILS" -eq 0 ]
}
