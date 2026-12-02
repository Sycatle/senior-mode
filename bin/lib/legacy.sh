# shellcheck shell=bash
# The mechanical side of senior-legacy (ADR 0035 point 8): where an inherited codebase hurts, and metrics that may
# only get better. Its skill lives in src/senior-legacy.
#
# .senior-mode/ratchet, one metric per line: <name> <TAB> <command printing a number> [<TAB> up]
#   The last number the command prints is the value; lower is better, unless the third field is `up`.
# .senior-mode/ratchet-baseline, written by `ratchet update`: <name> <TAB> <value>. Committed, so a value that gets
#   worse is refused by `senior-mode check`, and lowering the bar is an edit a reviewer sees.

# hotspots_run [--since <date>] [-n <count>]: the files changed most often, with their size. Churn on a large file is
# where bugs and slow changes concentrate: the first place to characterize and to simplify.
hotspots_run() {
  local since="12 months ago" count=15 root
  while [ $# -gt 0 ]; do
    case $1 in
      --since) since=${2:?--since needs a date}; shift 2 ;;
      -n) count=${2:?-n needs a number}; shift 2 ;;
      *) die "usage: senior-mode hotspots [--since <date>] [-n <count>]" ;;
    esac
  done
  root=$(repo_root)
  printf '%-8s %-8s %s\n' changes lines file
  git -C "$root" log --since="$since" --no-merges --name-only --format= -- . |
    grep -v '^$' | sort | uniq -c | sort -rn |
    while read -r n f; do
      [ -f "$root/$f" ] || continue
      printf '%-8s %-8s %s\n' "$n" "$(wc -l <"$root/$f" | tr -d ' ')" "$f"
    done | head -n "$count"
}

# ratchet_value <root> <command>: the last number the command prints; empty when it fails or prints none.
ratchet_value() {
  local out
  out=$(cd "$1" && bash -c "$2" </dev/null 2>&1) || return 0
  grep -oE -- '-?[0-9]+(\.[0-9]+)?' <<<"$out" | tail -1
}

# ratchet_worse <dir> <old> <new>: whether new is worse than old.
ratchet_worse() {
  if [ "$1" = up ]; then awk -v o="$2" -v n="$3" 'BEGIN { exit !(n < o) }'
  else awk -v o="$2" -v n="$3" 'BEGIN { exit !(n > o) }'; fi
}

ratchet_run() {
  local mode=${1:-} root file base name cmd dir value old failed=0 tmp
  case "$mode" in check | update) ;; *) die "usage: senior-mode ratchet check|update" ;; esac
  root=$(repo_root)
  file=$root/.senior-mode/ratchet base=$root/.senior-mode/ratchet-baseline
  [ -f "$file" ] || die "no .senior-mode/ratchet: list the metrics that may only get better"
  [ -f "$base" ] || : >"$base"
  tmp=$(mktemp)
  while IFS=$'\t' read -r name cmd dir; do
    case $name in "" | "#"*) continue ;; esac
    value=$(ratchet_value "$root" "$cmd")
    old=$(awk -F'\t' -v n="$name" '$1 == n { print $2 }' "$base")
    if [ -z "$value" ]; then
      echo "FAIL  $name: \`$cmd\` failed or printed no number"
      failed=1
      [ -n "$old" ] && printf '%s\t%s\n' "$name" "$old" >>"$tmp"
    elif [ -z "$old" ]; then
      if [ "$mode" = update ]; then echo "lock  $name: $value"; printf '%s\t%s\n' "$name" "$value" >>"$tmp"
      else echo "FAIL  $name: no baseline (senior-mode ratchet update)"; failed=1; fi
    elif ratchet_worse "$dir" "$old" "$value"; then
      echo "FAIL  $name: $value, worse than $old"
      failed=1
      printf '%s\t%s\n' "$name" "$old" >>"$tmp"
    elif [ "$value" = "$old" ]; then
      echo "ok    $name: $value"
      printf '%s\t%s\n' "$name" "$old" >>"$tmp"
    elif [ "$mode" = update ]; then
      echo "lock  $name: $value (was $old)"
      printf '%s\t%s\n' "$name" "$value" >>"$tmp"
    else
      echo "ok    $name: $value, better than $old (senior-mode ratchet update locks it)"
      printf '%s\t%s\n' "$name" "$old" >>"$tmp"
    fi
  done <"$file"
  [ "$mode" = update ] && cp "$tmp" "$base"
  rm -f "$tmp"
  return "$failed"
}
