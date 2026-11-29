# shellcheck shell=bash
# The bar before the first line (#483, spec 474 §10): `senior-mode rules --paths <globs>` prints, in 40 lines at most, what
# the project holds a change to the Paths to: the checks that read them (tier and fix), the architecture rules that match,
# the review sections and the `## Shared code` map of CLAUDE.md. The run and serve prompts and `start` carry it, so that an
# agent knows the bar before it writes, not from a red check. Definitions only: the entry point dispatches `rules`.

DIGEST_MAX=40

# The `## Shared code` section of CLAUDE.md under the repository $1, without its heading and its blank lines.
digest_shared() {
  [ -f "$1/CLAUDE.md" ] || return 0
  tr -d '\r' <"$1/CLAUDE.md" | awk '/^## +Shared code *$/ { on = 1; next } on && /^##? / { exit } on && NF'
}

# The digest of the Paths $1 (globs separated by commas or spaces; none matches every check), from the repository of the
# working directory.
digest_build() {
  local root cfg globs shared n i
  local -a lines=()
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repository"
  cfg=$(config_effective) || return 1
  globs=$(tr -d "[]\"'" <<<"$1" | tr ', ' '\n\n' | jq -Rnc '[inputs | select(length > 0)]')
  # shellcheck disable=SC2016 # a jq program, not shell
  mapfile -t lines < <(jq -r --argjson p "$globs" "$PATHS_DEF"'
    def hit($g): ($g | length) == 0 or collide($p; $g);
    "bar for \($p | join(", ") | if . == "" then "any path" else . end):",
    ([.checks[]? | select(hit(.inputs // []))] | if length > 0 then "checks:", (.[]
      | "- \(.name) (tier \(.tier // 2))" + (if .fix then " fix: \(.fix)" else "" end)) else empty end),
    ([.architecture.rules[]? | select(hit(.paths // (if .forbidImport then [.forbidImport.from] else [] end)))]
      | if length > 0 then "architecture:", (.[] | "- `\(.id)`" + (if .why then ": \(.why)" else "" end)) else empty end),
    ((.review.sections // []) | if length > 0 then "review sections: " + join(", ") else empty end)' <<<"$cfg")
  shared=$(digest_shared "$root")
  if [ -n "$shared" ]; then
    lines+=("shared code:")
    while IFS= read -r i; do lines+=("$i"); done <<<"$shared"
  else
    lines+=("shared code: not mapped")
  fi
  n=${#lines[@]}
  if [ "$n" -le "$DIGEST_MAX" ]; then
    printf '%s\n' "${lines[@]}"
  else
    printf '%s\n' "${lines[@]:0:DIGEST_MAX-1}"
    echo "($((n - DIGEST_MAX + 1)) more lines left out)"
  fi
}

# The digest of the Paths of the tickets $@ (their board field): nothing when a ticket's Paths cannot be read or the
# configuration is missing. A session is never held back by it.
digest_tickets() {
  local n p paths=""
  for n; do
    p=$( (item_get "$n" Paths) 2>/dev/null) || return 0
    paths+="${paths:+,}$p"
  done
  (digest_build "$paths") 2>/dev/null || true
}

# `senior-mode rules --paths <globs>...`
digest_cmd() {
  [ "${1:-}" = --paths ] && [ $# -ge 2 ] || usage
  shift
  digest_build "$*"
}
