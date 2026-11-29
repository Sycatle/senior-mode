# shellcheck shell=bash
# Pinned so a release does not change with the CLI's latest version; it needs Node 22 or later.
RELEASE_PLEASE=17.11.2

# Runs release-please locally (ADR 0006): tags and publishes a merged release PR, then opens or
# updates the next one. The token goes through a private file, out of the process list. `--patch` (#322, after a
# hotfix) opens that release pull request as the next patch of the latest release (`--release-as`), whatever
# the commits since say. `--summary [<tag>]` (#397) writes the human-readable summary of a release already published (the
# latest, or <tag>) at the top of its GitHub release body, and runs nothing else; `release` writes it itself after the
# `github-release` step when that step made a new release. `release.summary` false turns it off.
release() {
  local dry="" patch="" summary="" root slug token step tag as=() as_step=() before="" after="" sumon=""
  case ${1:-} in
    "") ;;
    --dry-run) dry=--dry-run ;;
    --patch) patch=true ;;
    --summary) summary=true; tag=${2:-}; shift ;;
    *) usage ;;
  esac
  [ $# -le 1 ] || usage
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repository"
  slug=$(repo_slug)
  if [ -n "$summary" ]; then
    [ -n "$tag" ] || tag=$(gh_retry api "repos/$slug/releases/latest" --jq .tag_name) || die "no latest release to summarize"
    release_summary "$tag" "$slug" "$root" || die "the summary of $tag was not written"
    return 0
  fi
  [ -f "$root/release-please-config.json" ] ||
    die "no release-please-config.json; run senior-mode setup repo"
  if [ -n "$patch" ]; then
    tag=$(gh_retry api "repos/$slug/releases/latest" --jq .tag_name) || die "no latest release to patch"
    [[ $tag =~ ([0-9]+)\.([0-9]+)\.([0-9]+)([^0-9]|$) ]] || die "the latest release $tag has no x.y.z version"
    as=(--release-as "${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((BASH_REMATCH[3] + 1))")
  fi
  token=$(mktemp)
  # shellcheck disable=SC2064 # expand now: $token is local and gone when the trap runs
  trap "rm -f '$token'" EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  gh auth token >"$token" || die "gh is not logged in; run gh auth login"
  if [ -z "$dry" ] && [ "$(config_get release.summary)" != false ]; then
    sumon=true
    before=$(gh_retry api "repos/$slug/releases/latest" --jq .tag_name 2>/dev/null) || before=""
  fi
  for step in github-release release-pr; do
    [ "$step" = release-pr ] || as_step=()
    [ "$step" != release-pr ] || as_step=("${as[@]+"${as[@]}"}")
    (cd "$root" && npx --yes "release-please@$RELEASE_PLEASE" "$step" \
      --token "$token" --repo-url "$slug" ${dry:+"$dry"} ${as_step[@]+"${as_step[@]}"}) || die "release-please $step failed"
    # A release now published (a new latest tag): its summary. A failure is said, never undoes the release.
    if [ "$step" = github-release ] && [ -n "$sumon" ]; then
      after=$(gh_retry api "repos/$slug/releases/latest" --jq .tag_name 2>/dev/null) || after=""
      [ -z "$after" ] || [ "$after" = "$before" ] || release_summary "$after" "$slug" "$root" ||
        echo "senior-mode: the summary of $after was not written; senior-mode release --summary $after retries it" >&2
    fi
  done
}

# The tickets closed by the commits of the range of release $1 (the previous tag to it, else the whole history) of $2 ($3 the
# repository root), as a JSON array of {number, title, type, breaking, goal}, in number order. A ticket is a `Closes #n`, `Fixes #n`
# or `Resolves #n` of a commit message; its type is the conventional prefix of its title (stripped from `title`), else its
# `type:` label; `breaking` is a `!` in that prefix or the label `breaking`; `goal` is the first line of its body, 300 characters
# at most. A number that is not an issue is left out.
# shellcheck disable=SC2016 # a jq program, not shell
release_tickets() {
  local tag=$1 slug=$2 root=$3 prev nums n issue out="[]"
  git -C "$root" rev-parse -q --verify "refs/tags/$tag^{commit}" >/dev/null ||
    git_bound -C "$root" fetch -q origin "refs/tags/$tag:refs/tags/$tag" 2>/dev/null ||
    { echo "senior-mode: no tag $tag here or on origin" >&2; return 1; }
  prev=$(git -C "$root" describe --tags --abbrev=0 "$tag^" 2>/dev/null) || prev=""
  nums=$(git -C "$root" log --format=%B "${prev:+$prev..}$tag" |
    { grep -oiE '(close[sd]?|fix(e[sd])?|resolve[sd]?):? +#[0-9]+' || true; } | grep -oE '[0-9]+$' | sort -un) || true
  for n in $nums; do
    issue=$(gh_retry issue view "$n" --repo "$slug" --json title,body,labels 2>/dev/null) || continue
    out=$(jq -c --argjson n "$n" --argjson all "$out" '
      . as $i
      | ($i.title | capture("^(?<t>[a-z]+)(\\([^)]*\\))?(?<b>!)?: *(?<r>.+)$") // {t: "", b: null, r: $i.title}) as $c
      | [$i.labels[]?.name] as $l
      | $all + [{number: $n, title: $c.r,
          type: (if $c.t != "" then $c.t
                 elif ($l | index("type:bug")) then "fix"
                 elif ($l | index("type:feature")) then "feat"
                 elif ($l | index("type:perf")) then "perf"
                 elif ($l | index("type:task") or index("type:chore") or index("type:spike") or index("type:docs")) then "chore"
                 else "other" end),
          breaking: ($c.b != null or ($l | index("breaking")) != null),
          goal: (($i.body // "") | split("\n") | map(select(test("\\S") and (startswith("#") | not))) | (.[0] // "")[0:300])}]' <<<"$issue") || return 1
  done
  jq -c 'sort_by(.number)' <<<"$out"
}

# A ticket the summary has to speak of: a `feat`, `fix` or `perf`, or a breaking one.
RELEASE_VISIBLE='(.type == "feat" or .type == "fix" or .type == "perf" or .breaking)'

# The faults of the summary text in the file $1 for the tickets JSON in the file $2, one per line; nothing when it is good:
# 250 words at most, no backtick, no conventional-commit prefix, every cited number a ticket of the range, every `feat` and
# `fix` ticket cited. The same whatever the language.
release_summary_faults() {
  local f=$1 t=$2 words n
  grep -q '[^[:space:]]' "$f" 2>/dev/null || { echo "the text is empty"; return 0; }
  words=$(wc -w <"$f")
  [ "$words" -le 250 ] || echo "the text has $words words: at most 250"
  ! grep -q '`' "$f" || echo "the text has a backtick: remove every one"
  ! grep -qE '(^|[^[:alnum:]_-])(feat|fix|perf|chore|docs|refactor|test|build|ci|style|revert)(\([^)]*\))?!?:' "$f" ||
    echo "the text has a conventional-commit prefix (feat:, fix(scope):): say it in plain words"
  for n in $(grep -oE '#[0-9]+' "$f" | tr -d '#' | sort -un); do
    jq -e --argjson n "$n" 'any(.[]; .number == $n)' "$t" >/dev/null || echo "#$n is not a ticket of this release: cite only the numbers of the list"
  done
  for n in $(jq -r '.[] | select(.type == "feat" or .type == "fix") | .number' "$t"); do
    grep -qE "#$n([^0-9]|\$)" "$f" || echo "the $(jq -r --argjson n "$n" '.[] | select(.number == $n) | .type' "$t") ticket #$n is not cited"
  done
  return 0
}

# The plain list of titles that stands in for a text that failed twice, from the tickets JSON in the file $1.
# shellcheck disable=SC2016 # a jq program, not shell
release_summary_fallback() {
  echo "(automatic list)"
  echo
  jq -r '.[] | select(.type == "feat" or .type == "fix" or .type == "perf" or .breaking) | "- \(.title | gsub("`"; "")) (#\(.number))"' "$1"
}

# One session of the summary: the prompt $1 (a file) on stdin, in the directory $2, with Read on the tickets file $3 and Write on
# the text file $4, and no other tool: Bash, network and every other file are out, and a tool that is not listed is denied
# (`dontAsk`). A session that fails leaves no text, and the faults say so.
release_summary_session() {
  local claude secs=${SENIOR_MODE_SUMMARY_TIMEOUT:-600}
  local -a SESSION_FLAGS
  claude=$(agent_bin) || return 1
  run_session_flags "$2"
  rm -f "$4"
  (cd "$2" && SENIOR_MODE_ROLE=docs net_bound "$secs" "$claude" -p --model sonnet --tools Read,Write \
    --allowedTools "Read(/$3)" "Write(/$4)" --permission-mode dontAsk ${SESSION_FLAGS[@]+"${SESSION_FLAGS[@]}"} \
    <"$1" >"$2/session.json" 2>"$2/session.log") || true
}

# The summary text of release $1 for the tickets JSON in the file $2, on stdout: "Maintenance release" when no ticket is a
# feat, fix, perf or breaking (no session); else the text of a session, checked, with one retry given the faults; else the
# fallback list.
release_summary_text() {
  local tag=$1 tickets=$2 dir faults lang attempt
  jq -e "any(.[]; $RELEASE_VISIBLE)" "$tickets" >/dev/null || { echo "Maintenance release"; return 0; }
  lang=$(config_get release.summaryLanguage)
  dir=$(mktemp -d)
  cp "$tickets" "$dir/tickets.json"
  faults=""
  for attempt in 1 2; do
    release_summary_prompt "$tag" "$dir/tickets.json" "$dir/summary.md" "$lang" "$faults" >"$dir/prompt"
    release_summary_session "$dir/prompt" "$dir" "$dir/tickets.json" "$dir/summary.md"
    faults=$(release_summary_faults "$dir/summary.md" "$tickets")
    if [ -z "$faults" ]; then
      cat "$dir/summary.md"
      rm -rf "$dir"
      return 0
    fi
  done
  rm -rf "$dir"
  release_summary_fallback "$tickets"
}

# Puts the summary block at the top of the body of release $1 of $2: `## Summary`, the marker, the text, the closing marker. A block
# already there (a rerun) is replaced, never repeated; the rest of the body, the changelog, is kept as it is. The text is $3.
release_summary_put() {
  local tag=$1 slug=$2 body rest start="<!-- senior-mode:summary -->" end="<!-- /senior-mode:summary -->" file
  body=$(gh_retry release view "$tag" --repo "$slug" --json body --jq .body) || return 1
  rest=$(awk -v s="$start" -v e="$end" '
    { l[NR] = $0 }
    END {
      for (i = 1; i <= NR; i++) if (l[i] == s) a = i
      for (i = a; a && i <= NR; i++) if (l[i] == e) { b = i; break }
      if (a && b) { from = a; if (a > 1 && l[a - 1] == "## Summary") from = a - 1; to = b; if (b < NR && l[b + 1] == "") to = b + 1 }
      for (i = 1; i <= NR; i++) if (!(from && i >= from && i <= to)) print l[i]
    }' <<<"$body" | sed '/./,$!d')
  file=$(mktemp)
  { printf '## Summary\n%s\n%s\n%s\n' "$start" "$3" "$end"; [ -z "$rest" ] || printf '\n%s\n' "$rest"; } >"$file"
  gh_retry release edit "$tag" --repo "$slug" --notes-file "$file" >/dev/null || { rm -f "$file"; return 1; }
  rm -f "$file"
}

# The summary of release $1 of $2 ($3 the repository root): the tickets of its range, the text, the release body. Nothing when
# release.summary is false.
release_summary() {
  local tickets text rc=0
  [ "$(config_get release.summary)" != false ] || return 0
  tickets=$(mktemp)
  release_tickets "$1" "$2" "$3" >"$tickets" || rc=$?
  [ "$rc" -ne 0 ] || text=$(release_summary_text "$1" "$tickets") || rc=$?
  rm -f "$tickets"
  [ "$rc" -eq 0 ] || return 1
  release_summary_put "$1" "$2" "$text"
}
