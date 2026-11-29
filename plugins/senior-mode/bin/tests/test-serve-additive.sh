#!/usr/bin/env bash
# Tests for `senior-mode serve`: the additive conflicts on the shared root files (#719, part 2 of #676). A pull request that conflicts
# with its base only in files of serve.sharedPaths is rebased by serve itself (lib/additive.sh), force-pushed with a lease on its own
# branch and requalified, with no integrator session; any other conflict, an empty sharedPaths or a merge that fails starts the
# integrator as before. Offline, with the stubs of lib/serve-fixture.sh.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here; board with no argument
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

main_commit() { git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "$1" && git -C "$repo" push -q origin main; }
# addscript <file> <name> <value>: a script of a package.json, inserted right after "build" (the same place for every side).
addscript() { sed -i "/\"build\"/a\\    \"$2\": \"$3\"," "$1"; }
# mkpkg <branch> <script> <value> [<file>]: a commit on a branch of the remote that adds a script (and appends a line to <file>).
mkpkg() {
  gitx fetch -q origin
  gitx checkout -q -B "$1" origin/main
  addscript "$scratch/package.json" "$2" "$3"
  [ -z "${4:-}" ] || echo "$1" >>"$scratch/$4"
  gitx add -A
  gitx commit -q -m "feat: script $2"
  gitx push -q -f origin "$1"
  gitx rev-parse HEAD
}
remote_sha() { git -C "$repo" ls-remote origin "refs/heads/$1" | cut -f1; }
trace=$work/git-trace
export GIT_TRACE=$trace

mkdir -p "$repo/src"
printf '{\n  "name": "app",\n  "scripts": {\n    "build": "b",\n    "last": "z"\n  }\n}\n' >"$repo/package.json"
printf 'const a = 1;\n' >"$repo/src/a.ts"
printf 'node_modules/\npackage-lock.json\n' >"$repo/.gitignore" # the install of serve_install writes them
config '{}' '{"sharedPaths": ["package.json"]}'

# AD: two tickets each add a different script to package.json; the second pull request conflicts on package.json only. serve
# rebases it itself: no integrator session, a push with --force-with-lease on its own branch only, a comment naming the file, and
# check and publish on the new head.
boardx "90:In review:S:P1 next" "91:In review:S:P1 next"
prs_reset
sha90=$(mkpkg feat/90-x lint "eslint .")
sha91=$(mkpkg feat/91-x other "o")
addscript "$repo/package.json" test "vitest"
main_commit "feat: test script"
pr 190 feat/90-x "$sha90" dirty
green "$sha90"
: >"$trace"
fresh
once || fail "AD: serve failed: $(cat "$work/out")"
grep -q '^app-' "$CLAUDE_LOG" && fail "AD: an integrator session started for an additive conflict: $(cat "$CLAUDE_LOG") $(cat "$work/out")"
new90=$(remote_sha feat/90-x)
[ "$new90" != "$sha90" ] || fail "AD: the branch was not pushed: $(cat "$work/out")"
git -C "$repo" merge-base --is-ancestor origin/main "$new90" || fail "AD: the pushed branch is not on main"
pkg=$(git -C "$repo" show "$new90:package.json")
for s in build lint test last; do grep -q "\"$s\"" <<<"$pkg" || fail "AD: the script $s is lost: $pkg"; done
jq -e . <<<"$pkg" >/dev/null || fail "AD: package.json is not valid JSON: $pkg"
grep -q 'git push -q --force-with-lease=refs/heads/feat/90-x:'"$sha90"' origin HEAD:refs/heads/feat/90-x$' "$trace" ||
  fail "AD: no lease on the pull request's own branch: $(grep ' push ' "$trace")"
[ "$(grep -c 'built-in: git push' "$trace")" = 1 ] || fail "AD: more than one push: $(grep 'built-in: git push' "$trace")"
grep -qE 'built-in: git push.*( -f | --force( |$)| refs/heads/main)' "$trace" && fail "AD: a plain force push, or a push to main: $(grep 'built-in: git push' "$trace")"
[ "$(remote_sha feat/91-x)" = "$sha91" ] || fail "AD: another branch moved"
grep 'issues/190/comments' "$GH_LOG" | grep -q 'mechanically.*package.json' || fail "AD: no comment naming the file: $(grep 'issues/190' "$GH_LOG")"
grep -q "statuses/$new90 .*context=senior-mode/ci" "$GH_LOG" || fail "AD: no check and publish on the result: $(cat "$work/out" "$state/90.check.log" 2>&1)"
[ -z "$(find "$XDG_DATA_HOME/senior-mode/worktrees" -name 'additive-*' 2>/dev/null)" ] || fail "AD: the merge worktree is left"
git -C "$repo" rev-parse --verify -q feat/90-x-r2 >/dev/null && fail "AD: an -r2 branch was made"

# AF: the same conflict plus one in src/a.ts, which is not shared: the rebase is aborted, the branch is not touched and the
# integrator starts as before.
boardx "92:In review:S:P1 next"
prs_reset
gitx fetch -q origin
gitx checkout -q -B feat/92-x origin/main
addscript "$scratch/package.json" b92 "x"
echo branch >>"$scratch/src/a.ts"
gitx add -A && gitx commit -q -m "feat: 92" && gitx push -q -f origin feat/92-x
sha92=$(gitx rev-parse HEAD)
addscript "$repo/package.json" m92 "y"
echo main >>"$repo/src/a.ts"
main_commit "feat: 92 on main"
pr 192 feat/92-x "$sha92" dirty
green "$sha92"
session 92-opus-integrator delivered pr:392
: >"$trace"
fresh
once || fail "AF: serve failed: $(cat "$work/out")"
grep -q '^app-92-r2 opus run=1 role=integrator$' "$CLAUDE_LOG" || fail "AF: no integrator session: $(cat "$CLAUDE_LOG") $(cat "$work/out")"
[ "$(remote_sha feat/92-x)" = "$sha92" ] || fail "AF: the branch was pushed"
grep -q 'built-in: git push' "$trace" && fail "AF: a push: $(grep 'built-in: git push' "$trace")"
[ -z "$(find "$XDG_DATA_HOME/senior-mode/worktrees" -name 'additive-*' 2>/dev/null)" ] || fail "AF: the merge worktree is left"
grep -q 'mechanically' "$GH_LOG" && fail "AF: a comment says it was resolved mechanically"

# AE: serve.sharedPaths empty: a conflict on package.json starts the integrator.
config '{}' '{"sharedPaths": []}'
boardx "93:In review:S:P1 next"
prs_reset
sha93=$(mkpkg feat/93-x e93 "e")
addscript "$repo/package.json" m93 "m"
main_commit "feat: 93 on main"
pr 193 feat/93-x "$sha93" dirty
green "$sha93"
session 93-opus-integrator delivered pr:393
: >"$trace"
fresh
once || fail "AE: serve failed: $(cat "$work/out")"
grep -q '^app-93-r2 opus run=1 role=integrator$' "$CLAUDE_LOG" || fail "AE: no integrator session: $(cat "$CLAUDE_LOG") $(cat "$work/out")"
[ "$(remote_sha feat/93-x)" = "$sha93" ] || fail "AE: the branch was pushed"
grep -q 'built-in: git push' "$trace" && fail "AE: serve pushed: $(grep 'built-in: git push' "$trace")"

# AM: the mechanical merge fails (the same script changed twice): the rebase is aborted, the integrator runs and the reason is logged.
config '{}' '{"sharedPaths": ["package.json"]}'
boardx "94:In review:S:P1 next"
prs_reset
sha94=$(mkpkg feat/94-x same "from-branch")
addscript "$repo/package.json" same "from-main"
main_commit "feat: 94 on main"
pr 194 feat/94-x "$sha94" dirty
green "$sha94"
session 94-opus-integrator delivered pr:394
: >"$trace"
fresh
once || fail "AM: serve failed: $(cat "$work/out")"
grep -q '^app-94-r2 opus run=1 role=integrator$' "$CLAUDE_LOG" || fail "AM: no integrator session: $(cat "$CLAUDE_LOG") $(cat "$work/out")"
grep -q '#94: .*mechanical merge.*scripts.same' "$work/out" || fail "AM: the reason is not logged: $(cat "$work/out")"
[ "$(remote_sha feat/94-x)" = "$sha94" ] || fail "AM: the branch was pushed"
grep -q 'built-in: git push' "$trace" && fail "AM: a push: $(grep 'built-in: git push' "$trace")"
[ -z "$(find "$XDG_DATA_HOME/senior-mode/worktrees" -name 'additive-*' 2>/dev/null)" ] || fail "AM: the merge worktree is left"
grep -q 'mechanically' "$GH_LOG" && fail "AM: a comment says it was resolved mechanically"

[ "$failures" -eq 0 ] && echo "serve additive: all cases pass"
exit "$failures"
