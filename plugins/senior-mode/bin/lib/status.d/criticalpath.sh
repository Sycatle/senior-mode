# shellcheck shell=bash
# The critical path of the nearest milestone (#727, spec 327 section 2): the longest chain of open tickets that block one another, its
# points, and the tickets of size L on it (a blocker of size L must be split). Prints {criticalPath: {milestone, path, points, split}};
# nothing when no open ticket has a milestone.
STATUS_SECTION_CRITICALPATH_ORDER=1550
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_CRITICALPATH_TEXT_JQ='.criticalPath // empty | "Critical path (\(.milestone)): \(.path | map("#\(.)") | join(" → ")), \(.points) point\(if .points == 1 then "" else "s" end)",
  (.split[] | "  #\(.) is size L: split it")'
status_section_criticalpath_json() {
  jq -c "$CRITICAL_PATH_DEF"'critical_path | if . == null then {} else {criticalPath: .} end' <<<"$1"
}
