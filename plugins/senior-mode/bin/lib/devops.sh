# shellcheck shell=bash
# The mechanical side of senior-devops (ADR 0035 point 8, framed 2026-12-02): a CI that runs `senior-mode check`,
# CODEOWNERS, a release tool, and a ruleset on the default branch. `plan` says what `apply` would do; `apply`
# writes the files (left uncommitted), installs the git hooks, and creates or updates the ruleset. On GitHub Free a
# private repository has no ruleset (HTTP 403): the git hooks are then the only guard, and devops says so.
# Its skill lives in src/senior-devops.

DEVOPS_WORKFLOW=.github/workflows/senior-mode.yml
DEVOPS_CHECK="senior-mode check"
DEVOPS_RULESET=senior-mode

# devops_repo: owner/name of the GitHub repository, empty without gh or a GitHub remote.
devops_repo() {
  command -v gh >/dev/null || return 0
  gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true
}

# devops_release_tool <root>: the release tool already set up, if any.
devops_release_tool() {
  local root=$1
  if [ -f "$root/release-please-config.json" ]; then echo release-please
  elif [ -d "$root/.changeset" ]; then echo changesets
  elif compgen -G "$root/.releaserc*" >/dev/null ||
    { [ -f "$root/package.json" ] && jq -e '.release or .devDependencies["semantic-release"]' "$root/package.json" >/dev/null 2>&1; }; then
    echo semantic-release
  elif compgen -G "$root/.goreleaser.y*ml" >/dev/null; then echo goreleaser
  fi
}

# devops_toml_version <file>: the first literal `version = "x"` of a Cargo.toml or pyproject.toml (a package's, or a
# workspace's), empty when the version is inherited or dynamic.
devops_toml_version() {
  sed -nE 's/^version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$1" | head -1
}

devops_workflow() {
  cat <<EOF
# Runs the project's checks on every pull request: the status "$DEVOPS_CHECK" the ruleset requires.
name: senior-mode
on:
  pull_request:
  push:
    branches: [$1]
permissions:
  contents: read
jobs:
  check:
    name: $DEVOPS_CHECK
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      # The project's toolchain and dependencies go here (setup-node and install, Rust, Go...).
      - name: senior-mode
        run: git clone -q --depth 1 --branch senior-mode--v$VERSION https://github.com/Sycatle/senior-mode "\$RUNNER_TEMP/senior-mode"
      - run: '"\$RUNNER_TEMP/senior-mode/bin/senior-mode" check'
EOF
}

# devops_ruleset <with-ci>: the ruleset body: a pull request for every change, no force push or deletion, and the
# check required when the CI runs it. No required review: a solo project would be stuck (framing 2026-12-02).
devops_ruleset() {
  jq -n --arg name "$DEVOPS_RULESET" --arg check "$DEVOPS_CHECK" --argjson ci "$1" '{
    name: $name, target: "branch", enforcement: "active",
    conditions: {ref_name: {include: ["~DEFAULT_BRANCH"], exclude: []}},
    rules: ([{type: "deletion"}, {type: "non_fast_forward"},
      {type: "pull_request", parameters: {required_approving_review_count: 0, dismiss_stale_reviews_on_push: false,
        require_code_owner_review: false, require_last_push_approval: false, required_review_thread_resolution: false}}]
      + if $ci then [{type: "required_status_checks", parameters: {strict_required_status_checks_policy: false,
        required_status_checks: [{context: $check}]}}] else [] end)}'
}

# devops_run plan|apply [--local]: --local keeps the guard local (no CI, no required check), for an account
# without Actions.
devops_run() {
  local mode=${1:-} local=0 root repo branch tool owner type version id list ci=true
  case "$mode" in plan | apply) shift ;; *) die "usage: senior-mode devops plan|apply [--local]" ;; esac
  case "${1:-}" in --local) local=1 ci=false ;; "") ;; *) die "usage: senior-mode devops plan|apply [--local]" ;; esac
  root=$(repo_root)
  branch=$(default_branch)
  repo=$(devops_repo)

  if grep -q '^# senior-mode hook' "$(git -C "$root" rev-parse --git-path hooks)/pre-push" 2>/dev/null; then
    echo "keep    git hooks"
  else
    echo "create  git hooks (senior-mode setup): commit format, secret scan, no direct push to $branch"
    [ "$mode" = apply ] && (cd "$root" && setup_hooks >/dev/null)
  fi

  if [ "$local" -eq 1 ]; then
    echo "skip    CI: the guard stays local (senior-mode check before each merge)"
  elif [ -f "$root/$DEVOPS_WORKFLOW" ]; then
    echo "keep    $DEVOPS_WORKFLOW"
  else
    echo "create  $DEVOPS_WORKFLOW (runs \"$DEVOPS_CHECK\"; add the project's toolchain steps)"
    [ -n "$repo" ] && [ "$(gh api "repos/$repo" -q .private 2>/dev/null)" = true ] &&
      echo "note    private repository: the CI spends Actions minutes (2,000 a month on GitHub Free); --local avoids it"
    [ "$mode" = apply ] && mkdir -p "$root/.github/workflows" && devops_workflow "$branch" >"$root/$DEVOPS_WORKFLOW"
  fi

  if [ -f "$root/.github/CODEOWNERS" ] || [ -f "$root/CODEOWNERS" ] || [ -f "$root/docs/CODEOWNERS" ]; then
    echo "keep    CODEOWNERS"
  elif owner=$(gh api user -q .login 2>/dev/null) && [ -n "$owner" ]; then
    echo "create  .github/CODEOWNERS (* @$owner)"
    [ "$mode" = apply ] && mkdir -p "$root/.github" && printf '* @%s\n' "$owner" >"$root/.github/CODEOWNERS"
  else
    echo "skip    CODEOWNERS: no GitHub login (gh auth login)"
  fi

  tool=$(devops_release_tool "$root")
  if [ -n "$tool" ]; then
    echo "keep    release: $tool"
  else
    type=simple version=0.0.0
    if [ -f "$root/package.json" ]; then type=node version=$(jq -r '.version // "0.0.0"' "$root/package.json")
    elif [ -f "$root/Cargo.toml" ]; then type=rust version=$(devops_toml_version "$root/Cargo.toml")
    elif [ -f "$root/go.mod" ]; then type=go
    elif [ -f "$root/pyproject.toml" ]; then type=python version=$(devops_toml_version "$root/pyproject.toml")
    fi
    [ -n "$version" ] || version=0.0.0
    echo "create  release-please-config.json and .release-please-manifest.json ($type, from $version)"
    if [ "$mode" = apply ]; then
      jq -n --arg t "$type" '{"$schema": "https://raw.githubusercontent.com/googleapis/release-please/main/schemas/config.json",
        packages: {".": {"release-type": $t}}}' >"$root/release-please-config.json"
      jq -n --arg v "$version" '{".": $v}' >"$root/.release-please-manifest.json"
    fi
  fi

  if [ -z "$repo" ]; then
    echo "skip    ruleset: no GitHub repository (gh and a GitHub remote are needed)"
    return 0
  fi
  if ! list=$(gh api "repos/$repo/rulesets" 2>&1); then
    if grep -q "Upgrade to GitHub Pro" <<<"$list"; then
      echo "skip    ruleset: GitHub Free has none for a private repository; the pre-push hook refuses a direct" \
        "push to $branch, and a public repository or GitHub Pro would enforce it on the server"
      return 0
    fi
    die "devops: cannot read the rulesets of $repo: $list"
  fi
  id=$(jq -r --arg n "$DEVOPS_RULESET" '.[] | select(.name == $n) | .id' <<<"$list")
  echo "$([ -n "$id" ] && echo update || echo create)  ruleset $DEVOPS_RULESET on $repo ($branch): pull request," \
    "no force push or deletion$([ "$ci" = true ] && echo ", \"$DEVOPS_CHECK\" required")"
  [ "$mode" = apply ] || return 0
  if [ -n "$id" ]; then
    devops_ruleset "$ci" | gh api -X PUT "repos/$repo/rulesets/$id" --input - >/dev/null
  else
    devops_ruleset "$ci" | gh api -X POST "repos/$repo/rulesets" --input - >/dev/null
  fi || die "devops: the ruleset was refused (admin rights on $repo are needed)"
}
