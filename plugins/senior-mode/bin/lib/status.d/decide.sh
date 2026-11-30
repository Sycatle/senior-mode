# shellcheck shell=bash
# The answers that changed nothing (#800, spec 328 section 6.2): a `/decide` comment of someone who is not a collaborator, with an
# unknown id or key, for an expired or an answered decision, in the last 30 days (<serve dir>/decide.seen, one line
# `<comment id> <epoch> <ok|reason>` for each comment read; `ok` is an answer that was taken). 0 when the file is absent.
STATUS_SECTION_DECIDE_ORDER=610
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_DECIDE_TEXT_JQ='if .ignoredAnswers > 0 then "Ignored answers: \(.ignoredAnswers) in the last 30 days (/decide of someone else, an unknown or answered id, an expired decision)" else empty end'
status_section_decide_json() {
  local dir n
  dir=$(cd "$3" && git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/senior-mode/serve
  n=$(awk -v now="$4" '$2 >= now - 2592000 && $3 != "ok" { n++ } END { print n + 0 }' "${SERVE_DIR:-$dir}/decide.seen" 2>/dev/null) || n=0
  jq -nc --argjson n "${n:-0}" '{ignoredAnswers: $n}'
}
