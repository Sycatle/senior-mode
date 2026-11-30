# shellcheck shell=bash
# The rows of `models` that the CLI rejected (#762, spec 330 section 5.6): a session ended on `issue with the selected model`, and the
# ticket went on with the plugin's row. Lists, from the markers serve keeps (<n>.rejected.<role>), those whose row is still in the
# configuration; a row that was fixed or removed is gone from the list. Prints {rejectedRows: [{ticket, role, model, row, why}]}.
STATUS_SECTION_MODELROWS_ORDER=2020
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_MODELROWS_TEXT_JQ='if (.rejectedRows | length) > 0 then "Rejected models: " + ([.rejectedRows[] | "\(.model) (\(.role), #\(.ticket))"] | join(", ")) + "; the plugin row of the role runs instead" else empty end'
status_section_modelrows_json() {
  local common cur
  common=$(git rev-parse --path-format=absolute --git-common-dir)
  cur=$(config_resolve 2>/dev/null | jq -c '[.layers[] | select(.name != "defaults") | (.config.models? // []) | if type == "array" then .[] else empty end]' 2>/dev/null) || cur="[]"
  { cat "$common"/senior-mode/serve/*.rejected.* 2>/dev/null || true; } |
    jq -sc --argjson cur "${cur:-[]}" '{rejectedRows: [.[] | select(type == "object" and (.row | del(.layer, .index, .dimensions)) as $r | any($cur[]; . == $r))
      | {ticket, role, model, row: (.row | del(.dimensions)), why}] | unique}'
}
