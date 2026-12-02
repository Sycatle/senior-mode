# shellcheck shell=bash
# install: link the generated packages into a harness's config (ADR 0036 point 6).
# Claude Code installs from the marketplace instead (/plugin marketplace add Sycatle/senior-mode).
#
#   opencode   skills, agent, command, plugins of dist/opencode/*   into ~/.config/opencode, or ./.opencode with --project
#   codex      skills of dist/codex/*                       into ~/.codex/skills, or ./.codex/skills with --project
#
#   both       the CLI itself into ~/.local/bin (or $XDG_BIN_HOME): the skills call `senior-mode`, and only
#              Claude Code puts a plugin's bin/ on the PATH.
#
# Each entry is a symlink, so a git pull of the repository updates it. An existing entry that is not a
# symlink is never replaced.

# install_link <target> <link>
install_link() {
  local target=$1 link=$2
  if [ -e "$link" ] && [ ! -L "$link" ]; then
    echo "skip  $link (exists and is not a link)"
    return 0
  fi
  mkdir -p "$(dirname "$link")"
  ln -sfn "$target" "$link"
  echo "link  $link"
}

# install_cli <root>: the CLI on the PATH, as a link to this checkout's bin/senior-mode.
install_cli() {
  local bin=${XDG_BIN_HOME:-$HOME/.local/bin}
  install_link "$1/bin/senior-mode" "$bin/senior-mode"
  case ":$PATH:" in
    *":$bin:"*) ;;
    *) echo "note  $bin is not on your PATH: add it, so the skills find senior-mode" ;;
  esac
}

install_run() {
  local harness=${1:-} scope=user root dest pkg kind item
  [ "${2:-}" = --project ] && scope=project
  [ $# -le 2 ] && { [ $# -lt 2 ] || [ "$scope" = project ]; } || die "usage: senior-mode install opencode|codex [--project]"
  root=$(cd "$LIB/../.." && pwd)
  case "$harness" in
    opencode)
      dest=${XDG_CONFIG_HOME:-$HOME/.config}/opencode
      [ "$scope" = project ] && dest=$PWD/.opencode
      for pkg in "$root"/dist/opencode/*/; do
        for kind in skills agent command plugins; do
          for item in "$pkg$kind"/*; do
            [ -e "$item" ] && install_link "$item" "$dest/$kind/$(basename "$item")"
          done
        done
      done
      ;;
    codex)
      dest=${CODEX_HOME:-$HOME/.codex}/skills
      [ "$scope" = project ] && dest=$PWD/.codex/skills
      for item in "$root"/dist/codex/*/skills/*; do
        [ -e "$item" ] && install_link "$item" "$dest/$(basename "$item")"
      done
      ;;
    *) die "usage: senior-mode install opencode|codex [--project]" ;;
  esac
  install_cli "$root"
  return 0
}
