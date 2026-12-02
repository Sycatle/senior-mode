# shellcheck shell=bash
# The non-negotiable guards (ADR 0035 point 12): no secret committed, no direct push to the default
# branch, the commit format. Git hooks hold them in every harness and for a human; `guard bash` lets a
# harness with hooks refuse the command before it runs. Nothing else blocks.

COMMIT_TYPES='feat|fix|docs|refactor|test|chore|ci|build|perf|style|revert'

# default_branch [remote]: the remote's HEAD branch, else main or master, else main.
default_branch() {
  local remote=${1:-origin} ref
  ref=$(git symbolic-ref --quiet --short "refs/remotes/$remote/HEAD" 2>/dev/null) && {
    echo "${ref#"$remote"/}"
    return
  }
  git show-ref --verify --quiet refs/heads/master && ! git show-ref --verify --quiet refs/heads/main && {
    echo master
    return
  }
  echo main
}

# commit_subject_ok <subject>
commit_subject_ok() {
  [[ $1 =~ ^($COMMIT_TYPES)(\([A-Za-z0-9._/-]+\))?!?:\ .+ ]] || [[ $1 =~ ^(Merge|Revert\ |fixup!|squash!|amend!) ]]
}

hook_commit_msg() {
  local subject
  subject=$(grep -v '^#' "$1" | grep -m1 -v '^[[:space:]]*$') || subject=
  commit_subject_ok "$subject" && return 0
  cat >&2 <<EOF
senior-mode: the commit subject is not a Conventional Commit:
  $subject
Write it as <type>(<scope>)?: <what>, with a type among ${COMMIT_TYPES//|/, }.
The body says why.
EOF
  return 1
}

# hook_pre_push <remote>: refs on stdin, as git gives them.
hook_pre_push() {
  local remote=${1:-origin} default _lref lsha rref _rsha
  default=$(default_branch "$remote")
  while read -r _lref lsha rref _rsha; do
    [ "$rref" = "refs/heads/$default" ] || continue
    [[ $lsha =~ ^0+$ ]] && continue
    echo "senior-mode: no direct push to $default; push a branch and open a pull request." >&2
    return 1
  done
  return 0
}

# secret_scan_staged: the lines the commit adds, against bin/lib/secret-patterns. Prints file:line: kind,
# never the value.
secret_scan_staged() {
  local added kind mode re line text value found=0 flags
  added=$(git -c core.quotePath=false diff --cached -U0 --no-color --no-ext-diff --no-renames --no-prefix |
    awk '/^diff / { h = 1; next } h && /^\+\+\+ / { f = substr($0, 5); next }
      /^@@ / { h = 0; if (match($0, /\+[0-9]+/)) n = substr($0, RSTART + 1, RLENGTH - 1) + 0; next }
      !h && /^\+/ { print f ":" n ":" substr($0, 2); n++ }' | grep -v 'senior-mode: allow-secret') || true
  [ -n "$added" ] || return 0
  while IFS=$'\t' read -r kind mode re; do
    case $kind in "" | "#"*) continue ;; esac
    flags=-E
    [ "$mode" = assign ] && flags=-iE
    while IFS= read -r line; do
      text=${line#*:}
      text=${text#*:}
      [ "$mode" = token ] || secret_value_real "$mode" "$re" "$text" || continue
      echo "secret: ${line%%:*}:$(cut -d: -f2 <<<"$line"): $kind" >&2
      found=1
    done < <(grep "$flags" -- "^[^:]*:[0-9]+:.*$re" <<<"$added" || true)
  done <"$LIB/secret-patterns"
  [ "$found" -eq 0 ] && return 0
  echo "senior-mode: the commit adds a secret. Move it to the environment or a secret store; a false positive takes \`senior-mode: allow-secret\` on its line." >&2
  return 1
}

# secret_value_real <mode> <regex> <line>: whether an assignment or a credentialed URL holds a real value
# rather than a placeholder, a template or a reference.
secret_value_real() {
  local mode=$1 re=$2 text=$3 value lower
  shopt -s nocasematch
  [[ $text =~ $re ]] || {
    shopt -u nocasematch
    return 1
  }
  shopt -u nocasematch
  value=${BASH_REMATCH[0]}
  if [ "$mode" = assign ]; then
    value=$(sed -E 's/^[^:=]*[:=][[:space:]]*["'"'"']?//' <<<"$value")
    [[ $value =~ [0-9] && $value =~ [A-Za-z] ]] || return 1
    [[ $value =~ ^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)+$ ]] && return 1
  else
    value=${value#*://}
    value=${value#*:}
    value=${value%%@*}
    [[ $value =~ ^[\$\{\<%*] || $value =~ ^[0-9]+$ ]] && return 1
  fi
  lower=${value,,}
  [[ $lower =~ example|changeme|changeit|placeholder|your|dummy|sample|xxxx|^pass(word|wd)?$|^secret$|^test ]] && return 1
  return 0
}

hook_run() {
  local name=${1:-}
  shift || true
  case "$name" in
    commit-msg) hook_commit_msg "$@" ;;
    pre-push) hook_pre_push "$@" ;;
    pre-commit) secret_scan_staged ;;
    *) die "usage: senior-mode hook commit-msg|pre-commit|pre-push" ;;
  esac
}

# guard_command <command>: exit 2 and a reason on stderr when a shell command breaks a guard.
guard_command() {
  local cmd=$1 seg words default branch i arg
  default=$(default_branch)
  branch=$(git branch --show-current 2>/dev/null) || branch=
  while IFS= read -r seg; do
    read -ra words <<<"$seg"
    i=0
    while [ "$i" -lt "${#words[@]}" ] && [ "${words[$i]}" != git ]; do i=$((i + 1)); done
    [ "$i" -lt "${#words[@]}" ] || continue
    case "${words[*]:$i}" in
      "git commit"* | "git push"* | "git merge"* | "git rebase"*)
        for arg in "${words[@]:$((i + 2))}"; do
          if [ "$arg" = --no-verify ] || { [ "${words[$((i + 1))]}" = commit ] && [ "$arg" = -n ]; }; then
            echo "senior-mode: --no-verify skips the guards (secrets, commit format, default branch). Fix what they report instead." >&2
            return 2
          fi
        done
        ;;
    esac
    [ "${words[$((i + 1))]:-}" = push ] || continue
    local refs=()
    for arg in "${words[@]:$((i + 2))}"; do
      case "$arg" in -*) ;; *) refs+=("$arg") ;; esac
    done
    if [ "${#refs[@]}" -le 1 ]; then
      [ "$branch" = "$default" ] || continue
    else
      local hit=0 r
      for r in "${refs[@]:1}"; do
        case "$r" in "$default" | *":$default" | *":refs/heads/$default" | "+$default") hit=1 ;;
          HEAD) [ "$branch" = "$default" ] && hit=1 ;; esac
      done
      [ "$hit" -eq 1 ] || continue
    fi
    echo "senior-mode: no direct push to $default; push a branch and open a pull request." >&2
    return 2
  done < <(sed -E 's/(\&\&|\|\||;|\|)/\n/g' <<<"$cmd")
  return 0
}

# guard_run bash [--command <command>]: the command from the argument, else from a Claude Code
# PreToolUse payload on stdin (tool_input.command). Exit 2 blocks, as Claude Code expects.
guard_run() {
  local cmd
  [ "${1:-}" = bash ] || die "usage: senior-mode guard bash [--command <command>]"
  if [ "${2:-}" = --command ]; then
    cmd=${3:-}
  else
    cmd=$(jq -r '.tool_input.command // empty' 2>/dev/null) || cmd=
  fi
  [ -n "$cmd" ] || return 0
  guard_command "$cmd"
}

# setup_hooks: the git hooks of the repository, as stubs that call this CLI.
setup_hooks() {
  local dir name file
  git rev-parse --git-dir >/dev/null 2>&1 || die "setup: not in a git repository"
  dir=$(git rev-parse --git-path hooks)
  mkdir -p "$dir"
  for name in commit-msg pre-commit pre-push; do
    file=$dir/$name
    if [ -e "$file" ] && ! grep -q '^# senior-mode hook' "$file"; then
      echo "skip  $file (a hook that is not senior-mode's; call \`senior-mode hook $name\` from it)"
      continue
    fi
    cat >"$file" <<EOF
#!/bin/sh
# senior-mode hook, written by \`senior-mode setup\`.
sm='$SELF'
[ -x "\$sm" ] || sm=\$(command -v senior-mode) || { echo "senior-mode not found: the $name guard did not run" >&2; exit 0; }
exec "\$sm" hook $name "\$@"
EOF
    chmod +x "$file"
    echo "hook  $file"
  done
}

setup_run() {
  [ $# -eq 0 ] || die "usage: senior-mode setup"
  setup_hooks
}
