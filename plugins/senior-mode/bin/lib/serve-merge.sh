# shellcheck shell=bash
# A merged hotfix pull request (head matching workflow.release.hotfix, base other than the integration branch): the
# ticket `chore: back-merge <hotfix> into <integration>` that brings the fix back to the integration branch. Filed
# once per hotfix branch; a failure is said, never fatal.
serve_backmerge() {
  local pr=$2 hot integration info head base title file
  workflow_active "$RUN_ROOT" || return 0
  hot=$(workflow_get release.hotfix "$RUN_ROOT")
  integration=$(workflow_get integration "$RUN_ROOT")
  [ -n "$hot" ] && [ -n "$integration" ] || return 0
  info=$(gh_retry pr view "$pr" -R "$RUN_SLUG" --json headRefName,baseRefName --jq '[.headRefName, .baseRefName] | @tsv') || return 0
  IFS=$'\t' read -r head base <<<"$info"
  # shellcheck disable=SC2053 # a glob of workflow.release.hotfix
  [[ $head == $hot ]] && [ "$base" != "$integration" ] || return 0
  title="chore: back-merge $head into $integration"
  file=$(mktemp)
  printf '## Context\n\nThe hotfix pull request #%s merged into `%s`; `%s` lacks it.\n\n## Acceptance criteria\n\n- Given `%s` is merged, when `%s` is merged into `%s`, then `%s` holds the hotfix and its check is green.\n' \
    "$pr" "$base" "$integration" "$head" "$base" "$integration" "$integration" >"$file"
  (issue_create --title "$title" --body-file "$file" --size S --priority P1 --type chore --paths '**' --status Ready) >/dev/null ||
    echo "pull request #$pr: could not file $title" >&2
  rm -f "$file"
}

# After a merge (serve_done leaves main-verify), the head of the base branch has no senior-mode/ci status: two pull
# requests green on their own can fail together (#683). The check list runs on a detached worktree of that head and is
# published there as senior-mode/ci, as for a pull request. A failure holds every launch (the main-red hold, which the
# probe of the next polls keeps while the status is red on the head) and files a P0 ticket that names the failing
# check, a person's to take: no session starts on a red base branch. A head that already has a status is left alone.
# When the head is the one merge serve just made and its parent passed, the merge is reverted instead (serve_revert), and
# the ticket of that merge is a person's.
serve_verify_main() {
  local sha ci wt log="$SERVE_DIR/main-check.log" state desc base=${RUN_BASE#origin/} body title merges
  [ -e "$SERVE_DIR/main-verify" ] && [ "$SERVE_TERM" = false ] || return 0
  merges=$(sort -u "$SERVE_DIR/main-verify" 2>/dev/null) || merges=""
  git_bound fetch -q origin 2>/dev/null || true
  sha=$(git rev-parse -q --verify "$RUN_BASE^{commit}") || return 0
  ci=$(serve_states "$sha" | jq -r '.["senior-mode/ci"] // empty') || return 0
  rm -f "$SERVE_DIR/main-verify"
  [ -z "$ci" ] || return 0
  wt=$(worktree_path "$RUN_ROOT" "verify-main")
  git worktree remove --force "$wt" 2>/dev/null || true
  if ! git worktree add -q --detach "$wt" "$sha" 2>/dev/null; then
    echo "serve: could not open a worktree of $RUN_BASE to check it after a merge" >&2
    return 0
  fi
  serve_install "$wt" >"$log" 2>&1 || true
  (cd "$wt" && "$SELF" check) >>"$log" 2>&1 || true
  state=$(cd "$wt" && sed -n 1p "$(check_record "$sha")" 2>/dev/null) || state=""
  desc=$(cd "$wt" && sed -n 2p "$(check_record "$sha")" 2>/dev/null) || desc=""
  if ! (cd "$wt" && "$SELF" publish) >>"$log" 2>&1; then
    echo "serve: the check of $RUN_BASE after a merge could not be published (log $log)" >&2
    state=""
  fi
  git worktree remove --force "$wt" 2>/dev/null || true
  [ "$state" = failure ] || return 0
  echo "serve: $RUN_BASE (${sha:0:7}) fails its checks after a merge: $desc" >&2
  serve_hold_set main-red "senior-mode/ci is failure on $RUN_BASE (${sha:0:7}): $desc"
  [ -n "$SERVE_HELD" ] || SERVE_HELD="held, environment problem (main-red): $desc"
  ! serve_revert "$sha" "$merges" "$desc" "$log" || return 0
  title="fix($base): $base fails its checks after a merge"
  body=$(mktemp)
  printf '## Context\n\nAfter a merge, serve ran the checks on `%s` (`%s`) and they fail: %s.\n\nserve published `senior-mode/ci` failure on that commit and holds every launch until `%s` is green again. The log is `%s`.\n\n## Acceptance criteria\n\n- Given `%s` at `%s`, when the failing check is fixed or the merge that broke it is reverted, then `senior-mode check` passes on its head.\n' \
    "$base" "${sha:0:7}" "${desc:-no description}" "$base" "$log" "$base" "${sha:0:7}" >"$body"
  "$SELF" issue create --title "$title" --body-file "$body" --size S --priority "P0 now" --type bug </dev/null >/dev/null ||
    echo "serve: the ticket for the red $RUN_BASE was not filed" >&2
  rm -f "$body"
}

# The check on the commit $1, in a detached worktree of it ($2 names the worktree, its output goes to the file $3): prints
# its state (success or failure), nothing when no worktree could be opened.
serve_check_sha() {
  local wt log=$3 state
  wt=$(worktree_path "$RUN_ROOT" "$2")
  git worktree remove --force "$wt" 2>/dev/null || true
  git worktree add -q --detach "$wt" "$1" 2>/dev/null || return 0
  serve_install "$wt" >"$log" 2>&1 || true
  (cd "$wt" && "$SELF" check) >>"$log" 2>&1 || true
  state=$(cd "$wt" && sed -n 1p "$(check_record "$1")" 2>/dev/null) || state=""
  git worktree remove --force "$wt" 2>/dev/null || true
  echo "${state:-failure}"
}

# The last 40 lines of the file $1, without the lines that look like a secret (the patterns of `check`'s secret scan).
serve_revert_tail() {
  local patterns
  patterns=$(mktemp)
  awk -F'\t' '!/^#/ && NF >= 3 { print $3 }' "$(dirname "$SELF")/../secret-patterns" >"$patterns" 2>/dev/null || true
  tail -n 40 "$1" 2>/dev/null | grep -viEf "$patterns" || true
  rm -f "$patterns"
}

# A merge that turned the base branch red is reverted (spec 328 section 8.1, #312): $1 the red head, $2 the merges serve made
# since its last check (`<pull request> <ticket>` lines), $3 and $4 the failing check's description and log. It acts when
# autonomy.revert is on, there is one merge, its last commit is the head, it is not a revert itself, no revert pull request is
# open, and the check passes on its parent (the status of the parent, else a check of it). The revert goes through the gates
# as any pull request: an issue In review of its own (revert/<issue>-pr<n>, `Closes` it), its head checked and published
# here, the review and the merge by the pull request pass. The ticket is reopened: open, Backlog, needs-human, the failing
# output in a comment, one `revert` alert. A revert that conflicts or fails its own check is not opened or retried.
# Returns 0 when the pull request is opened, 1 when nothing was reverted (the issue of the red base branch follows).
serve_revert() {
  local sha=$1 merges=$2 desc=$3 log=$4 pr t pull tip n parent pstate rstate subject title out issue branch wt body m first=true failed=false
  local base=${RUN_BASE#origin/} rlog="$SERVE_DIR/revert-check.log" newpr
  local -a ident=() picks=() ticks=()
  [ "$(config_get autonomy.revert)" = true ] && [ -n "$merges" ] && [[ $merges != *$'\n'* ]] || return 1
  read -r pr t <<<"$merges"
  [[ $pr =~ ^[0-9]+$ ]] && [[ $t =~ ^[0-9]+$ ]] || return 1
  if jq -e 'any(.[]; .head.ref | startswith("revert/"))' <<<"${SERVE_PRS:-[]}" >/dev/null 2>&1; then
    echo "serve: a revert pull request is open; $RUN_BASE is not reverted again" >&2
    return 1
  fi
  pull=$(gh_retry api "repos/$RUN_SLUG/pulls/$pr") || return 1
  [[ $(jq -r '.head.ref // ""' <<<"$pull") != revert/* ]] || return 1
  tip=$(jq -r '.merge_commit_sha // empty' <<<"$pull")
  [ -n "$tip" ] && [ "$(git rev-parse -q --verify "$tip^{commit}")" = "$sha" ] || return 1
  if [ "$(git rev-list --parents -n 1 "$tip" | wc -w)" -gt 2 ]; then
    n=merge
    parent=$(git rev-parse -q --verify "$tip^1") || return 1
  else
    n=1
    [ "$(workflow_merge_flag "$RUN_ROOT")" = --squash ] || n=$(jq -r '.commits // 1' <<<"$pull")
    [[ $n =~ ^[1-9][0-9]*$ ]] || return 1
    parent=$(git rev-parse -q --verify "$tip~$n") || return 1
  fi
  pstate=$(serve_states "$parent" 2>/dev/null | jq -r '.["senior-mode/ci"] // empty') || return 1
  [ -n "$pstate" ] || pstate=$(serve_check_sha "$parent" "verify-parent" "$rlog")
  if [ "$pstate" != success ]; then
    echo "serve: $RUN_BASE was red before pull request #$pr (${parent:0:7} is $pstate): not reverted" >&2
    return 1
  fi
  subject=$(jq -r '.title // empty' <<<"$pull")
  title="revert: ${subject:-pull request #$pr} (#$pr)"
  body=$(mktemp)
  printf '## Context\n\nPull request #%s (ticket #%s) merged into `%s`, and the check of `%s` (`%s`) fails after it: %s. It passed on the parent (`%s`).\n\n## Acceptance criteria\n\n- Given `%s` at `%s`, when this revert is merged, then `senior-mode check` passes on its head.\n' \
    "$pr" "$t" "$base" "$base" "${sha:0:7}" "${desc:-no description}" "${parent:0:7}" "$base" "${sha:0:7}" >"$body"
  out=$("$SELF" issue create --title "$title" --body-file "$body" --size S --priority "P0 now" --type bug --paths '**' --status "In review" </dev/null) || out=""
  rm -f "$body"
  issue=$(sed -n 's/^#\([0-9][0-9]*\) .*(created)$/\1/p' <<<"$out" | head -n 1)
  if [ -z "$issue" ]; then
    echo "serve: the issue of the revert of pull request #$pr was not filed" >&2
    return 1
  fi
  branch="revert/$issue-pr$pr"
  wt=$(worktree_path "$RUN_ROOT" "revert-$issue")
  [ -n "$(git config user.name)" ] || ident=(-c user.name=senior-mode -c user.email=senior-mode@users.noreply.github.com)
  git worktree remove --force "$wt" 2>/dev/null || true
  git branch -D -q "$branch" 2>/dev/null || true
  if ! git worktree add -q --no-track -b "$branch" "$wt" "$sha" 2>/dev/null; then
    serve_revert_drop "$issue" "$wt" "$branch" "its worktree could not be opened"
    return 1
  fi
  if [ "$n" = merge ]; then
    git -C "$wt" revert --no-commit -m 1 "$tip" >/dev/null 2>&1 || failed=true
  else
    # Newest first: the commits of the pull request, reverted in reverse order.
    mapfile -t picks < <(git rev-list "$parent..$tip")
    git -C "$wt" revert --no-commit "${picks[@]}" >/dev/null 2>&1 || failed=true
  fi
  if [ "$failed" = true ] || ! git -C "$wt" "${ident[@]}" -c core.hooksPath=/dev/null commit -q -m "$title" -m "Reverts #$pr." -m "Refs #$t" -m "Closes #$issue" >/dev/null 2>&1; then
    serve_revert_drop "$issue" "$wt" "$branch" "reverting pull request #$pr conflicts or changes nothing"
    return 1
  fi
  serve_install "$wt" >"$rlog" 2>&1 || true
  (cd "$wt" && "$SELF" check) >>"$rlog" 2>&1 || true
  rstate=$(cd "$wt" && sed -n 1p "$(check_record "$(git rev-parse HEAD)")" 2>/dev/null) || rstate=""
  if [ "$rstate" != success ]; then
    serve_revert_drop "$issue" "$wt" "$branch" "the revert fails its own check (log $rlog)"
    return 1
  fi
  if ! git_bound -C "$wt" push -q origin "$branch" 2>/dev/null; then
    serve_revert_drop "$issue" "$wt" "$branch" "its branch could not be pushed"
    return 1
  fi
  (cd "$wt" && "$SELF" publish) >>"$rlog" 2>&1 || echo "serve: the check of $branch could not be published (log $rlog)" >&2
  out=$(printf 'Reverts #%s.\n\nRefs #%s\n\nCloses #%s\n\nAfter its merge, `check` fails on `%s` (`%s`): %s\n\nThe last lines of the output:\n\n```\n%s\n```\n' \
    "$pr" "$t" "$issue" "$base" "${sha:0:7}" "${desc:-no description}" "$(serve_revert_tail "$log")")
  newpr=$(gh_retry api "repos/$RUN_SLUG/pulls" -X POST -f title="$title" -f head="$branch" -f base="$base" -f body="$out" --jq '.number // empty') || newpr=""
  git worktree remove --force "$wt" 2>/dev/null || true
  if [ -z "$newpr" ]; then
    serve_revert_drop "$issue" "" "$branch" "its pull request could not be opened"
    return 1
  fi
  echo "serve: pull request #$pr turned $RUN_BASE red; pull request #$newpr reverts it (ticket #$t reopened, needs-human)"
  for m in $(serve_batch "$t"); do ticks+=("$m"); done
  for m in "${ticks[@]}"; do
    gh_retry api "repos/$RUN_SLUG/issues/$m" -X PATCH -f state=open >/dev/null || echo "#$m: could not reopen it" >&2
    (item_set "$m" Status Backlog) >/dev/null || echo "#$m: could not set the Status Backlog" >&2
    gh_bound api "repos/$RUN_SLUG/issues/$m/comments" -f body="Reverted: pull request #$pr turned \`$base\` red, \`$desc\`. Pull request #$newpr reverts it. The last lines of the output:

\`\`\`
$(serve_revert_tail "$log")
\`\`\`" >/dev/null || echo "#$m: could not comment on it" >&2
    if [ "$first" = true ]; then
      first=false
      notify revert "$m" "pull request #$pr (ticket #$m) turned $base red ($desc); pull request #$newpr reverts it"
    else
      gh_retry api "repos/$RUN_SLUG/issues/$m/labels" -f 'labels[]=needs-human' >/dev/null || echo "#$m: could not label it needs-human" >&2
    fi
  done
  return 0
}

# A revert that cannot be opened ($4 says why): its issue $1 is closed, its worktree $2 and branch $3 dropped.
serve_revert_drop() {
  echo "serve: the revert of the merge that turned $RUN_BASE red is not opened: $4" >&2
  gh_bound api "repos/$RUN_SLUG/issues/$1/comments" -f body="senior-mode serve: no revert pull request: $4." >/dev/null || true
  gh_retry api "repos/$RUN_SLUG/issues/$1" -X PATCH -f state=closed >/dev/null || echo "serve: could not close the revert issue #$1" >&2
  [ -z "$2" ] || git worktree remove --force "$2" 2>/dev/null || true
  git branch -D -q "$3" 2>/dev/null || true
}

# A merged pull request: counted, its time kept (last-merge, for the heartbeat), its ticket Done, and the breaker's trips start again at 0. The head of the base branch
# is checked at the next poll (serve_verify_main).
serve_done() {
  local t=$1 pr=$2 m note
  note=$(run_protected_note "$pr")
  echo "$pr $t" | state_append "$SERVE_DIR/main-verify"
  state_put "$SERVE_DIR/last-merge" "$(serve_now)"
  rm -f "$SERVE_DIR/queued-$pr" "$SERVE_DIR/rounds-$t" "$SERVE_DIR/breaker" "$SERVE_DIR/$t.wrong-test" "$SERVE_DIR/$t.retest"
  serve_close_candidates "$t" "$pr"
  serve_backmerge "$t" "$pr"
  hotfix_release "$t" "$pr"
  # Every ticket of a batch is done with its one pull request (the lead's <n>.batch).
  for m in $(serve_batch "$t"); do
    RUN_MERGED+=("#$m ${RUN_TITLE[$m]:-} (pull request #$pr)$note")
    # The lease goes before the Status: a serve killed between the two leaves a merged ticket, which the next poll sets Done.
    serve_lease_free "$m" || true
    if (item_set "$m" Status Done) >/dev/null; then
      cycle_end "$m"
    else
      echo "#$m: merged, but could not set the Status Done" >&2
      RUN_NOT_DONE+=("#$m ${RUN_TITLE[$m]:-} (pull request #$pr)")
    fi
  done
  fault_point after-done
}

# The open pull requests that another one supersedes (#821): a line `Supersedes #<old>`, judged like the hygiene report
# of `status` (a trusted claimant, no loop). Each is closed with a comment that links the newest of its chain; one that
# already has a review or a comment is told its discussion goes on there. The branch is kept. $1 is the open pull
# requests (REST); prints them without the ones closed.
# shellcheck disable=SC2016 # a jq program, not shell
serve_superseded() {
  local prs=$1 n newest talk body closed=()
  while IFS=$'\t' read -r n newest; do
    [ -n "$n" ] || continue
    talk=$( { gh_retry api "repos/$RUN_SLUG/pulls/$n" --jq '(.comments // 0) + (.review_comments // 0)' || echo 0; } | head -n 1)
    [ "$(gh_retry api "repos/$RUN_SLUG/pulls/$n/reviews" --jq length 2>/dev/null || echo 0)" = 0 ] || talk=1
    body="Superseded by #$newest, which carries this work on; this pull request is closed and its branch kept."
    [ "${talk:-0}" = 0 ] || body="$body The discussion here continues on #$newest."
    gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="$body" >/dev/null || true
    if gh_retry api "repos/$RUN_SLUG/pulls/$n" -X PATCH -f state=closed >/dev/null; then
      closed+=("$n")
      echo "serve: pull request #$n closed, superseded by #$newest" >&2
    else
      echo "serve: could not close pull request #$n, superseded by #$newest" >&2
    fi
  done < <(jq -r "$HYGIENE_DEF"'superseded([.[] | {number, title, body, draft, author: .user.login, association: .author_association,
      fork: ((.head.repo.full_name // "") != (.base.repo.full_name // ""))}])[] | select(.act) | [.number, .newest] | @tsv' <<<"$prs")
  jq -c --argjson c "$(printf '%s\n' "${closed[@]}" | jq -sc 'map(select(. != null))' 2>/dev/null || echo '[]')" \
    'map(select(.number | IN($c[]) | not))' <<<"$prs"
}

# A pull request that merged while serve was down, or died before it set the Status (spec 373, section 2): a ticket In
# review whose branch (or `Closes #<n>`) has a merged pull request and no open one is Done now, whether or not a queued-<pr>
# file remembers it, and its worktree is cleaned. $1 is the board, $2 the open pull requests. Read from GitHub at every poll.
# shellcheck disable=SC2016 # a jq program, not shell
serve_merged_done() {
  local data=$1 prs=$2 merged t pr moved=false d
  merged=$(gh_retry pr list --repo "$RUN_SLUG" --state merged --limit 50 --json number,headRefName,body) || return 0
  while IFS=$'\t' read -r t pr; do
    [ -n "$t" ] || continue
    # Done in this very poll (serve_queued): the board read above is older.
    for d in "${RUN_MERGED[@]}"; do [[ $d == "#$t "* ]] && continue 2; done
    serve_busy "$t" && continue
    serve_done "$t" "$pr"
    moved=true
  done < <(jq -r --slurpfile d <(printf '%s' "$data") --slurpfile o <(printf '%s' "$prs") '
      def ticket: try (capture("^[a-z]+/(?<n>[0-9]+)(-|$)") | .n | tonumber) catch null;
      $d[0] as $d | $o[0] as $o
      | ([$o[] | .head.ref | ticket] | map(select(. != null))) as $open
      | [.[] | . as $p
          | ([($p.headRefName | ticket)] + [($p.body // "" | scan("(?i)(?:closes|fixes|resolves) #([0-9]+)") | .[0] | tonumber)])
          | map(select(. != null))[] | {t: ., pr: $p.number}]
      | map(select(. as $x | ($open | index($x.t) | not)
          and any($d.items[]; .number == $x.t and .open and .status == "In review")))
      | unique_by(.t)[] | [.t, .pr] | @tsv' <<<"$merged")
  [ "$moved" = false ] || "$SELF" clean || echo "serve: clean failed; trying again later" >&2
}

# The pull requests queued for auto-merge (queued-<pr>: the head and the ticket): merged is read back, then
# Done; a closed one is forgotten. One whose head is no longer the queued one is a candidate again.
serve_queued() {
  local f pr sha t state
  for f in "$SERVE_DIR"/queued-*; do
    [ -e "$f" ] || continue
    case $f in *.corrupt-* | *.tmp.*) continue ;; esac
    pr=${f##*queued-}
    read -r sha t < <(state_get "$f" '[0-9a-f]+ [0-9]+') || continue
    state=$(gh_retry pr view "$pr" -R "$RUN_SLUG" --json state --jq .state) || continue
    case $state in
      MERGED) serve_done "$t" "$pr" ;;
      CLOSED) rm -f "$f" ;;
    esac
  done
}

# Does the repository allow auto-merge (#173)?
serve_auto() {
  gh_retry api "repos/$RUN_SLUG" --jq '.allow_auto_merge // false' 2>/dev/null || echo false
}

# Merges the pull request $2 of ticket $1 at head $3: queued with auto-merge when the repository allows it
# (else, or when GitHub refuses, merged now), --match-head-commit in both. Merged means the state read back is
# MERGED; only then the ticket is Done.
serve_do_merge() {
  local t=$1 pr=$2 sha=$3 err="$SERVE_DIR/$1.merge" queued=false state method
  : >"$err"
  method=$(workflow_merge_flag "$RUN_ROOT")
  fault_point before-merge
  if [ "$(serve_auto)" = true ] &&
    gh_bound pr merge "$pr" --auto "$method" --match-head-commit "$sha" -R "$RUN_SLUG" >/dev/null 2>"$err"; then
    queued=true
  elif ! gh_bound pr merge "$pr" "$method" --match-head-commit "$sha" -R "$RUN_SLUG" >/dev/null 2>"$err"; then
    serve_note "w$pr" "#$t ${RUN_TITLE[$t]:-}: pull request #$pr, the merge failed: $(head -n 1 "$err")"
    return 0
  fi
  fault_point after-merge
  state=$(gh_retry pr view "$pr" -R "$RUN_SLUG" --json state --jq .state) || state=""
  if [ "$state" = MERGED ]; then
    serve_done "$t" "$pr"
  elif [ "$queued" = true ]; then
    state_put "$SERVE_DIR/queued-$pr" "$sha $t"
    echo "#$t: pull request #$pr queued for auto-merge"
  else
    serve_note "w$pr" "#$t ${RUN_TITLE[$t]:-}: pull request #$pr, merged but GitHub says it is ${state:-unknown}"
  fi
}

# The commit among the commits of the pull request that the head $1 has over the base, and $1 itself, whose tree is $2
# and whose status senior-mode/ci is success (#412): the tree that `check` already passed. Prints its sha.
serve_tested_from() {
  local c
  while IFS= read -r c; do
    [ "$(git rev-parse "$c^{tree}" 2>/dev/null)" = "$2" ] || continue
    [ "$(serve_states "$c" 2>/dev/null | jq -r '.["senior-mode/ci"] // empty')" = success ] || continue
    echo "$c"
    return 0
  done < <(git rev-list -n 50 "$1" "^$RUN_BASE" 2>/dev/null; git rev-parse "$1")
  return 1
}

# After a rebase of the pull request $2 (ticket $1) from head $3 to head $4 (branch $5): check and publish on
# the new head, then the review is carried over when `git range-diff` finds the same patches, or asked again
# when it finds any change (the head has no review status, so the next poll starts a reviewer). A new head whose
# tree is one that `check` passed with senior-mode/ci success (#412) runs no check: its result is carried over, the
# description names the tree and the commit, and publish only adds what depends on the head (security).
serve_requalify() {
  local t=$1 pr=$2 old=$3 new=$4 ref=$5 wt log="$SERVE_DIR/$1.check.log" same=false ob nb ci review rd tree from="" ran heavy_from
  git_bound fetch -q origin 2>/dev/null || true
  if git cat-file -e "$old^{commit}" 2>/dev/null && git cat-file -e "$new^{commit}" 2>/dev/null &&
    ob=$(git merge-base "$old" "$new") && nb=$(git merge-base "$RUN_BASE" "$new") &&
    rd=$(git range-diff --no-color "$ob..$old" "$nb..$new" 2>/dev/null) && [ -n "$rd" ] &&
    printf '%s\n' "$rd" | state_write "$SERVE_DIR/$t.range-diff" &&
    awk 'NF && $3 != "=" { bad = 1 } END { exit (bad || NR == 0) }' "$SERVE_DIR/$t.range-diff"; then
    same=true
  fi
  # With the same patches the heavy result of the old head is carried over by publish (#717).
  heavy_from=""
  [ "$same" != true ] || heavy_from=$old
  tree=$(git rev-parse "$new^{tree}" 2>/dev/null) && from=$(serve_tested_from "$old" "$tree") || from=""
  if [ -n "$from" ]; then
    log=$SERVE_DIR/$t.carry.log
    ran="the tree of the new head (\`${tree:0:12}\`) is the tree of \`${from:0:7}\`, which has senior-mode/ci success, so that status is carried over and no check ran"
    if ! (cd "$RUN_ROOT" && mkdir -p "$(dirname "$(check_record x)")" &&
      printf 'success\ncarried over from %s: same tree %s, no check ran\n' "${from:0:7}" "${tree:0:12}" >"$(check_record "$new")" &&
      SENIOR_MODE_HEAVY_FROM=$heavy_from "$SELF" publish "$new") >"$log" 2>&1; then
      serve_needs_human "$t" "$pr" "it was rebased on $RUN_BASE but its check result could not be published (log $log)"
      return 0
    fi
  else
    ran="check and publish ran again"
    wt=$(worktree_path "$RUN_ROOT" "integrate-$t")
    git worktree remove --force "$wt" 2>/dev/null || true
    if ! git worktree add -q --detach "$wt" "$new" 2>/dev/null; then
      serve_needs_human "$t" "$pr" "it was rebased on $RUN_BASE but a worktree of the new head could not be opened to check it"
      return 0
    fi
    serve_install "$wt" >"$log" 2>&1 || true
    (cd "$wt" && "$SELF" check) >>"$log" 2>&1 || true
    if ! (cd "$wt" && SENIOR_MODE_HEAVY_FROM=$heavy_from "$SELF" publish) >>"$log" 2>&1; then
      git worktree remove --force "$wt" 2>/dev/null || true
      serve_needs_human "$t" "$pr" "it was rebased on $RUN_BASE but its check result could not be published (log $log)"
      return 0
    fi
    git worktree remove --force "$wt" 2>/dev/null || true
  fi
  rm -f "$SERVE_DIR/rebased-$pr"
  ci=$(serve_states "$new" | jq -r '.["senior-mode/ci"] // empty') || ci=""
  if [ "$ci" != success ]; then
    serve_needs_human "$t" "$pr" "it was rebased on $RUN_BASE and its check is $ci now (log $log)"
    return 0
  fi
  review=$(serve_states "$old" | jq -r '.["senior-mode/review"] // empty') || review=""
  if [ "$same" = true ] && [ "$review" = success ]; then
    gh_retry api "repos/$RUN_SLUG/statuses/$new" -f state=success -f context=senior-mode/review \
      -f description="carried over from ${old:0:7}: git range-diff shows the same patches" >/dev/null ||
      echo "#$t: could not carry the review over to ${new:0:7}" >&2
    gh_bound api "repos/$RUN_SLUG/issues/$pr/comments" -f body="senior-mode serve rebased this pull request on $RUN_BASE (\`${old:0:7}\` to \`${new:0:7}\`): \`git range-diff\` shows the same patches, so the review of \`${old:0:7}\` is carried over; $ran." >/dev/null || true
  else
    gh_bound api "repos/$RUN_SLUG/issues/$pr/comments" -f body="senior-mode serve rebased this pull request on $RUN_BASE (\`${old:0:7}\` to \`${new:0:7}\`): \`git range-diff\` shows changes, so $ran and a new review is requested." >/dev/null || true
  fi
}

# The pull request $2 of ticket $1 (head $3, branch $4) is behind its base: rebased on the server
# (`gh pr update-branch --rebase`), then requalified. Returns 0 when the head moved (new head in SERVE_HEAD),
# 1 when not, 2 for a conflict.
serve_rebase() {
  local t=$1 pr=$2 old=$3 ref=$4 new="" i err="$SERVE_DIR/$1.rebase"
  git_bound fetch -q origin "$ref" 2>/dev/null || true
  state_put "$SERVE_DIR/rebased-$pr" "$old"
  if ! gh_bound pr update-branch "$pr" --rebase -R "$RUN_SLUG" >/dev/null 2>"$err"; then
    rm -f "$SERVE_DIR/rebased-$pr"
    if grep -qi conflict "$err"; then return 2; fi
    serve_note "w$pr" "#$t ${RUN_TITLE[$t]:-}: pull request #$pr, it is behind $RUN_BASE and could not be updated: $(head -n 1 "$err")"
    return 1
  fi
  for ((i = 0; i < 6; i++)); do
    new=$(gh_retry api "repos/$RUN_SLUG/pulls/$pr" --jq .head.sha) || new=""
    { [ -n "$new" ] && [ "$new" != "$old" ]; } && break
    sleep "${SENIOR_MODE_POLL:-15}"
  done
  if [ -z "$new" ] || [ "$new" = "$old" ]; then
    echo "#$t: pull request #$pr is being rebased; looking again at the next poll" >&2
    return 1
  fi
  serve_requalify "$t" "$pr" "$old" "$new" "$ref"
}

# The pull request $2 of ticket $1 (branch $3) conflicts with its base only in files of serve.sharedPaths (#719): serve
# rebases the branch itself in a worktree, resolves each conflicted file with the additive merge (lib/additive.sh), pushes
# with --force-with-lease on that branch only, says so on the pull request and requalifies the new head (serve_requalify).
# Returns 0 when it did, or when the branch already has the base (a stale state); 1 when it did not (nothing is left behind,
# the reason is logged): the integrator takes over.
serve_additive() {
  local t=$1 pr=$2 ref=$3 paths wt old new files f why="" rc=0 all="" tmp b o th
  paths=$(additive_shared_paths)
  [ -n "$paths" ] || return 1
  old=$(git rev-parse "origin/$ref" 2>/dev/null) || return 1
  if git merge-base --is-ancestor "$RUN_BASE" "$old" 2>/dev/null; then
    # The branch already has the base (the train, or an earlier call of this poll, resolved it): the state read is stale.
    echo "#$t: pull request #$pr already has $RUN_BASE in its branch; looking again at the next poll"
    return 0
  fi
  wt=$(worktree_path "$RUN_ROOT" "additive-$t")
  git worktree remove --force "$wt" 2>/dev/null || true
  git worktree add -q --detach "$wt" "$old" 2>/dev/null || return 1
  tmp=$(mktemp -d) || return 1
  git -C "$wt" -c core.hooksPath=/dev/null rebase -q "$RUN_BASE" >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 0 ] && why="the rebase found no conflict to resolve"
  while [ "$rc" -ne 0 ]; do
    files=$(git -C "$wt" diff --name-only --diff-filter=U)
    [ -n "$files" ] || { why="the rebase stopped with no conflicted file"; break; }
    while IFS= read -r f; do
      grep -Fxq -- "$f" <<<"$paths" || { why="$f conflicts and is not in serve.sharedPaths"; break 2; }
      git -C "$wt" show ":1:$f" >"$tmp/b" 2>/dev/null && git -C "$wt" show ":2:$f" >"$tmp/o" 2>/dev/null &&
        git -C "$wt" show ":3:$f" >"$tmp/t" 2>/dev/null || { why="$f has no common version on both sides"; break 2; }
      why=$(additive_resolve "$wt" "$f" "$tmp/b" "$tmp/o" "$tmp/t" 2>&1 >/dev/null) || { why=$(head -n 1 <<<"$why"); break 2; }
      why=""
      all=$all${all:+, }\`$f\`
    done <<<"$files"
    rc=0
    GIT_EDITOR=true git -C "$wt" -c core.hooksPath=/dev/null rebase --continue >/dev/null 2>&1 || rc=$?
  done
  rm -rf "$tmp"
  if [ -z "$why" ] && [ -n "$all" ]; then
    new=$(git -C "$wt" rev-parse HEAD)
    git_bound -C "$wt" push -q --force-with-lease="refs/heads/$ref:$old" origin "HEAD:refs/heads/$ref" >/dev/null 2>&1 ||
      why="the push of $ref was refused"
  fi
  if [ -n "$why" ] || [ -z "$all" ]; then
    git -C "$wt" rebase --abort 2>/dev/null || true
    git worktree remove --force "$wt" 2>/dev/null || true
    echo "#$t: pull request #$pr conflicts with $RUN_BASE; the mechanical merge of the shared files did not apply (${why:-no conflict found}); the integrator resolves it"
    return 1
  fi
  git worktree remove --force "$wt" 2>/dev/null || true
  echo "#$t: pull request #$pr conflicted with $RUN_BASE on $all, in serve.sharedPaths; serve resolved it mechanically"
  gh_bound api "repos/$RUN_SLUG/issues/$pr/comments" -f body="senior-mode serve resolved the conflict with $RUN_BASE mechanically on $all (serve.sharedPaths: each side's additions kept), with no integrator session. It pushed \`${old:0:7}\` to \`${new:0:7}\` on \`$ref\` with \`--force-with-lease\`." >/dev/null || true
  serve_requalify "$t" "$pr" "$old" "$new" "$ref"
}

# The pull request $2 of ticket $1 (branch $3) conflicts with its base: an Opus integrator session resolves it
# on the branch <branch>-r2 (-r3 the second time), in a worktree of its own, and opens a pull request that says
# "Supersedes #<old>". A resolution that was tried twice is a person's. Returns 0 when a session started.
serve_conflict() {
  local t=$1 pr=$2 ref=$3 base=$3 k=2 new wt ro stopped="" rc=0
  if [[ $ref =~ ^(.*)-r([0-9]+)$ ]]; then
    base=${BASH_REMATCH[1]}
    k=$((BASH_REMATCH[2] + 1))
  fi
  if [ "$k" -gt 3 ]; then
    serve_needs_human "$t" "$pr" "it conflicts with $RUN_BASE again after the integrator resolved it twice"
    return 1
  fi
  git_bound fetch -q origin 2>/dev/null || true
  ! serve_additive "$t" "$pr" "$ref" || return 0
  ro=$(serve_readonly_changed "$ref")
  [ -n "$ro" ] || serve_can_launch "$t" || return 1
  # The next free -rN: a branch an earlier attempt pushed is not overwritten.
  while git_bound ls-remote --exit-code -q origin "refs/heads/$base-r$k" >/dev/null 2>&1 && [ "$k" -le 3 ]; do k=$((k + 1)); done
  if [ "$k" -gt 3 ]; then
    serve_needs_human "$t" "$pr" "it conflicts with $RUN_BASE and every branch up to $base-r3 is taken"
    return 1
  fi
  new=$base-r$k
  wt=$(worktree_path "$RUN_ROOT" "$t-r$k")
  git worktree remove --force "$wt" 2>/dev/null || true
  git branch -D -q "$new" 2>/dev/null || true
  if ! git worktree add -q --no-track -b "$new" "$wt" "origin/$ref" 2>/dev/null; then
    serve_needs_human "$t" "$pr" "it conflicts with $RUN_BASE and a worktree for the integrator could not be opened on $new"
    return 1
  fi
  if [ -n "$ro" ]; then
    serve_daemon_rebase "$t" "$pr" "$ref" "$new" "$wt" "$ro" || rc=$?
    [ "$rc" -eq 3 ] || return "$rc"
    stopped=$(git -C "$wt" diff --name-only --diff-filter=U | paste -sd, -)
    serve_can_launch "$t" || {
      git -C "$wt" rebase --abort 2>/dev/null || true
      return 1
    }
  fi
  RUN_ROLE[$t]=integrator
  unset 'RUN_CWD[$t]'
  RUN_WT[$t]=$wt
  RUN_BRANCH[$t]=$new
  state_put "$RUN_DIR/$t.oldpr" "$pr"
  serve_integrator_prompt "$t" "${RUN_TITLE[$t]:-}" "$ref" "$pr" "$new" "$stopped" | state_write "$RUN_DIR/$t.prompt"
  echo "#$t: pull request #$pr conflicts with $RUN_BASE; the integrator resolves it on $new"
  if run_launch "$t" opus; then running+=("$t"); fi
}

# The files the session sandbox keeps read-only (Claude Code write-protects its settings files): a session cannot
# rebase a branch over a change of one of them (#818).
SANDBOX_READONLY_RE='^\.claude/settings(\.local)?\.json$'

# The read-only files (SANDBOX_READONLY_RE) that $RUN_BASE changed since the branch $1 left it, one per line.
serve_readonly_changed() {
  local mb
  mb=$(git merge-base "$RUN_BASE" "origin/$1" 2>/dev/null) || return 0
  git -c core.quotePath=false diff --name-only "$mb" "$RUN_BASE" 2>/dev/null | grep -E "$SANDBOX_READONLY_RE" || true
}

# The rebase of the pull request $2 (ticket $1, branch $3) that a session cannot do, because $RUN_BASE changed a file it
# keeps read-only ($6): serve does it in the worktree $5 of the branch $4 (#818), outside any sandbox. Clean: the branch is
# pushed, a pull request with `Supersedes #$2` opened (its title and body carried over), the old one closed, and the new
# head is checked and published like a server rebase (serve_requalify); the ticket goes on without a person. A conflict in
# a protected path is a person's. Returns 3 for any other conflict: the rebase is left stopped in $5 for the integrator,
# the read-only files already written. Returns 1 when it gave the pull request to a person, 0 when it rebased it.
serve_daemon_rebase() {
  local t=$1 pr=$2 ref=$3 new=$4 wt=$5 ro=$6 files prot old sha pull title body newpr
  echo "#$t: $RUN_BASE changed $(paste -sd, - <<<"$ro"), which a session cannot write; serve rebases pull request #$pr itself"
  if ! git -C "$wt" -c core.hooksPath=/dev/null rebase -q "$RUN_BASE" >"$SERVE_DIR/$t.rebase" 2>&1; then # state-ok: the rebase's own output, kept as it comes
    files=$(git -C "$wt" diff --name-only --diff-filter=U)
    if [ -z "$files" ]; then
      git -C "$wt" rebase --abort 2>/dev/null || true
      serve_needs_human "$t" "$pr" "serve could not rebase it on $RUN_BASE: $(head -n 1 "$SERVE_DIR/$t.rebase")"
      return 1
    fi
    prot=$(protected_match "$(jq -c '.protected // []' "$(config_file)" 2>/dev/null || echo '[]')" <<<"$files" | paste -sd, -)
    if [ -n "$prot" ]; then
      git -C "$wt" rebase --abort 2>/dev/null || true
      serve_needs_human "$t" "$pr" "its rebase on $RUN_BASE conflicts in a protected path ($prot)"
      return 1
    fi
    return 3
  fi
  old=$(git rev-parse "origin/$ref") sha=$(git -C "$wt" rev-parse HEAD)
  if ! git_bound -C "$wt" push -q -u origin "$new" 2>>"$SERVE_DIR/$t.rebase"; then
    serve_needs_human "$t" "$pr" "serve rebased it on $RUN_BASE but could not push $new: $(tail -n 1 "$SERVE_DIR/$t.rebase")"
    return 1
  fi
  pull=$(gh_retry api "repos/$RUN_SLUG/pulls/$pr") || pull='{}'
  title=$(jq -r '.title // empty' <<<"$pull")
  body=$(jq -r '.body // ""' <<<"$pull" | grep -viE '^supersedes +#[0-9]+' || true)
  body=$(printf '%s\n\nSupersedes #%s\n' "$body" "$pr")
  if ! newpr=$(gh_retry api "repos/$RUN_SLUG/pulls" -X POST -f title="${title:-${RUN_TITLE[$t]:-#$t}}" -f head="$new" \
    -f base="${RUN_BASE#origin/}" -f body="$body" --jq '.number // empty') || [ -z "$newpr" ]; then
    serve_needs_human "$t" "$pr" "serve rebased it on $RUN_BASE as $new but could not open its pull request"
    return 1
  fi
  gh_bound api "repos/$RUN_SLUG/issues/$pr/comments" -f body="Superseded by #$newpr: serve rebased this branch on $RUN_BASE, which changed a file the session sandbox cannot write ($(paste -sd, - <<<"$ro"))." >/dev/null || true
  gh_retry api "repos/$RUN_SLUG/pulls/$pr" -X PATCH -f state=closed >/dev/null || echo "#$t: could not close pull request #$pr" >&2
  git worktree remove --force "$wt" 2>/dev/null || true
  echo "#$t: pull request #$newpr supersedes #$pr, rebased by serve"
  serve_requalify "$t" "$newpr" "$old" "$sha" "$new"
  return 0
}

# The merge train (spec 327 section 4, ADR 0023, #737): the queueable pull requests stacked on the base branch, checked once on
# the tip. State is `train` in the serve dir: {id, base, phase building|checking|merging, entries [{pr, ticket, ref, head, sha,
# tree}], check {state, description}, evicted [{pr, ticket}]}. The merge of its entries is the next ticket (#372); a red tip is isolated (#421).
# Can the pull request $2 (ticket $1, head $3) join a train? It passes run_blocker (a branch behind its base too: the stack
# rebases it), its base is the base branch, and its ci and review statuses are success on its head, as serve_prs asks of a merge.
# $4 is the board.
serve_queueable() {
  local t=$1 pr=$2 sha=$3 states ci review gate pull reason main=${RUN_BASE#origin/}
  [ ! -e "$SERVE_DIR/queued-$pr" ] && [ ! -e "$SERVE_DIR/rebased-$pr" ] || return 1
  [ "$(serve_culprit_head "$pr")" != "$sha" ] || return 1
  states=$(serve_states "$sha") || return 1
  ci=$(jq -r '.["senior-mode/ci"] // empty' <<<"$states")
  review=$(jq -r '.["senior-mode/review"] // empty' <<<"$states")
  gate=$(config_get process.gates.review) || gate=true
  [ -n "$review" ] || [ "$gate" != false ] || [ "$ci" != success ] || hotfix_item "$4" "$t" || review=success
  [ "$ci" = success ] && [ "$review" = success ] || return 1
  pull=$(gh_retry api "repos/$RUN_SLUG/pulls/$pr") || return 1
  [ "$(jq -r --arg m "$main" '.base.ref // $m' <<<"$pull")" = "$main" ] || return 1
  reason=$(run_blocker "$pr" "$sha" "$pull")
  [ -z "$reason" ] || [[ $reason == "it is behind "* ]]
}

# Is the train $1 still the one to merge? Its base is the head of the base branch ($2), it has gone past building, and each
# of its entries is an open pull request on the same head, not a draft, not needs-human, on the base branch. $3 is the open
# pull requests.
# shellcheck disable=SC2016 # a jq program, not shell
serve_train_valid() {
  jq -e --arg base "$2" --arg main "${RUN_BASE#origin/}" --slurpfile o <(printf '%s' "$3") '
    .base == $base and (.phase | IN("checking", "merging")) and (.entries | length > 0)
    and all(.entries[]; . as $e | any($o[0][]; .number == $e.pr and .head.sha == $e.head and ((.draft // false) | not)
      and (.base.ref // $main) == $main and ([.labels[]?.name] | index("needs-human")) == null))' <<<"$1" >/dev/null 2>&1
}

# The train, at each poll, before the pull requests are looked at one by one. When the queue runs (autonomy.merge and
# autonomy.train above 1), the train in flight goes on (its check is resumed when it was cut short) unless the base branch
# moved or an entry changed, then it is formed again; a base branch whose senior-mode/ci is red forms none and holds the
# launches (main-red). Otherwise no train file is left. $1 is the board, $2 the open pull requests.
serve_train() {
  local data=$1 prs=$2 max base train why
  max=$(serve_int autonomy.train 1)
  if [ "$RUN_MERGE" != true ] || [ "$max" -le 1 ]; then
    rm -f "$SERVE_DIR/train"
    return 0
  fi
  if ! why=$(serve_probe_main); then
    serve_hold_set main-red "$why"
    [ -n "$SERVE_HELD" ] || SERVE_HELD="held, environment problem (main-red): $why"
    rm -f "$SERVE_DIR/train"
    return 0
  fi
  serve_train_culprits "$prs"
  base=$(git rev-parse -q --verify "$RUN_BASE^{commit}") || return 0
  if train=$(state_json "$SERVE_DIR/train"); then
    if serve_train_valid "$train" "$base" "$prs"; then
      [ "$(jq -r .phase <<<"$train")" != checking ] || serve_train_check "$train"
      return 0
    fi
    rm -f "$SERVE_DIR/train"
  fi
  serve_train_form "$data" "$prs" "$max" "$base"
}

# Forms the train: up to $3 queueable pull requests in `pick` order, rebased one on the other with `git rebase --onto` in a
# detached worktree of the base branch's head $4 (entry 1 on it, entry 2 on entry 1...). An entry that conflicts leaves the
# train and serve_conflict starts for it; the others go on. Then the tip is checked (serve_train_check). $1 is the board, $2 the
# open pull requests.
serve_train_form() {
  local data=$1 prs=$2 max=$3 base=$4 id wt tip mb t pr sha ref title tree e train n=0 entries='[]'
  local -a picked=() clashed=() ident=()
  while IFS=$'\t' read -r t pr sha ref title; do
    [ "$n" -lt "$max" ] || break
    [ "$SERVE_TERM" = false ] || return 0
    serve_busy "$t" && continue
    serve_queueable "$t" "$pr" "$sha" "$data" || continue
    RUN_TITLE[$t]=$title
    picked+=("$t"$'\t'"$pr"$'\t'"$sha"$'\t'"$ref")
    n=$((n + 1))
  done < <(serve_candidates "$data" "$prs")
  if [ "$n" -eq 0 ]; then
    rm -f "$SERVE_DIR/train"
    return 0
  fi
  id=${base:0:7}-$(serve_now)
  jq -nc --arg id "$id" --arg base "$base" '{id: $id, base: $base, phase: "building", entries: [], check: null}' | state_write "$SERVE_DIR/train"
  find "$SERVE_DIR" -maxdepth 1 \( -name 'train-check-*' -o -name 'train-log-*' \) -mtime +7 -delete 2>/dev/null || true
  git_bound fetch -q origin 2>/dev/null || true
  wt=$(worktree_path "$RUN_ROOT" train)
  git worktree remove --force "$wt" 2>/dev/null || true
  if ! git worktree add -q --detach "$wt" "$base" 2>/dev/null; then
    echo "serve: could not open a worktree of $RUN_BASE to build the train" >&2
    rm -f "$SERVE_DIR/train"
    return 0
  fi
  [ -n "$(git config user.name)" ] || ident=(-c user.name=senior-mode -c user.email=senior-mode@users.noreply.github.com)
  tip=$base
  for e in "${picked[@]}"; do
    IFS=$'\t' read -r t pr sha ref <<<"$e"
    mb=$(git merge-base "$RUN_BASE" "$sha" 2>/dev/null) || mb=""
    if [ -n "$mb" ] && git -C "$wt" "${ident[@]}" -c core.hooksPath=/dev/null rebase -q --onto "$tip" "$mb" "$sha" >/dev/null 2>&1; then
      tip=$(git -C "$wt" rev-parse HEAD)
      tree=$(git -C "$wt" rev-parse 'HEAD^{tree}')
      entries=$(jq -c --argjson pr "$pr" --argjson t "$t" --arg ref "$ref" --arg head "$sha" --arg sha "$tip" --arg tree "$tree" \
        '. + [{pr: $pr, ticket: $t, ref: $ref, head: $head, sha: $sha, tree: $tree}]' <<<"$entries")
    else
      git -C "$wt" rebase --abort 2>/dev/null || true
      git -C "$wt" checkout -q --detach "$tip" 2>/dev/null || true
      clashed+=("$e")
    fi
  done
  git worktree remove --force "$wt" 2>/dev/null || true
  for e in "${clashed[@]}"; do
    IFS=$'\t' read -r t pr sha ref <<<"$e"
    echo "#$t: pull request #$pr conflicts in the train on $RUN_BASE and leaves it"
    serve_conflict "$t" "$pr" "$ref" || true
  done
  if [ "$entries" = '[]' ]; then
    rm -f "$SERVE_DIR/train"
    return 0
  fi
  train=$(jq -nc --arg id "$id" --arg base "$base" --argjson e "$entries" '{id: $id, base: $base, phase: "checking", entries: $e, check: null}')
  printf '%s\n' "$train" | state_write "$SERVE_DIR/train"
  serve_train_check "$train"
}

# Runs `check` once on the commit $1 of the train, whose tree is $2: a tree that was checked (`train-check-<tree>`, whatever its
# result) runs no check, unless $3 is true; else `check` runs in a detached worktree of the commit, under a slot, which needs a
# free one of autonomy.parallel. The result, {state, description}, is in SERVE_TRAIN_RES, whether the tree was checked before in
# SERVE_TRAIN_CACHED; the tail of the log of a run is kept (`train-log-<tree>`) for the comment of a culprit. Returns 1 when it
# did not run (no free slot: the next poll tries again), 2 when no worktree could be opened (the train is formed again).
serve_train_run() {
  local sha=$1 tree=$2 again=${3:-false} wt log="$SERVE_DIR/train.check.log" state desc rc=0
  SERVE_TRAIN_CACHED=true
  if [ "$again" != true ] && SERVE_TRAIN_RES=$(state_json "$SERVE_DIR/train-check-$tree"); then
    return 0
  fi
  SERVE_TRAIN_CACHED=false
  if [ "${#running[@]}" -ge "$SERVE_PARALLEL" ]; then
    echo "serve: the train waits for a free slot to check ${sha:0:7}"
    return 1
  fi
  wt=$(worktree_path "$RUN_ROOT" train)
  git worktree remove --force "$wt" 2>/dev/null || true
  if ! git worktree add -q --detach "$wt" "$sha" 2>/dev/null; then
    echo "serve: could not open a worktree of the train's commit ${sha:0:7} to check it; the train is formed again" >&2
    return 2
  fi
  serve_install "$wt" >"$log" 2>&1 || true
  (cd "$wt" && "$SELF" slot -- "$SELF" check) >>"$log" 2>&1 || rc=$?
  state=$(cd "$wt" && sed -n 1p "$(check_record "$sha")" 2>/dev/null) || state=""
  desc=$(cd "$wt" && sed -n 2p "$(check_record "$sha")" 2>/dev/null) || desc=""
  git worktree remove --force "$wt" 2>/dev/null || true
  [ "$state" = success ] || state=failure
  [ -n "$desc" ] || desc="check exited $rc (log $log)"
  SERVE_TRAIN_RES=$(jq -nc --arg s "$state" --arg d "$desc" '{state: $s, description: $d}')
  printf '%s\n' "$SERVE_TRAIN_RES" | state_write "$SERVE_DIR/train-check-$tree"
  tail -n 40 "$log" | state_write "$SERVE_DIR/train-log-$tree"
}

# The check of the prefix of the first $2 entries of the train $1 (its tip when $2 is all of them): serve_train_run, with $3 as
# its `again`. Returns 1 when it did not run; a train whose worktree could not be opened is dropped.
serve_train_prefix() {
  local rc=0
  serve_train_run "$(jq -r --argjson n "$2" '.entries[$n - 1].sha' <<<"$1")" "$(jq -r --argjson n "$2" '.entries[$n - 1].tree' <<<"$1")" "${3:-false}" || rc=$?
  [ "$rc" -ne 2 ] || rm -f "$SERVE_DIR/train"
  [ "$rc" -eq 0 ]
}

# Checks the tip of the train $1, once (serve_train_run). A green tip moves the train to merging; a red one is isolated
# (serve_train_isolate).
serve_train_check() {
  local train=$1 k tip pulls state desc key
  k=$(jq '.entries | length' <<<"$train")
  serve_train_prefix "$train" "$k" || return 0
  tip=$(jq -r '.entries[-1].sha' <<<"$train")
  state=$(jq -r .state <<<"$SERVE_TRAIN_RES")
  desc=$(jq -r .description <<<"$SERVE_TRAIN_RES")
  if [ "$state" != success ]; then
    pulls=$(jq -r '[.entries[] | "#\(.pr)"] | join(", ")' <<<"$train")
    echo "serve: the train of $pulls fails its check on the tip (${tip:0:7}): $desc; looking for the pull request that breaks it" >&2
    serve_train_isolate "$train"
    return 0
  fi
  key=$(jq -r '[.entries[].head] | join(",")' <<<"$train")
  [ "$(state_get "$SERVE_DIR/train-flaky" '[0-9a-f,]+')" != "$key" ] || rm -f "$SERVE_DIR/train-flaky"
  jq -c --argjson c "$SERVE_TRAIN_RES" '.phase = "merging" | .check = $c' <<<"$train" | state_write "$SERVE_DIR/train"
  echo "serve: train $(jq -r .id <<<"$train"): $k pull request(s) stacked on $RUN_BASE, the tip ${tip:0:7} passes its check$([ "$SERVE_TRAIN_CACHED" = false ] || echo ' (tree already checked)')"
}

# The tip of the train $1 is red: which pull request breaks it (#421). A red base branch is not the train's doing: it is reported
# ("main is red"), the launches are held (main-red) and the train is dropped. Otherwise `check` runs on the prefixes of the ordered
# entries, bisecting for the first red one (the prefix of the middle, then of the middle of what is left: ceil(log2 k) runs, each
# result cached by tree, so that a bisection cut short by a missing slot goes on at the next poll). The tip is run again when no
# red prefix was seen: a failure that does not reproduce is a flaky check (serve_train_flaky). The entry that makes the first red
# prefix is the culprit (serve_train_culprit); the entries before it, green together, stay in the train, merging.
serve_train_isolate() {
  local train=$1 k lo hi mid seen=false why
  if ! why=$(serve_probe_main); then
    echo "serve: main is red ($why): the train is not blamed on its pull requests" >&2
    serve_hold_set main-red "$why"
    [ -n "$SERVE_HELD" ] || SERVE_HELD="held, environment problem (main-red): $why"
    rm -f "$SERVE_DIR/train"
    return 0
  fi
  k=$(jq '.entries | length' <<<"$train")
  lo=1
  hi=$k
  while [ "$lo" -lt "$hi" ]; do
    mid=$(((lo + hi) / 2))
    serve_train_prefix "$train" "$mid" || return 0
    if [ "$(jq -r .state <<<"$SERVE_TRAIN_RES")" = success ]; then
      lo=$((mid + 1))
    else
      hi=$mid
      seen=true
    fi
  done
  if [ "$seen" != true ]; then
    serve_train_prefix "$train" "$k" true || return 0
    if [ "$(jq -r .state <<<"$SERVE_TRAIN_RES")" = success ]; then
      serve_train_flaky "$train"
      return 0
    fi
  fi
  serve_train_culprit "$train" "$lo"
}

# The tip of the train $1 was red and is green when run again, with every prefix green: a flaky check. The train is rebuilt once,
# its tip checked again (the green result is not kept); a second time for the same train (the same heads) it goes to needs-human.
serve_train_flaky() {
  local train=$1 key tip pulls e t pr
  key=$(jq -r '[.entries[].head] | join(",")' <<<"$train")
  tip=$(jq -r '.entries[-1].tree' <<<"$train")
  pulls=$(jq -r '[.entries[] | "#\(.pr)"] | join(", ")' <<<"$train")
  rm -f "$SERVE_DIR/train-check-$tip" "$SERVE_DIR/train"
  if [ "$(state_get "$SERVE_DIR/train-flaky" '[0-9a-f,]+')" = "$key" ]; then
    echo "serve: flaky check again on the train of $pulls: a person decides"
    rm -f "$SERVE_DIR/train-flaky"
    while IFS=$'\t' read -r t pr; do
      serve_needs_human "$t" "$pr" "the check of the train it is stacked in ($pulls) failed on its tip and passed on every prefix, twice: a flaky check, which a person has to look at"
    done < <(jq -r '.entries[] | "\(.ticket)\t\(.pr)"' <<<"$train")
    return 0
  fi
  state_put "$SERVE_DIR/train-flaky" "$key"
  echo "serve: flaky check: the train of $pulls failed on its tip and no prefix is red; it is rebuilt once"
}

# The entry $2 (from 1) of the train $1 is the first red prefix: it breaks the combination. The entries before it, green together,
# stay in the train (merging, its check the one of their prefix); the ones after it are neither blamed nor kept, they form the
# next train; the culprit is evicted (`evicted` in the train file) and gets the log of the combination as a comment, then its ticket
# session resumes with it (serve_train_fix). `train-culprit-<pr>` (head, ticket) keeps it out of the merges and the next trains
# while its head is the one that broke the train.
serve_train_culprit() {
  local train=$1 n=$2 e t pr head tree ahead res log="" desc ev
  e=$(jq -c --argjson n "$n" '.entries[$n - 1]' <<<"$train")
  t=$(jq -r .ticket <<<"$e")
  pr=$(jq -r .pr <<<"$e")
  head=$(jq -r .head <<<"$e")
  tree=$(jq -r .tree <<<"$e")
  ahead=$(jq -r --argjson n "$n" '[.entries[:$n - 1][] | "#\(.pr)"] | join(", ")' <<<"$train")
  desc=$(state_json "$SERVE_DIR/train-check-$tree" | jq -r '.description // empty') || desc=""
  [ ! -s "$SERVE_DIR/train-log-$tree" ] || log=$(cat "$SERVE_DIR/train-log-$tree")
  echo "serve: pull request #$pr (ticket #$t) breaks the train: the check fails with ${ahead:-$RUN_BASE alone} and it, not without it"
  if [ "$n" -gt 1 ]; then
    res=$(state_json "$SERVE_DIR/train-check-$(jq -r --argjson n "$n" '.entries[$n - 2].tree' <<<"$train")") || res='{"state": "success", "description": "bisected"}'
    ev=$(jq -c '{pr, ticket}' <<<"$e")
    jq -c --argjson n "$n" --argjson c "$res" --argjson ev "$ev" '.entries |= .[:$n - 1] | .phase = "merging" | .check = $c | .evicted = ((.evicted // []) + [$ev])' <<<"$train" |
      state_write "$SERVE_DIR/train"
  else
    rm -f "$SERVE_DIR/train"
  fi
  state_put "$SERVE_DIR/train-culprit-$pr" "$head $t"
  gh_bound api "repos/$RUN_SLUG/issues/$pr/comments" -f body="senior-mode serve: this pull request breaks the train it was stacked in. The check passes on $RUN_BASE with ${ahead:-nothing} ahead of it and fails once it is added: the combination is red${desc:+ ($desc)}.

It is not merged until a new head passes: its ticket session resumes with this log (fix rounds count with the reviewer's, two at most).

Log of the combination check (tail):

\`\`\`
${log:-no log was kept}
\`\`\`" >/dev/null || echo "#$t: could not comment on #$pr" >&2
  serve_train_fix "$t" "$pr" "$(jq -r .ref <<<"$e")"
}

# The culprit of a train, pull request $2 of ticket $1 (branch $3): its ticket session resumes with the findings, twice
# (serve_changes counts the rounds with the reviewer's); then best-of, then a person.
serve_train_fix() {
  local t=$1 pr=$2 ref=$3 rounds
  rounds=$(state_num "$SERVE_DIR/rounds-$t")
  if [ "$rounds" -ge 2 ] && [[ ! $ref =~ -b[2-9]$ ]]; then
    serve_bestof "$t" "$pr" || serve_needs_human "$t" "$pr" "it still breaks the train it is stacked in (its combination with the pull requests ahead fails its check) after $rounds fix rounds"
    return 0
  fi
  serve_changes "$t" "$pr" "$ref"
}

# The head of the pull request $1 when it broke a train and has not changed since (`train-culprit-<pr>`), else nothing.
serve_culprit_head() {
  local line
  line=$(state_get "$SERVE_DIR/train-culprit-$1" '[0-9a-f]+ [0-9]+') || return 0
  printf '%s\n' "${line%% *}"
}

# The culprits of the trains, at each poll: one whose head moved, that is closed or that needs a person is forgotten; the others,
# when their ticket has no session, resume it (serve_train_fix: the next fix round, then needs-human). $1 is the open pull requests.
serve_train_culprits() {
  local f pr line head t ref
  for f in "$SERVE_DIR"/train-culprit-*; do
    [ -e "$f" ] || continue
    pr=${f##*-}
    line=$(state_get "$f" '[0-9a-f]+ [0-9]+') || continue
    read -r head t <<<"$line"
    ref=$(jq -r --argjson pr "$pr" --arg h "$head" '[.[] | select(.number == $pr and .head.sha == $h and ([.labels[]?.name] | index("needs-human")) == null)][0].head.ref // empty' <<<"$1")
    if [ -z "$ref" ]; then
      rm -f "$f"
      continue
    fi
    serve_busy "$t" || serve_train_fix "$t" "$pr" "$ref"
  done
}

# The review of an approved pull request $2 (ticket $1, head $3, branch $4): merged by the integrator pass, unless the base
# branch is red (a revert pull request apart). Returns
# 0 when it acted (merged, queued, rebased, a conflict session started), so that a poll merges at most one.
serve_merge() {
  local t=$1 pr=$2 ref=$4 pull sha reason state rc=0
  # A red base branch pauses the merges, a revert's apart (#312): the fix has to land.
  if [[ $ref != revert/* ]] && ! serve_probe_main >/dev/null; then
    serve_note "w$pr" "#$t ${RUN_TITLE[$t]:-}: pull request #$pr, $RUN_BASE is red: merges wait until it is green or a revert lands"
    return 1
  fi
  pull=$(gh_retry api "repos/$RUN_SLUG/pulls/$pr") || return 1
  sha=$(jq -r '.head.sha' <<<"$pull")
  # The pull request that broke its train is not merged on this head: its ticket session fixes it (serve_train_culprits).
  if [ "$(serve_culprit_head "$pr")" = "$sha" ]; then
    serve_note "w$pr" "#$t ${RUN_TITLE[$t]:-}: pull request #$pr breaks the train it was stacked in; it merges once a new head passes"
    return 1
  fi
  reason=$(run_blocker "$pr" "$sha" "$pull")
  if [[ $reason == "it is behind "* ]]; then
    # github.protection local (ADR 0032): GitHub has no up-to-date rule to report it, run_blocker does.
    state=behind
  elif [ -n "$reason" ]; then
    # A mechanical gap (#306, #817): the ticket session is resumed to fix it, autonomy.fixRounds times; then it is a person's.
    if serve_gap_fix "$reason" >/dev/null; then
      serve_gap_retry "$t" "$pr" "$ref" "$reason" || rc=$?
      [ "$rc" -ne 0 ] || return 0
      [ "$rc" -ne 2 ] || return 1
    fi
    serve_note "w$pr" "#$t ${RUN_TITLE[$t]:-}: pull request #$pr, $reason"
    serve_permanent "$reason" && serve_stuck "$t" "$pr" "$reason"
    return 1
  else
    state=$(jq -r '.mergeable_state // "unknown"' <<<"$pull")
  fi
  case $state in
    unknown) return 1 ;;
    dirty)
      serve_conflict "$t" "$pr" "$ref"
      return
      ;;
    behind)
      serve_rebase "$t" "$pr" "$sha" "$ref" || rc=$?
      [ "$rc" -ne 2 ] || {
        serve_conflict "$t" "$pr" "$ref"
        return
      }
      [ "$rc" -eq 0 ] || return 1
      pull=$(gh_retry api "repos/$RUN_SLUG/pulls/$pr") || return 0
      sha=$(jq -r '.head.sha' <<<"$pull")
      # A rebase that changed the patches has no review on its new head: the next poll starts a reviewer.
      [ -z "$(run_blocker "$pr" "$sha" "$pull")" ] || return 0
      ;;
  esac
  serve_do_merge "$t" "$pr" "$sha"
}
