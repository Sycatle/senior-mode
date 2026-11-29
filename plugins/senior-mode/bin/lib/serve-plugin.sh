# shellcheck shell=bash
# The plugin version of serve, frozen in a snapshot (spec 373 section 6, ADR 0021, #782). An update of the
# installed plugin rewrites the script bash is reading and the files the sessions load: serve copies the plugin to
# <serve dir>/plugin/<version>-<sha>/ at start, runs from the copy and gives it to every session.

# <version>-<sha> of the plugin at $1: the version of plugin.json and the first 12 characters of a hash over every file.
serve_plugin_id() {
  local root=$1 version sha
  [ -f "$root/.claude-plugin/plugin.json" ] || return 1
  version=$(jq -r '.version // empty' "$root/.claude-plugin/plugin.json" 2>/dev/null) || version=""
  sha=$(cd "$root" && find . -type f -print0 | LC_ALL=C sort -z | xargs -r -0 sha256sum | sha256sum | cut -c1-12) || return 1
  echo "${version:-unknown}-$sha"
}

# serve_plugin_snapshot <plugin root> <serve dir>: prints the directory holding a copy of the plugin, made if it is not
# there (the same version restarted reuses it). The copy is built beside it and moved into place, so a directory that
# exists is whole. Fails, saying why, when the copy cannot be written.
serve_plugin_snapshot() {
  local root=$1 sd=$2 id dest tmp err
  id=$(serve_plugin_id "$root") || {
    echo "serve: cannot read the plugin at $root" >&2
    return 1
  }
  dest=$sd/plugin/$id
  if [ ! -f "$dest/bin/senior-mode" ]; then
    if ! err=$(mkdir -p "$sd/plugin" 2>&1) || ! tmp=$(mktemp -d "$sd/plugin/.tmp.XXXXXX" 2>&1); then
      echo "serve: cannot write the plugin snapshot in $sd/plugin: ${tmp:-$err}" >&2
      return 1
    fi
    if ! err=$(cp -a "$root/." "$tmp/" 2>&1); then
      rm -rf "$tmp"
      echo "serve: cannot copy the plugin to $dest (disk full?): $err" >&2
      return 1
    fi
    mv -T "$tmp" "$dest" 2>/dev/null || rm -rf "$tmp" # another serve may have made it first
    [ -f "$dest/bin/senior-mode" ] || {
      echo "serve: cannot move the plugin snapshot to $dest" >&2
      return 1
    }
  fi
  printf '%s\n' "$dest"
}

# The start of `senior-mode serve` (the entry point calls it before the loop): runs from a snapshot of the plugin. Already
# in one (the daemon re-executed, or started from it), it copies nothing and executes nothing. Otherwise it copies, then
# replaces this process by the copy, with SENIOR_MODE_PLUGIN_DIR (the sessions' --plugin-dir) set. A snapshot that cannot be written stops serve.
serve_plugin_enter() {
  local common sd root snap
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 0
  sd=$common/senior-mode/serve
  root=$(cd "$(dirname "$SELF")/.." && pwd)
  if [[ $root == "$sd"/plugin/* ]]; then
    export SENIOR_MODE_PLUGIN_DIR=$root
    return 0
  fi
  snap=$(serve_plugin_snapshot "$root" "$sd") || die "serve does not start without a snapshot of the plugin"
  export SENIOR_MODE_PLUGIN_DIR=$snap SENIOR_MODE_INSTALLED_DIR=$root
  exec "$snap/bin/senior-mode" serve
}

# A step of the loop, before the poll: records the running version in <serve dir>/version.
serve_step_05_plugin() {
  local root id
  root=$(cd "$(dirname "$SELF")/.." && pwd)
  [[ $root == "$SERVE_DIR"/plugin/* ]] || return 0
  id=${root##*/}
  [ "$(state_get "$SERVE_DIR/version" '.+')" = "$id" ] || state_put "$SERVE_DIR/version" "$id"
}

# The installed plugin the daemon watches: the directory it was started from (SENIOR_MODE_INSTALLED_DIR, set by
# serve_plugin_enter), or, when that is a version directory of the Claude Code plugin cache, the install path that
# installed_plugins.json names now (an update adds a directory, it does not rewrite the old one). Fails without one.
serve_plugin_installed() {
  local dir=${SENIOR_MODE_INSTALLED_DIR:-} cfg path
  [ -n "$dir" ] || return 1
  cfg=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins
  if [[ $dir == "$cfg"/cache/* ]]; then
    path=$(jq -r '[.plugins // {} | to_entries[] | select(.key | startswith("senior-mode@")) | .value[].installPath] | last // empty' \
      "$cfg/installed_plugins.json" 2>/dev/null) || path=""
    [ ! -f "$path/.claude-plugin/plugin.json" ] || dir=$path
  fi
  printf '%s\n' "$dir"
}

# The health check of a snapshot before serve runs on it (spec 373 section 6): every script parses (`bash -n`),
# `senior-mode --version` answers, and `check` is green on a scratch repository. Prints what failed and returns 1 when
# one does.
serve_plugin_health() {
  local snap=$1 f out scratch rc=0
  while IFS= read -r -d '' f; do
    out=$(bash -n "$f" 2>&1) || {
      echo "bash -n ${f#"$snap"/}: ${out//$'\n'/ }"
      return 1
    }
  done < <(find "$snap/bin" "$snap/hooks" -path '*/tests' -prune -o -type f \( -name '*.sh' -o -name senior-mode \) -print0 | LC_ALL=C sort -z)
  out=$(timeout 60 "$snap/bin/senior-mode" --version 2>&1) && [[ $out == "senior-mode "* ]] || {
    echo "senior-mode --version: ${out:-no answer}"
    return 1
  }
  scratch=$(mktemp -d) || return 0
  (
    cd "$scratch" || exit 1
    git init -q && mkdir .claude &&
      echo '{"audit": false, "checks": [{"name": "scratch", "run": "true"}]}' >.claude/senior-mode.json &&
      git add -A && git -c user.name=senior-mode -c user.email=senior-mode@localhost commit -q -m scratch &&
      out=$(timeout 120 "$snap/bin/senior-mode" check </dev/null 2>&1) || {
      echo "senior-mode check on a scratch repository: ${out//$'\n'/ }"
      exit 1
    }
  ) || rc=1
  rm -rf "$scratch"
  return "$rc"
}

# A step of the loop, before the poll: a newer installed version (another id than the running one). It is snapshotted and
# health-checked first; one that fails is alerted once (the alert names the version kept) and tried again every hour,
# silently, while the installed id is the same (<serve dir>/plugin-switch: id, retryAt). One that passes stops the
# launches and drains the sessions (serve_drain: killed after serve.grace as at a stop), then the daemon re-executes on
# the snapshot, between tickets. The same id installed: nothing happens.
serve_step_06_plugin_switch() {
  local root id inst new now snap why state seen=""
  root=$(cd "$(dirname "$SELF")/.." && pwd)
  [[ $root == "$SERVE_DIR"/plugin/* ]] || return 0
  inst=$(serve_plugin_installed) || return 0
  new=$(serve_plugin_id "$inst") || return 0
  id=${root##*/}
  if [ "$new" = "$id" ]; then
    rm -f "$SERVE_DIR/plugin-switch"
    return 0
  fi
  now=$(serve_now)
  if state=$(state_json "$SERVE_DIR/plugin-switch") && [ "$(jq -r '.id // empty' <<<"$state")" = "$new" ]; then
    seen=$new
    [ "$now" -ge "$(jq -r '.retryAt // 0' <<<"$state")" ] || return 0
  fi
  if ! snap=$(serve_plugin_snapshot "$inst" "$SERVE_DIR" 2>&1) || ! why=$(serve_plugin_health "$snap"); then
    why=${why:-$snap}
    [ -z "${snap:-}" ] || [ ! -d "$snap" ] || rm -rf "$snap"
    jq -nc --arg id "$new" --argjson at "$((now + 3600))" '{id: $id, retryAt: $at}' | state_write "$SERVE_DIR/plugin-switch"
    echo "serve: plugin $new fails its health check ($why); keeping $id, trying again in an hour" >&2
    [ -n "$seen" ] || notify environment "" "serve keeps running the plugin $id: the installed version $new failed its health check ($why); trying again in an hour"
    return 0
  fi
  echo "serve: plugin $new installed, no more launches; waiting for the sessions, then switching from $id"
  SERVE_SWITCH=true
  [ ${#running[@]} -eq 0 ] || serve_drain
  SERVE_SWITCH=false
  [ "$SERVE_TERM" = false ] && [ "$(serve_plugin_id "$inst")" = "$new" ] || return 0
  rm -f "$SERVE_DIR/plugin-switch" "$SERVE_DIR/serve.pid" "$SERVE_DIR/token" "$SERVE_DIR/gh-down"
  SENIOR_MODE_PLUGIN_DIR=$snap exec "$snap/bin/senior-mode" serve
}
