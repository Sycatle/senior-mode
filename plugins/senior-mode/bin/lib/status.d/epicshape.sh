# shellcheck shell=bash
# The shape of the cross-repo epics (spec 329 §5.1, #457): an open epic whose sub-issues are in two repositories or more and whose
# contract, roles, links or repositories are wrong (`epic_shapes`), one line each, `waiting on a human` when a sub-issue is outside
# the served set. Prints {epicShape: [{number, title, problems, waiting}]}; nothing when no epic is wrong or the Project was not read.
STATUS_SECTION_EPICSHAPE_ORDER=470
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_EPICSHAPE_TEXT_JQ='if (.epicShape // [] | length) > 0 then
    sec("Cross-repo epics to fix (\(.epicShape | length))"; [.epicShape[] | "#\(.number) \(.title | gsub("[[:cntrl:]]"; " ")): \(.problems | join("; "))\(if .waiting then " (waiting on a human)" else "" end)"])
  else empty end'
status_section_epicshape_json() {
  local items shapes
  jq -e '[.items[] | select(.open and (.labels | index("epic")))] | length > 0' <<<"$1" >/dev/null || { echo '{}'; return 0; }
  items=$(cd "$3" && ready_items 2>/dev/null) || { echo '{}'; return 0; }
  shapes=$(cd "$3" && epic_shapes "$items") || { echo '{}'; return 0; }
  jq -nc --argjson b "$1" --argjson s "$shapes" '[$s[] | select(.problems | length > 0) | . as $e
      | {number, title: ([$b.items[] | select(.number == $e.number) | .title][0] // ""), problems, waiting}]
    | if length == 0 then {} else {epicShape: .} end'
}
