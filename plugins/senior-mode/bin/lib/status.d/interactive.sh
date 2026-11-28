# shellcheck shell=bash
# The tickets to deliver interactively (#822): open tickets labelled `interactive`, whose Paths reach a path run sessions cannot write.
STATUS_SECTION_INTERACTIVE_ORDER=1050
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_INTERACTIVE_TEXT_JQ='(.interactive // []) as $i
  | if ($i | length) > 0 then sec("Deliver interactively (\($i | length))"; [$i[] | "#\(.number) \(.title)"]) else empty end'
status_section_interactive_json() {
  jq -c '[.items[] | select(.open and (.status | IN("Backlog", "Ready")) and (.labels | index("interactive"))) | {number, title}] | if length == 0 then {} else {interactive: .} end' <<<"$1"
}
