#!/usr/bin/env bash
# Tests for the effective rules of the default branch (#738, spec 329 section 7.2): `setup github` compares GET repos/<repo>/rules/branches/<default>
# with the five rules senior-mode needs, creates the ruleset `senior-mode` with only the missing ones and reports the ones it cannot
# satisfy; the daemon does not merge in a repository whose workflow.unmapped names one. Offline: the setup cases use a gh stub of their own
# (the Project and ruleset calls of test-setup-github.sh, plus the effective rules in $FIX/effective.json), the daemon cases the serve fixture.
# shellcheck disable=SC2016,SC2119 # jq programs and stub bodies, not expanded here
# shellcheck source=plugins/senior-mode/bin/tests/lib/serve-fixture.sh
. "$(dirname "$0")/lib/serve-fixture.sh"

sfix=$work/sfix sstub=$work/sstub sgh=$work/sgh.log srepo=$work/srepo
mkdir -p "$sfix" "$sstub"
cat >"$sstub/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_LOG"
jqf="" prev=""
for a in "$@"; do [ "$prev" = --jq ] && jqf=$a; prev=$a; done
respond() { if [ -n "$jqf" ]; then jq -r "$jqf"; else cat; fi; }
plan_limit() { # PROTECTION_403=1 refuses reads and writes, =write only the write; real gh error line
  [ -z "${PROTECTION_403:-}" ] || { [ "$1" = read ] && [ "$PROTECTION_403" = write ]; } && return 0
  echo "${PROTECTION_ERR:-gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)}" >&2; exit 1
}
sec_limit() { # SEC_REFUSE lists the features the plan refuses (alerts fixes scanning); real gh error line
  case " ${SEC_REFUSE:-} " in *" $1 "*) echo "gh: ${SEC_ERR:-Advanced Security must be enabled for this repository to use this feature. (HTTP 422)}" >&2; exit 1 ;; esac
}
case "$*" in
  "api repos/acme/app --jq"*) respond <"$FIX/repo.json" ;;
  "api repos/acme/app/rules/branches/"*) [ -z "${RULES_ERR:-}" ] || { echo "$RULES_ERR" >&2; exit 1; }; respond <"$FIX/effective.json" ;;
  "pr list"*) echo '[]' | respond ;;
  "label list"*) echo '[]' | respond ;;
  "api repos/acme/app/contents/.github/CODEOWNERS"*)
    [ -z "${CONTENTS_ERR:-}" ] || { echo "$CONTENTS_ERR" >&2; exit 1; }
    [ -f "$FIX/default-codeowners" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    cat "$FIX/default-codeowners" ;;
  "api user --jq"*) echo '{"login": "maintainer"}' | respond ;;
  "api repos/acme/app/rulesets --jq"*) plan_limit read
    if [ -f "$FIX/rulesets.json" ]; then respond <"$FIX/rulesets.json"; else echo '[]' | respond; fi ;;
  "api -X POST repos/acme/app/rulesets"*) plan_limit write; body=$(cat); echo "$body" >>"$GH_LOG"; echo "$body" >"$FIX/last-post.json"
    # The new ruleset is listed and its rules are effective, as GitHub reports them.
    jq '. + [{"id": 9, "name": "senior-mode", "source_type": "Repository"}]' "$FIX/rulesets.json" >"$FIX/r.t" && mv "$FIX/r.t" "$FIX/rulesets.json"
    jq --argjson b "$body" '. + [$b.rules[] | . + {ruleset_id: 9, ruleset_source_type: "Repository", ruleset_source: "acme/app"}]' \
      "$FIX/effective.json" >"$FIX/e.t" && mv "$FIX/e.t" "$FIX/effective.json" ;;
  "api repos/acme/app/rulesets/"*" --jq"*)
    # RULESET_GET_ERR fails every read of the ruleset, RULESET_GET_FAIL_ONCE only the first; real gh error line
    [ -z "${RULESET_GET_ERR:-}" ] || { echo "$RULESET_GET_ERR" >&2; exit 1; }
    if [ -n "${RULESET_GET_FAIL_ONCE:-}" ] && [ ! -f "$FIX/get-failed" ]; then
      touch "$FIX/get-failed"; echo "gh: Resource not accessible by personal access token (HTTP 403)" >&2; exit 1
    fi
    respond <"$FIX/ruleset-9.json" ;;
  "api -X PUT repos/acme/app/rulesets/"*) cat >>"$GH_LOG" ;;
  "api -X PUT repos/acme/app/vulnerability-alerts"*) sec_limit alerts ;;
  "api -X PUT repos/acme/app/automated-security-fixes"*) sec_limit fixes ;;
  "api -X PATCH repos/acme/app -f"*) sec_limit scanning ;;
  "api repos/acme/app/contents/.github/workflows"*)
    [ -n "${WORKFLOW_FILES:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    echo '[{"name": "ci.yml"}]' ;;
  "workflow list"*)
    [ -z "${WORKFLOWS_ERR:-}" ] || { echo "$WORKFLOWS_ERR" >&2; exit 1; }
    if [ -f "$FIX/workflows.json" ]; then respond <"$FIX/workflows.json"; else echo '[]' | respond; fi ;;
  "workflow disable"* | "workflow enable"*) ;;
  "api repos/acme/app/actions/permissions/workflow"*) respond <"$FIX/actions-permissions.json" ;;
  "api repos/acme/app/actions/secrets/RELEASE_PLEASE_TOKEN"*)
    [ -f "$FIX/secret" ] || { echo "HTTP 404: Not Found" >&2; exit 1; }
    echo '{"name": "RELEASE_PLEASE_TOKEN"}' | respond ;;
  "project view"*)
    [ -z "${VIEW_ERR:-}" ] || { echo "$VIEW_ERR" >&2; exit 1; }
    jq -e --argjson n "$3" '.number == $n' "$FIX/project.json" >/dev/null 2>&1 ||
      { echo "Could not resolve to a ProjectV2 with the number $3." >&2; exit 1; }
    respond <"$FIX/project.json" ;;
  "project list"*) [ -z "${LIST_ERR:-}" ] || { echo "$LIST_ERR" >&2; exit 1; }
    respond <"$FIX/projects.json" ;;
  "project link"*) [ -z "${LINK_ERR:-}" ] || { echo "$LINK_ERR" >&2; exit 1; } ;;
  "project create"*) echo "project create is gone: the board is copied from the template" >&2; exit 1 ;;
  "api graphql"*)
    body=$(cat); echo "$body" >>"$GH_LOG"
    v=$(jq -c .variables <<<"$body")
    if grep -q 'dataType: ITERATION' <<<"$body"; then
      # An Iteration field is read by its own query, not with the others.
      jq -nc --argjson v "$v" '{data: {node: {field: {id: "F_Iteration", configuration: {duration: $v.cfg.duration, completedIterations: [],
        iterations: ($v.cfg.iterations | to_entries | map(.value + {id: "it\(.key)"}))}}}}}' >"$FIX/iteration.json"
      # The board lists it among its fields, as GitHub does.
      jq 'if any(.data.node.fields.nodes[]; .name == "Iteration") then . else .data.node.fields.nodes += [{id: "F_Iteration", name: "Iteration", dataType: "ITERATION"}] end' \
        "$FIX/fields.json" >"$FIX/f" && mv "$FIX/f" "$FIX/fields.json"
    elif grep -q createProjectV2Field <<<"$body"; then
      dt=$(grep -o 'dataType: [A-Z_]*' <<<"$body" | head -1 | cut -d' ' -f2)
      jq --argjson v "$v" --arg dt "${dt:-TEXT}" '.data.node.fields.nodes += [{id: ("F_" + $v.name), name: $v.name}
        + (if $v.options then {options: ($v.options | map(. + {id: ("O_" + .name)}))} else {dataType: ($v.type // $dt)} end)]' \
        "$FIX/fields.json" >"$FIX/f" && mv "$FIX/f" "$FIX/fields.json"
    elif grep -q 'configuration { duration' <<<"$body"; then
      # A board without the field: GitHub answers an error, not null (#536).
      if [ -f "$FIX/iteration.json" ]; then cat "$FIX/iteration.json"
      else echo "gh: Could not resolve to a Unions::ProjectV2FieldConfiguration with the name Iteration." >&2; exit 1; fi
    elif grep -q updateProjectV2Field <<<"$body"; then
      jq --argjson v "$v" '(.data.node.fields.nodes[] | select(.id == $v.field)
        | .options) = ($v.options | map(.id //= ("O_" + .name)))' "$FIX/fields.json" >"$FIX/f" &&
        mv "$FIX/f" "$FIX/fields.json"
    elif grep -q copyProjectV2 <<<"$body"; then
      [ -z "${COPY_ERR:-}" ] || { echo "$COPY_ERR" >&2; exit 1; }
      jq -nc --argjson n "${COPY_NUMBER:-7}" --arg i "${COPY_ID:-PVT_NEW}" '{number: $n, id: $i, title: "app"}' >"$FIX/project.json"
      jq -nc --argjson n "${COPY_NUMBER:-7}" --arg i "${COPY_ID:-PVT_NEW}" '{data: {copyProjectV2: {projectV2: {id: $i, number: $n}}}}' | respond
    elif grep -q 'updateProjectV2(input' <<<"$body"; then
      jq --argjson v "$v" '.data.node += ($v.input | del(.projectId))' "$FIX/board.json" >"$FIX/f" && mv "$FIX/f" "$FIX/board.json"
    elif grep -q 'views(first' <<<"$body"; then
      if [ "$(jq -r .id <<<"$v")" = PVT_TPL ]; then
        [ -z "${TEMPLATE_ERR:-}" ] || { echo "$TEMPLATE_ERR" >&2; exit 1; }
        respond <"$FIX/template-project.json"
      else respond <"$FIX/workflows-project.json"; fi
    elif grep -q 'addProjectV2DraftIssue' <<<"$body"; then
      f=$FIX/items-$(jq -r .p <<<"$v").json; [ -f "$f" ] || echo '{"data":{"node":{"items":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}' >"$f"
      id=I_$(jq '.data.node.items.nodes | length + 1' "$f")
      jq --argjson v "$v" --arg id "$id" '.data.node.items.nodes += [{id: $id, content: {__typename: "DraftIssue", title: $v.t, body: $v.b}, fieldValues: {nodes: []}}]' "$f" >"$f.t" && mv "$f.t" "$f"
      jq -nc --arg id "$id" '{data: {addProjectV2DraftIssue: {projectItem: {id: $id}}}}' | respond
    elif grep -q 'addProjectV2ItemById' <<<"$body"; then
      f=$FIX/items-$(jq -r .p <<<"$v").json; [ -f "$f" ] || echo '{"data":{"node":{"items":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}' >"$f"
      if [ -n "${ADD_FAIL_AFTER:-}" ] && [ "$(jq '.data.node.items.nodes | length' "$f")" -ge "$ADD_FAIL_AFTER" ]; then echo "gh: HTTP 401: Bad credentials" >&2; exit 1; fi
      id=I_$(jq '.data.node.items.nodes | length + 1' "$f")
      jq --argjson v "$v" --arg id "$id" '.data.node.items.nodes += [{id: $id, content: {__typename: "Issue", id: $v.c}, fieldValues: {nodes: []}}]' "$f" >"$f.t" && mv "$f.t" "$f"
      jq -nc --arg id "$id" '{data: {addProjectV2ItemById: {item: {id: $id}}}}' | respond
    elif grep -q 'updateProjectV2ItemFieldValue' <<<"$body"; then
      f=$FIX/items-$(jq -r .p <<<"$v").json
      jq --argjson v "$v" --slurpfile fl "$FIX/fields.json" '($fl[0].data.node.fields.nodes | map(select(.id == $v.f))[0]) as $fd
        | (.data.node.items.nodes[] | select(.id == $v.i) | .fieldValues.nodes) += [{field: {name: $fd.name}}
          + (if $v.v.singleSelectOptionId then {name: ($fd.options | map(select(.id == $v.v.singleSelectOptionId))[0].name)} else $v.v end)]' "$f" >"$f.t" && mv "$f.t" "$f"
    elif grep -q 'items(first' <<<"$body"; then
      f=$FIX/items-$(jq -r .id <<<"$v").json
      if [ -f "$f" ]; then respond <"$f"; else echo '{"data":{"node":{"title":"app","public":false,"items":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}' | respond; fi
    elif grep -q 'readme' <<<"$body"; then respond <"$FIX/board.json"
    elif grep -q workflows <<<"$body"; then
      [ ! -f "$FIX/workflows-fail" ] || { echo "HTTP 403: forbidden" >&2; exit 1; }
      respond <"$FIX/workflows-project.json"
    else
      [ -z "${TPL_FIELDS_ERR:-}" ] || [ "$(jq -r '.id // empty' <<<"$v")" != PVT_TPL ] || { echo "$TPL_FIELDS_ERR" >&2; exit 1; }
      f=$FIX/fields-$(jq -r '.id // empty' <<<"$v").json; [ -f "$f" ] || f=$FIX/fields.json
      respond <"$f"
    fi ;;
esac
STUB
chmod +x "$sstub/gh"
git init -q -b main "$srepo"
git -C "$srepo" remote add origin git@github.com:acme/app.git
echo '{"name": "app", "scripts": {"test": "true"}}' >"$srepo/package.json"
git -C "$srepo" add -A
git -C "$srepo" -c user.name=t -c user.email=t@t commit -q -m "feat: first"
git -C "$srepo" update-ref refs/remotes/origin/main HEAD
git -C "$srepo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
echo '{"owner": {"type": "User", "node_id": "U_acme"}, "private": true, "default_branch": "main"}' >"$sfix/repo.json"
echo '{"data": {"node": {"readme": null, "shortDescription": null}}}' >"$sfix/board.json"
echo '{"rules": []}' >"$sfix/ruleset-9.json"
echo '{"projects": [{"number": 2, "title": "other"}]}' >"$sfix/projects.json"
echo '{"data": {"node": {"fields": {"nodes": [{}, {"id": "F_Status", "name": "Status", "options": [
  {"id": "O_todo", "name": "Todo", "color": "GRAY", "description": ""},
  {"id": "O_done", "name": "Done", "color": "PURPLE", "description": "Shipped"}]}]}}}}' >"$sfix/fields.json"
jq -n '{data: {node: {views: {nodes: [{name: "BACKLOG"}, {name: "KANBAN"}]}, workflows: {nodes: [
  {name: "Item closed", enabled: true}, {name: "Pull request merged", enabled: true}, {name: "Auto-add to project", enabled: false}]}}}}' >"$sfix/workflows-project.json"
cp "$sfix/workflows-project.json" "$sfix/template-project.json"

# The effective rules of an organization ruleset "base" (id 101), as GitHub reports them, and the rulesets that list names them.
DEL='{"type":"deletion"}' NFF='{"type":"non_fast_forward"}' LIN='{"type":"required_linear_history"}'
RSC='{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":true,"required_status_checks":[{"context":"senior-mode/ci"},{"context":"senior-mode/review"},{"context":"senior-mode/security"}]}}'
prule() { echo "{\"type\":\"pull_request\",\"parameters\":{\"required_approving_review_count\":$1,\"allowed_merge_methods\":$2}}"; }
# effective <rule>...: the organization ruleset "base" provides these rules.
effective() {
  local IFS=,
  jq -c 'map(. + {ruleset_id: 101, ruleset_source_type: "Organization", ruleset_source: "acme"})' <<<"[$*]" >"$sfix/effective.json"
  echo '[{"id": 101, "name": "base", "source_type": "Organization"}]' >"$sfix/rulesets.json"
}
# A repository with the config it starts from, nothing set up yet.
sfresh() { echo '{"board": {"template": "PVT_TPL"}}' >"$srepo/.claude/senior-mode.json"; }
mkdir -p "$srepo/.claude"
ssetup() {
  : >"$sgh"
  (cd "$srepo" && PATH="$sstub:$PATH" GH_LOG="$sgh" FIX="$sfix" "$cli" setup github) >"$work/sout" 2>"$work/serr"
}
swrote() { grep -qE -- '^api -X (POST|PUT|PATCH) repos/acme/app/rulesets' "$sgh"; }
posted() { jq -r '[.rules[].type] | join(",")' "$sfix/last-post.json"; }
scfg() { jq -r "$1" "$srepo/.claude/senior-mode.json"; }

# S1. Effective rules that already contain all five: no ruleset is created, every rule names its source.
sfresh
effective "$DEL" "$NFF" "$LIN" "$(prule 0 '["rebase"]')" "$RSC"
ssetup || fail "S1: setup failed: $(cat "$work/serr")"
swrote && fail "S1: a ruleset was written although the effective rules provide all five: $(grep rulesets "$sgh")"
for r in 'deletion from organization ruleset "base"' 'no force push from organization ruleset "base"' 'linear history from organization ruleset "base"' \
  'pull request with rebase from organization ruleset "base"' 'required status checks from organization ruleset "base"'; do
  grep -qF "rules: $r" "$work/sout" || fail "S1: no line 'rules: $r': $(cat "$work/sout")"
done
[ "$(scfg .github.protection)" = ruleset ] || fail "S1: github.protection is not ruleset: $(scfg .github)"
[ "$(scfg '.workflow // "none"')" = none ] || fail "S1: workflow written with nothing unmapped: $(scfg .workflow)"

# S2. An organization ruleset with linear history and no status checks: the ruleset senior-mode gets the other four, and the output
# names the organization ruleset. S2b: a second run changes nothing.
sfresh
effective "$LIN"
ssetup || fail "S2: setup failed: $(cat "$work/serr")"
[ "$(posted)" = deletion,non_fast_forward,pull_request,required_status_checks ] || fail "S2: the ruleset is not the four missing rules: $(posted)"
jq -e '.name == "senior-mode" and (.rules[] | select(.type == "pull_request") | .parameters.allowed_merge_methods == ["rebase"])' "$sfix/last-post.json" >/dev/null ||
  fail "S2: the created ruleset is not senior-mode's: $(cat "$sfix/last-post.json")"
grep -qF 'rules: linear history from organization ruleset "base"' "$work/sout" || fail "S2: the organization ruleset is not named: $(cat "$work/sout")"
grep -qF 'rules: required status checks not provided' "$work/sout" || fail "S2: the missing rule is not said: $(cat "$work/sout")"
cp "$srepo/.claude/senior-mode.json" "$work/cfg.s2"
ssetup || fail "S2b: second setup failed: $(cat "$work/serr")"
swrote && fail "S2b: a second run wrote a ruleset: $(grep rulesets "$sgh")"
cmp -s "$work/cfg.s2" "$srepo/.claude/senior-mode.json" || fail "S2b: a second run changed the config"

# S3. One approving review, or only squash: not mapped, never created or lowered. The adoption report lists it under ## Not mapped,
# workflow.unmapped holds the reason the daemon waits with.
sfresh
effective "$DEL" "$NFF" "$LIN" "$(prule 1 '["rebase"]')" "$RSC"
ssetup || fail "S3: setup failed: $(cat "$work/serr")"
grep -qF 'organization ruleset "base" requires an approving review (1 required)' "$work/sout" || fail "S3: the review is not reported: $(cat "$work/sout")"
swrote && fail "S3: a ruleset was written although only a review is unmapped"
[ "$(scfg '.workflow.unmapped | join("|")')" = 'organization ruleset "base" requires an approving review (1 required)' ] ||
  fail "S3: workflow.unmapped: $(scfg .workflow)"
(cd "$srepo" && PATH="$sstub:$PATH" GH_LOG="$sgh" FIX="$sfix" "$cli" setup repo --dry-run) >"$work/sout" 2>"$work/serr" || fail "S3: setup repo --dry-run failed: $(cat "$work/serr")"
sed -n '/^## Not mapped/,$p' "$work/sout" | grep -qF 'organization ruleset "base" requires an approving review (1 required)' ||
  fail "S3: not under ## Not mapped: $(cat "$work/sout")"
sfresh
effective "$(prule 0 '["squash"]')"
ssetup || fail "S3b: setup failed: $(cat "$work/serr")"
grep -qF 'organization ruleset "base" requires only the merge methods squash, without rebase' "$work/sout" || fail "S3b: squash only is not reported: $(cat "$work/sout")"
[ "$(posted)" = deletion,non_fast_forward,required_linear_history,required_status_checks ] || fail "S3b: the ruleset adds a pull_request rule that cannot be met: $(posted)"
[ "$(scfg '.workflow.unmapped | length')" = 1 ] || fail "S3b: workflow.unmapped: $(scfg .workflow)"
(cd "$srepo" && PATH="$sstub:$PATH" GH_LOG="$sgh" FIX="$sfix" "$cli" setup repo --dry-run) >"$work/sout" 2>"$work/serr"
sed -n '/^## Not mapped/,$p' "$work/sout" | grep -qF 'requires only the merge methods squash, without rebase' || fail "S3b: not under ## Not mapped: $(cat "$work/sout")"
# The project's own merge method is the one a ruleset must allow: squash is fine for a project that squashes.
sfresh
jq '.workflow.merge = "squash"' "$srepo/.claude/senior-mode.json" >"$work/c" && mv "$work/c" "$srepo/.claude/senior-mode.json"
effective "$DEL" "$NFF" "$(prule 0 '["squash"]')" "$RSC"
ssetup || fail "S3c: setup failed: $(cat "$work/serr")"
[ "$(scfg '.workflow.unmapped // [] | length')" = 0 ] || fail "S3c: squash flagged for a project that squashes: $(scfg .workflow)"
# A merge queue, signed commits, a status context senior-mode does not publish (unless ci.required names it under ci.mode existing).
sfresh
effective "$DEL" "$NFF" "$LIN" "$(prule 0 '["rebase"]')" "$RSC" '{"type":"merge_queue"}' '{"type":"required_signatures"}' \
  '{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":false,"required_status_checks":[{"context":"ci / test"}]}}'
ssetup || fail "S3d: setup failed: $(cat "$work/serr")"
[ "$(scfg '.workflow.unmapped | join("|")')" = 'organization ruleset "base" requires a merge queue|organization ruleset "base" requires signed commits|organization ruleset "base" requires the status check "ci / test", which senior-mode does not publish' ] ||
  fail "S3d: workflow.unmapped: $(scfg .workflow.unmapped)"
sfresh
effective "$DEL" "$NFF" "$LIN" "$(prule 0 '["rebase"]')" "$RSC" \
  '{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":false,"required_status_checks":[{"context":"ci / test"}]}}'
echo '{"board": {"template": "PVT_TPL"}, "ci": {"mode": "existing"}, "workflow": {"ci": {"required": ["ci / test"]}}}' >"$srepo/.claude/senior-mode.json"
ssetup || fail "S3e: setup failed: $(cat "$work/serr")"
[ "$(scfg '.workflow.unmapped // [] | length')" = 0 ] || fail "S3e: a context the project's CI publishes is unmapped: $(scfg .workflow)"
# What the organization later lifts leaves workflow.unmapped: the entries of rulesets are refreshed, a rerun with no org rule drops them.
sfresh
effective "$DEL" "$NFF" "$LIN" "$(prule 1 '["rebase"]')" "$RSC"
ssetup
effective "$DEL" "$NFF" "$LIN" "$(prule 0 '["rebase"]')" "$RSC"
ssetup || fail "S3f: setup failed: $(cat "$work/serr")"
[ "$(scfg '.workflow // "none"')" = none ] || fail "S3f: a lifted rule stays in workflow.unmapped: $(scfg .workflow)"

# S5. No organization ruleset: setup github behaves as before (the whole ruleset, no rules line, nothing unmapped); so with rules of
# the repository's own only. An unreadable answer is the same.
sfresh
echo '[]' >"$sfix/effective.json"
echo '[]' >"$sfix/rulesets.json"
ssetup || fail "S5: setup failed: $(cat "$work/serr")"
[ "$(posted)" = deletion,non_fast_forward,required_linear_history,pull_request,required_status_checks ] || fail "S5: not the whole ruleset: $(posted)"
grep -q '^rules: ' "$work/sout" && fail "S5: rules lines without an organization ruleset: $(cat "$work/sout")"
grep -q '^default branch: ruleset senior-mode, pull requests only, rebase' "$work/sout" || fail "S5: the usual line is gone: $(cat "$work/sout")"
[ "$(scfg '.workflow // "none"')" = none ] || fail "S5: workflow written: $(scfg .workflow)"
sfresh
echo '[]' >"$sfix/rulesets.json"
jq -c 'map(. + {ruleset_id: 7, ruleset_source_type: "Repository", ruleset_source: "acme/app"})' <<<"[$(prule 1 '["squash"]')]" >"$sfix/effective.json"
ssetup || fail "S5b: setup failed: $(cat "$work/serr")"
[ "$(posted)" = deletion,non_fast_forward,required_linear_history,pull_request,required_status_checks ] || fail "S5b: not the whole ruleset: $(posted)"
[ "$(scfg '.workflow // "none"')" = none ] || fail "S5b: workflow written for a repository ruleset: $(scfg .workflow)"
sfresh
echo '[]' >"$sfix/rulesets.json"
RULES_ERR='gh: Resource not accessible by personal access token (HTTP 403)' ssetup || fail "S5c: setup failed on an unreadable answer: $(cat "$work/serr")"
[ "$(posted)" = deletion,non_fast_forward,required_linear_history,pull_request,required_status_checks ] || fail "S5c: not the whole ruleset: $(posted)"

# D. The daemon: a pull request in a repository whose workflow.unmapped names a rule of an organization ruleset is never merged (no
# --admin, no retry); the pull request and its ticket get needs-human once, with the rule. A repository without it goes on.
rule='organization ruleset "base" requires an approving review (1 required)'
config '{}'
jq --arg r "$rule" '.workflow.unmapped = [$r]' "$repo/.claude/senior-mode.json" >"$work/c" && mv "$work/c" "$repo/.claude/senior-mode.json"
boardx "66:In review:S:P1 next"
prs_reset
sha66=$(mkbranch feat/66-x f66.txt)
pr 166 feat/66-x "$sha66" clean
green "$sha66"
fresh
once || fail "D: serve failed: $(cat "$work/out")"
grep -q '^pr merge' "$GH_LOG" && fail "D: merged although an organization ruleset requires a review: $(grep '^pr ' "$GH_LOG")"
grep -q 'issues/166/labels.*needs-human' "$GH_LOG" || fail "D: the pull request is not needs-human: $(cat "$GH_LOG")"
grep -q 'issues/66/labels.*needs-human' "$GH_LOG" || fail "D: the ticket is not needs-human: $(cat "$GH_LOG")"
grep -q 'issues/166/comments.*organization ruleset "base" requires an approving review' "$GH_LOG" || fail "D: the comment does not name the rule: $(cat "$GH_LOG")"
grep -q 'Waiting for a human.*#66.*organization ruleset "base" requires an approving review' "$work/out" || fail "D: not reported: $(cat "$work/out")"
pr 166 feat/66-x "$sha66" clean needs-human
once || fail "D: serve failed: $(cat "$work/out")"
grep -q 'issues/.*/labels\|issues/.*/comments\|^pr merge' "$GH_LOG" && fail "D: flagged or merged again: $(cat "$GH_LOG")"
pr 166 feat/66-x "$sha66" clean
config '{}'
once || fail "D: serve failed: $(cat "$work/out")"
grep -q "^pr merge 166 --rebase --match-head-commit $sha66" "$GH_LOG" || fail "D: a repository without unmapped rules does not merge: $(cat "$work/out")"

[ "$failures" -eq 0 ] && echo "effective rules: all cases pass"
exit "$failures"
