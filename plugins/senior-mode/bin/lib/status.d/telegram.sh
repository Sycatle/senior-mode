# shellcheck shell=bash
# Telegram (#467, telegram.sh): whether it is on, since when the API has not answered (<serve dir>/telegram.down, the time of the
# first failed call since the last good one) and the answers rejected in the last 24 hours (telegram.rejected: a callback of
# another chat or sender, a key that is no option, an id that is not open; one `epoch why` line each). Prints
# {telegram: {enabled, unreachableSince (UTC time or null), rejected}}; nothing is said when it is off.
STATUS_SECTION_TELEGRAM_ORDER=1500
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_TELEGRAM_TEXT_JQ='.telegram as $t | if $t.enabled then
    (if $t.unreachableSince then "telegram: unreachable since \($t.unreachableSince)" else empty end),
    (if $t.rejected > 0 then "telegram: \($t.rejected) rejected answer\(if $t.rejected == 1 then "" else "s" end) in the last 24 hours" else empty end)
  else empty end'
status_section_telegram_json() {
  local now_s=$4 dir since="" rejected=0 on=false
  [ -z "$(cd "$3" && config_get notify.telegram.chat 2>/dev/null)" ] || on=true
  dir=$(git -C "$3" rev-parse --path-format=absolute --git-common-dir)/senior-mode/serve
  if [ "$on" = true ]; then
    since=$(state_num "$dir/telegram.down")
    [ "$since" -gt 0 ] && since=$(iso_time "$since") || since=""
    rejected=$(awk -v now="$now_s" '$1 >= now - 86400 { n++ } END { print n + 0 }' "$dir/telegram.rejected" 2>/dev/null) || rejected=0
  fi
  jq -nc --argjson on "$on" --arg since "$since" --argjson n "$rejected" \
    '{telegram: {enabled: $on, unreachableSince: (if $since == "" then null else $since end), rejected: $n}}'
}
