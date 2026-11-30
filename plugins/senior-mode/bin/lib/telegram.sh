# shellcheck shell=bash
# Answering decisions from Telegram (spec 328 sections 6.4 and 6.5, #467). Outbound only: the daemon sends and long-polls
# `getUpdates`, nothing listens. `notify.telegram` has `tokenFile` (the bot's token, mode 0600, read by reference), `chat` and
# `users` (the ids that may answer; the chat's own id when empty). The step serve_step_26_telegram:
# - sends each open decision (a needs-human ticket or pull request whose last question has a marker, decide.sh) once, as plain
#   text with one inline button per option (`callback_data` `<id>:<key>`), and a pull request that waits for the owner as one
#   `Open` url button with no callback; what was sent is in <serve dir>/telegram.sent, so a message that could not go is sent at
#   the next poll and no decision is lost;
# - polls `getUpdates` (offset in <serve dir>/telegram.offset) and takes a callback only when its chat is the configured chat
#   and its sender is in `users`, the decision is open and the key is one of its options; it then runs decide_answer (#800,
#   the one answer path) with via `telegram`, confirms with `answerCallbackQuery` and edits the message to show the choice.
#   Anything else is counted in <serve dir>/telegram.rejected (one `epoch reason` line per rejection, a day kept) and changes
#   nothing. A message of text is data: only a button answers.
# - keeps <serve dir>/telegram.down, the time of the first failed call since the last good one (`status` says it).
# The token is the one secret: each call hands curl a config on its standard input (`-K -`), so it is in no process argument,
# and it is in no message. SENIOR_MODE_TELEGRAM_CURL names the curl of the tests, SENIOR_MODE_TELEGRAM_WAIT the seconds a
# getUpdates waits for an update (10). Definitions only.

TELEGRAM_API=https://api.telegram.org

# The path of the token file, `~` expanded; empty when none is set.
telegram_token_file() {
  local f
  f=$(config_get notify.telegram.tokenFile 2>/dev/null) || f=""
  echo "${f/#\~/$HOME}"
}

# The bot token on stdout, from the file: mode 0600 and one line of the form <digits>:<letters, digits, - or _>. It says on
# stderr, once, why it did not (never the token).
telegram_token() {
  local f token
  f=$(telegram_token_file)
  token=$(head -n 1 "$f" 2>/dev/null) || token=""
  if [ -f "$f" ] && [ "$(stat -c %a "$f" 2>/dev/null)" = 600 ] && [[ $token =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]]; then
    printf '%s' "$token"
    return 0
  fi
  [ -n "${TELEGRAM_WARNED:-}" ] || echo "telegram: notify.telegram.tokenFile is missing, not mode 0600 or not a bot token; Telegram is off" >&2
  TELEGRAM_WARNED=1
  return 1
}

# telegram_api <method> <json body> [seconds]: the JSON of the answer on stdout. The call fails when curl does or when the
# answer is not {"ok": true}; the first failure is kept as telegram.down, a success removes it.
telegram_api() {
  local method=$1 body=$2 wait=${3:-10} token out curl=${SENIOR_MODE_TELEGRAM_CURL:-curl}
  token=$(telegram_token) || return 1
  body=${body//\\/\\\\}
  body=${body//\"/\\\"}
  if out=$(printf 'url = "%s/bot%s/%s"\nheader = "Content-Type: application/json"\ndata = "%s"\n' "$TELEGRAM_API" "$token" "$method" "$body" |
    "$curl" -sS -f -m "$wait" -K - 2>/dev/null) && jq -e '.ok == true' <<<"$out" >/dev/null 2>&1; then
    rm -f "$SERVE_DIR/telegram.down"
    printf '%s\n' "$out"
    return 0
  fi
  [ -e "$SERVE_DIR/telegram.down" ] || state_put "$SERVE_DIR/telegram.down" "$(serve_now)"
  return 1
}

# Run by state_update. telegram_reject_now <now> <why>: one more line in telegram.rejected, the lines of over a day gone.
telegram_reject_now() {
  local file=$SERVE_DIR/telegram.rejected
  { awk -v now="$1" '$1 >= now - 86400' "$file" 2>/dev/null || true; printf '%s %s\n' "$1" "$2"; } | state_write "$file"
}
telegram_reject() { state_update telegram_reject_now "$(serve_now)" "$1"; }

# The decision of ticket or pull request $1 from its comments: decide_marked (decide.sh) as one JSON line, nothing when its
# last question has no marker (or the comments cannot be read).
telegram_decision() {
  gh_retry api "repos/$RUN_SLUG/issues/$1/comments?per_page=100" --paginate \
    --jq '.[] | {body, authorAssociation: .author_association, createdAt: .created_at}' 2>/dev/null |
    jq -sc "$DECIDE_DEF"'decide_marked // empty'
}

# Sends the open decisions that were not sent. The list is the issues and pull requests labelled needs-human.
# shellcheck disable=SC2016 # jq programs, not shell
telegram_announce() {
  local chat=$1 sent=$SERVE_DIR/telegram.sent rows row n title is_pr dec id question text markup msg
  rows=$(gh_retry api "repos/$RUN_SLUG/issues?labels=needs-human&state=open&per_page=100" \
    --jq '.[] | {number, title: (.title // ""), pr: (.pull_request != null)}' 2>/dev/null) || return 0
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    n=$(jq -r '.number' <<<"$row")
    [[ $n =~ ^[0-9]+$ ]] || continue
    title=$(jq -r '.title' <<<"$row")
    is_pr=$(jq -r '.pr' <<<"$row")
    dec=$(telegram_decision "$n")
    if [ -n "$dec" ] && jq -e '(.expired | not) and (.options | length) > 0' <<<"$dec" >/dev/null; then
      id=$(jq -r '.id' <<<"$dec")
      ! grep -qxF "$id" "$sent" 2>/dev/null || continue
      question=$(jq -r '.body | gsub("<!--.*?-->"; ""; "s") | split("\n") | map(select(test("\\S"))) | (.[0] // "")
        | sub("^\\s*@[^ ]+ this needs a human \\([^)]*\\): "; "")' <<<"$dec")
      text=$(notify_plain "$question (decision $id, #$n $title)")
      markup=$(jq -c --arg id "$id" '{inline_keyboard: [.options[] | select(($id + ":" + .key | utf8bytelength) < 64)
        | [{text: ((if .label == "" then .key else .label end) + (if .recommended then " (recommended)" else "" end) | .[:60]),
          callback_data: ($id + ":" + .key)}]]}' <<<"$dec")
    elif [ "$is_pr" = true ]; then
      id=pr$n
      ! grep -qxF "$id" "$sent" 2>/dev/null || continue
      text=$(notify_plain "Pull request #$n waits for you: $title")
      markup=$(jq -nc --arg u "https://github.com/$RUN_SLUG/pull/$n" '{inline_keyboard: [[{text: "Open", url: $u}]]}')
    else
      continue
    fi
    msg=$(jq -nc --arg c "$chat" --arg t "$text" --argjson m "$markup" '{chat_id: $c, text: $t, reply_markup: $m}')
    telegram_api sendMessage "$msg" >/dev/null || return 0
    printf '%s\n' "$id" | state_append "$sent"
  done <<<"$rows"
}

# telegram_option <id> <key>: the label of the option when the decision <id> is open (its ticket or pull request is still
# labelled needs-human, the last question is that id, not expired) and <key> is one of its options; else it fails.
telegram_option() {
  local id=$1 key=$2 n dec
  n=${id#d}
  n=${n%%-*}
  gh_retry api "repos/$RUN_SLUG/issues?labels=needs-human&state=open&per_page=100" --jq '.[].number' 2>/dev/null | grep -qx "$n" || return 1
  dec=$(telegram_decision "$n")
  [ -n "$dec" ] || return 1
  # shellcheck disable=SC2016 # a jq program, not shell
  jq -er --arg id "$id" --arg k "$key" 'select(.id == $id and (.expired | not)) | [.options[] | select(.key == $k)][0] | .label' <<<"$dec"
}

# One update, validated by jq into {upd, verdict, cb, from, mid, id, key, text}: `skip` for anything but a callback, `reject` for
# a callback of another chat or sender or with data that is not <id>:<key>, `ok` otherwise.
# shellcheck disable=SC2016 # a jq program, not shell
TELEGRAM_UPDATE_JQ='.result[]? | . as $u | ($u.callback_query // null) as $c
  | if $c == null then {upd: $u.update_id, verdict: "skip"}
    else {upd: $u.update_id, cb: ($c.id | tostring), from: ($c.from.id | tostring), mid: ($c.message.message_id | tostring),
        text: (($c.message.text // "") | gsub("[[:cntrl:]]"; " ") | .[:200]),
        data: ($c.data // ""), chat: ($c.message.chat.id | tostring)} as $x
      | ($x.data | capture("^(?<id>d[0-9]+-[0-9]+):(?<key>[A-Za-z0-9_-]{1,20})$")? // null) as $d
      | if $x.chat == $chat and ($users | index($x.from)) != null and $d != null and ($x.cb | test("^[A-Za-z0-9_-]+$")) and ($x.mid | test("^[0-9]+$"))
        then $x + $d + {verdict: "ok"} else {upd: $u.update_id, verdict: "reject", why: (if $x.chat != $chat then "chat" elif ($users | index($x.from)) == null then "user" else "data" end)} end
    end'

# Polls getUpdates once and answers the callbacks.
# shellcheck disable=SC2016 # jq programs, not shell
telegram_poll() {
  local chat=$1 users=$2 wait offset body resp u upd verdict id key from cb mid label text edit why
  wait=${SENIOR_MODE_TELEGRAM_WAIT:-10}
  offset=$(state_num "$SERVE_DIR/telegram.offset")
  body=$(jq -nc --argjson o "$offset" --argjson w "$wait" '{timeout: $w, allowed_updates: ["callback_query"]} + (if $o > 0 then {offset: $o} else {} end)')
  resp=$(telegram_api getUpdates "$body" $((wait + 10))) || return 0
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    upd=$(jq -r '.upd' <<<"$u")
    verdict=$(jq -r '.verdict' <<<"$u")
    case $verdict in
      ok)
        IFS=$'\t' read -r id key from cb mid < <(jq -r '[.id, .key, .from, .cb, .mid] | @tsv' <<<"$u")
        why=""
        if label=$(telegram_option "$id" "$key"); then
          if ! declare -F decide_answer >/dev/null; then
            why=unavailable
          elif ! decide_answer "$id" "$key" "telegram:$from" telegram >/dev/null 2>&1; then
            why=refused
          fi
        else
          why=closed
        fi
        if [ -n "$why" ]; then
          telegram_reject "$why"
        else
          telegram_api answerCallbackQuery "$(jq -nc --arg i "$cb" --arg t "Answered: $(notify_plain "$label" | cut -c1-60)" '{callback_query_id: $i, text: $t}')" >/dev/null || true
          text=$(jq -r '.text' <<<"$u")
          edit=$(jq -nc --arg c "$chat" --argjson m "$mid" --arg t "$text" --arg l "$(notify_plain "$label" | cut -c1-60)" \
            '{chat_id: $c, message_id: $m, text: ($t + "\nAnswered: " + $l)}')
          telegram_api editMessageText "$edit" >/dev/null || true
        fi
        ;;
      reject) telegram_reject "$(jq -r '.why' <<<"$u")" ;;
    esac
    state_put "$SERVE_DIR/telegram.offset" "$((upd + 1))"
  done < <(jq -c --arg chat "$chat" --argjson users "$users" "$TELEGRAM_UPDATE_JQ" <<<"$resp")
}

serve_step_26_telegram() {
  local chat users
  chat=$(config_get notify.telegram.chat 2>/dev/null) || return 0
  [ -n "$chat" ] && [ -n "$(telegram_token_file)" ] || return 0
  telegram_token >/dev/null || return 0
  users=$(config_get notify.telegram.users 2>/dev/null) || users='[]'
  users=$(jq -c --arg c "$chat" 'if length == 0 then [$c] else map(tostring) end' <<<"$users") || return 0
  telegram_announce "$chat"
  telegram_poll "$chat" "$users"
  return 0
}
