# shellcheck shell=bash
# review: an agent in a fresh headless session, for harnesses without subagents (ADR 0035 point 5).
# The session gets the agent's instructions and the change; it is read-only where the harness allows it.

# agent_text <name>: the agent's instructions, without frontmatter. From the repository's src/, else from
# the Claude Code plugin this CLI ships in. fm_body is build.sh's.
agent_text() {
  local f
  for f in "$LIB"/../../src/*/agents/"$1".md "$LIB"/../../agents/"$1".md "$LIB"/../../../*/agents/"$1".md; do
    [ -f "$f" ] && {
      fm_body "$f"
      return
    }
  done
  die "no agent named $1 next to $SELF"
}

# headless_harness [name]: the harness to run, the one named or the first installed.
headless_harness() {
  local h
  if [ -n "${1:-}" ]; then
    command -v "$1" >/dev/null || die "$1 is not installed"
    echo "$1"
    return
  fi
  for h in claude opencode codex; do
    command -v "$h" >/dev/null && {
      echo "$h"
      return
    }
  done
  die "no harness found to run a fresh session (claude, opencode or codex)"
}

# headless_run <harness> <prompt>: one read-only session; its answer on stdout.
headless_run() {
  case "$1" in
    claude) claude -p "$2" --allowedTools "Read,Grep,Glob,Bash(git diff:*),Bash(git log:*),Bash(git show:*)" ;;
    opencode) opencode run "$2" ;;
    codex) codex exec --sandbox read-only "$2" ;;
    *) die "unknown harness $1" ;;
  esac
}

review_run() {
  local base="" harness="" agent=reviewer text prompt
  while [ $# -gt 0 ]; do
    case "$1" in
      --harness) harness=${2:-}; shift 2 ;;
      --agent) agent=${2:-}; shift 2 ;;
      -*) die "usage: senior-mode review [<base>] [--harness claude|opencode|codex] [--agent <name>]" ;;
      *) base=$1; shift ;;
    esac
  done
  [ -n "$base" ] || base=$(git merge-base HEAD "origin/$(default_branch)" 2>/dev/null) ||
    base=$(git merge-base HEAD "$(default_branch)" 2>/dev/null) || die "no base: name one (senior-mode review <base>)"
  git rev-parse --verify --quiet "$base^{commit}" >/dev/null || die "unknown base: $base"
  [ -n "$(git diff "$base"...HEAD)" ] || die "nothing to review between $base and HEAD"
  harness=$(headless_harness "$harness")
  text=$(agent_text "$agent")
  prompt="$text

## The change

Review \`git diff $base...HEAD\` in $(repo_root). Its commits:
$(git log --oneline "$base"..HEAD)

Find the spec it implements (the ticket in the commits or the branch name, docs/specs/, the linked ADRs) and the
standards this repository documents, read them, then review."
  headless_run "$harness" "$prompt"
}
