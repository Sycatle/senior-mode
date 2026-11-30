# shellcheck shell=bash
# The invalid items of the organization layer (#459, spec 329 §6.2): the notes, ADRs and vision of the organization's
# `.github` repository that the briefing and the goals skip, each once with its first problem. Prints {orgKnowledge: {source,
# invalid: [{item, problem}]}} when there are some, and nothing for a repository whose layer is valid or absent.
STATUS_SECTION_ORGKNOWLEDGE_ORDER=470
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_ORGKNOWLEDGE_TEXT_JQ='if (.orgKnowledge.invalid // [] | length) > 0 then
    sec("Organization knowledge skipped (\(.orgKnowledge.invalid | length)), in \(.orgKnowledge.source)"; [.orgKnowledge.invalid[] | "\(.item): \(.problem)"])
  else empty end'
status_section_orgknowledge_json() {
  local dir src problems
  IFS=$'\t' read -r dir src < <(cd "$3" && org_files) || { echo '{}'; return 0; }
  problems=$(cd "$3" && org_files_problems "$dir") || problems=""
  [ -n "$problems" ] || { echo '{}'; return 0; }
  jq -Rnc --arg src "$src" '[inputs | select(. != "") | split(": ") | {item: .[0], problem: (.[1:] | join(": "))}]
    | unique_by(.item) | {orgKnowledge: {source: $src, invalid: .}}' <<<"$problems"
}
