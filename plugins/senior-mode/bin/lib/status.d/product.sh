# shellcheck shell=bash
# The served set of a Project (spec 329 §3, #451): the repositories on the Project that are not served, each once with why
# (`foreign owner`, `archived`, `not adopted`, `names another Project`); one left out by serve.include or serve.exclude is silent.
# Prints {servedSet: {served, unserved}} when the Project has items of other repositories, and nothing for a repository that
# is alone on its Project; servedSetNote says why the set was not read (GitHub), and the report goes on without it.
STATUS_SECTION_PRODUCT_ORDER=460
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_PRODUCT_TEXT_JQ='if (.servedSet.unserved // [] | length) > 0 then
    sec("Not served (\(.servedSet.unserved | length))"; [.servedSet.unserved[] | "\(.repository): \(.reason)"])
  elif (.servedSetNote // "") != "" then sec("Served set"; ["not read: GitHub did not answer"])
  else empty end'
status_section_product_json() {
  local set
  jq -e '(.others // []) | length > 0' <<<"$1" >/dev/null || { echo '{}'; return 0; }
  set=$(cd "$3" && product_served) || { jq -nc '{servedSetNote: "unread"}'; return 0; }
  jq -nc --argjson s "$set" '{servedSet: $s}'
}
