# shellcheck shell=bash
# Shared helpers. Definitions only: the entry point runs the commands.

VERSION=0.9.0 # x-release-please-version

die() {
  echo "senior-mode: $*" >&2
  exit 1
}

# The root of the git repository the command runs in, or the current directory outside one.
repo_root() {
  git rev-parse --show-toplevel 2>/dev/null || pwd
}
