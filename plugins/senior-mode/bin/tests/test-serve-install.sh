#!/usr/bin/env bash
# Tests for `senior-mode serve --install` and `--uninstall` (#571): one systemd user unit per clone,
# senior-mode-serve@<clone name>.service. Offline: systemctl is the stub of lib/serve-fixture.sh, which logs its calls to $SYS_LOG;
# nothing here reaches the real systemctl.
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

units=$XDG_CONFIG_HOME/systemd/user
legacy=$units/senior-mode-serve.service
install() { (cd "$1" && "$cli" serve --install) >"$work/out" 2>&1; }
uninstall() { (cd "$1" && "$cli" serve --uninstall) >"$work/out" 2>&1; }
# clone <path>: a second clone with the project's config.
clone() {
  mkdir -p "$1/.claude"
  git init -q -b main "$1"
  cp "$repo/.claude/senior-mode.json" "$1/.claude/"
}

config '{}' '{"grace": 120}'
api=$work/api
clone "$api"

# A: two clones, app and api, each get their own unit; neither run refuses the other.
: >"$SYS_LOG"
install "$repo" || fail "A: install in app failed: $(cat "$work/out")"
install "$api" || fail "A: install in api failed, the first took the machine: $(cat "$work/out")"
[ -f "$units/senior-mode-serve@app.service" ] || fail "A: no unit for app: $(ls "$units")"
[ -f "$units/senior-mode-serve@api.service" ] || fail "A: no unit for api: $(ls "$units")"
grep -qx "WorkingDirectory=$repo" "$units/senior-mode-serve@app.service" || fail "A: the app unit does not run in app"
grep -qx "WorkingDirectory=$api" "$units/senior-mode-serve@api.service" || fail "A: the api unit does not run in api"
grep -qx -- '--user enable --now senior-mode-serve@app.service' "$SYS_LOG" || fail "A: app not enabled: $(cat "$SYS_LOG")"
grep -qx -- '--user enable --now senior-mode-serve@api.service' "$SYS_LOG" || fail "A: api not enabled: $(cat "$SYS_LOG")"
[ ! -e "$legacy" ] || fail "A: the machine-wide unit was written"
grep -q '^EnvironmentFile=' "$units/senior-mode-serve@app.service" && fail "A: an EnvironmentFile without serve.envFiles"
install "$repo" || fail "A: a second install in app failed: $(cat "$work/out")"

# B: a machine-wide unit that serves this clone is replaced; one that serves another clone is left alone.
rm -f "$units"/senior-mode-serve@*
printf '[Service]\nWorkingDirectory=%s\n' "$repo" >"$legacy"
: >"$SYS_LOG"
install "$repo" || fail "B: install failed: $(cat "$work/out")"
[ -f "$units/senior-mode-serve@app.service" ] || fail "B: the instance unit is not written"
[ ! -e "$legacy" ] || fail "B: the old unit is still there"
grep -qx -- '--user disable --now senior-mode-serve.service' "$SYS_LOG" || fail "B: the old unit is not disabled: $(cat "$SYS_LOG")"
grep -q 'replaced' "$work/out" || fail "B: the replacement is not said: $(cat "$work/out")"
printf '[Service]\nWorkingDirectory=%s\n' "$api" >"$legacy"
: >"$SYS_LOG"
install "$repo" || fail "B: install failed next to another clone's old unit: $(cat "$work/out")"
[ -f "$legacy" ] || fail "B: an old unit that serves another clone was removed"
grep -q 'senior-mode-serve.service' "$SYS_LOG" && fail "B: the other clone's old unit was touched: $(cat "$SYS_LOG")"
grep -q 'replaced' "$work/out" && fail "B: a replacement is said for another clone's unit: $(cat "$work/out")"
rm -f "$legacy"

# C: an instance unit of the same name that serves another clone is a conflict: nothing is written, nothing is run.
rm -f "$units"/senior-mode-serve@*
other=$work/elsewhere/app
clone "$other"
install "$repo" || fail "C: install failed: $(cat "$work/out")"
printf '[Service]\nWorkingDirectory=%s\n' "$repo" >"$legacy"
sum=$(cksum <"$units/senior-mode-serve@app.service")
: >"$SYS_LOG"
install "$other" && fail "C: a clone with the same name took the unit"
grep -q "already serves $repo" "$work/out" || fail "C: the conflict is not said: $(cat "$work/out")"
[ "$(cksum <"$units/senior-mode-serve@app.service")" = "$sum" ] || fail "C: the unit was rewritten"
[ -z "$(grep -v show-environment "$SYS_LOG")" ] || fail "C: systemctl changed something on a refused install: $(cat "$SYS_LOG")"
[ -f "$legacy" ] || fail "C: a refused install touched the old unit"
rm -f "$legacy"

# D: --uninstall removes the unit of this clone only; with nothing installed it says so.
rm -f "$units"/senior-mode-serve@*
install "$repo" || fail "D: install failed: $(cat "$work/out")"
install "$api" || fail "D: install failed: $(cat "$work/out")"
sum=$(cksum <"$units/senior-mode-serve@api.service")
: >"$SYS_LOG"
uninstall "$repo" || fail "D: uninstall failed: $(cat "$work/out")"
[ ! -e "$units/senior-mode-serve@app.service" ] || fail "D: the unit of app is still there"
[ "$(cksum <"$units/senior-mode-serve@api.service")" = "$sum" ] || fail "D: the unit of api was touched"
grep -qx -- '--user disable --now senior-mode-serve@app.service' "$SYS_LOG" || fail "D: app not disabled: $(cat "$SYS_LOG")"
grep -q 'senior-mode-serve@api' "$SYS_LOG" && fail "D: api was disabled too: $(cat "$SYS_LOG")"
uninstall "$repo" || fail "D: second uninstall failed: $(cat "$work/out")"
grep -q 'Nothing installed' "$work/out" || fail "D: nothing installed is not said: $(cat "$work/out")"
# An old unit that serves this clone goes with it, so a daemon is not left behind; another clone's stays.
printf '[Service]\nWorkingDirectory=%s\n' "$repo" >"$legacy"
uninstall "$repo" || fail "D: uninstall of the old unit failed: $(cat "$work/out")"
[ ! -e "$legacy" ] || fail "D: the old unit of this clone is still there"
printf '[Service]\nWorkingDirectory=%s\n' "$api" >"$legacy"
uninstall "$repo" || fail "D: uninstall failed: $(cat "$work/out")"
[ -f "$legacy" ] || fail "D: the old unit of another clone was removed"
grep -q 'Nothing installed' "$work/out" || fail "D: nothing installed is not said next to another clone's old unit: $(cat "$work/out")"
rm -f "$legacy"

# E: serve.envFiles, a list of paths: one EnvironmentFile=- line each, ~ expanded; `config validate` refuses a non-list.
config '{}' '{"envFiles": ["~/.config/senior-mode/proxy.env", "/etc/senior-mode/token.env"]}'
install "$repo" || fail "E: install failed: $(cat "$work/out")"
unit=$units/senior-mode-serve@app.service
grep -qx "EnvironmentFile=-$HOME/.config/senior-mode/proxy.env" "$unit" || fail "E: no line for the first file: $(cat "$unit")"
grep -qx 'EnvironmentFile=-/etc/senior-mode/token.env' "$unit" || fail "E: no line for the second file: $(cat "$unit")"
(cd "$repo" && "$cli" config validate) >"$work/out" 2>&1 || fail "E: a list of paths was refused: $(cat "$work/out")"
config '{}' '{"envFiles": "~/.config/senior-mode/proxy.env"}'
(cd "$repo" && "$cli" config validate) >"$work/out" 2>&1 && fail "E: a string passed"
grep -q '^error: serve.envFiles: expected array' "$work/out" || fail "E: the key is not named: $(cat "$work/out")"

[ "$failures" -eq 0 ] && echo "serve install: all cases pass"
exit "$failures"
