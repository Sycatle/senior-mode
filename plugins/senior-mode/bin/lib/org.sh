# shellcheck shell=bash
# The mechanical side of senior-org (ADR 0035 point 8): a product made of several repositories, seen from any one
# of them. Its skill lives in src/senior-org.
#
# .senior-mode/product, one repository per line: <name> <TAB> <path of its local clone, relative to this repository>

# org_repos <root>: "<name>\t<absolute path>" per declared repository; a missing clone fails loudly.
org_repos() {
  local root=$1 name path abs
  [ -f "$root/.senior-mode/product" ] || die "no .senior-mode/product: list the product's repositories, one per line"
  while IFS=$'\t' read -r name path; do
    case $name in "" | "#"*) continue ;; esac
    [ -n "$path" ] || die "product: $name has no path"
    case $path in /*) abs=$path ;; *) abs=$root/$path ;; esac
    abs=$(cd "$abs" 2>/dev/null && pwd) || die "product: $name: no clone at $path"
    printf '%s\t%s\n' "$name" "$abs"
  done <"$root/.senior-mode/product"
}

# org_run list|tickets [state]|check: the product's repositories, their tickets, or their checks, one after another.
org_run() {
  local mode=${1:-} root repos name path out failed=0
  case "$mode" in list | tickets | check) shift ;; *) die "usage: senior-mode org list|tickets [state]|check" ;; esac
  root=$(repo_root)
  repos=$(org_repos "$root")
  while IFS=$'\t' read -r name path; do
    case $mode in
      list)
        printf '%s\t%s\t%s\n' "$name" "$(git -C "$path" symbolic-ref --quiet --short HEAD || git -C "$path" rev-parse --short HEAD 2>/dev/null || echo '?')" "$path" ;;
      tickets)
        if out=$(cd "$path" && "$SELF" ticket list "$@" 2>&1); then
          [ -z "$out" ] || awk -v n="$name" '{ print n "\t" $0 }' <<<"$out"
        else
          echo "FAIL  $name: $out"
          failed=1
        fi ;;
      check)
        if (cd "$path" && "$SELF" check) >/dev/null 2>&1; then
          echo "ok    $name"
        else
          echo "FAIL  $name (cd $path && senior-mode check)"
          failed=1
        fi ;;
    esac
  done <<<"$repos"
  return "$failed"
}
