#!/usr/bin/env bash
# Tests for the knowledge, the ADRs and the vision of the organization layer in the briefing, the goals and `check` (#459,
# spec 329 §6.2). Offline: gh is a stub keeping the commits and files of `<owner>/.github` in $FIX (ref-<name> holds a
# commit, files/<sha>/<path> its files, listed by the tree call); the cache is a temporary XDG_CACHE_HOME.
set -u
cli=$(cd "$(dirname "$0")/.." && pwd)/senior-mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

mkdir -p "$work/stub"
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_LOG"
args=("$@") inm="" prev=""
for a in "$@"; do [ "$prev" = -H ] && case $a in If-None-Match:*) inm=${a#If-None-Match: } ;; esac; prev=$a; done
nf() { printf 'HTTP/2.0 404 Not Found\r\n\r\n'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
case "${args[*]}" in
  "api -i repos/"*/commits/*)
    url=${args[2]}
    owner=$(cut -d/ -f2 <<<"$url") repo=$(cut -d/ -f3 <<<"$url") ref=${url##*/commits/}
    [ -f "$FIX/$owner-$repo" ] || nf
    sha=$(cat "$FIX/ref-$ref" 2>/dev/null) || nf
    if [ "$inm" = "\"e-$sha\"" ]; then printf 'HTTP/2.0 304 Not Modified\r\n\r\n'; echo "gh: HTTP 304" >&2; exit 1; fi
    printf 'HTTP/2.0 200 OK\r\nEtag: "e-%s"\r\nContent-Type: text/plain\r\n\r\n%s' "$sha" "$sha" ;;
  "api repos/"*/git/trees/*)
    sha=${args[1]##*/trees/} sha=${sha%%\?*}
    [ -d "$FIX/files/$sha" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    (cd "$FIX/files/$sha" && find . -type f | sed 's#^\./##' | LC_ALL=C sort | while IFS= read -r p; do printf '%s\t%s\n' "$p" "$(stat -c %s "$p")"; done) ;;
  "api repos/"*/contents/*)
    url=${args[1]}
    sha=${url##*ref=} file=${url#repos/*/*/contents/} file=${file%%\?*}
    [ -f "$FIX/files/$sha/$file" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    base64 <"$FIX/files/$sha/$file" ;;
  *"issue view"*) printf '%s\n' "$GH_ISSUE" ;;
  *"pr list"*) echo '[]' ;;
  *"api graphql"*) printf '%s\n' "$GH_PATHS" ;;
esac
STUB
chmod +x "$work/stub/gh"
export PATH="$work/stub:$PATH" GH_LOG="$work/gh.log" FIX="$work/fix" SENIOR_MODE_RETRY_DELAY=0
export XDG_CACHE_HOME="$work/cache" HOME="$work/home"
# shellcheck disable=SC2016 # backticks are Markdown in the issue body
export GH_ISSUE='{"number":12,"title":"Let people log in","state":"OPEN","projectItems":[{"status":{"name":"In progress"}}],"body":"Spec: `docs/specs/0003-login.md` §2.\n\n## Acceptance criteria\n- Given a user, then they log in."}'
export GH_PATHS='{"data":{"repository":{"issue":{"projectItems":{"nodes":[{"project":{"id":"P"},"fieldValueByName":{"text":"src/auth/**"}}]}}}}}'
# What `check` lists as keys that run a command (ORG_EXEC_KEYS of common.sh once #735 has it).
export ORG_EXEC_KEYS='["commands","checks"]'
mkdir -p "$HOME"

A=1111111111111111111111111111111111111111
today=$(date -u +%F)

repo="$work/repo"
git init -q -b main "$repo"
git -C "$repo" remote add origin https://github.com/acme/api.git
mkdir -p "$repo/.claude" "$repo/docs/specs" "$repo/docs/knowledge"
echo '{"audit":false,"checks":[{"name":"lint","run":"true"}]}' >"$repo/.claude/senior-mode.json"
printf -- '---\nid: 3\nstatus: accepted\n---\n' >"$repo/docs/specs/0003-login.md"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: start"
git -C "$repo" switch -q -c feat/12-login

ctx() { (cd "$repo" && "$cli" context) >"$work/out" 2>"$work/err" || fail "context exited non-zero: $(cat "$work/err")"; out=$(cat "$work/out"); }
run() { (cd "$repo" && "$cli" "$@") >"$work/out" 2>&1; }
pos() { grep -nF -- "$1" <<<"$out" | head -n 1 | cut -d: -f1; }
has() { grep -qF -- "$1" <<<"$out"; }
# The functions of the plugin, for what the command line only reaches through a whole status report.
# shellcheck disable=SC2016
n=$(grep -n '^case "${1:-}" in' "$cli" | head -n 1 | cut -d: -f1)
head -n $((n - 1)) "$cli" | sed "s#^SELF=.*#SELF=$cli#" >"$work/prelude.sh"
lib() { (cd "$repo" && bash -c '. "$1"; shift; "$@"' _ "$work/prelude.sh" "$@"); }
cat >"$work/hier.sh" <<'HIER'
. "$1"
jq -c --slurpfile g <(vision_goals "$PWD") "$HIERARCHY_DEF"' hierarchy($g[0])' "$2"
HIER

# A commit of the organization repository: layer <sha> [<ref>...] starts one with an empty config; put <sha> <path> <text...>.
layer() {
  local sha=$1
  shift
  mkdir -p "$FIX/files/$sha/senior-mode"
  [ -f "$FIX/files/$sha/senior-mode/config.json" ] || echo '{}' >"$FIX/files/$sha/senior-mode/config.json"
  for r in "$@"; do printf '%s' "$sha" >"$FIX/ref-$r"; done
}
put() {
  local sha=$1 f=$2
  shift 2
  mkdir -p "$(dirname "$FIX/files/$sha/senior-mode/$f")"
  printf '%s\n' "$@" >"$FIX/files/$sha/senior-mode/$f"
}
# onote <slug> <paths> <heading> [<repos>]: a valid note of the organization.
onote() {
  put "$A" "knowledge/$1.md" '---' "paths: $2" "verified: $(date -u -d '10 days ago' +%F)" 'origin: "#7"' 'kind: pitfall' ${4:+"repos: $4"} '---' '' "# $3" '' 'Body.'
}
oadr() { # <NNNN> <slug> <status> <paths> <title>
  put "$A" "adr/org-$1-$2.md" '---' "id: org-$1" "title: $5" "status: $3" ${4:+"paths: $4"} '---' '' '## Decision' '' 'We do it.'
}
reset() {
  rm -rf "$FIX" "$XDG_CACHE_HOME" "$repo/.git/senior-mode" "$repo/docs/vision.md" "$repo/docs/knowledge"/*
  mkdir -p "$FIX/files" "$repo/docs/knowledge"
  touch "$FIX/acme-.github"
  : >"$GH_LOG"
  git -C "$repo" remote set-url origin https://github.com/acme/api.git
  printf -- '---\nid: 3\nstatus: accepted\n---\n' >"$repo/docs/specs/0003-login.md"
}
rnote() { # <slug> <paths> <heading>: a note of the repository
  printf -- '---\npaths: %s\nverified: %s\norigin: "#1"\nkind: pitfall\n---\n\n# %s\n\nBody.\n' "$2" "$(date -u -d '5 days ago' +%F)" "$3" >"$repo/docs/knowledge/$1.md"
}
longhead=$(printf 'x%.0s' $(seq 1 150))

# 1. An organization note on the ticket's Paths, for this repository's name, comes after the repository's notes and
# within the budget; `repos: ["web-*"]` leaves it out of a repository named api.
reset
layer "$A" HEAD
onote org-pit '["src/auth/**"]' "$longhead"
onote web-only '["src/auth/**"]' "Only for the web repositories" '["web-*"]'
onote billing '["src/billing/**"]' "Money is cents"
rnote aa-repo '["src/auth/**"]' "Repository note"
ctx
has "knowledge/org-pit.md" || fail "1: the organization note is not in the briefing: $out"
[ "$(pos aa-repo)" -lt "$(pos org-pit)" ] || fail "1: the organization note is not after the repository's: $out"
has "web-only" && fail "1: a note for web-* is in the briefing of api: $out"
has "billing.md" && fail "1: a note on other Paths is in the briefing: $out"
[ "$(pos org-pit)" -lt "$(pos 'Current ticket')" ] || fail "1: the note is after the ticket: $out"
full=$(wc -c <<<"$out")
echo "{\"audit\":false,\"context\":{\"budget\":$(((full - 60) / 4))}}" >"$repo/.claude/senior-mode.json"
ctx
[ "$(wc -c <<<"$out")" -le "$(((full - 60) / 4 * 4))" ] || fail "1: over context.budget: $(wc -c <<<"$out") bytes, budget $(((full - 60) / 4)) tokens"
has "knowledge/org-pit.md" && fail "1: the lowest ranked item (the organization's) is kept over the budget: $out"
has "aa-repo.md" || fail "1: the repository's note is dropped before the organization's: $out"
has "omitted" || fail "1: no omission line: $out"
echo '{"audit":false,"checks":[{"name":"lint","run":"true"}]}' >"$repo/.claude/senior-mode.json"
git -C "$repo" remote set-url origin https://github.com/acme/web-shop.git
ctx
has "knowledge/web-only.md" || fail "1: a note for web-* is not in the briefing of web-shop: $out"

# 5. A superseded organization ADR is not listed; an accepted one is, after the repository's ADRs.
reset
layer "$A" HEAD
oadr 0003 tls accepted '["src/auth/**"]' "TLS everywhere"
oadr 0004 old superseded '["src/auth/**"]' "Old transport"
mkdir -p "$repo/docs/adr"
printf -- '---\nid: 0010\ntitle: Sessions\nstatus: accepted\npaths: ["src/auth/**"]\n---\n' >"$repo/docs/adr/0010-sessions.md"
ctx
has "org-0003-tls.md (accepted): TLS everywhere" || fail "5: the accepted organization ADR is not listed: $out"
has "org-0004" && fail "5: a superseded organization ADR is listed: $out"
[ "$(pos 0010-sessions)" -lt "$(pos org-0003)" ] || fail "5: the organization ADR is not after the repository's: $out"
# An ADR cited by the spec is listed whatever its paths.
oadr 0005 linked accepted '' "Cited by the spec"
printf -- '---\nid: 3\nstatus: accepted\nadrs: ["org-0005"]\n---\n' >"$repo/docs/specs/0003-login.md"
rm -rf "$XDG_CACHE_HOME"
ctx
has "org-0005-linked.md" || fail "5: an organization ADR cited by the spec is not listed: $out"
rm -rf "$repo/docs/adr"

# 2. The vision: the organization's when the repository has none; Goal: org:G2 resolves in the organization's whatever.
reset
layer "$A" HEAD
put "$A" vision.md '# Vision' '' '## Goals' '' '- G1: organization goal one' '- G2: organization goal two' '' '## Non-goals' '' '- No on-premise'
ctx
has "organization goal one" || fail "2: no organization vision in the briefing without docs/vision.md: $out"
has "No on-premise" || fail "2: the organization non-goals are not in the briefing: $out"
jq -nc '{data: {repository: {milestones: {nodes: [
  {number: 1, title: "m1", description: "Goal: G1", issues: {totalCount: 0, nodes: []}},
  {number: 2, title: "m2", description: "Goal: org:G2", issues: {totalCount: 0, nodes: []}},
  {number: 3, title: "m3", description: "Goal: G9", issues: {totalCount: 0, nodes: []}}]}}}}' >"$work/hier.json"
res=$(cd "$repo" && bash "$work/hier.sh" "$work/prelude.sh" "$work/hier.json")
[ "$(jq -c '.drift | map(.number)' <<<"$res")" = "[3]" ] || fail "2: without a vision of its own G1 and org:G2 do not both resolve in the organization's: $res"
[ "$(jq -c '.goals | map(.id)' <<<"$res")" = '["G1","G2"]' ] || fail "2: the goals are not the organization's: $res"
[ "$(jq -c '.goals | map(.milestones)' <<<"$res")" = '[["m1"],["m2"]]' ] || fail "2: the milestones are not under their goals: $res"
printf '%s\n' '# Vision' '' '## Goals' '' '- G1: own goal' '' '## Non-goals' '' '- No mobile' >"$repo/docs/vision.md"
ctx
has "own goal" || fail "2: the repository's own vision is not in the briefing: $out"
has "organization goal one" && fail "2: the organization's vision is in the briefing next to the repository's: $out"
res=$(cd "$repo" && bash "$work/hier.sh" "$work/prelude.sh" "$work/hier.json")
[ "$(jq -c '.drift | map(.number)' <<<"$res")" = "[3]" ] || fail "2: with its own vision Goal: G1 and org:G2 do not both resolve: $res"
[ "$(jq -c '.goals[] | select(.id == "G1") | .milestones' <<<"$res")" = '["m1"]' ] || fail "2: G1 is not the repository's: $res"
[ "$(jq -c '.goals[] | select(.id == "org:G2") | .milestones' <<<"$res")" = '["m2"]' ] || fail "2: org:G2 does not resolve in the organization's: $res"

# 3. check: an org- id cited by a spec resolves from the cached layer; an unknown one fails naming it; with no layer it warns.
reset
layer "$A" HEAD
oadr 0003 tls accepted '["src/auth/**"]' "TLS everywhere"
printf -- '---\nid: 3\nstatus: accepted\nadrs: ["org-0003"]\n---\n' >"$repo/docs/specs/0003-login.md"
git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: cite org-0003"
run check || fail "3: check fails on a cited org- id that exists: $(cat "$work/out")"
grep -q "^ok    org references" "$work/out" || fail "3: the org- ids are not checked: $(cat "$work/out")"
printf -- '---\nid: 3\nstatus: accepted\nadrs: ["org-0003", "org-0099"]\n---\n' >"$repo/docs/specs/0003-login.md"
git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: cite org-0099"
run check && fail "3: check passes with an org- id that is not in the layer"
grep -q "org-0099" "$work/out" || fail "3: the unknown id is not named: $(cat "$work/out")"
grep -q "FAIL  org references" "$work/out" || fail "3: the failing step is not named: $(cat "$work/out")"
grep -q "org-0003" "$work/out" && fail "3: a known id is reported: $(cat "$work/out")"
rm -f "$FIX/acme-.github"
rm -rf "$XDG_CACHE_HOME"
run check || fail "3: check fails with no layer: $(cat "$work/out")"
grep -q "warning: .*org-0099" "$work/out" || fail "3: no warning for an id that cannot be resolved: $(cat "$work/out")"
grep -q "FAIL" "$work/out" && fail "3: a failure with no layer: $(cat "$work/out")"

# 4. An invalid organization note: the briefing skips it with one line, status shows it, the repository's check stays green;
# in the .github repository check fails naming it.
reset
layer "$A" HEAD
onote good-note '["src/auth/**"]' "A good note"
put "$A" knowledge/bad-note.md '---' 'verified: 2026-01-01' 'origin: "#7"' 'kind: pitfall' '---' '' '# No paths' ''
put "$A" adr/org-0007-bad.md '---' 'id: org-0007' 'title: Bad status' 'status: maybe' '---' 'x'
ctx
has "good-note.md" || fail "4: the valid organization note is not in the briefing: $out"
has "bad-note.md" || fail "4: no line for the skipped note: $out"
[ "$(grep -c 'bad-note' <<<"$out")" = 1 ] || fail "4: the skipped note takes more than one line: $out"
grep -F "bad-note" <<<"$out" | grep -q "skipped" || fail "4: the line does not say it is skipped: $out"
grep -F "bad-note" <<<"$out" | grep -q "missing key paths" || fail "4: the line does not say why: $out"
has "org-0007" && grep -F "org-0007" <<<"$out" | grep -qv "skipped" && fail "4: an invalid organization ADR is in the briefing: $out"
sec=$(lib status_section_orgknowledge_json '{}' '{}' "$repo" 0)
jq -e '.orgKnowledge.invalid | map(.item) | index("knowledge/bad-note.md") != null and index("adr/org-0007-bad.md") != null' <<<"$sec" >/dev/null ||
  fail "4: status does not show the invalid items: $sec"
git -C "$repo" add -A && git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "chore: nothing"
run check || fail "4: the repository's check fails because of an organization note: $(cat "$work/out")"
grep -q "bad-note" "$work/out" && fail "4: the repository's check reports an organization note: $(cat "$work/out")"
# Nothing invalid: the section is empty.
put "$A" knowledge/bad-note.md '---' 'paths: ["src/**"]' "verified: $today" 'origin: "#7"' 'kind: pitfall' '---' '' '# Fixed' ''
put "$A" adr/org-0007-bad.md '---' 'id: org-0007' 'title: Fixed' 'status: proposed' '---' 'x'
B=2222222222222222222222222222222222222222
rm -rf "$FIX/files/$B"
cp -r "$FIX/files/$A" "$FIX/files/$B"
printf '%s' "$B" >"$FIX/ref-HEAD"
rm -rf "$XDG_CACHE_HOME"
[ "$(lib status_section_orgknowledge_json '{}' '{}' "$repo" 0)" = '{}' ] || fail "4: status shows items of a valid layer"
# The .github repository: the whole senior-mode/ directory is checked.
gh_repo="$work/dotgithub"
git init -q -b main "$gh_repo"
git -C "$gh_repo" remote add origin https://github.com/acme/.github.git
mkdir -p "$gh_repo/.claude" "$gh_repo/senior-mode/knowledge" "$gh_repo/senior-mode/adr"
echo '{"audit":false,"checks":[{"name":"lint","run":"true"}]}' >"$gh_repo/.claude/senior-mode.json"
rm -f "$FIX/acme-.github"
rm -rf "$XDG_CACHE_HOME"
echo '{"wip": 3}' >"$gh_repo/senior-mode/config.json"
cp "$FIX/files/$B/senior-mode/knowledge/good-note.md" "$gh_repo/senior-mode/knowledge/"
printf '%s\n' '---' 'verified: 2026-01-01' 'origin: "#7"' 'kind: pitfall' '---' '' '# No paths' >"$gh_repo/senior-mode/knowledge/bad-note.md"
printf '%s\n' '---' 'id: org-0007' 'title: Bad status' 'status: maybe' '---' 'x' >"$gh_repo/senior-mode/adr/org-0007-bad.md"
git -C "$gh_repo" add -A && git -C "$gh_repo" -c user.name=t -c user.email=t@t commit -q -m "chore: layer"
orun() { (cd "$gh_repo" && "$cli" "$@") >"$work/out" 2>&1; }
orun check && fail "4: check in the .github repository passes with an invalid note"
grep -q "FAIL  organization layer" "$work/out" || fail "4: the layer step is not named: $(cat "$work/out")"
grep -q "senior-mode/knowledge/bad-note.md: missing key paths" "$work/out" || fail "4: the invalid note is not named: $(cat "$work/out")"
grep -q "senior-mode/adr/org-0007-bad.md: status" "$work/out" || fail "4: the invalid ADR is not named: $(cat "$work/out")"
rm "$gh_repo/senior-mode/knowledge/bad-note.md" "$gh_repo/senior-mode/adr/org-0007-bad.md"
echo '{"wip": 3, "commands": {"test": "make test"}}' >"$gh_repo/senior-mode/config.json"
git -C "$gh_repo" add -A && git -C "$gh_repo" -c user.name=t -c user.email=t@t commit -q -m "chore: fix layer"
orun check || fail "4: check in the .github repository fails on a valid layer: $(cat "$work/out")"
grep -q "^ok    organization layer" "$work/out" || fail "4: the layer step is not ok: $(cat "$work/out")"
grep -q "warning: .*commands.*org.allowExec" "$work/out" || fail "4: the keys that need org.allowExec are not reported: $(cat "$work/out")"
echo '{"wip": "many"}' >"$gh_repo/senior-mode/config.json"
git -C "$gh_repo" add -A && git -C "$gh_repo" -c user.name=t -c user.email=t@t commit -q -m "chore: bad config"
orun check && fail "4: check in the .github repository passes with an invalid config.json"
grep -q "senior-mode/config.json" "$work/out" || fail "4: the invalid config.json is not named: $(cat "$work/out")"

[ "$failures" -eq 0 ] && echo "org knowledge: all cases pass"
exit "$failures"
