# shellcheck shell=bash
# The keys of the organization layer that run a command and that the repository did not accept in `org.allowExec` (#735, spec 329
# section 6.1): one line, however many. Prints {orgPolicy: {ignored: [key, ...]}}; none when there is no organization layer.
STATUS_SECTION_ORGPOLICY_ORDER=1410
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_ORGPOLICY_TEXT_JQ='if (.orgPolicy.ignored | length) > 0 then "Organization layer: ignored, runs commands and needs org.allowExec: \(.orgPolicy.ignored | join(", "))" else empty end'
status_section_orgpolicy_json() {
  local res
  res=$(config_resolve 2>/dev/null) || res='{"layers":[]}'
  jq -c '{orgPolicy: {ignored: [.layers[] | select(.name == "organization") | .ignored[]? | select(.kind == "exec") | .path]}}' <<<"$res"
}
