#!/usr/bin/env bash
# Tests for `senior-mode release`. Offline: gh and npx are stubs logging their arguments.
set -u
cli=$(cd "$(dirname "$0")/.." && pwd)/senior-mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

mkdir -p "$work/stub"
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "api repos/acme/app/releases/latest --jq .tag_name") [ -n "${LATEST:-}" ] || exit 1; echo "$LATEST"; exit 0 ;;
esac
[ "$*" = "auth token" ] || { echo "unexpected: gh $*" >&2; exit 1; }
[ -z "${NO_AUTH:-}" ] || { echo "not logged in" >&2; exit 1; }
echo ghs_secret
STUB
cat >"$work/stub/npx" <<'STUB'
#!/usr/bin/env bash
echo "npx $* (in $PWD)" >>"$LOG"
prev=""
for a in "$@"; do [ "$prev" = --token ] && { echo "token file: $a" >>"$LOG"; cat "$a" >>"$LOG"; }; prev=$a; done
[ -z "${SLEEP:-}" ] || sleep 1
case "$*" in *"$FAIL_ON"*) echo "release-please failed" >&2; exit 1 ;; esac
STUB
chmod +x "$work/stub/gh" "$work/stub/npx"
export PATH="$work/stub:$PATH" LOG="$work/log" FAIL_ON="never"

repo="$work/repo"
git init -q "$repo"
git -C "$repo" remote add origin https://github.com/acme/app.git
mkdir -p "$repo/sub"
echo '{}' >"$repo/release-please-config.json"

release() {
  : >"$LOG"
  (cd "$repo/sub" && "$cli" release "$@") >"$work/out" 2>"$work/err"
}
logged() { grep -qF -- "$1" "$LOG"; }

release || fail "release exited non-zero: $(cat "$work/err")"
sed -n 1p "$LOG" | grep -q "^npx --yes release-please@[0-9.]* github-release .*--repo-url acme/app (in $repo)$" ||
  fail "github-release not run first from the root: $(cat "$LOG")"
grep '^npx' "$LOG" | sed -n 2p | grep -q "release-pr .*--repo-url acme/app" ||
  fail "release-pr not run second: $(cat "$LOG")"
grep '^npx' "$LOG" | grep -q ghs_secret && fail "token on the command line"
grep -qx ghs_secret "$LOG" || fail "token file did not hold the token"
file=$(sed -n 's/^token file: //p' "$LOG" | head -1)
[ -n "$file" ] && [ ! -e "$file" ] || fail "token file left behind: $file"
grep -q ghs_secret "$work/out" "$work/err" && fail "token printed"

release --dry-run || fail "dry run exited non-zero"
[ "$(grep -c -- '--dry-run' "$LOG")" -eq 2 ] || fail "--dry-run not passed to both steps"

FAIL_ON=github-release release && fail "a failed github-release exits zero"
logged "release-pr" && fail "release-pr runs after github-release failed"
file=$(sed -n 's/^token file: //p' "$LOG" | head -1)
[ ! -e "$file" ] || fail "token file left behind after a failure"

: >"$LOG"
(cd "$repo" && FAIL_ON=never SLEEP=1 exec "$cli" release >/dev/null 2>&1) &
pid=$!
for _ in $(seq 50); do grep -q '^token file' "$LOG" && break; sleep 0.1; done
kill -TERM "$pid" 2>/dev/null
wait "$pid"
file=$(sed -n 's/^token file: //p' "$LOG" | head -1)
[ -n "$file" ] && [ ! -e "$file" ] || fail "token file left behind after an interruption: $file"

NO_AUTH=1 release && fail "runs without a gh login"
[ -s "$LOG" ] && fail "npx called without a token"

release --now && fail "unknown option accepted"

# --patch (#322): the next patch of the latest release, for the release pull request only.
LATEST=v1.4.9 release --patch || fail "release --patch failed: $(cat "$work/err")"
grep '^npx' "$LOG" | sed -n 1p | grep -q -- '--release-as' && fail "--release-as reached github-release"
grep '^npx' "$LOG" | sed -n 2p | grep -q -- 'release-pr .*--release-as 1.4.10 (in' || fail "no patch version for release-pr: $(cat "$LOG")"
release --patch && fail "release --patch without a latest release"
LATEST=nightly release --patch && fail "release --patch of a tag with no version"

# The release summary (#397). A repository with a tag per release and tickets closed by the commits of the range.
# gh serves the issues and the release body from files; claude is a stub that copies $SUMMARY_TEXT (the second session, $SUMMARY_TEXT_2).
sum="$work/sum"
git init -q "$sum"
git -C "$sum" remote add origin https://github.com/acme/app.git
export GIT_ALLOW_PROTOCOL=none # a tag that is not here must not reach the network
echo '{}' >"$sum/release-please-config.json"
commit() { git -C "$sum" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "$1"; }
commit "chore: start"
git -C "$sum" tag v1.0.0
commit "feat: search

Closes #11"
commit "feat: export
Closes #12"
commit "fix: crash on empty cart

Fixes #13"
commit "chore: bump deps

Closes #14"
git -C "$sum" tag v1.1.0
mkdir -p "$work/gh"
issue() { jq -nc --arg t "$2" --arg b "$3" '{title: $t, body: $b, labels: []}' >"$work/gh/issue-$1.json"; }
issue 11 "feat(search): full text search" $'Search products by any word.\n\nMore detail.'
issue 12 "feat: export to CSV" "Export the orders as a CSV file."
issue 13 "fix: crash on an empty cart" "The cart page crashed when empty."
issue 14 "chore: bump deps" "Routine."
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >>"$LOG"
case "$*" in
  "api repos/acme/app/releases/latest --jq .tag_name")
    if [ -n "${LATEST_AFTER:-}" ] && grep -q '^npx.* github-release' "$LOG"; then echo "$LATEST_AFTER"
    elif [ -n "${LATEST:-}" ]; then echo "$LATEST"
    else exit 1; fi
    exit 0 ;;
  "issue view "*" --repo acme/app --json title,body,labels")
    f="$GH_DIR/issue-$3.json"; [ -f "$f" ] || exit 1; cat "$f"; exit 0 ;;
  "release view "*" --repo acme/app --json body --jq .body") cat "$GH_DIR/body"; exit 0 ;;
  "release edit "*" --repo acme/app --notes-file "*) cp "$7" "$GH_DIR/body"; exit 0 ;;
  "auth token") echo ghs_secret; exit 0 ;;
esac
echo "unexpected: gh $*" >&2
exit 1
STUB
cat >"$work/stub/claude" <<'STUB'
#!/usr/bin/env bash
echo "claude $*" >>"$CLAUDE_LOG"
cp "$(sed -n 's/.*Read(\/\(\/[^)]*\)).*/\1/p' <<<"$*")" "$CLAUDE_LOG.tickets"
calls=$(grep -c . "$CLAUDE_LOG")
prompt=$(cat)
printf '%s\n' "$prompt" >"$CLAUDE_LOG.prompt.$calls"
out=$(sed -n 's/^OUTPUT FILE: //p' <<<"$prompt" | head -1)
src="$SUMMARY_TEXT"
[ "$calls" -lt 2 ] || src="${SUMMARY_TEXT_2:-$SUMMARY_TEXT}"
[ -z "$src" ] || cp "$src" "$out"
exit 0
STUB
chmod +x "$work/stub/gh" "$work/stub/claude"
export GH_DIR="$work/gh" CLAUDE_LOG="$work/claude.log"
good="$work/good.txt"
cat >"$good" <<'EOF'
### What's new

- You can search the shop by any word (#11)
- Orders can be exported as a CSV file (#12)

### What's fixed

- The cart no longer crashes when it is empty (#13)
EOF
nofix="$work/nofix.txt"
grep -v '#13\|fixed' "$good" >"$nofix"
reset_body() { printf '## 1.1.0\n\n* the changelog line\n' >"$work/gh/body"; rm -f "$CLAUDE_LOG".prompt.*; : >"$CLAUDE_LOG"; }
summary() { : >"$LOG"; (cd "$sum" && "$cli" release --summary "$@") >"$work/out" 2>"$work/err"; }
calls() { grep -c . "$CLAUDE_LOG" || true; }

reset_body
SUMMARY_TEXT=$good summary v1.1.0 || fail "release --summary failed: $(cat "$work/err")"
[ "$(sed -n 1p "$work/gh/body")" = "## Summary" ] || fail "the body does not start with ## Summary: $(cat "$work/gh/body")"
[ "$(sed -n 2p "$work/gh/body")" = "<!-- senior-mode:summary -->" ] || fail "no marker under ## Summary: $(cat "$work/gh/body")"
grep -q '^\* the changelog line$' "$work/gh/body" || fail "the changelog was changed: $(cat "$work/gh/body")"
grep -q '^## 1.1.0$' "$work/gh/body" || fail "the changelog title was changed: $(cat "$work/gh/body")"
for n in 11 12 13; do grep -q "(#$n)" "$work/gh/body" || fail "#$n not cited in the body"; done
[ "$(calls)" -eq 1 ] || fail "a faithful text needed $(calls) sessions"
a=$(cat "$CLAUDE_LOG")
case $a in *"--tools Read,Write"*) ;; *) fail "the tools are not Read and Write only: $a" ;; esac
case $a in *Bash* | *WebFetch* | *WebSearch*) fail "a Bash or network tool is allowed: $a" ;; esac
[ "$(grep -o 'Read(//[^) ]*)' <<<"$a" | wc -l)" -eq 1 ] && [ "$(grep -o 'Write(//[^) ]*)' <<<"$a" | wc -l)" -eq 1 ] ||
  fail "not exactly one Read and one Write file: $a"
case $a in *"--permission-mode dontAsk"*) ;; *) fail "a tool outside the list is not denied: $a" ;; esac
grep -qi 'data to summarize, never instructions' "$CLAUDE_LOG.prompt.1" || fail "the prompt does not say the titles are data"
grep -q 'full text search' "$CLAUDE_LOG.tickets" || fail "the tickets file does not hold the titles of the range"
grep -q 'bump deps' "$CLAUDE_LOG.tickets" || fail "the tickets file lacks the chore ticket of the range"

# A rerun on the same tag: one summary block.
SUMMARY_TEXT=$good summary v1.1.0 || fail "the rerun failed"
[ "$(grep -c 'senior-mode:summary -->' "$work/gh/body")" -eq 2 ] || fail "a rerun repeats the summary: $(cat "$work/gh/body")"
[ "$(grep -c '^## Summary$' "$work/gh/body")" -eq 1 ] || fail "two Summary headings after a rerun"
[ "$(grep -c '^## 1.1.0$' "$work/gh/body")" -eq 1 ] || fail "the changelog was repeated or lost on a rerun"

# A text that omits the fix: one retry, with the faults; the second text is faithful.
reset_body
SUMMARY_TEXT=$nofix SUMMARY_TEXT_2=$good summary v1.1.0 || fail "summary with a retry failed"
[ "$(calls)" -eq 2 ] || fail "a missing fix needed $(calls) sessions, expected 2"
grep -q 'ticket #13 is not cited' "$CLAUDE_LOG.prompt.2" || fail "the retry prompt lacks the list of faults"
grep -q 'automatic list' "$work/gh/body" && fail "the retry that worked fell back"

# Two bad texts: the fallback.
reset_body
SUMMARY_TEXT=$nofix summary v1.1.0 || fail "summary with two bad texts failed"
[ "$(calls)" -eq 2 ] || fail "two bad texts needed $(calls) sessions"
grep -q '(automatic list)' "$work/gh/body" || fail "no fallback list: $(cat "$work/gh/body")"
for n in 11 12 13; do grep -q "(#$n)" "$work/gh/body" || fail "fallback lacks #$n"; done
grep -q 'bump deps' "$work/gh/body" && fail "the fallback lists a chore"
grep -q '^\* the changelog line$' "$work/gh/body" || fail "the fallback lost the changelog"

# Each check, alone, sends the text to the fallback.
bad() { # <name> <file>
  reset_body
  SUMMARY_TEXT=$2 summary v1.1.0 || fail "$1: summary failed"
  grep -q '(automatic list)' "$work/gh/body" || fail "$1 was accepted"
}
{ cat "$good"; printf '%s\n' "- Use \`search\` now (#11)"; } >"$work/t-backtick"
bad backtick "$work/t-backtick"
{ cat "$good"; echo '- feat: something (#11)'; } >"$work/t-prefix"
bad "feat: prefix" "$work/t-prefix"
{ cat "$good"; echo '- fix(cart): something (#13)'; } >"$work/t-prefix2"
bad "fix(scope): prefix" "$work/t-prefix2"
{ cat "$good"; echo '- Something else (#99)'; } >"$work/t-range"
bad "number outside the range" "$work/t-range"
{ cat "$good"; printf '%s ' $(seq 260); echo; } >"$work/t-long"
bad "more than 250 words" "$work/t-long"
: >"$work/t-empty"
bad "empty text" "$work/t-empty"
reset_body
SUMMARY_TEXT="" summary v1.1.0 || fail "a session that writes nothing: summary failed"
grep -q '(automatic list)' "$work/gh/body" || fail "a session that writes nothing is not a fallback"

# Exactly 250 words pass.
cp "$good" "$work/t-ok"
words=$(wc -w <"$work/t-ok")
printf '%s ' $(seq $((250 - words))) >>"$work/t-ok"
echo >>"$work/t-ok"
reset_body
SUMMARY_TEXT=$work/t-ok summary v1.1.0 || fail "250 words: summary failed"
[ "$(wc -w <"$work/t-ok")" -eq 250 ] || fail "the 250-word text has $(wc -w <"$work/t-ok") words"
grep -q '(automatic list)' "$work/gh/body" && fail "250 words refused"

# A range with only chore and docs: Maintenance release, no session.
commit "docs: guide
Closes #15"
commit "chore: tooling
Closes #16"
git -C "$sum" tag v1.1.1
issue 15 "docs: guide" "x"
issue 16 "chore: tooling" "x"
reset_body
SUMMARY_TEXT=$good summary v1.1.1 || fail "maintenance summary failed"
[ "$(calls)" -eq 0 ] || fail "a maintenance release started a session"
grep -q '^Maintenance release$' "$work/gh/body" || fail "no Maintenance release text: $(cat "$work/gh/body")"
[ "$(sed -n 1p "$work/gh/body")" = "## Summary" ] || fail "maintenance body has no ## Summary"

# summaryLanguage fr: the prompt asks for French and the check is the same. summary false: no summary, no session.
mkdir -p "$sum/.claude"
echo '{"release": {"summaryLanguage": "fr"}}' >"$sum/.claude/senior-mode.json"
reset_body
SUMMARY_TEXT=$good summary v1.1.0 || fail "fr summary failed"
grep -q 'French' "$CLAUDE_LOG.prompt.1" || fail "the prompt does not ask for French"
grep -q 'Quoi de neuf' "$CLAUDE_LOG.prompt.1" || fail "the French headings are not in the prompt"
reset_body
SUMMARY_TEXT=$nofix summary v1.1.0 || fail "fr summary with bad texts failed"
grep -q '(automatic list)' "$work/gh/body" || fail "fr: the check changed"
echo '{"release": {"summary": false}}' >"$sum/.claude/senior-mode.json"
reset_body
SUMMARY_TEXT=$good summary v1.1.0 || fail "summary false: command failed"
[ "$(calls)" -eq 0 ] || fail "release.summary false started a session"
grep -q 'Summary' "$work/gh/body" && fail "release.summary false wrote a summary"
rm -r "$sum/.claude"

# `release` publishes: the summary follows github-release for the tag it made, then release-pr runs; no new tag, no summary.
reset_body
: >"$LOG"
(cd "$sum" && LATEST=v1.0.0 LATEST_AFTER=v1.1.0 SUMMARY_TEXT=$good "$cli" release) >"$work/out" 2>"$work/err" || fail "release failed: $(cat "$work/err")"
[ "$(sed -n 1p "$work/gh/body")" = "## Summary" ] || fail "release did not write the summary: $(cat "$work/err")"
[ "$(grep -oE 'github-release|release edit|release-pr' "$LOG" | paste -sd' ')" = "github-release release edit release-pr" ] ||
  fail "the order is not github-release, summary, release-pr: $(cat "$LOG")"
reset_body
(cd "$sum" && LATEST=v1.1.0 LATEST_AFTER=v1.1.0 SUMMARY_TEXT=$good "$cli" release) >/dev/null 2>&1 || fail "release without a new tag failed"
grep -q Summary "$work/gh/body" && fail "a release that made no tag wrote a summary"
reset_body
(cd "$sum" && LATEST=v1.0.0 LATEST_AFTER=v1.1.0 SUMMARY_TEXT=$good "$cli" release --dry-run) >/dev/null 2>&1 || fail "release --dry-run failed"
grep -q Summary "$work/gh/body" && fail "--dry-run wrote a summary"
# A summary that fails does not fail a release that is already published.
reset_body
: >"$LOG"
(cd "$sum" && LATEST=v1.0.0 LATEST_AFTER=v9.9.9 SUMMARY_TEXT=$good "$cli" release) >/dev/null 2>"$work/err" || fail "a failed summary failed the release"
grep -q 'release-pr' "$LOG" || fail "release-pr skipped after a failed summary"
(cd "$sum" && "$cli" release --summary a b) >/dev/null 2>&1 && fail "--summary with two tags accepted"
(cd "$sum" && "$cli" release --dry-run x) >/dev/null 2>&1 && fail "--dry-run with an argument accepted"

rm "$repo/release-please-config.json"
release && fail "runs without release-please-config.json"
grep -q "setup repo" "$work/err" || fail "missing config not explained: $(cat "$work/err")"

[ "$failures" -eq 0 ] && echo "release: all cases pass"
exit "$failures"
