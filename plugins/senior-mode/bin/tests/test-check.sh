#!/usr/bin/env bash
# Tests for `senior-mode check` and `senior-mode publish`. Offline: gh is a stub that logs its arguments.
set -u
cli=$(cd "$(dirname "$0")/.." && pwd)/senior-mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

mkdir -p "$work/stub"
# The stub answers the pull request lookup (ASSOC), the board query of an issue (ITEM) and the combined
# status (STATUS) from files in $FIX; anything else it only logs.
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_LOG"
case "$*" in
  "api graphql --input -")
    q=$(cat)
    if grep -q closingIssuesReferences <<<"$q"; then cat "$FIX/assoc" 2>/dev/null || exit 1
    elif grep -q 'c0: object(oid:' <<<"$q"; then
      # The spec drift (#331): no commit belongs to a pull request, unless $FIX/spec-pr-body is set (every commit does).
      jq -r .query <<<"$q" | grep -oE 'c[0-9]+: ' | jq -nRc --arg b "$(cat "$FIX/spec-pr-body" 2>/dev/null)" '[inputs | rtrimstr(": ")]
        | map({key: ., value: {associatedPullRequests: {nodes: (if $b == "" then [] else [{number: 5, state: "MERGED", body: $b}] end)}}})
        | from_entries | {data: {repository: .}}'
    else cat "$FIX/item" 2>/dev/null || exit 1; fi ;;
  "api repos/acme/app/commits/"*"/status --jq "*) all=$*; jq -r "${all#*--jq }" "$FIX/status" 2>/dev/null || true ;;
  "api repos/acme/app/commits/"*"/pulls --jq "*) echo 12 ;;
  # The tickets `check` files for a slow check (#480): kept in $FIX/issues.json when the test made it.
  "issue list"*) [ ! -f "$FIX/issues.json" ] || cat "$FIX/issues.json" ;;
  "issue create"*)
    [ -f "$FIX/issues.json" ] || exit 0
    n=$(jq '[42, (.[].number + 1)] | max' "$FIX/issues.json")
    jq --argjson n "$n" --arg t "$(grep -oE -- '--title .* --body-file' <<<"$*" | sed -E 's/^--title //; s/ --body-file$//')" \
      --rawfile b "$(sed -E 's/.*--body-file ([^ ]*).*/\1/' <<<"$*")" '. + [{number: $n, title: $t, body: $b, labels: []}]' \
      "$FIX/issues.json" >"$FIX/i" && mv "$FIX/i" "$FIX/issues.json"
    echo "https://github.com/acme/app/issues/$n" ;;
  "api repos/acme/app/issues/"*"/labels -f labels[]="*) echo '[]' ;;
  "project item-add"*) echo ITEM ;;
esac
STUB
chmod +x "$work/stub/gh"
mkdir -p "$work/fix"
export PATH="$work/stub:$PATH" GH_LOG="$work/gh.log" FIX="$work/fix"

repo="$work/repo"
git init -q "$repo"
git -C "$repo" remote add origin https://github.com/acme/app.git
mkdir -p "$repo/.claude"
config() {
  printf '%s\n' "$1" >"$repo/.claude/senior-mode.json"
  git -C "$repo" add -A
  git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: config" --allow-empty
}
run() { (cd "$repo" && "$cli" "$@") >"$work/out" 2>&1; }
sha() { git -C "$repo" rev-parse HEAD; }

config '{"checks":[]}'
run check && fail "check passes with no checks configured"
grep -q setup "$work/out" || fail "no-checks message does not mention setup"

config '{"checks":[{"name":"lint","run":"true"},{"name":"tests","run":"echo all good"}]}'
run check || fail "check fails although every check passes: $(cat "$work/out")"
grep -q "7/7 checks passed" "$work/out" || fail "summary missing: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "publish fails after a passing check: $(cat "$work/out")"
grep -q -- "api repos/acme/app/statuses/$(sha) -f state=success -f context=senior-mode/ci -f description=7/7 checks passed" "$GH_LOG" ||
  fail "success status not published as expected: $(cat "$GH_LOG")"

# The mount points of the Claude Code sandbox (#640) are not uncommitted changes; a file of the same name with
# content is, and so is any other untracked file.
: >"$repo/.mcp.json"
mkdir -p "$repo/.claude/skills"
: >"$repo/.claude/skills/.keep"
: >"$repo/.bashrc"
run check || fail "check fails with the sandbox mount points in the tree: $(cat "$work/out")"
grep -q "uncommitted changes" "$work/out" && fail "a sandbox mount point counts as an uncommitted change: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "the result is not recorded with the mount points in the tree: $(cat "$work/out")"
grep -q -- "-f state=success -f context=senior-mode/ci" "$GH_LOG" || fail "no status published with the mount points in the tree: $(cat "$GH_LOG")"
echo '{"mcpServers":{}}' >"$repo/.mcp.json"
run check || fail "check: $(cat "$work/out")"
grep -q "uncommitted changes" "$work/out" || fail "an .mcp.json with content is not an uncommitted change: $(cat "$work/out")"
rm "$repo/.mcp.json"
echo x >"$repo/.claude/skills/real.md"
run check || fail "check: $(cat "$work/out")"
grep -q "uncommitted changes" "$work/out" || fail "a skill in .claude/skills is not an uncommitted change: $(cat "$work/out")"
rm -r "$repo/.claude/skills" "$repo/.bashrc"
echo x >"$repo/other.txt"
run check || fail "check: $(cat "$work/out")"
grep -q "uncommitted changes" "$work/out" || fail "an untracked file is not an uncommitted change: $(cat "$work/out")"
rm "$repo/other.txt"

config '{"checks":[{"name":"lint","run":"true"},{"name":"tests","run":"echo boom; exit 3"}]}'
run check && fail "check passes although a check fails"
grep -q "FAIL  tests" "$work/out" || fail "failing check not named: $(cat "$work/out")"
grep -q boom "$work/out" || fail "failing check output not shown: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "publish fails after a failing check: $(cat "$work/out")"
grep -q -- "-f state=failure -f context=senior-mode/ci -f description=failed: tests" "$GH_LOG" ||
  fail "failure status not published as expected: $(cat "$GH_LOG")"

# A check that has nothing to do says why on its first line ("skipped: <reason>"): it passes, and the
# reason is shown instead of a bare ok.
config '{"checks":[{"name":"lint db","run":"echo \"skipped: tool not installed\""},{"name":"tests","run":"true"}]}'
run check || fail "a skipped check fails the run: $(cat "$work/out")"
grep -q "^skip  lint db: tool not installed ([0-9.]*s)$" "$work/out" || fail "skip reason not shown: $(cat "$work/out")"
grep -q "^ok    tests ([0-9.]*s)$" "$work/out" || fail "the other check lost its ok: $(cat "$work/out")"
grep -q "7/7 checks passed" "$work/out" || fail "a skipped check is not counted as passed: $(cat "$work/out")"

# docs/vision.md (#342): no file, nothing reported; with one, `## Goals` with entries G1, G2... and `## Non-goals`
# are required and the file stays within vision.maxLines (default 100).
vision() { mkdir -p "$repo/docs" && printf '%s\n' "$@" >"$repo/docs/vision.md"; }
config '{"checks":[{"name":"tests","run":"true"}]}'
run check || fail "check fails with no vision file: $(cat "$work/out")"
grep -q "vision" "$work/out" && fail "vision reported with no file: $(cat "$work/out")"
vision '# Vision' '' '## Goals' '' '- G1: people can log in' '- **G2** people can pay' '' '## Non-goals' '' '- No mobile app' '' '## Constraints' '' '- EU hosting'
run check || fail "check fails on a valid vision: $(cat "$work/out")"
grep -q "^ok    vision" "$work/out" || fail "valid vision not reported ok: $(cat "$work/out")"
grep -q "7/7 checks passed" "$work/out" || fail "vision not counted: $(cat "$work/out")"
vision '# Vision' '' '## Goals' '' '- G1: people can log in'
run check && fail "check passes without ## Non-goals"
grep -q "FAIL  vision" "$work/out" || fail "vision failure not reported: $(cat "$work/out")"
grep -q "## Non-goals" "$work/out" || fail "missing Non-goals not named: $(cat "$work/out")"
vision '# Vision' '' '## Non-goals' '' '- No mobile app'
run check && fail "check passes without ## Goals"
grep -q "## Goals" "$work/out" || fail "missing Goals not named: $(cat "$work/out")"
vision '# Vision' '' '## Goals' '' '- people can log in' '' '## Non-goals' '' '- No mobile app'
run check && fail "check passes with a goal that has no id"
grep -q "G1" "$work/out" || fail "goal ids not asked for: $(cat "$work/out")"
vision '# Vision' '' '## Goals' '' '- G1: a' '- G1: b' '' '## Non-goals' '' '- No mobile app'
run check && fail "check passes with a duplicate goal id"
grep -q "G1.*twice\|twice.*G1" "$work/out" || fail "duplicate id not named: $(cat "$work/out")"
vision '# Vision' '' '## Goals' '' '- G1: a' '' '## Non-goals' '' '- b' '' '' '' '' '' '' ''
config '{"checks":[{"name":"tests","run":"true"}],"vision":{"maxLines":10}}'
run check && fail "check passes with a vision over vision.maxLines"
grep -q "16 lines.*(10)" "$work/out" || fail "line limit not reported: $(cat "$work/out")"
config '{"checks":[{"name":"tests","run":"true"}],"vision":{"maxLines":16}}'
run check || fail "a vision of exactly vision.maxLines fails: $(cat "$work/out")"
config '{"checks":[{"name":"tests","run":"true"}],"vision":{"maxLines":"many"}}'
run check && fail "check passes with a vision.maxLines that is no number"
rm -rf "$repo/docs"
config '{"checks":[{"name":"tests","run":"true"}]}'

# This repository's own docs/vision.md (#837): a draft that passes the check and is marked as a draft.
root=$(cd "$(dirname "$0")/../../../.." && pwd)
(cd "$root" && "$cli" vision-check) >"$work/out" 2>&1 || fail "docs/vision.md of this repository fails vision-check: $(cat "$work/out")"
grep -q "^Status: draft (agent, 2026-11-27), owner validation pending$" "$root/docs/vision.md" || fail "docs/vision.md has no draft Status line"

# Git exports GIT_DIR to hooks, absolute in a linked worktree: a check must not inherit it, or a
# test that runs git on a fixture writes into this repository.
config '{"checks":[{"name":"env","run":"env | grep -E \"^GIT_(DIR|WORK_TREE|INDEX_FILE)=\" && exit 1; true"}]}'
(cd "$repo" && GIT_DIR="$repo/.git" GIT_WORK_TREE="$repo" GIT_INDEX_FILE="$repo/.git/index" "$cli" check) \
  >"$work/out" 2>&1 || fail "a check sees git's hook environment: $(cat "$work/out")"

# senior-mode/security (ADR 0015): success "not required" unless a protected zone of the base branch is
# touched or a closing ticket is L; then pending, never success, and never a downgrade of a verdict.
git -C "$repo" branch -M main
# A local origin whose path ends like a GitHub URL, so the slug reads acme/app.
origin="$work/github.com/acme/app.git"
git init -q --bare "$origin"
git -C "$repo" remote set-url origin "$origin"
git -C "$repo" push -q origin main
git -C "$repo" checkout -q -b feat/9-x
sec() { grep -- "context=senior-mode/security" "$GH_LOG" | sed 's/.* -f state=\([a-z]*\) .*description=\(.*\)$/\1 \2/'; }
assoc() { # numbers of the issues the open pull request closes
  jq -nc --argjson n "[$1]" '{data: {repository: {object: {associatedPullRequests: {nodes: [{number: 7, state: "OPEN",
    closingIssuesReferences: {nodes: ($n | map({number: .}))}}]}}}}}' >"$FIX/assoc"
}
item() { # the Size of the issue on the board
  jq -nc --arg s "$1" '{data: {repository: {issue: {projectItems: {nodes: [{project: {id: "PVT_1"},
    fieldValues: {nodes: [{name: $s, field: {name: "Size"}}]}}]}}}}}' >"$FIX/item"
}
published() { # a config, then check and publish on a new commit
  config "$1"
  git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "feat: x"
  run check || fail "check: $(cat "$work/out")"
  : >"$GH_LOG"
  run publish || fail "publish: $(cat "$work/out")"
}
ok='"checks":[{"name":"lint","run":"true"}]'
proj='"project":{"id":"PVT_1","owner":"acme","number":3,"fields":{}}'
assoc ""
published "{$ok}"
[ "$(sec)" = "success not required: no protected zone, not L" ] || fail "not required not published: $(sec)"
# A pull request that closes no issue is not required either (release and framing pull requests).
# A status the security agent set on the commit is never overwritten; publish's own is.
status() { printf '{"statuses": [{"context": "senior-mode/security", "state": "%s", "description": "%s"}]}\n' "$1" "$2" >"$FIX/status"; }
status failure "1 high"
: >"$GH_LOG"; run publish || fail "publish: $(cat "$work/out")"
[ -z "$(sec)" ] || fail "not required overwrote a failure of the security agent: $(sec)"
status success "no high or critical finding"
: >"$GH_LOG"; run publish || fail "publish: $(cat "$work/out")"
[ -z "$(sec)" ] || fail "not required overwrote a success of the security agent: $(sec)"
status pending "agent could not finish"
: >"$GH_LOG"; run publish || fail "publish: $(cat "$work/out")"
[ -z "$(sec)" ] || fail "not required overwrote a pending of the security agent: $(sec)"
status pending "required: protected zone (a)"
: >"$GH_LOG"; run publish || fail "publish: $(cat "$work/out")"
[ "$(sec | cut -d' ' -f1)" = success ] || fail "publish's own pending not replaced when the pass stops being due: $(sec)"
rm -f "$FIX/status"
assoc 9; item S
published "{$ok,$proj}"
[ "$(sec | cut -d' ' -f1)" = success ] || fail "an S ticket needs the security pass: $(sec)"
item L
published "{$ok,$proj}"
[ "$(sec | cut -d' ' -f1)" = pending ] || fail "an L ticket does not leave security pending: $(sec)"
sec | grep -q "L ticket #9" || fail "pending without the reason: $(sec)"
item ""
published "{$ok,$proj}"
[ "$(sec | cut -d' ' -f1)" = pending ] || fail "an unknown Size counts as not L: $(sec)"
rm "$FIX/assoc"
published "{$ok,$proj}"
[ "$(sec | cut -d' ' -f1)" = pending ] || fail "an unreadable pull request counts as not required: $(sec)"
assoc ""
# The zones are the base branch's: a branch cannot lift its own.
git -C "$repo" checkout -q main
config "{$ok,\"protected\":[\"auth/**\"]}"
git -C "$repo" push -q origin main
git -C "$repo" checkout -q -b feat/10-y
config "{$ok,\"protected\":[]}"
mkdir -p "$repo/auth" && echo x >"$repo/auth/a.txt" && git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "feat: auth"
run check || fail "check: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "publish: $(cat "$work/out")"
[ "$(sec | cut -d' ' -f1)" = pending ] || fail "a protected zone does not leave security pending: $(sec)"
sec | grep -q "auth/a.txt" || fail "the zone is not named: $(sec)"
# A verdict the security agent already set on this commit stays; a "not required" on a due pass goes.
status failure "1 high"
: >"$GH_LOG"
run publish || fail "publish: $(cat "$work/out")"
[ -z "$(sec)" ] || fail "publish overwrote the verdict of the security agent: $(sec)"
status success "no high or critical finding"
: >"$GH_LOG"
run publish || fail "publish: $(cat "$work/out")"
[ -z "$(sec)" ] || fail "publish replaced a success of the security agent: $(sec)"
echo '{"statuses": [{"context": "senior-mode/security", "state": "success", "description": "not required: no protected zone, not L"}]}' >"$FIX/status"
: >"$GH_LOG"
run publish || fail "publish: $(cat "$work/out")"
[ "$(sec | cut -d' ' -f1)" = pending ] || fail "a due pass stays marked not required: $(sec)"
rm -f "$FIX/status"
# The base branch is fetched first: the globs are those of the default branch as it is now, not as it
# was at the last fetch. Offline, publish goes on with what it has.
git -C "$repo" push -q origin main
git -C "$repo" checkout -q -b feat/11-z main
mkdir -p "$repo/gen" && echo x >"$repo/gen/x.txt" && git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "feat: gen"
git clone -q "$origin" "$work/other"
printf '%s\n' "{$ok,\"protected\":[\"gen/**\"]}" >"$work/other/.claude/senior-mode.json"
git -C "$work/other" -c user.name=t -c user.email=t@t commit -q -am "chore: protect gen"
git -C "$work/other" push -q origin HEAD:main
run check || fail "check: $(cat "$work/out")"
git -C "$repo" remote set-url origin "$work/github.com/acme/gone.git"
: >"$GH_LOG"
run publish || fail "publish fails offline: $(cat "$work/out")"
[ "$(sec | cut -d' ' -f1)" = success ] || fail "setup of the test: the stale base should not know gen/: $(sec)"
git -C "$repo" remote set-url origin "$origin"
: >"$GH_LOG"
run publish || fail "publish: $(cat "$work/out")"
[ "$(sec | cut -d' ' -f1)" = pending ] || fail "the base branch was not fetched before its globs were read: $(sec)"
sec | grep -q "gen/x.txt" || fail "the zone is not named: $(sec)"

config '{"checks":[{"name":"lint","run":"true"}]}'
: >"$GH_LOG"
run publish && fail "publish works without a check result for this commit"
[ -s "$GH_LOG" ] && fail "gh called without a check result"

echo dirty >"$repo/untracked.txt"
run check || fail "check fails on a dirty tree although every check passes"
run publish && fail "a check on a dirty tree was recorded for HEAD"
rm "$repo/untracked.txt"

# Each check shows how long it took, whatever its outcome.
config '{"checks":[{"name":"slow","run":"sleep 1"},{"name":"bad","run":"false"},{"name":"idle","run":"echo \"skipped: nothing to do\""}]}'
run check
grep -Eq "^ok    slow \(1\.[0-9]s\)$" "$work/out" || fail "time of a passing check not shown: $(cat "$work/out")"
grep -Eq "^FAIL  bad \([0-9]+\.[0-9]s\)$" "$work/out" || fail "time of a failing check not shown: $(cat "$work/out")"
grep -Eq "^skip  idle: nothing to do \([0-9]+\.[0-9]s\)$" "$work/out" || fail "time of a skipped check not shown: $(cat "$work/out")"

# `check --pre-push` reads the lines git gives a pre-push hook and tells the checks which paths the push
# changes (SENIOR_MODE_CHANGED_FILES); a check that cannot narrow itself ignores it. Anything the hook cannot
# work out means no list, so the checks run in full. A narrowed run is not recorded: publish needs a full one.
config "$(jq -nc --arg out "$work/scope" '{checks: [{name: "scope", run: ("if [ -n \"${SENIOR_MODE_CHANGED_FILES:-}\" ]; then cat \"$SENIOR_MODE_CHANGED_FILES\"; else echo FULL; fi >" + $out)}]}')"
old=$(sha)
mkdir -p "$repo/a" "$repo/b" && echo x >"$repo/a/x.txt" && echo x >"$repo/b/y.txt"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "feat: two files"
zero=0000000000000000000000000000000000000000
pushed() { (cd "$repo" && printf '%s\n' "$1" | "$cli" check --pre-push) >"$work/out" 2>&1; }
pushed "refs/heads/feat/11-z $(sha) refs/heads/feat/11-z $old" || fail "pre-push check fails: $(cat "$work/out")"
[ "$(sort "$work/scope" | paste -sd' ')" = "a/x.txt b/y.txt" ] || fail "changed paths of an update: $(cat "$work/scope")"
run publish && fail "a narrowed run was recorded for publishing"
pushed "refs/heads/feat/12-new $(sha) refs/heads/feat/12-new $zero"
[ "$(grep -cx -e "a/x.txt" -e "b/y.txt" "$work/scope")" = 2 ] || fail "changed paths of a new branch: $(cat "$work/scope")"
pushed "refs/heads/feat/11-z $(sha) refs/heads/feat/11-z 1111111111111111111111111111111111111111"
[ "$(cat "$work/scope")" = FULL ] || fail "an unknown remote commit did not mean a full run: $(cat "$work/scope")"
pushed "(delete) $zero refs/heads/old $old"
[ "$(cat "$work/scope")" = FULL ] || fail "a deletion did not mean a full run: $(cat "$work/scope")"
(cd "$repo" && "$cli" check --pre-push </dev/null) >"$work/out" 2>&1
[ "$(cat "$work/scope")" = FULL ] || fail "no pushed ref did not mean a full run: $(cat "$work/scope")"
echo a/x.txt >"$work/list"
(cd "$repo" && SENIOR_MODE_CHANGED_FILES="$work/list" "$cli" check) >"$work/out" 2>&1
[ "$(cat "$work/scope")" = FULL ] || fail "check without --pre-push honours a list from the environment: $(cat "$work/scope")"
run publish || fail "a full run is not recorded: $(cat "$work/out")"

# A node project whose dependencies are not installed fails at once, naming the command that installs
# them, instead of running a typecheck that fails on missing modules (#110).
config '{"preset":"node","checks":[{"name":"typecheck","run":"echo cryptic error; exit 1"}]}'
echo '{"name": "app", "devDependencies": {"typescript": "5.0.0"}}' >"$repo/package.json"
echo '{"lockfileVersion": 3}' >"$repo/package-lock.json"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: node"
run check && fail "check passes without node_modules"
grep -q "^FAIL  dependencies not installed: run npm ci$" "$work/out" || fail "missing dependencies not reported: $(cat "$work/out")"
grep -q cryptic "$work/out" && fail "the checks ran without dependencies: $(cat "$work/out")"
touch "$repo/pnpm-lock.yaml"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: pnpm"
run check
grep -q "run pnpm install --frozen-lockfile$" "$work/out" || fail "install command ignores the lockfile: $(cat "$work/out")"
config '{"preset":"node","audit":false,"commands":{"install":"make deps"},"checks":[{"name":"typecheck","run":"true"}]}'
run check
grep -q "run make deps$" "$work/out" || fail "configured install command not named: $(cat "$work/out")"
mkdir "$repo/node_modules"
run check || fail "check fails although dependencies are installed: $(cat "$work/out")"
rm -rf "$repo/node_modules"
echo '{"name": "app"}' >"$repo/package.json"
run check || fail "a project with no dependencies needs no node_modules: $(cat "$work/out")"

# Spec drift (#169): an accepted spec whose paths changed after it, with no Spec-Unchanged line, is a
# warning line of `check`; it never changes the exit code. No accepted spec, no line.
config '{"audit":false,"checks":[{"name":"lint","run":"true"}]}'
commit() { git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -q "$@"; }
run check || fail "check fails before any spec: $(cat "$work/out")"
grep -q "spec drift" "$work/out" && fail "spec drift reported with no spec: $(cat "$work/out")"
mkdir -p "$repo/docs/specs" "$repo/src"
printf -- '---\nid: 1\ntitle: Alpha\nstatus: accepted\npaths: ["src/**"]\n---\n' >"$repo/docs/specs/0001-alpha.md"
commit -m "docs(spec): alpha"
run check || fail "check fails on a spec with no drift: $(cat "$work/out")"
grep -q "spec drift" "$work/out" && fail "spec drift reported with no change after the spec: $(cat "$work/out")"
echo a >"$repo/src/a.txt"
commit -m "feat: a"
run check || fail "drift changes the exit code: $(cat "$work/out")"
grep -q "^warn  spec drift: docs/specs/0001-alpha.md: 1 commit " "$work/out" || fail "drift not warned about: $(cat "$work/out")"
echo b >"$repo/src/b.txt"
commit -m "feat: b" -m "Spec-Unchanged: internal only"
run check || fail "check fails: $(cat "$work/out")"
grep -q "^warn  spec drift: docs/specs/0001-alpha.md: 1 commit " "$work/out" || fail "a Spec-Unchanged commit is counted: $(cat "$work/out")"
# The Spec-Unchanged line of the body of the pull request of a commit clears it, whatever its subject (#331).
echo c >"$repo/src/c.txt"
commit -m "feat: c"
run check || fail "check fails: $(cat "$work/out")"
grep -q "^warn  spec drift: docs/specs/0001-alpha.md: 2 commits " "$work/out" || fail "the commit without a pull request is not counted: $(cat "$work/out")"
printf 'Intro\n\nSpec-Unchanged: no behaviour change\n' >"$FIX/spec-pr-body"
run check || fail "check fails: $(cat "$work/out")"
grep -q "spec drift" "$work/out" && fail "commits whose pull request has Spec-Unchanged are counted: $(cat "$work/out")"
rm -f "$FIX/spec-pr-body"
config '{"audit":false,"checks":[{"name":"bad","run":"false"}]}'
run check && fail "a failing check passes"
grep -q "^warn  spec drift" "$work/out" || fail "the warning is lost when a check fails: $(cat "$work/out")"
grep -q "^FAIL  bad" "$work/out" || fail "the failing check is not shown: $(cat "$work/out")"

# The full output of a failed check is kept in a log of its own, its path printed under the shown tail (#294);
# the logs are bounded, the oldest go first.
logs=$(git -C "$repo" rev-parse --path-format=absolute --git-path senior-mode/check-logs)
rm -rf "$logs"
config '{"audit":false,"checks":[{"name":"noisy test","run":"seq 1 50; exit 3"},{"name":"fine","run":"true"}]}'
run check && fail "a failing check passes"
log=$(sed -n 's/^      full log: //p' "$work/out")
[ -n "$log" ] && [ -f "$log" ] || fail "the log of the failed check is not printed or does not exist: $(cat "$work/out")"
[ "$(wc -l <"$log")" = 50 ] && [ "$(head -n 1 "$log")" = 1 ] || fail "the log does not hold the full output: $(head -n 3 "$log")"
case $log in "$logs"/*noisy-test.log) ;; *) fail "log path: $log" ;; esac
{ grep -q '^      31$' "$work/out" && grep -q '^      50$' "$work/out" && ! grep -q '^      30$' "$work/out"; } ||
  fail "the tail shown is not the last 20 lines: $(cat "$work/out")"
[ "$(grep -c 'full log' "$work/out")" = 1 ] || fail "a log for a check that passed: $(cat "$work/out")"
for i in $(seq 1 30); do : >"$logs/old-$i.log"; touch -d "@$((1000000 + i))" "$logs/old-$i.log"; done
run check && fail "a failing check passes"
kept=$(find "$logs" -type f | wc -l)
[ "$kept" = 20 ] || fail "the logs are not bounded to 20: $kept"
[ -f "$(sed -n 's/^      full log: //p' "$work/out")" ] || fail "the new log was removed"
[ -e "$logs/old-30.log" ] && [ ! -e "$logs/old-1.log" ] || fail "the oldest logs were not the ones removed: $(printf "%s " "$logs"/* | head -c 300)"

# A failure with `file:line` lines prints one line per finding, 10 at most, then the `fix` command and the log path (#478).
# shellcheck disable=SC2016 # the check's command is expanded by the check, not here
config '{"audit":false,"checks":[{"name":"lint","run":"echo banner; for i in $(seq 1 30); do echo \"src/f$i.ts:$i:5: error unused value\"; done; echo 30 problems; exit 1","fix":"pnpm lint --fix"}]}'
run check && fail "a failing check passes"
[ "$(grep -cE '^      src/f[0-9]+\.ts:[0-9]+ lint error unused value$' "$work/out")" = 10 ] || fail "not 10 compact lines: $(cat "$work/out")"
grep -qF '      src/f1.ts:1 lint error unused value' "$work/out" || fail "the first finding is not compact: $(cat "$work/out")"
grep -qF '      … 20 more' "$work/out" || fail "no count of the other findings: $(cat "$work/out")"
grep -qF '      fix: pnpm lint --fix' "$work/out" || fail "no fix line: $(cat "$work/out")"
grep -q '^      full log: ' "$work/out" || fail "no log path: $(cat "$work/out")"
grep -qE 'banner|30 problems|f11\.ts' "$work/out" && fail "other output of the check is printed: $(cat "$work/out")"
# No `file:line` line, no fix key: the last 20 lines as before, and no `fix:` line.
config '{"audit":false,"checks":[{"name":"noisy test","run":"seq 1 50; exit 3"}]}'
run check && fail "a failing check passes"
{ grep -q '^      31$' "$work/out" && grep -q '^      50$' "$work/out" && ! grep -q '^      30$' "$work/out"; } || fail "unparsable output is not the last 20 lines: $(cat "$work/out")"
grep -q 'fix:' "$work/out" && fail "a fix line without a fix command: $(cat "$work/out")"
# Fewer than 10 findings: no count line. A passing check prints no output.
config '{"audit":false,"checks":[{"name":"lint","run":"echo a.go:3:1: bad; echo b.go:4: worse; exit 1"},{"name":"fine","run":"echo src/x.ts:1:1: fine; true"}]}'
run check && fail "a failing check passes"
grep -qF '      a.go:3 lint bad' "$work/out" || fail "a.go finding not compact: $(cat "$work/out")"
grep -qF '      b.go:4 lint worse' "$work/out" || fail "b.go finding not compact: $(cat "$work/out")"
grep -q ' more' "$work/out" && fail "a count line for 2 findings: $(cat "$work/out")"
grep -q 'src/x.ts' "$work/out" && fail "the output of a passing check is printed: $(cat "$work/out")"

# Two checks started together in two worktrees both pass (#295): each run gives its checks a temp directory of
# its own, so a fixed name under TMPDIR never collides, and removes it when it ends.
config "$(jq -nc --arg d "$work" '{audit: false, checks: [{name: "fixed name", run: ("mkdir \"$TMPDIR/fixed-name\" && sleep 1 && echo \"$TMPDIR\" >>" + $d + "/tmps")}]}')"
git -C "$repo" worktree add -q --detach "$work/wt2"
: >"$work/tmps"
(cd "$repo" && "$cli" check) >"$work/out1" 2>&1 &
p1=$!
(cd "$work/wt2" && "$cli" check) >"$work/out2" 2>&1 &
p2=$!
wait "$p1" || fail "the first of two concurrent checks fails: $(cat "$work/out1")"
wait "$p2" || fail "the second of two concurrent checks fails: $(cat "$work/out2")"
[ "$(sort -u "$work/tmps" | wc -l)" = 2 ] || fail "the checks share a temp directory: $(cat "$work/tmps")"
[ ! -e "$(head -n 1 "$work/tmps")" ] || fail "the temp directory of a run is left behind"

# The spec drift is a warning, never a gate (#332, tested above): no document says CI or a check enforces it.
plugin=$(cd "$(dirname "$0")/../.." && pwd)
for f in "$plugin/skills/spec/SKILL.md" "$plugin/../../docs/adr/0002-sources-of-truth.md" "$plugin/../../docs/specs/0001-senior-mode.md" "$plugin/../../docs/guide/skills.md"; do
  [ -f "$f" ] || { fail "$f is missing"; continue; }
  grep -qiE 'CI (check )?enforces|enforced in CI|check enforces' "$f" && fail "$f claims the spec drift is enforced in CI: $(grep -iE 'CI (check )?enforces|enforced in CI|check enforces' "$f")"
done
# Framing keeps the hierarchy (#361, spec 325 section 7): a milestone cites a goal chosen with the owner, an epic
# links exactly one spec, every ticket takes --parent; without docs/vision.md framing is unchanged.
frame_ref="$plugin/skills/frame/reference.md"
grep -q 'Goal: G' "$frame_ref" || fail "frame reference does not put a Goal: Gn line in a new milestone"
grep -qiE 'never invent' "$frame_ref" || fail "frame reference does not forbid inventing a goal"
grep -qiE 'exactly one spec' "$frame_ref" || fail "frame reference does not say an epic links exactly one spec"
grep -qiE 'every (ticket|slice).*--parent' "$frame_ref" || fail "frame reference does not require --parent on every ticket"
grep -qiE 'no vision file|without .docs/vision.md' "$frame_ref" || fail "frame reference does not keep framing unchanged without a vision file"
grep -q 'Goal: G' "$plugin/../../docs/guide/commands.md" || fail "commands guide does not document the Goal: Gn milestone line"
# Added suppressions (#437): each added line that silences a check or skips a test is a warning line with
# file and line; the exit code does not change (each carries its issue and reason, the suppression rule of the code rules), and Markdown or a lookalike (`exit(`) is not listed.
config '{"audit":false,"checks":[{"name":"lint","run":"true"}]}'
run check || fail "check fails: $(cat "$work/out")"
grep -q "suppression added" "$work/out" && fail "suppression reported with none added: $(cat "$work/out")"
printf 'const a = 1;\n// eslint-disable-next-line no-console -- #123: fixture\nconsole.error(a); // @ts-ignore -- #123: fixture\nit.skip("x", () => {}); // -- #123: fixture\nxit("y"); // -- #123: fixture\nprocess.exit(1);\n' >"$repo/src/s.ts"
printf 'import os  # noqa: F401 -- #123: fixture\nx: int = "a"  # type: ignore -- #123: fixture\n@pytest.mark.skip  # -- #123: fixture\ndef test_a(): pass\n' >"$repo/src/t.py"
printf 'package a\n//nolint:errcheck -- #123: fixture\nfunc TestA(t *testing.T) { t.Skip("later") } // -- #123: fixture\n' >"$repo/src/a_test.go"
printf '#[allow(dead_code)] // -- #123: fixture\nfn f() {}\n' >"$repo/src/lib.rs"
printf 'Use it.skip( sparingly.\n' >"$repo/src/notes.md"
commit -m "feat: suppressions"
run check || fail "a suppression changes the exit code: $(cat "$work/out")"
for want in "src/s.ts:2: // eslint-disable-next-line" "src/s.ts:3: console.error(a); // @ts-ignore" 'src/s.ts:4: it.skip(' 'src/s.ts:5: xit(' \
  "src/t.py:1: import os  # noqa" "src/t.py:2: " "src/t.py:3: @pytest.mark.skip" "src/a_test.go:2: //nolint" \
  'src/a_test.go:3: ' "src/lib.rs:1: #[allow(dead_code)]"; do
  grep -qF "warn  suppression added: $want" "$work/out" || fail "suppression not listed: $want: $(cat "$work/out")"
done
grep -q "suppression added: src/s.ts:[16]:" "$work/out" && fail "a line without suppression is listed: $(cat "$work/out")"
grep -q "suppression added: src/notes.md" "$work/out" && fail "Markdown is listed: $(cat "$work/out")"

# Knowledge notes (#333): with no docs/knowledge nothing is reported; a note needs paths, verified, origin and kind,
# a kebab-case name and a body within knowledge.maxLines; every problem names the file and the key.
config '{"audit":false,"checks":[{"name":"lint","run":"true"}]}'
run check || fail "check fails with no notes: $(cat "$work/out")"
grep -qi "knowledge" "$work/out" && fail "notes reported with no docs/knowledge: $(cat "$work/out")"
today=$(date -u +%Y-%m-%d)
note() { # file, then the lines of the file
  mkdir -p "$repo/docs/knowledge"
  local f=$1
  shift
  printf '%s\n' "$@" >"$repo/docs/knowledge/$f"
}
note money-rounding.md '---' 'paths: ["src/billing/**", "src/lib/money.ts"]' "verified: $today" 'origin: "#312"' 'kind: pitfall' '---' '' '# Imports order' '' 'money.ts patches Intl.NumberFormat.'
run check || fail "a valid note fails the check: $(cat "$work/out")"
grep -q "^ok    knowledge " "$work/out" || fail "valid note not reported ok: $(cat "$work/out")"
for o in retro docs/spikes/321-queue.md; do
  note money-rounding.md '---' 'paths: ["src/**"]' 'verified: 2026-01-31' "origin: $o" 'kind: howto' '---' 'Body.'
  run check || fail "origin $o refused: $(cat "$work/out")"
done
for k in paths verified origin kind; do
  note bad-note.md '---' 'paths: ["a/**"]' "verified: $today" 'origin: retro' 'kind: context' '---' 'Body.'
  sed -i "/^$k:/d" "$repo/docs/knowledge/bad-note.md"
  run check && fail "a note without $k passes"
  grep -q "^      docs/knowledge/bad-note.md: missing key $k$" "$work/out" || fail "missing $k not named: $(cat "$work/out")"
done
note bad-note.md '---' 'paths: ["a/**"]' "verified: $today" 'origin: retro' 'kind: opinion' '---' 'Body.'
run check && fail "an unknown kind passes"
grep -q "bad-note.md: kind must be pitfall, convention, howto or context, not opinion" "$work/out" || fail "kind not named: $(cat "$work/out")"
note bad-note.md '---' 'paths: ["a/**"]' 'verified: 2999-01-01' 'origin: retro' 'kind: context' '---' 'Body.'
run check && fail "a future verified date passes"
grep -q "bad-note.md: verified 2999-01-01 is in the future" "$work/out" || fail "future date not named: $(cat "$work/out")"
note bad-note.md '---' 'paths: ["a/**"]' 'verified: 2026-02-31' 'origin: retro' 'kind: context' '---' 'Body.'
run check && fail "an impossible date passes"
grep -q "bad-note.md: verified must be a date" "$work/out" || fail "bad date not named: $(cat "$work/out")"
note bad-note.md '---' 'paths: []' "verified: $today" 'origin: retro' 'kind: context' '---' 'Body.'
run check && fail "empty paths pass"
grep -q "bad-note.md: paths is empty" "$work/out" || fail "empty paths not named: $(cat "$work/out")"
note bad-note.md '---' 'paths: a/**' "verified: $today" 'origin: retro' 'kind: context' '---' 'Body.'
run check && fail "paths that is no list passes"
grep -q "bad-note.md: paths must be a list of globs" "$work/out" || fail "paths not a list: $(cat "$work/out")"
note bad-note.md '---' 'paths: ["a/**"]' "verified: $today" 'origin: someone' 'kind: context' '---' 'Body.'
run check && fail "an unknown origin passes"
grep -q "bad-note.md: origin must be" "$work/out" || fail "origin not named: $(cat "$work/out")"
note bad-note.md 'no front matter at all'
run check && fail "a note with no front matter passes"
grep -q "bad-note.md: missing key paths" "$work/out" || fail "no front matter not reported: $(cat "$work/out")"
rm "$repo/docs/knowledge/bad-note.md"
long=(--- 'paths: ["a/**"]' "verified: $today" 'origin: retro' 'kind: context' ---)
for i in $(seq 1 41); do long+=("line $i"); done
note long-note.md "${long[@]}"
run check && fail "a body of 41 lines passes"
grep -q "long-note.md: body has 41 lines, over knowledge.maxLines (40)" "$work/out" || fail "limit not said: $(cat "$work/out")"
config '{"audit":false,"knowledge":{"maxLines":41},"checks":[{"name":"lint","run":"true"}]}'
run check || fail "a body of exactly knowledge.maxLines fails: $(cat "$work/out")"
config '{"audit":false,"knowledge":{"maxLines":10},"checks":[{"name":"lint","run":"true"}]}'
run check && fail "knowledge.maxLines is not read"
grep -q "(10)" "$work/out" || fail "custom limit not said: $(cat "$work/out")"
config '{"audit":false,"checks":[{"name":"lint","run":"true"}]}'
rm "$repo/docs/knowledge/long-note.md"
note Bad_Name.md '---' 'paths: ["a/**"]' "verified: $today" 'origin: retro' 'kind: context' '---' 'Body.'
run check && fail "a file name that is no slug passes"
grep -q "Bad_Name.md: file name is not a kebab-case slug" "$work/out" || fail "slug not named: $(cat "$work/out")"
rm "$repo/docs/knowledge/Bad_Name.md"
# Freshness (#345): a glob that matches no file and a note older than knowledge.staleMonths are warnings that never
# fail; a branch that deletes or renames a file a note cites, with the note untouched, fails naming both.
rm "$repo/docs/knowledge/money-rounding.md"
note ghost-note.md '---' 'paths: ["nowhere/**", "src/s.ts"]' "verified: $today" 'origin: retro' 'kind: context' '---' 'Body.'
run check || fail "a glob that matches nothing fails the check: $(cat "$work/out")"
grep -q "warning: docs/knowledge/ghost-note.md: paths glob nowhere/\*\* matches no file" "$work/out" || fail "empty glob not warned: $(cat "$work/out")"
grep -q "src/s.ts matches no file" "$work/out" && fail "a glob that matches a file is warned: $(cat "$work/out")"
note ghost-note.md '---' 'paths: ["src/**"]' 'verified: 2020-01-31' 'origin: retro' 'kind: context' '---' 'Body.'
run check || fail "an old note fails the check: $(cat "$work/out")"
grep -q "warning: docs/knowledge/ghost-note.md: verified 2020-01-31, more than 6 months ago" "$work/out" || fail "age not warned: $(cat "$work/out")"
config '{"audit":false,"knowledge":{"staleMonths":9999},"checks":[{"name":"lint","run":"true"}]}'
run check || fail "knowledge.staleMonths 9999 fails: $(cat "$work/out")"
grep -q "months ago" "$work/out" && fail "knowledge.staleMonths is not read: $(cat "$work/out")"
config '{"audit":false,"checks":[{"name":"lint","run":"true"}]}'
note ghost-note.md '---' 'paths: ["src/gone/**"]' "verified: $today" 'origin: retro' 'kind: context' '---' 'Body.'
mkdir -p "$repo/src/gone"
echo x >"$repo/src/gone/a.txt"
echo y >"$repo/src/gone/b.txt"
commit -m "docs(knowledge): ghost"
git -C "$repo" update-ref refs/remotes/origin/main HEAD
git -C "$repo" checkout -q -b feat/345-x
git -C "$repo" rm -q src/gone/a.txt
mkdir -p "$repo/src/moved"
git -C "$repo" mv src/gone/b.txt src/moved/b.txt
commit -m "refactor: move"
run check && fail "a deleted file a note cites passes"
for f in src/gone/a.txt src/gone/b.txt; do
  grep -q "docs/knowledge/ghost-note.md: $f is deleted or renamed" "$work/out" || fail "$f not named: $(cat "$work/out")"
done
note ghost-note.md '---' 'paths: ["src/gone/**", "src/moved/**"]' "verified: $today" 'origin: retro' 'kind: context' '---' 'Body, re-read.'
commit -m "docs(knowledge): re-read ghost"
run check || fail "a note touched by the branch still fails: $(cat "$work/out")"
git -C "$repo" checkout -q -
rm -rf "$repo/docs/knowledge"
run check || fail "check fails once the notes are gone: $(cat "$work/out")"

# Architecture rules (#337): forbidImport (relative, aliased, Python and Go imports), maxLines and banned fail the check
# naming rule, file and line; a baseline tolerates the existing violations, warns about the fixed ones and
# --update-baseline only removes; a rule with no id or an unknown kind is a configuration error.
mkdir -p "$repo/arch/ui" "$repo/arch/db" "$repo/arch/lib"
printf 'import a from "./local";\nimport { q } from "../db/x";\n' >"$repo/arch/ui/a.ts"
printf 'import b from "@/db/x";\nexport const k = 1;\n' >"$repo/arch/ui/b.ts"
printf 'import os\nfrom arch.db import x\n' >"$repo/arch/ui/c.py"
printf 'package ui\n\nimport (\n\t"fmt"\n\t"example.com/app/arch/db"\n)\n' >"$repo/arch/ui/d.go"
printf 'export const x = 1;\n' >"$repo/arch/db/x.ts"
printf 'import { z } from "./z";\n' >"$repo/arch/lib/clean.ts"
printf 'one\ntwo\nthree\nfour\nfive\n' >"$repo/arch/lib/big.txt"
printf 'console.log("a");\nconst ok = 1;\n  console.log("b");\n' >"$repo/arch/lib/noisy.ts"
printf '// a comment\n{"compilerOptions": {\n  "paths": {"@/*": ["./arch/*"]}}}\n' >"$repo/tsconfig.json"
printf 'module example.com/app\n' >"$repo/go.mod"
commit -m "feat: arch fixtures"
rules='{"id":"ui-not-db","forbidImport":{"from":"arch/ui/**","to":"arch/db/**"},"why":"ui goes through services"}'
cfg() { config "{\"audit\":false,\"checks\":[{\"name\":\"lint\",\"run\":\"true\"}],\"rules\":{\"off\":{\"debug-print\":{\"why\":\"fixture\"}}},\"architecture\":{\"rules\":[$1]}}"; }
cfg "$rules"
run check && fail "a forbidden import passes"
for want in "ui-not-db: arch/ui/a.ts:2: imports ../db/x, which resolves under arch/db/\*\* (ui goes through services)" \
  "ui-not-db: arch/ui/b.ts:1: imports @/db/x" "ui-not-db: arch/ui/c.py:2: imports arch.db" "ui-not-db: arch/ui/d.go:5: imports example.com/app/arch/db"; do
  grep -q -- "$want" "$work/out" || fail "violation not reported: $want: $(cat "$work/out")"
done
grep -q "arch/ui/a.ts:1:\|c.py:1:\|d.go:4:" "$work/out" && fail "an import that is allowed is reported: $(cat "$work/out")"
grep -q "^FAIL  architecture " "$work/out" || fail "step not named: $(cat "$work/out")"
cfg '{"id":"ui-not-db","forbidImport":{"from":"arch/lib/**","to":"arch/db/**"}}'
run check || fail "a rule with no violation fails: $(cat "$work/out")"
grep -q "^ok    architecture " "$work/out" || fail "architecture not reported ok: $(cat "$work/out")"
cfg '{"id":"size","maxLines":3,"paths":["arch/lib/**"],"why":"small files"},{"id":"no-console","banned":"console\\.log","paths":["arch/lib/**"]}'
run check && fail "maxLines and banned pass"
grep -q "size: arch/lib/big.txt:4: has 5 lines, over the limit of 3 (small files)" "$work/out" || fail "maxLines: $(cat "$work/out")"
grep -q 'no-console: arch/lib/noisy.ts:1: matches banned /console\\.log/: console.log("a");' "$work/out" || fail "banned line 1: $(cat "$work/out")"
grep -q "no-console: arch/lib/noisy.ts:3: " "$work/out" || fail "banned line 3: $(cat "$work/out")"
grep -q "no-console: arch/lib/clean.ts" "$work/out" && fail "a clean file is reported"
# The baseline: what it lists is tolerated, the rest fails; a fixed entry is a warning.
cfg '{"id":"size","maxLines":3,"paths":["arch/lib/**"]},{"id":"no-console","banned":"console\\.log","paths":["arch/lib/**"]}'
printf '{"violations":[{"rule":"size","file":"arch/lib/big.txt"},{"rule":"no-console","file":"arch/lib/noisy.ts","count":2}]}\n' >"$repo/.claude/architecture-baseline.json"
run check || fail "baselined violations fail: $(cat "$work/out")"
printf 'console.log("c");\n' >>"$repo/arch/lib/noisy.ts"
run check && fail "a violation beyond the baseline passes"
grep -q "no-console: arch/lib/noisy.ts:4: .*(the baseline allows 2)" "$work/out" || fail "the new violation is not named: $(cat "$work/out")"
printf 'console.log("a");\n' >"$repo/arch/lib/noisy.ts"
printf 'one\n' >"$repo/arch/lib/big.txt"
run check || fail "a fixed violation fails the check: $(cat "$work/out")"
grep -q "warning: architecture baseline: size in arch/lib/big.txt no longer violates, remove it" "$work/out" || fail "fixed entry not warned: $(cat "$work/out")"
grep -q "warning: architecture baseline: no-console in arch/lib/noisy.ts has 1 violations, the baseline allows 2" "$work/out" || fail "lowerable entry not warned: $(cat "$work/out")"
run check --update-baseline || fail "--update-baseline fails with nothing to add: $(cat "$work/out")"
[ "$(jq -c '.violations' "$repo/.claude/architecture-baseline.json")" = '[{"rule":"no-console","file":"arch/lib/noisy.ts","count":1}]' ] ||
  fail "baseline not pruned: $(cat "$repo/.claude/architecture-baseline.json")"
# It never adds: a new violation is refused, the file keeps its entries.
printf 'console.log("z");\n' >"$repo/arch/lib/new.ts"
before=$(cat "$repo/.claude/architecture-baseline.json")
run check --update-baseline && fail "--update-baseline accepts a new violation"
grep -q "no-console: arch/lib/new.ts:1: " "$work/out" || fail "the refused violation is not named: $(cat "$work/out")"
[ "$(cat "$repo/.claude/architecture-baseline.json")" = "$before" ] || fail "the baseline grew: $(cat "$repo/.claude/architecture-baseline.json")"
rm "$repo/arch/lib/new.ts"
printf 'x\n' >"$repo/arch/lib/noisy.ts"
run check --update-baseline || fail "--update-baseline: $(cat "$work/out")"
[ "$(jq -c '.violations' "$repo/.claude/architecture-baseline.json")" = '[]' ] || fail "the fixed entry stays: $(cat "$repo/.claude/architecture-baseline.json")"
rm "$repo/.claude/architecture-baseline.json"
run check --update-baseline && fail "--update-baseline creates a baseline"
[ ! -e "$repo/.claude/architecture-baseline.json" ] || fail "--update-baseline created the file"
# A rule with no id, an unknown kind, two kinds or no part is a configuration error.
for bad in '{"maxLines":3,"paths":["a"]}|needs an id' '{"id":"r","forbidImpurt":{"from":"a","to":"b"}}|rule r: unknown kind or key "forbidImpurt"' \
  '{"id":"r","maxLines":3,"banned":"x","paths":["a"]}|rule r: has several kinds' '{"id":"r","forbidImport":{"from":"a"}}|rule r: forbidImport needs a from and a to' \
  '{"id":"r","maxLines":3}|rule r: needs paths' '{"id":"r"}|rule r: has no kind' '{"id":"r","banned":"x","paths":["a"]},{"id":"r","banned":"y","paths":["a"]}|rule r: the id is used twice'; do
  cfg "${bad%%|*}"
  run check && fail "a bad rule passes: ${bad%%|*}"
  grep -q "configuration error: .*${bad#*|}" "$work/out" || fail "configuration error not said for ${bad%%|*}: $(cat "$work/out")"
done
cfg '{"id":"r","banned":"(","paths":["arch/**"]}'
run check && fail "a banned that is no regular expression passes"
grep -q "banned is not a valid regular expression" "$work/out" || fail "bad regular expression not said: $(cat "$work/out")"
rm -rf "$repo/arch" "$repo/tsconfig.json" "$repo/go.mod"
config '{"audit":false,"checks":[{"name":"lint","run":"true"}]}'

# Context hygiene (#314, #335): an oversized CLAUDE.md or SKILL.md, or an ADR whose paths is no list of
# strings, fails; a dead path cited in a CLAUDE.md is a warning; a bare name is not a path.
run context-hygiene || fail "context hygiene fails on a clean repo: $(cat "$work/out")"
printf 'See %s.\n' "\`src/s.ts\`, \`docs/gone.md\`, \`lib/\` and \`x.sh\`" >"$repo/CLAUDE.md"
commit -m "docs: claude"
run context-hygiene || fail "a dead path fails the hygiene: $(cat "$work/out")"
grep -q "warning: CLAUDE.md cites docs/gone.md, which does not exist" "$work/out" || fail "dead path not warned: $(cat "$work/out")"
grep -qE "cites (src/s.ts|lib/|x.sh)" "$work/out" && fail "a live path or a bare name is warned: $(cat "$work/out")"
seq 81 | sed 's/^/line /' >>"$repo/CLAUDE.md"
commit -m "docs: long claude"
run context-hygiene && fail "a CLAUDE.md over 80 lines passes"
grep -q "CLAUDE.md: 82 lines, over context.claudeMdLines (80)" "$work/out" || fail "long CLAUDE.md not named: $(cat "$work/out")"
config '{"audit":false,"context":{"claudeMdLines":100},"checks":[{"name":"lint","run":"true"}]}'
run context-hygiene || fail "context.claudeMdLines is not read: $(cat "$work/out")"
mkdir -p "$repo/skills/big" "$repo/docs/adr"
head -c 3100 /dev/zero | tr '\0' x >"$repo/skills/big/SKILL.md"
printf -- '---\nid: 0001\npaths: src/**\n---\n' >"$repo/docs/adr/0001-a.md"
printf -- '---\nid: 0002\npaths: ["src/**"]\n---\n' >"$repo/docs/adr/0002-b.md"
commit -m "docs: skill and adrs"
run context-hygiene && fail "an oversized SKILL.md or a bad ADR paths passes"
grep -q "skills/big/SKILL.md: 3100 bytes, over 3072" "$work/out" || fail "big SKILL.md not named: $(cat "$work/out")"
grep -q "docs/adr/0001-a.md: paths must be a list of strings" "$work/out" || fail "bad ADR paths not named: $(cat "$work/out")"
grep -q "0002-b.md" "$work/out" && fail "a good ADR paths is named: $(cat "$work/out")"

git -C "$repo" rm -q -f CLAUDE.md skills/big/SKILL.md docs/adr/0001-a.md
commit -m "chore: drop the hygiene fixtures"
# Assertion-free test cases (#306): an added case with no assertion is a warning, and an error in a run or serve session
# (SENIOR_MODE_RUN=1). Per preset: node, python, go, rust. A case that asserts, a todo and a file that is no test are not listed.
config '{"audit":false,"preset":"node","checks":[{"name":"lint","run":"true"}]}'
printf 'it("a", () => {\n  expect(1).toBe(1);\n});\nit("b", () => {\n  run();\n});\ntest.todo("c");\n' >"$repo/src/a.test.ts"
printf 'def test_a():\n    assert 1\n\ndef test_b():\n    run()\n' >"$repo/src/test_b.py"
printf 'package a\nfunc TestA(t *testing.T) {\n\tif x() { t.Errorf("no") }\n}\nfunc TestB(t *testing.T) {\n\trun()\n}\n' >"$repo/src/b_test.go"
mkdir -p "$repo/tests"
printf '#[test]\nfn a() { assert_eq!(1, 1); }\n#[test]\nfn b() { run(); }\n' >"$repo/tests/c.rs"
printf 'it("d", () => { run(); });\n' >"$repo/src/helper.ts"
commit -m "feat: tests"
run check || fail "an assertion-free test fails a local check: $(cat "$work/out")"
grep -qF 'warn  test case with no assertion: src/a.test.ts:4: it("b"' "$work/out" || fail "assertion-free case not listed: $(cat "$work/out")"
# Another preset's files are not read.
grep -q "no assertion: src/test_b.py\|no assertion: src/b_test.go\|no assertion: tests/c.rs" "$work/out" && fail "a file of another preset is read under node: $(cat "$work/out")"
grep -q "no assertion: src/a.test.ts:1:\|no assertion: src/a.test.ts:7:\|no assertion: src/helper.ts\|no assertion: src/b_test.go:2:" "$work/out" &&
  fail "a case that asserts, a todo or a non-test file is listed: $(cat "$work/out")"
(cd "$repo" && SENIOR_MODE_RUN=1 "$cli" check) >"$work/out" 2>&1 && fail "an assertion-free test passes under run and serve"
grep -q "FAIL  assertion-free tests" "$work/out" || fail "the error is not named: $(cat "$work/out")"
config '{"audit":false,"preset":"python","checks":[{"name":"lint","run":"true"}]}'
run check || fail "check fails: $(cat "$work/out")"
grep -qF "warn  test case with no assertion: src/test_b.py:4: def test_b" "$work/out" || fail "python case not listed: $(cat "$work/out")"
grep -q "src/test_b.py:1:" "$work/out" && fail "a python case that asserts is listed: $(cat "$work/out")"
config '{"audit":false,"preset":"go","checks":[{"name":"lint","run":"true"}]}'
run check || fail "check fails: $(cat "$work/out")"
grep -qF "warn  test case with no assertion: src/b_test.go:5: func TestB" "$work/out" || fail "go case not listed: $(cat "$work/out")"
grep -q "src/b_test.go:2:" "$work/out" && fail "a go case that asserts is listed: $(cat "$work/out")"
config '{"audit":false,"preset":"rust","checks":[{"name":"lint","run":"true"}]}'
run check || fail "check fails: $(cat "$work/out")"
grep -qF "warn  test case with no assertion: tests/c.rs:3: fn b()" "$work/out" || fail "rust case not listed: $(cat "$work/out")"
grep -q "tests/c.rs:1:" "$work/out" && fail "a rust case that asserts is listed: $(cat "$work/out")"

# check --changed (#339): a check with a changed variant (checks[].changed, or the preset's) runs on the files of the
# diff against the default branch, committed or not; the others run in full and each line says which.
r2=$work/r2
git init -q -b main "$r2"
mkdir -p "$r2/.claude" "$r2/src" "$r2/docs"
c2() { printf '%s\n' "$1" >"$r2/.claude/senior-mode.json"; }
run2() { (cd "$r2" && "$cli" "$@") >"$work/out" 2>&1; }
g2() { git -C "$r2" -c user.name=t -c user.email=t@t "$@"; }
c2 "$(jq -nc --arg o "$work/changed.txt" '{audit: false, checks: [
  {name: "lint", run: "echo full > /dev/null", changed: ("printf \"%s\\n\" {files} > " + $o)},
  {name: "tests", run: "true"}]}')"
echo a >"$r2/a.txt"; echo b >"$r2/b.txt"; echo c >"$r2/c.txt"; echo d >"$r2/docs/d.md"
g2 add -A && g2 commit -q -m "chore: base"
g2 checkout -q -b feat/1-x
echo a2 >>"$r2/a.txt" && g2 commit -qam "feat: a"
echo b2 >>"$r2/b.txt"
rm "$r2/c.txt"
echo n >"$r2/new.txt"; echo s >"$r2/sp ace.txt"
run2 check --changed || fail "check --changed fails: $(cat "$work/out")"
grep -q '^ok    lint \[changed: 4 files\] (' "$work/out" || fail "changed check not told: $(cat "$work/out")"
grep -q '^ok    tests \[full\] (' "$work/out" || fail "full check not told: $(cat "$work/out")"
grep -q '^ok    secret scan \[full\] (' "$work/out" || fail "built-in check not told as full: $(cat "$work/out")"
[ "$(paste -sd' ' "$work/changed.txt")" = "a.txt b.txt new.txt sp ace.txt" ] || fail "changed files (committed, uncommitted, new; not deleted): $(cat "$work/changed.txt")"
run2 check
grep -q '\[full\]\|\[changed' "$work/out" && fail "a plain check labels its lines: $(cat "$work/out")"
c2 "$(jq -nc '{audit: false, checks: [{name: "lint", run: "true", changed: "printf \"<%s>\" {files}; exit 4"}]}')"
run2 check --changed && fail "a failing changed variant passes"
grep -q '^FAIL  lint \[changed: 5 files\] (' "$work/out" || fail "failing changed check not named: $(cat "$work/out")"
grep -q "<new.txt><sp ace.txt>" "$work/out" || fail "files not quoted for the shell: $(cat "$work/out")"
c2 "$(jq -nc '{audit: false, checks: [{name: "lint", run: "true", changed: "echo no placeholder"}]}')"
run2 check --changed && fail "a changed variant with no {files} passes"
grep -q "must hold the {files} placeholder" "$work/out" || fail "placeholder not asked for: $(cat "$work/out")"
# Nothing changed: the variant is skipped, not failed.
g2 stash -q -u
c2 "$(jq -nc '{audit: false, checks: [{name: "lint", run: "false", changed: "exit 9 # {files}"}, {name: "tests", run: "true"}]}')"
g2 add -A && g2 commit -q -m "chore: base config"
g2 update-ref refs/heads/main HEAD
run2 check --changed || fail "check --changed with nothing changed: $(cat "$work/out")"
grep -q '^skip  lint \[changed\]: no changed file to check' "$work/out" || fail "an empty diff does not skip the variant: $(cat "$work/out")"
grep -q '^ok    tests \[full\] (' "$work/out" || fail "the full check is not run: $(cat "$work/out")"
run2 check && fail "the full lint (false) is not run by a plain check"
# The push gate runs everything: --changed is refused with --pre-push and with publish, and a changed run is not recorded.
run2 check --changed --pre-push </dev/null && fail "check --changed --pre-push is accepted"
grep -q "runs the full check" "$work/out" || fail "refusal not explained: $(cat "$work/out")"
run2 publish --changed && fail "publish --changed is accepted"
grep -q "full check" "$work/out" || fail "publish refusal not explained: $(cat "$work/out")"
c2 "$(jq -nc '{audit: false, checks: [{name: "lint", run: "true", changed: "true # {files}"}]}')"
g2 add -A && g2 commit -q -m "chore: lint"
run2 check --changed || fail "check --changed: $(cat "$work/out")"
grep -q "result not recorded for publishing" "$work/out" || fail "an unrecorded run is not said: $(cat "$work/out")"
run2 publish && fail "a --changed run was recorded for publishing"
run2 check --bogus && fail "an unknown flag is accepted"
# No default branch to compare with: everything runs in full, and it is said.
git init -q -b trunk "$work/r3"
mkdir -p "$work/r3/.claude" && cp "$r2/.claude/senior-mode.json" "$work/r3/.claude/"
git -C "$work/r3" add -A && git -C "$work/r3" -c user.name=t -c user.email=t@t commit -q -m "chore: base"
(cd "$work/r3" && "$cli" check --changed) >"$work/out" 2>&1 || fail "check --changed with no default branch: $(cat "$work/out")"
grep -q "cannot be told" "$work/out" || fail "missing default branch not said: $(cat "$work/out")"

# The pre-push hook of this repository runs check --changed (#827, ADR 0034): the steps and the tests the files changed
# against the merge base affect; the secret scan always; a plain check (the merge path) runs every tier 2 step in full.
root5=$(cd "$(dirname "$0")/../../../.." && pwd)
grep -v '^#' "$root5/.githooks/pre-push" | grep -q 'check --changed$' || fail "the hook of this repository does not run check --changed"
grep -v '^#' "$root5/.githooks/pre-push" | grep -q -- '--pre-push' && fail "the hook of this repository still runs --pre-push"
r5=$work/r5
git init -q -b main "$r5"
mkdir -p "$r5/.claude" "$r5/.githooks" "$r5/.github/scripts" "$r5/tools" "$r5/docs" "$r5/plugins"
cp "$root5/.githooks/pre-push" "$r5/.githooks/pre-push"
cp "$root5/.github/scripts/script-tests.sh" "$r5/.github/scripts/script-tests.sh"
ln -s "$(dirname "$cli")/.." "$r5/plugins/senior-mode"
printf '#!/usr/bin/env bash\n# covers tools/a.sh\ntouch "%s"\n' "$work/marker5" >"$r5/tools/test-a.sh"
chmod +x "$r5/tools/test-a.sh"
echo a >"$r5/tools/a.sh"; echo d >"$r5/docs/d.md"
jq -nc --arg o "$work/seen5" '{audit: false, checks: [
  {name: "script tests", run: ".github/scripts/script-tests.sh"},
  {name: "seen", run: ("if [ -n \"${SENIOR_MODE_CHANGED_FILES:-}\" ]; then cat \"$SENIOR_MODE_CHANGED_FILES\"; else echo FULL; fi >" + $o)}]}' >"$r5/.claude/senior-mode.json"
git -C "$r5" add -A && git -C "$r5" -c user.name=t -c user.email=t@t commit -q -m "chore: base"
git -C "$r5" checkout -q -b feat/5-hook
hook5() { (cd "$r5" && printf 'refs/heads/feat/5-hook %s refs/heads/feat/5-hook %s\n' "$(git rev-parse HEAD)" "$(git rev-parse main)" | .githooks/pre-push) >"$work/out" 2>&1; }
g5() { git -C "$r5" -c user.name=t -c user.email=t@t "$@"; }
# A change that touches no file a test covers: the hook finishes without running the test suite.
echo d2 >>"$r5/docs/d.md" && g5 commit -qam "docs: d"
hook5 || fail "hook: a docs change fails: $(cat "$work/out")"
grep -q "^skip  script tests \[full\]: no test file is affected by this push" "$work/out" || fail "hook: the suite was not skipped: $(cat "$work/out")"
[ ! -e "$work/marker5" ] || fail "hook: a test ran for a docs change"
grep -q "^ok    seen \[full\]" "$work/out" || fail "hook: it does not run check --changed: $(cat "$work/out")"
[ "$(cat "$work/seen5")" = docs/d.md ] || fail "hook: the checks do not get the changed paths: $(cat "$work/seen5")"
# A change a test covers: that test runs.
echo a2 >>"$r5/tools/a.sh" && g5 commit -qam "feat: a"
hook5 || fail "hook: a covered change fails: $(cat "$work/out")"
[ -e "$work/marker5" ] || fail "hook: the test covering the change did not run: $(cat "$work/out")"
# The merge path, a plain check, runs every tier 2 step in full: no narrowing, the whole suite.
rm -f "$work/marker5"
(cd "$r5" && "$cli" check) >"$work/out" 2>&1 || fail "full check fails: $(cat "$work/out")"
for step in "secret scan" "dependency audit" "new dependencies" "config" "context hygiene" "script tests" "seen"; do
  grep -Eq "^(ok    |skip  )${step}[ :(]" "$work/out" || fail "full check: step '$step' did not run: $(cat "$work/out")"
done
grep -q "7/7 checks passed" "$work/out" || fail "full check: not every step counted: $(tail -n 3 "$work/out")"
[ -e "$work/marker5" ] || fail "full check: the test suite was narrowed"
[ "$(cat "$work/seen5")" = FULL ] || fail "full check: the checks were given a list of changed paths: $(cat "$work/seen5")"
# The secret scan is never cached nor skipped: it runs on every push, however little changed, and still finds it.
mkdir -p "$r5/src"
printf 'key = %s\n' "$(printf 'AKIA%s' Q7ZK2M9XQ7ZK2M9X)" >"$r5/src/k.txt"
g5 add -A && g5 commit -qm "feat: key"
for n in 1 2; do
  hook5 && fail "hook: a secret passes (push $n)"
  grep -q "^FAIL  secret scan \[full\]" "$work/out" || fail "hook: the secret scan did not run (push $n): $(cat "$work/out")"
done
ls "$r5"/.git/senior-mode/scan-cache/secret* >/dev/null 2>&1 && fail "the secret scan has a cache"

# The presets give a changed variant for lint and tests: node (the linter and test runner of its dependencies),
# python (ruff or flake8, pytest), go (packages), rust (crates). A tool that is not named runs in full.
mkdir -p "$work/tools"
for t in npx ruff pytest go cargo; do
  # shellcheck disable=SC2016 # the stub expands $* and $TOOL_LOG when it runs
  printf '#!/usr/bin/env bash\necho "%s $*" >>"$TOOL_LOG"\n[ "%s" != pytest ] || exit 5\n' "$t" "$t" >"$work/tools/$t"
  chmod +x "$work/tools/$t"
done
export TOOL_LOG="$work/tools.log"
preset_repo() { # name preset checks-json; then the files to commit on main (stdin: path per line), the branch changes the rest
  local d=$work/p-$1
  git init -q -b main "$d"
  mkdir -p "$d/.claude"
  printf '%s\n' "$3" >"$d/.claude/senior-mode.json"
  git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@t commit -q -m "chore: base"
  git -C "$d" checkout -q -b feat/2-y
  printf '%s' "$d"
}
changed_in() { # repo, then the files to create
  local d=$1 f
  shift
  for f in "$@"; do mkdir -p "$d/$(dirname "$f")"; echo x >"$d/$f"; done
}
prun() { (cd "$1" && PATH="$work/tools:$PATH" "$cli" check --changed) >"$work/out" 2>&1; }
d=$(preset_repo node node '{"preset":"node","audit":false,"checks":[{"name":"lint","run":"npm run lint"},{"name":"test","run":"npm run test"},{"name":"build","run":"true"}]}')
echo '{"name":"app","devDependencies":{"eslint":"9","vitest":"1"}}' >"$d/package.json"; mkdir "$d/node_modules"
git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@t commit -q -m "chore: deps"
git -C "$d" update-ref refs/heads/main HEAD
changed_in "$d" src/a.ts README.md
: >"$TOOL_LOG"
prun "$d" || fail "node: check --changed fails: $(cat "$work/out")"
grep -q '^ok    lint \[changed: 1 file\]' "$work/out" || fail "node lint not narrowed: $(cat "$work/out")"
grep -q '^ok    test \[changed: 1 file\]' "$work/out" || fail "node test not narrowed: $(cat "$work/out")"
grep -q '^ok    build \[full\]' "$work/out" || fail "node build not full: $(cat "$work/out")"
[ "$(cat "$TOOL_LOG")" = "$(printf 'npx --no -- eslint src/a.ts\nnpx --no -- vitest related --run src/a.ts')" ] || fail "node commands: $(cat "$TOOL_LOG")"
rm "$d/src/a.ts"; changed_in "$d" README.md
prun "$d" || fail "node: $(cat "$work/out")"
grep -q '^skip  lint \[changed\]: no changed file to check' "$work/out" || fail "node: no source file, lint not skipped: $(cat "$work/out")"
d=$(preset_repo python python '{"preset":"python","audit":false,"checks":[{"name":"lint","run":"ruff check ."},{"name":"test","run":"pytest"}]}')
git -C "$d" update-ref refs/heads/main HEAD
changed_in "$d" pkg/m.py notes.txt
: >"$TOOL_LOG"
prun "$d" || fail "python: check --changed fails (pytest exit 5 is not a failure): $(cat "$work/out")"
[ "$(cat "$TOOL_LOG")" = "$(printf 'ruff check pkg/m.py\npytest pkg/m.py')" ] || fail "python commands: $(cat "$TOOL_LOG")"
d=$(preset_repo go go '{"preset":"go","audit":false,"checks":[{"name":"lint","run":"go vet ./..."},{"name":"test","run":"go test ./..."}]}')
git -C "$d" update-ref refs/heads/main HEAD
changed_in "$d" main.go pkg/a/x.go pkg/a/y.go pkg/b/z.txt
: >"$TOOL_LOG"
prun "$d" || fail "go: check --changed fails: $(cat "$work/out")"
[ "$(cat "$TOOL_LOG")" = "$(printf 'go vet ./. ./pkg/a\ngo test ./. ./pkg/a')" ] || fail "go commands: $(cat "$TOOL_LOG")"
d=$(preset_repo rust rust '{"preset":"rust","audit":false,"checks":[{"name":"lint","run":"cargo clippy --all-targets -- -D warnings"},{"name":"test","run":"cargo test"}]}')
git -C "$d" update-ref refs/heads/main HEAD
changed_in "$d" crates/a/Cargo.toml crates/a/src/lib.rs crates/b/Cargo.toml
: >"$TOOL_LOG"
prun "$d" || fail "rust: check --changed fails: $(cat "$work/out")"
[ "$(cat "$TOOL_LOG")" = "$(printf 'cargo clippy --manifest-path crates/a/Cargo.toml --all-targets -- -D warnings\ncargo clippy --manifest-path crates/b/Cargo.toml --all-targets -- -D warnings\ncargo test --manifest-path crates/a/Cargo.toml\ncargo test --manifest-path crates/b/Cargo.toml')" ] || fail "rust commands: $(cat "$TOOL_LOG")"
# A customised command is not replaced by the preset's variant: it runs in full.
d=$(preset_repo custom node '{"preset":"node","audit":false,"checks":[{"name":"lint","run":"make lint"}]}')
git -C "$d" update-ref refs/heads/main HEAD
changed_in "$d" src/a.ts
prun "$d"
grep -q '^FAIL  lint \[full\]' "$work/out" || fail "a customised lint is not run in full: $(cat "$work/out")"

# Packages (#418): with `packages` recorded, check runs the packages the diff affects and their dependents, not the
# others, and says so; a file outside every package, --all and the push gate run everything.
m=$work/mono
git init -q -b main "$m"
git -C "$m" remote add origin https://github.com/acme/app.git
mkdir -p "$m/.claude" "$m/node_modules"
export PK_LOG="$work/pk.log"
pkcfg() { # the commands append "<verb> <package>" to the log
  jq -nc --arg l "$PK_LOG" '{audit: false, checks: [{name: "lint", run: ("echo root lint >> " + $l)}, {name: "test", run: ("echo root test >> " + $l)},
    {name: "docs", run: ("echo docs >> " + $l)}],
    packages: (["api", "shared", "web"] | map({key: ("packages/" + .), value: {preset: "node",
      commands: ({lint: ("echo lint " + . + " >> " + $l)} + (if . == "web" then {} else {test: ("echo test " + . + " >> " + $l)} end)),
      deps: (if . == "api" then ["packages/shared"] else [] end)}}) | from_entries)}' >"$m/.claude/senior-mode.json"
}
pkcfg
printf '{"name":"root","workspaces":["packages/*"]}\n' >"$m/package.json"
for n in api shared web; do
  mkdir -p "$m/packages/$n"
  printf '{"name":"@x/%s"}\n' "$n" >"$m/packages/$n/package.json"
  echo 1 >"$m/packages/$n/index.js"
done
printf '{"name":"@x/api","dependencies":{"@x/shared":"1"}}\n' >"$m/packages/api/package.json"
echo 1 >"$m/pnpm-lock.yaml"
git -C "$m" add -A && git -C "$m" -c user.name=t -c user.email=t@t commit -q -m "chore: base"
git -C "$m" checkout -q -b feat/3-z
mkdir -p "$work/offline"
printf '#!/usr/bin/env bash\nexit 6\n' >"$work/offline/curl"
chmod +x "$work/offline/curl"
# curl cannot reach a registry: a dependency a manifest adds is not looked up.
pkrun() { : >"$PK_LOG"; (cd "$m" && PATH="$work/offline:$PATH" "$cli" check "$@") >"$work/out" 2>&1; }
pkcommit() { git -C "$m" add -A && git -C "$m" -c user.name=t -c user.email=t@t commit -q -m "$1"; }
pklog() { paste -sd, "$PK_LOG"; }
echo 2 >"$m/packages/shared/index.js"
pkcommit "feat: shared"
pkrun || fail "packages: check fails: $(cat "$work/out")"
[ "$(pklog)" = "lint api,lint shared,test api,test shared,docs" ] ||
  fail "packages: a diff in shared runs shared and its dependent api, not web, and the repository-wide checks: $(pklog)"
grep -q '^packages: 2 of 3 packages: api, shared$' "$work/out" || fail "packages: the selection is not said: $(cat "$work/out")"
grep -q 'checks passed; 2 of 3 packages: api, shared$' "$work/out" || fail "packages: the summary does not name the packages: $(cat "$work/out")"
grep -q '^ok    lint \[packages/api\]' "$work/out" || fail "packages: a package line does not name the package: $(cat "$work/out")"
: >"$GH_LOG"
(cd "$m" && "$cli" publish) >"$work/out" 2>&1 || fail "packages: publish fails: $(cat "$work/out")"
grep -q -- "-f context=senior-mode/ci -f description=.*; 2 of 3 packages: api, shared" "$GH_LOG" || fail "packages: senior-mode/ci does not carry the packages: $(cat "$GH_LOG")"
# A package no affected package defines a command for is skipped, not failed: web has no test.
git -C "$m" reset -q --hard main
echo 2 >"$m/packages/web/index.js" && pkcommit "feat: web"
pkrun || fail "packages: web only: $(cat "$work/out")"
[ "$(pklog)" = "lint web,docs" ] || fail "packages: a diff in web runs web only: $(pklog)"
grep -q '^skip  test: no affected package has a test command' "$work/out" || fail "packages: no package with a test not said: $(cat "$work/out")"
grep -q '^packages: 1 of 3 packages: web$' "$work/out" || fail "packages: web selection not said: $(cat "$work/out")"
# A file outside every package selects all, and the checks run as they are.
echo 2 >"$m/pnpm-lock.yaml"
pkcommit "chore: lock"
pkrun || fail "packages: lockfile: $(cat "$work/out")"
[ "$(pklog)" = "root lint,root test,docs" ] || fail "packages: a lockfile does not select all: $(pklog)"
grep -q 'every package: a changed file lies outside every package: pnpm-lock.yaml' "$work/out" || fail "packages: reason not said: $(cat "$work/out")"
grep -q 'checks passed; 3 of 3 packages: api, shared, web$' "$work/out" || fail "packages: all not said: $(cat "$work/out")"
# check --all runs everything whatever the diff; the push gate too.
git -C "$m" reset -q --hard main && echo 3 >"$m/packages/web/index.js" && pkcommit "feat: web again"
pkrun --all || fail "packages: --all: $(cat "$work/out")"
[ "$(pklog)" = "root lint,root test,docs" ] || fail "packages: --all does not run the root checks: $(pklog)"
grep -q '^packages: 3 of 3 packages: api, shared, web (every package: check --all)$' "$work/out" || fail "packages: --all not said: $(cat "$work/out")"
pkrun --pre-push </dev/null || fail "packages: pre-push: $(cat "$work/out")"
[ "$(pklog)" = "root lint,root test,docs" ] || fail "packages: the push gate does not run in full: $(pklog)"
grep -q 'packages' "$work/out" && fail "packages: the push gate mentions packages: $(cat "$work/out")"
# A dependency a pull request adds in a manifest is followed: web gains shared, shared changes, web runs.
git -C "$m" reset -q --hard main
printf '{"name":"@x/web","dependencies":{"@x/shared":"1"}}\n' >"$m/packages/web/package.json"
echo 4 >"$m/packages/shared/index.js"
pkcommit "feat: web uses shared"
pkrun || fail "packages: added dependency: $(cat "$work/out")"
[ "$(pklog)" = "lint api,lint shared,lint web,test api,test shared,docs" ] || fail "packages: a dependency added by the diff is not followed: $(pklog)"
grep -q '^packages: 3 of 3 packages: api, shared, web$' "$work/out" || fail "packages: added dependency selection: $(cat "$work/out")"
# The base's own edges count too: the recorded dependencies lack api -> shared, the base's manifest has it, the diff
# removes it and changes shared: api still runs.
git -C "$m" checkout -q main
jq 'del(.packages["packages/api"].deps)' "$m/.claude/senior-mode.json" >"$work/c.json" && cp "$work/c.json" "$m/.claude/senior-mode.json"
pkcommit "chore: record no deps"
git -C "$m" checkout -q -b feat/5-v
printf '{"name":"@x/api"}\n' >"$m/packages/api/package.json"
echo 5 >"$m/packages/shared/index.js"
pkcommit "feat: api drops shared"
pkrun || fail "packages: removed dependency: $(cat "$work/out")"
grep -qx 'lint api' "$PK_LOG" || fail "packages: a dependency removed by the diff is not followed: $(pklog)"

# Tiers (spec 474 §2): a check with no tier is tier 2, a tier 3 check waits for the heavy run.
tlog="$work/tiers.log"
: >"$tlog"
config "$(jq -n --arg l "$tlog" '{audit: false, checks: [{name: "plain", run: ("echo plain >>" + $l)}, {name: "two", tier: 2, run: ("echo two >>" + $l)},
  {name: "slow", tier: 3, run: ("echo slow >>" + $l)}]}')"
run check || fail "tiers: check fails: $(cat "$work/out")"
[ "$(paste -sd' ' "$tlog")" = "plain two" ] || fail "tiers: check did not run tier 2 only: $(cat "$tlog")"
grep -qx 'heavy: slow runs after the push' "$work/out" || fail "tiers: heavy line missing: $(cat "$work/out")"
grep -q '8/8 checks passed' "$work/out" || fail "tiers: the skipped check counts in the summary: $(cat "$work/out")"
: >"$tlog"
run check --tier 3 || fail "tiers: check --tier 3 fails: $(cat "$work/out")"
[ "$(cat "$tlog")" = slow ] || fail "tiers: check --tier 3 did not run the tier 3 check alone: $(cat "$tlog")"
grep -q 'secret scan' "$work/out" && fail "tiers: check --tier 3 runs the built-in checks"
grep -q 'heavy:' "$work/out" && fail "tiers: check --tier 3 prints a heavy line"
: >"$tlog"
run check --all || fail "tiers: check --all fails: $(cat "$work/out")"
[ "$(paste -sd' ' "$tlog")" = "plain two slow" ] || fail "tiers: check --all did not run both tiers: $(cat "$tlog")"
grep -q 'heavy:' "$work/out" && fail "tiers: check --all prints a heavy line"
run check --tier 4 && fail "tiers: check --tier 4 is accepted"
run check --tier 3 --all && fail "tiers: check --tier 3 --all is accepted"
# A tier 3 run is not recorded for publishing, a tier 2 run is.
rm -rf "$repo/.git/senior-mode/checks"
run check --tier 3
[ ! -e "$(cd "$repo" && git rev-parse --git-path senior-mode/checks)/$(sha)" ] || fail "tiers: a tier 3 run is recorded for publishing"
run check
[ -e "$repo/.git/senior-mode/checks/$(sha)" ] || fail "tiers: a tier 2 run is not recorded for publishing"
# No tier 3 check: --tier 3 has nothing to run and passes; a failing tier 3 check fails it.
config '{"audit":false,"checks":[{"name":"lint","run":"true"}]}'
run check --tier 3 || fail "tiers: check --tier 3 without a tier 3 check fails: $(cat "$work/out")"
grep -q '0/0 checks passed' "$work/out" || fail "tiers: summary of an empty heavy run: $(cat "$work/out")"
config '{"audit":false,"checks":[{"name":"slow","tier":3,"run":"echo boom; exit 1"}]}'
run check || fail "tiers: a failing tier 3 check fails the tier 2 run: $(cat "$work/out")"
run check --tier 3 && fail "tiers: a failing tier 3 check passes check --tier 3"
grep -q 'FAIL  slow' "$work/out" || fail "tiers: failing tier 3 check not named: $(cat "$work/out")"
# A tier other than 2 or 3, or a tier on a built-in check, is a configuration error naming the key.
config '{"audit":false,"checks":[{"name":"lint","run":"true"},{"name":"slow","tier":4,"run":"true"}]}'
run check && fail "tiers: tier 4 is accepted"
grep -q 'checks\[1\].tier must be 2 or 3, not 4' "$work/out" || fail "tiers: tier 4 error does not name the key: $(cat "$work/out")"
run config validate && fail "tiers: config validate accepts tier 4"
grep -q 'checks\[1\].tier' "$work/out" || fail "tiers: config validate does not name the key: $(cat "$work/out")"
config '{"audit":false,"checks":[{"name":"secret scan","tier":3,"run":"true"}]}'
run check && fail "tiers: a tier on the secret scan is accepted"
grep -q 'checks\[0\].tier: secret scan is a built-in' "$work/out" || fail "tiers: built-in tier error: $(cat "$work/out")"
config '{"checks":[{"name":"dependency audit","tier":2,"run":"true"}]}'
run check && fail "tiers: a tier on the dependency audit is accepted"

# The Claude trailer (#634): with commit.coAuthor false, `check` refuses a branch whose own commits carry a Co-Authored-By trailer
# naming Claude and names the commit; commits of the default branch are not the branch's own; the check runs only with the key.
git -C "$repo" update-ref refs/remotes/origin/main HEAD
git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
git -C "$repo" switch -q -c feat/634-x
config '{"audit":false,"checks":[{"name":"lint","run":"true"}],"commit":{"coAuthor":false}}'
run check || fail "N: a branch with no trailer fails: $(cat "$work/out")"
grep -q "commit trailers" "$work/out" || fail "N: the trailer check does not run with commit.coAuthor false: $(cat "$work/out")"
echo a >"$repo/a.txt"
commit -m "feat: with a trailer" -m "Co-Authored-By: Claude <noreply@anthropic.com>"
bad=$(git -C "$repo" log -1 --format=%h)
echo b >"$repo/b.txt"
commit -m "feat: clean" -m "Refs #634"
run check && fail "N: a branch commit with a Claude trailer passes"
grep -qF "$bad feat: with a trailer" "$work/out" || fail "N: the commit is not named: $(cat "$work/out")"
grep -q "feat: clean" "$work/out" && fail "N: a clean commit is named: $(cat "$work/out")"
config '{"audit":false,"checks":[{"name":"lint","run":"true"}]}'
run check || fail "N: the trailer is refused although commit.coAuthor is not false: $(cat "$work/out")"
grep -q "commit trailers" "$work/out" && fail "N: the trailer check runs without the key"
git -C "$repo" update-ref refs/remotes/origin/main HEAD
config '{"audit":false,"checks":[{"name":"lint","run":"true"}],"commit":{"coAuthor":false}}'
run check || fail "N: a trailer already on the default branch fails the branch: $(cat "$work/out")"

# The cache of checks by input files (#479): a check that declares `inputs` is skipped, as `ok    <name> (cached)`, when an
# earlier success had the same key. The fixture check counts its runs in $clog.
clog="$work/cache.log"
: >"$clog"
runs() { wc -l <"$clog" | tr -d ' '; }
cconfig() {
  config "$(jq -n --arg l "$clog" --arg f "$work/cache-fail" --argjson extra "${1:-{\}}" '{audit: false,
    checks: [{name: "lint", inputs: ["cache-src/**", "cache-eslint.config.js"], run: ("echo run >>" + $l + "; [ ! -e " + $f + " ]")}]} + $extra')"
}
mkdir -p "$repo/cache-src" "$repo/cache-docs"
echo a >"$repo/cache-src/a.ts"
echo a >"$repo/cache-docs/a.md"
echo a >"$repo/cache-eslint.config.js"
cconfig
run check || fail "O: first run fails: $(cat "$work/out")"
[ "$(runs)" = 1 ] || fail "O: the first run did not run the check: $(runs)"
grep -q 'lint (cached)' "$work/out" && fail "O: the first run is cached: $(cat "$work/out")"
run check || fail "O: second run fails: $(cat "$work/out")"
grep -q '^ok    lint (cached)$' "$work/out" || fail "O: an unchanged tree is not served from the cache: $(cat "$work/out")"
[ "$(runs)" = 1 ] || fail "O: a cached check ran: $(runs)"
grep -q '[0-9]/[0-9]* checks passed' "$work/out" || fail "O: summary missing on a cached run: $(cat "$work/out")"
# Only docs/a.md changes: still cached. src/a.ts changes: it runs.
echo b >>"$repo/cache-docs/a.md"
commit -q -m "docs: a"
run check || fail "O: $(cat "$work/out")"
grep -q '^ok    lint (cached)$' "$work/out" || fail "O: a change outside the inputs misses the cache: $(cat "$work/out")"
[ "$(runs)" = 1 ] || fail "O: a change outside the inputs ran the check: $(runs)"
echo b >>"$repo/cache-src/a.ts"
commit -q -m "feat: a"
run check || fail "O: $(cat "$work/out")"
[ "$(runs)" = 2 ] || fail "O: a change to an input did not run the check: $(runs)"
# An uncommitted edit of an input: the check runs, again on the next run (nothing was cached), then once committed.
echo c >>"$repo/cache-src/a.ts"
run check || fail "O: $(cat "$work/out")"
run check || fail "O: $(cat "$work/out")"
[ "$(runs)" = 4 ] || fail "O: the result of a dirty input was cached: $(runs)"
grep -q 'lint (cached)' "$work/out" && fail "O: a dirty input is served from the cache: $(cat "$work/out")"
commit -q -m "feat: c"
run check
run check || fail "O: $(cat "$work/out")"
[ "$(runs)" = 5 ] || fail "O: the committed edit was not cached after its run: $(runs)"
# A failed run is not cached: it runs again on the same tree, whatever changed.
echo d >>"$repo/cache-src/a.ts"
commit -q -m "feat: d"
: >"$work/cache-fail"
run check && fail "O: the failing check passes"
rm "$work/cache-fail"
run check || fail "O: $(cat "$work/out")"
[ "$(runs)" = 7 ] || fail "O: a failure was cached: $(runs)"
grep -q 'lint (cached)' "$work/out" && fail "O: a failed check is served from the cache: $(cat "$work/out")"
# A change to a listed config file, to a lockfile or to the configuration misses the cache.
run check
[ "$(runs)" = 7 ] || fail "O: the success was not cached: $(runs)"
echo b >>"$repo/cache-eslint.config.js"
commit -q -m "chore: eslint config"
run check
[ "$(runs)" = 8 ] || fail "O: a change to a listed config file hit the cache: $(runs)"
echo b >"$repo/uv.lock"
commit -q -m "chore: lockfile"
run check
[ "$(runs)" = 9 ] || fail "O: a change to the lockfile hit the cache: $(runs)"
cconfig '{"hygiene":{"days":15}}'
run check
[ "$(runs)" = 10 ] || fail "O: a change to the configuration hit the cache: $(runs)"
# --no-cache runs every check.
run check --no-cache || fail "O: $(cat "$work/out")"
[ "$(runs)" = 11 ] || fail "O: --no-cache did not run the check: $(runs)"
grep -q 'lint (cached)' "$work/out" && fail "O: --no-cache prints cached: $(cat "$work/out")"
# Two worktrees of the repository on the same tree share the cache.
git -C "$repo" worktree add -q "$work/wt-cache" -b wt-cache
(cd "$work/wt-cache" && "$cli" check) >"$work/out" 2>&1 || fail "O: check in the second worktree fails: $(cat "$work/out")"
grep -q '^ok    lint (cached)$' "$work/out" || fail "O: the second worktree does not hit the cache of the first: $(cat "$work/out")"
[ "$(runs)" = 11 ] || fail "O: the second worktree ran the check: $(runs)"
git -C "$repo" worktree remove --force "$work/wt-cache"

# The heavy tier of publish (#717): senior-mode/heavy is pending at once and the tier 3 run is detached.
export XDG_DATA_HOME="$work/xdg"
hlog="$work/heavy.log"
: >"$hlog"
cat >"$work/slow.sh" <<SLOW
echo run >>"$hlog"
if [ -e "$work/heavy-fail" ]; then echo "src/a.ts:3 error boom"; exit 1; fi
SLOW
hconfig() {
  config "$(jq -n --arg c "bash $work/slow.sh" '{audit: false, checks: [{name: "lint", run: "true"}, {name: "slow", tier: 3, run: $c}]}')"
}
hwait() {
  local k
  for ((k = 0; k < 120; k++)); do
    grep -q -- "-f state=$1 -f context=senior-mode/heavy" "$GH_LOG" && return 0
    sleep 0.5
  done
  return 1
}
git -C "$repo" update-ref refs/remotes/origin/main HEAD
git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
hconfig
run check || fail "P: $(cat "$work/out")"
: >"$GH_LOG"
t0=$(date +%s)
run publish || fail "P: publish fails with a tier 3 check: $(cat "$work/out")"
[ $(($(date +%s) - t0)) -lt 5 ] || fail "P: publish waited for the heavy run"
grep -q -- "statuses/$(sha) -f state=pending -f context=senior-mode/heavy" "$GH_LOG" || fail "P: senior-mode/heavy is not pending at once: $(cat "$GH_LOG")"
hwait success || fail "P: senior-mode/heavy does not become success: $(cat "$GH_LOG")"
[ "$(wc -l <"$hlog" | tr -d ' ')" = 1 ] || fail "P: the heavy run did not run the tier 3 check once: $(cat "$hlog")"
run publish || fail "P: $(cat "$work/out")"
sleep 1
[ "$(wc -l <"$hlog" | tr -d ' ')" = 1 ] || fail "P: a head with a heavy run got a second one"
# A failing heavy run: failure status naming the check, and the compact lines and the log path in a pull request comment.
: >"$work/heavy-fail"
hconfig
run check || fail "P: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "P: $(cat "$work/out")"
hwait failure || fail "P: a failing heavy run does not set failure: $(cat "$GH_LOG")"
grep -q -- "statuses/$(sha) -f state=failure -f context=senior-mode/heavy -f description=failed: slow" "$GH_LOG" || fail "P: failure does not name the check: $(cat "$GH_LOG")"
for k in $(seq 1 20); do grep -q "issues/12/comments -f body=" "$GH_LOG" && break; sleep 0.5; done
grep -q "issues/12/comments -f body=<!-- senior-mode:heavy -->" "$GH_LOG" || fail "P: no heavy comment on the pull request: $(cat "$GH_LOG")"
grep -qF "src/a.ts:3 slow error boom" "$GH_LOG" || fail "P: the compact failure line is not in the comment: $(cat "$GH_LOG")"
grep -qF "heavy/$(sha).log" "$GH_LOG" || fail "P: the log path is not in the comment: $(cat "$GH_LOG")"
rm "$work/heavy-fail"
# No tier 3 check: no heavy status.
config '{"audit":false,"checks":[{"name":"lint","run":"true"}]}'
run check || fail "P: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "P: $(cat "$work/out")"
grep -q "senior-mode/heavy" "$GH_LOG" && fail "P: a heavy status is set with no tier 3 check: $(cat "$GH_LOG")"
# A rebase whose git range-diff is identical: the heavy result is carried over to the new head and does not run again.
hconfig
git -C "$repo" update-ref refs/remotes/origin/main HEAD
base0=$(sha)
git -C "$repo" switch -q -c hv-old
echo x >"$repo/hv.txt"
commit -q -m "feat: hv"
old=$(sha)
run check || fail "P: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "P: $(cat "$work/out")"
hwait success || fail "P: the head to rebase gets no heavy result: $(cat "$GH_LOG")"
runs_before=$(wc -l <"$hlog" | tr -d ' ')
git -C "$repo" switch -q -c hv-base "$base0"
echo m >"$repo/hv-main.txt"
commit -q -m "chore: the base moves"
git -C "$repo" update-ref refs/remotes/origin/main HEAD
git -C "$repo" switch -q -c hv-new
git -C "$repo" -c user.name=t -c user.email=t@t cherry-pick "$old" >/dev/null || fail "P: cannot rebase the fixture"
run check || fail "P: $(cat "$work/out")"
: >"$GH_LOG"
(cd "$repo" && SENIOR_MODE_HEAVY_FROM=$old "$cli" publish) >"$work/out" 2>&1 || fail "P: publish after the rebase: $(cat "$work/out")"
grep -q -- "statuses/$(sha) -f state=success -f context=senior-mode/heavy -f description=carried over from ${old:0:7}" "$GH_LOG" || fail "P: the heavy result is not carried over: $(cat "$GH_LOG")"
grep -q "state=pending -f context=senior-mode/heavy" "$GH_LOG" && fail "P: the rebased head is set pending"
sleep 2
[ "$(wc -l <"$hlog" | tr -d ' ')" = "$runs_before" ] || fail "P: the heavy checks ran again after an identical rebase"

# Lanes (#485, spec 474 §5): in the fast lane, a tier 2 check marked "lane": "full" is deferred to the heavy run, which publish
# starts and the merge waits for; the full lane runs it before the push, as before. The lane is the one `start` recorded.
llog="$work/lane.log"
lconfig() {
  config "$(jq -n --arg l "$llog" '{audit: false, checks: [{name: "lint", run: ("echo lint >>" + $l)}, {name: "e2e", lane: "full", run: ("echo e2e >>" + $l)}]}')"
}
lane_set() { printf '%s\tcomputed\t%s\n' "$1" "$2" >"$repo/.git/senior-mode/lane-12"; }
git -C "$repo" switch -q -c feat/12-lanes
mkdir -p "$repo/.git/senior-mode"
lconfig
git -C "$repo" update-ref refs/remotes/origin/main HEAD
lane_set fast "Size S"
: >"$llog"
run check || fail "L: a fast lane fails: $(cat "$work/out")"
grep -qx 'deferred: e2e (fast lane)' "$work/out" || fail "L: the deferred check is not said: $(cat "$work/out")"
[ "$(paste -sd' ' "$llog")" = lint ] || fail "L: the fast lane ran the deferred check: $(paste -sd' ' "$llog")"
: >"$GH_LOG"
run publish || fail "L: publish of a fast lane fails: $(cat "$work/out")"
grep -q -- "statuses/$(sha) -f state=pending -f context=senior-mode/heavy" "$GH_LOG" || fail "L: a deferred check does not start the heavy run: $(cat "$GH_LOG")"
hwait success || fail "L: the heavy run of the deferred check does not succeed: $(cat "$GH_LOG")"
[ "$(paste -sd' ' "$llog")" = "lint e2e" ] || fail "L: the heavy run did not run the deferred check once: $(paste -sd' ' "$llog")"
# A deferred check that fails in the heavy run fails senior-mode/heavy, naming it.
config "$(jq -n '{audit: false, checks: [{name: "lint", run: "true"}, {name: "e2e", lane: "full", run: "echo boom; exit 1"}]}')"
run check || fail "L: a fast lane runs a failing deferred check: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "L: $(cat "$work/out")"
hwait failure || fail "L: a failing deferred check does not fail heavy: $(cat "$GH_LOG")"
grep -q -- "context=senior-mode/heavy -f description=failed: e2e" "$GH_LOG" || fail "L: the heavy failure does not name e2e: $(cat "$GH_LOG")"
# --all and --tier 3 run it in a fast lane; the push run alone defers it, whatever SENIOR_MODE_LANE says.
lconfig
: >"$llog"
run check --all || fail "L: check --all: $(cat "$work/out")"
[ "$(paste -sd' ' "$llog")" = "lint e2e" ] || fail "L: check --all did not run the deferred check: $(paste -sd' ' "$llog")"
grep -q 'deferred:' "$work/out" && fail "L: check --all defers"
: >"$llog"
run check --tier 3 || fail "L: check --tier 3: $(cat "$work/out")"
[ "$(paste -sd' ' "$llog")" = e2e ] || fail "L: check --tier 3 of a fast lane did not run the deferred check alone: $(paste -sd' ' "$llog")"
lane_set full "Size M"
: >"$llog"
(cd "$repo" && SENIOR_MODE_LANE=fast "$cli" check) >"$work/out" 2>&1 || fail "L: $(cat "$work/out")"
[ "$(paste -sd' ' "$llog")" = "lint e2e" ] || fail "L: SENIOR_MODE_LANE lightened a push run: $(paste -sd' ' "$llog")"
# The full lane runs every check before the push and starts no heavy run; so does a branch with no recorded lane.
grep -q 'deferred:' "$work/out" && fail "L: a full lane defers a check"
git -C "$repo" commit -q --allow-empty -m "chore: another head"
run check || fail "L: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "L: $(cat "$work/out")"
grep -q "senior-mode/heavy" "$GH_LOG" && fail "L: a full lane starts a heavy run: $(cat "$GH_LOG")"
rm "$repo/.git/senior-mode/lane-12"
: >"$llog"
run check || fail "L: $(cat "$work/out")"
[ "$(paste -sd' ' "$llog")" = "lint e2e" ] || fail "L: a branch with no lane deferred a check: $(paste -sd' ' "$llog")"
# Another lane than "full" on a check is a configuration error.
config "$(jq -n '{audit: false, checks: [{name: "e2e", lane: "fast", run: "true"}]}')"
run config validate && fail "L: config validate accepts \"lane\": \"fast\""
grep -q 'checks\[0\].lane\|checks/0/lane' "$work/out" || fail "L: config validate does not name the key: $(cat "$work/out")"
git -C "$repo" switch -q -

# A new check warns for `check.warnDays` days after its `since`, then blocks (#481); the clock is SENIOR_MODE_NOW.
t0=$(date -u -d 2026-06-10T12:00:00Z +%s)
at() { (cd "$repo" && SENIOR_MODE_NOW=$1 "$cli" check) >"$work/out" 2>&1; }
config '{"audit":false,"checks":[{"name":"lint","run":"true"},{"name":"newrule","run":"echo src/a.ts:3 bad; false","since":"2026-06-07"}]}'
at "$t0" || fail "warn: a failing check 3 days after its since blocks: $(cat "$work/out")"
grep -q '^warn  newrule' "$work/out" || fail "warn: the failing check is not reported as a warning: $(cat "$work/out")"
grep -q 'src/a.ts:3 newrule bad' "$work/out" || fail "warn: the findings of the warning are not shown: $(cat "$work/out")"
grep -q 'FAIL' "$work/out" && fail "warn: a warning prints FAIL: $(cat "$work/out")"
at $((t0 + 11 * 86400)) || fail "warn: day 14 blocks: $(cat "$work/out")"
at $((t0 + 12 * 86400)) && fail "warn: day 15 passes: $(cat "$work/out")"
grep -q 'FAIL  newrule' "$work/out" || fail "warn: day 15 does not name the failure: $(cat "$work/out")"
config '{"audit":false,"check":{"warnDays":2},"checks":[{"name":"lint","run":"true"},{"name":"newrule","run":"false","since":"2026-06-07"}]}'
at "$t0" && fail "warn: check.warnDays 2 still warns on day 3: $(cat "$work/out")"
# A check that passes during its period is ok, and one without `since` blocks.
config '{"audit":false,"checks":[{"name":"lint","run":"true"},{"name":"newrule","run":"true","since":"2026-06-07"}]}'
at "$t0" || fail "warn: a passing check with a since fails: $(cat "$work/out")"
grep -q '^ok    newrule' "$work/out" || fail "warn: a passing check with a since is not ok: $(cat "$work/out")"
config '{"audit":false,"checks":[{"name":"lint","run":"true"},{"name":"newrule","run":"false"}]}'
at "$t0" && fail "warn: a failing check without since passes: $(cat "$work/out")"
# The secret scan and the dependency audit never warn: a since on them is a configuration error.
config '{"audit":false,"checks":[{"name":"secret scan","since":"2026-06-07","run":"true"}]}'
run check && fail "warn: a since on the secret scan is accepted"
grep -q 'checks\[0\].since: secret scan is a built-in check that never warns' "$work/out" || fail "warn: the since error does not name the key: $(cat "$work/out")"
config '{"audit":false,"checks":[{"name":"lint","run":"true","since":"last week"}]}'
run check && fail "warn: a since that is not a date is accepted"
grep -q 'checks\[0\].since must be a date' "$work/out" || fail "warn: the date error does not name the key: $(cat "$work/out")"

# The time budget of a tier 2 run (#480, spec 474 §6): every check's time goes to check-times.jsonl, a run over `check.budget`
# (120 seconds) warns and names the slowest check, and under run or serve files one ticket for it. The clock is the file
# SENIOR_MODE_CHECK_CLOCK (milliseconds): a fixture check advances it instead of sleeping.
clock="$work/clock"
times="$repo/.git/senior-mode/check-times.jsonl"
# shellcheck disable=SC2016 # the text of a fixture command, not shell
tick() { printf 'echo $(($(cat %s) + %s)) >%s' "$clock" "$1" "$clock"; }
bconfig() {
  config "$(jq -n --arg a "$(tick "${1:-100000}")" --arg b "$(tick "${2:-50000}")" --argjson extra "${3:-{\}}" '{audit: false,
    project: {id: "PVT_1", owner: "acme", number: 3, fields: {
      Status: {id: "F_S", options: {Backlog: "o1", Ready: "o2"}}, Priority: {id: "F_P", options: {"P2 later": "o3"}},
      Size: {id: "F_Z", options: {S: "o5"}}, Paths: {id: "F_Pa"}}},
    checks: [{name: "slow", run: $a}, {name: "quick", run: $b}]} + $extra')"
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
}
brun() { (cd "$repo" && SENIOR_MODE_CHECK_CLOCK=$clock SENIOR_MODE_RETRY_DELAY=0 "$cli" "$@") >"$work/out" 2>&1; }
bserve() { (cd "$repo" && SENIOR_MODE_RUN=1 SENIOR_MODE_CHECK_CLOCK=$clock SENIOR_MODE_RETRY_DELAY=0 "$cli" "$@") >"$work/out" 2>&1; }
breset() { echo 0 >"$clock"; rm -f "$times" "$FIX/issues.json"; echo '[]' >"$FIX/issues.json"; }
tline() { jq -c --arg c "$1" 'select(.check == $c)' "$times"; }
bwarn='warning: check took .*, over the .* budget; slowest: '

# Checks of 100 and 50 seconds are over the 2-minute budget: the run passes, the warning names the 100-second check,
# and the times file has both lines with their seconds and status.
bconfig
breset
brun check || fail "R: an over-budget run fails: $(cat "$work/out")"
grep -q "^warning: check took 2m30s, over the 2m budget; slowest: slow (1m40s)$" "$work/out" || fail "R: the over-budget warning is missing or wrong: $(cat "$work/out")"
[ "$(tline slow | jq -r '[.seconds, .status] | @tsv')" = $'100\tpass' ] || fail "R: the line of slow: $(tline slow)"
[ "$(tline quick | jq -r '[.seconds, .status] | @tsv')" = $'50\tpass' ] || fail "R: the line of quick: $(tline quick)"
jq -e 'select(.check == "slow") | (.ts | type) == "string" and (.branch | type) == "string"' "$times" >/dev/null || fail "R: a line lacks ts or branch: $(tline slow)"
[ "$(wc -l <"$FIX/issues.json" | tr -d ' ')" -le 1 ] && [ "$(jq length "$FIX/issues.json")" = 0 ] || fail "R: a run outside run and serve filed a ticket: $(cat "$FIX/issues.json")"
# A failing check is recorded as a failure, still timed.
breset
config "$(jq -c --arg a "$(tick 30000); exit 1" '.checks[0].run = $a' "$repo/.claude/senior-mode.json")"
brun check && fail "R: a failing check passes"
[ "$(tline slow | jq -r '[.seconds, .status] | @tsv')" = $'30\tfail' ] || fail "R: the line of a failed check: $(tline slow)"
grep -q "$bwarn" "$work/out" && fail "R: a run under budget warns: $(cat "$work/out")"

# Under serve, the same over-budget run twice files exactly one ticket, for the slowest check.
bconfig
breset
bserve check || fail "R: an over-budget run under serve fails: $(cat "$work/out")"
echo 0 >"$clock"
bserve check || fail "R: the second run under serve fails: $(cat "$work/out")"
[ "$(jq length "$FIX/issues.json")" = 1 ] || fail "R: two over-budget runs did not leave exactly one issue: $(cat "$FIX/issues.json")"
[ "$(jq -r '.[0].title' "$FIX/issues.json")" = "perf(check): slow is the slowest check over the budget" ] || fail "R: the ticket title: $(cat "$FIX/issues.json")"
jq -r '.[0].body' "$FIX/issues.json" | grep -q "100s (pass)" || fail "R: the ticket body lacks the times of the check: $(cat "$FIX/issues.json")"
grep -q -- "issues/42/labels -f labels\[\]=check-budget" "$GH_LOG" || fail "R: the ticket is not labelled check-budget: $(grep labels "$GH_LOG")"
grep -q -- "--single-select-option-id o3" "$GH_LOG" || fail "R: the ticket is not P2 later: $(grep item-edit "$GH_LOG")"
grep -q -- "--single-select-option-id o5" "$GH_LOG" || fail "R: the ticket is not Size S: $(grep item-edit "$GH_LOG")"

# A budget of 300 holds a 150-second run: no warning, no ticket.
bconfig 100000 50000 '{"check":{"budget":300}}'
breset
bserve check || fail "R: $(cat "$work/out")"
grep -q "$bwarn" "$work/out" && fail "R: a 150-second run warns under a budget of 300: $(cat "$work/out")"
[ "$(jq length "$FIX/issues.json")" = 0 ] || fail "R: a ticket was filed under budget: $(cat "$FIX/issues.json")"

# A cached check counts zero (and its line says so); --all and --tier 3 are not held to the budget.
bconfig 100000 50000 '{"check":{"budget":60}}'
config "$(jq -c '.checks[0].inputs = ["cache-src/**"]' "$repo/.claude/senior-mode.json")"
git -C "$repo" update-ref refs/remotes/origin/main HEAD
breset
brun check || fail "R: $(cat "$work/out")"
grep -q "$bwarn" "$work/out" || fail "R: the first run (150 s, budget 60) does not warn: $(cat "$work/out")"
rm -f "$times"
echo 0 >"$clock"
brun check || fail "R: $(cat "$work/out")"
grep -q '^ok    slow (cached)$' "$work/out" || fail "R: the check is not cached on the second run: $(cat "$work/out")"
[ "$(tline slow | jq -r '[.seconds, .status] | @tsv')" = $'0\tpass' ] || fail "R: a cached check does not count zero: $(tline slow)"
grep -q "^warning: check took 50s, over" "$work/out" && fail "R: 50 s is not over a budget of 60"
config "$(jq -c '.checks[0].inputs = null | del(.checks[0].inputs) | .checks[1].tier = 3' "$repo/.claude/senior-mode.json")"
git -C "$repo" update-ref refs/remotes/origin/main HEAD
breset
brun check --all || fail "R: check --all: $(cat "$work/out")"
grep -q "$bwarn" "$work/out" && fail "R: --all is held to the budget: $(cat "$work/out")"
[ "$(tline quick | jq -r .seconds)" = 50 ] || fail "R: --all does not record the times: $(tline quick)"
breset
brun check --tier 3 || fail "R: check --tier 3: $(cat "$work/out")"
grep -q "$bwarn" "$work/out" && fail "R: --tier 3 is held to the budget: $(cat "$work/out")"
grep -q 'warning: check took' "$work/out" && fail "R: --tier 3 warns"

# #876: the pre-push gate (check --changed) skips a tree that already passed, whatever the branch name, and a check that declares
# `paths` runs only when the diff touches them; a file outside every declared path runs the full list.
r6=$work/r6
git init -q -b main "$r6"
mkdir -p "$r6/.claude" "$r6/web" "$r6/api" "$r6/docs"
run6() { (cd "$r6" && "$cli" "$@") >"$work/out" 2>&1; }
g6() { git -C "$r6" -c user.name=t -c user.email=t@t "$@"; }
jq -nc --arg o "$work/ran6" '{audit: false, checks: [
  {name: "web tests", run: ("echo web >>" + $o), paths: ["web/**"]},
  {name: "api tests", run: ("echo api >>" + $o), paths: ["api/**"]},
  {name: "always", run: ("echo always >>" + $o)}]}' >"$r6/.claude/senior-mode.json"
echo w >"$r6/web/a.txt"; echo p >"$r6/api/a.txt"; echo d >"$r6/docs/d.md"
g6 add -A && g6 commit -q -m "chore: base"
g6 checkout -q -b feat/6-web
echo w2 >>"$r6/web/a.txt" && g6 commit -qam "feat: web"
: >"$work/ran6"
run6 check --changed || fail "#876: check --changed fails: $(cat "$work/out")"
[ "$(sort "$work/ran6" | paste -sd' ')" = "always web" ] || fail "#876: a diff in web/ ran: $(paste -sd' ' "$work/ran6")"
grep -q '^skip  api tests: no changed file under its paths' "$work/out" || fail "#876: the skipped check is not told: $(cat "$work/out")"
grep -q '^ok    web tests' "$work/out" || fail "#876: web tests not run: $(cat "$work/out")"
# The same tree under another branch name (a rebase push): nothing runs again.
g6 checkout -q -b feat/6-web-r1
: >"$work/ran6"
run6 check --changed || fail "#876: the second push fails: $(cat "$work/out")"
grep -q '^ok    tree [0-9a-f]* already passed' "$work/out" || fail "#876: the passed tree is not reused: $(cat "$work/out")"
[ ! -s "$work/ran6" ] || fail "#876: a passed tree ran again: $(paste -sd' ' "$work/ran6")"
# --no-cache runs it anyway; uncommitted changes neither read nor write the record.
run6 check --changed --no-cache || fail "#876: --no-cache fails: $(cat "$work/out")"
[ -s "$work/ran6" ] || fail "#876: --no-cache did not run the checks"
echo dirty >>"$r6/web/a.txt"
: >"$work/ran6"
run6 check --changed || fail "#876: a dirty tree fails: $(cat "$work/out")"
[ -s "$work/ran6" ] || fail "#876: a dirty tree reused a record"
g6 checkout -q -- web/a.txt
# A failure is not kept: the tree runs again.
echo x >>"$r6/api/a.txt" && g6 commit -qam "feat: api"
jq '.checks[1].run = "false"' "$r6/.claude/senior-mode.json" >"$work/c6.json" && cp "$work/c6.json" "$r6/.claude/senior-mode.json" && g6 commit -qam "chore: break"
run6 check --changed && fail "#876: a failing check passes"
run6 check --changed && fail "#876: a tree that failed was kept as passed: $(cat "$work/out")"
# A diff with a file outside every declared path runs the full list.
git -C "$r6" reset -q --hard HEAD~2
g6 checkout -q -b feat/6-docs
echo d2 >>"$r6/docs/d.md" && g6 commit -qam "docs: d"
: >"$work/ran6"
run6 check --changed || fail "#876: a docs diff fails: $(cat "$work/out")"
[ "$(sort "$work/ran6" | paste -sd' ')" = "always api web" ] || fail "#876: a file outside every path did not run the full list: $(paste -sd' ' "$work/ran6")"
# A diff that touches the paths of both checks runs both; a full check is not narrowed and does not read the record.
: >"$work/ran6"
run6 check || fail "#876: full check fails: $(cat "$work/out")"
[ "$(sort "$work/ran6" | paste -sd' ')" = "always api web" ] || fail "#876: the full check was narrowed: $(paste -sd' ' "$work/ran6")"
# paths is part of the schema.
run6 config validate || fail "#876: paths rejected by the schema: $(cat "$work/out")"

# The mutation score in tier 3 (#495, spec 471 §4): the step runs with --tier 3 and not in the push gate, its failure names the file and
# both scores, and publish starts the heavy run for it: senior-mode/heavy is pending at once, the merge waits for the status.
repo="$work/repo495"
git init -q -b main "$repo"
git -C "$repo" remote add origin https://github.com/acme/app.git
mkdir -p "$repo/.claude" "$repo/src" "$work/mut495" "$work/rules495"
cp "$(dirname "$cli")/../rules/node.json" "$work/rules495/node.json"
export SENIOR_MODE_RULES_DIR=$work/rules495 MUT_REPORT=$work/mut495/report MUT_LOG=$work/mut495/log MUT_SLEEP=0
cat >"$work/mut495/stryker" <<'SH'
#!/usr/bin/env bash
echo "start $*" >>"$MUT_LOG"
sleep "$MUT_SLEEP"
while [ $# -gt 0 ]; do [ "$1" != --jsonReporter.fileName ] || cp "$MUT_REPORT" "$2"; shift; done
echo done >>"$MUT_LOG"
SH
chmod +x "$work/mut495/stryker"
export PATH="$work/mut495:$PATH"
# mrep <killed> <survived>: the report of src/a.ts.
mrep() { jq -n --argjson k "$1" --argjson s "$2" '{files: {"src/a.ts": {mutants: (([range($k)] | map({status: "Killed"})) + ([range($s)] | map({status: "Survived"})))}}}' >"$MUT_REPORT"; }
config '{"audit": false, "preset": "node", "checks": [{"name": "lint", "run": "true"}], "rules": {"packs": ["node"]}}'
printf 'export const a = 1;\n' >"$repo/src/a.ts"
printf '{"version": 1, "mutation": {"files": {"src/a.ts": 70}}}\n' >"$repo/.claude/ratchet-baseline.json"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: base"
git -C "$repo" update-ref refs/remotes/origin/main HEAD
git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
git -C "$repo" switch -q -c feat/495-mutation
printf 'export const a = 2;\n' >"$repo/src/a.ts"
git -C "$repo" -c user.name=t -c user.email=t@t commit -qam "feat: change a"
: >"$MUT_LOG"
mrep 62 38
run check --tier 3 && fail "M: a score from 70 to 62 passes the tier 3 run"
grep -q '^FAIL  mutation' "$work/out" || fail "M: the failing step is not named: $(cat "$work/out")"
grep -qF "src/a.ts: mutation score 62, the baseline says 70" "$work/out" || fail "M: file and both scores not named: $(cat "$work/out")"
mrep 7 3
run check --tier 3 || fail "M: a score of 70 fails the tier 3 run: $(cat "$work/out")"
grep -q '^ok    mutation' "$work/out" || fail "M: the mutation step did not run in tier 3: $(cat "$work/out")"
: >"$MUT_LOG"
run check || fail "M: the push gate fails: $(cat "$work/out")"
grep -q 'mutation' "$work/out" && fail "M: the push gate runs the mutation step: $(cat "$work/out")"
[ ! -s "$MUT_LOG" ] || fail "M: the push gate ran the mutation tool: $(cat "$MUT_LOG")"
# A tier 3 run in a project with no ratchet baseline has no mutation step.
git -C "$repo" rm -q --cached .claude/ratchet-baseline.json && mv "$repo/.claude/ratchet-baseline.json" "$work/mut495/baseline"
run check --tier 3 || fail "M: tier 3 with no baseline fails: $(cat "$work/out")"
grep -q 'mutation' "$work/out" && fail "M: a project with no baseline has a mutation step: $(cat "$work/out")"
git -C "$repo" reset -q --hard && mv "$work/mut495/baseline" "$repo/.claude/ratchet-baseline.json"
git -C "$repo" status --short | grep -q . && fail "M: the fixture is dirty: $(git -C "$repo" status --short)"
# The tier 3 run is detached: publish returns at once with senior-mode/heavy pending, the merge waits for the status.
export XDG_DATA_HOME="$work/xdg495"
run check || fail "M: $(cat "$work/out")"
: >"$GH_LOG"
: >"$MUT_LOG"
MUT_SLEEP=10
t0=$(date +%s)
run publish || fail "M: publish fails with a mutation step in tier 3: $(cat "$work/out")"
[ $(($(date +%s) - t0)) -lt 10 ] || fail "M: publish waited for the mutation run"
grep -q -- "statuses/$(sha) -f state=pending -f context=senior-mode/heavy" "$GH_LOG" || fail "M: senior-mode/heavy is not pending at once: $(cat "$GH_LOG")"
grep -q '^done' "$MUT_LOG" && fail "M: the mutation run was over when publish returned"
hwait success || fail "M: senior-mode/heavy does not become success: $(cat "$GH_LOG")"
grep -q '^done' "$MUT_LOG" || fail "M: the heavy run ended before the mutation tool"
# A lowered score is the heavy status failure, naming the step.
MUT_SLEEP=0
mrep 62 38
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "chore: again"
run check || fail "M: $(cat "$work/out")"
: >"$GH_LOG"
run publish || fail "M: $(cat "$work/out")"
hwait failure || fail "M: a lowered score does not set failure: $(cat "$GH_LOG")"
grep -q -- "statuses/$(sha) -f state=failure -f context=senior-mode/heavy -f description=failed: mutation" "$GH_LOG" || fail "M: failure does not name the step: $(cat "$GH_LOG")"

[ "$failures" -eq 0 ] && echo "check: all cases pass"
exit "$failures"
