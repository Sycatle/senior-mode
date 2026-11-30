#!/usr/bin/env bash
# Tests for answering decisions from Telegram (lib/telegram.sh, spec 328 sections 6.4 and 6.5, #467). Offline: gh is a stub of
# the issue list and the comments, and the Telegram API is a `curl` stub (SENIOR_MODE_TELEGRAM_CURL) that reads the curl config on
# its standard input, records the method and the JSON body of each call and answers from files. `decide_answer` (#800) is a
# stub that records its arguments and takes the decision off the `needs-human` list, as the real one removes the label.
#
# Interface under test:
#   serve_step_26_telegram                 sends each open decision once, then polls getUpdates and answers the callbacks
#   status --json                          telegram: {enabled, unreachableSince, rejected}; the text says `telegram: unreachable since`
#   config validate                        notify.telegram.tokenFile, .chat, .users
# shellcheck disable=SC2329 # mk_board is called through board
set -u
bin=$(cd "$(dirname "$0")/.." && pwd)
cli=$bin/senior-mode
lib=$bin/lib
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

mkdir -p "$work/stub" "$work/fix" "$work/tg"
cat >"$work/stub/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$GH_LOG"
jqf="" prev=""
for a in "$@"; do [ "$prev" = --jq ] && jqf=$a; prev=$a; done
respond() { if [ -n "$jqf" ]; then jq -rc "$jqf"; else cat; fi; }
case "$*" in
  "api graphql --input -")
    body=$(cat)
    if grep -q 'milestones(first' <<<"$body"; then echo '{"data": {"repository": {"milestones": {"nodes": []}}}}'; else cat "$FIX/board.json"; fi ;;
  "api repos/acme/app/issues?labels=needs-human"*) [ ! -f "$FIX/gh-fail" ] || { echo "HTTP 500" >&2; exit 1; }; respond <"$FIX/needs-human.json" ;;
  "api repos/acme/app/issues/"*"/comments"*)
    n=${2#repos/acme/app/issues/}
    n=${n%%/*}
    [ -f "$FIX/comments-$n.json" ] || echo '[]' >"$FIX/comments-$n.json"
    respond <"$FIX/comments-$n.json" ;;
  "api repos/acme/app/"*) echo "WRITE $*" >>"$FIX/writes"; echo '{}' ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$work/stub/gh"

# The curl stub of the Telegram API: the config of the call is on its standard input (`-K -`), so the token is never an argument.
cat >"$work/stub/tgcurl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$TG/argv"
cfg=$(cat)
url=$(sed -n 's/^url = "\(.*\)"$/\1/p' <<<"$cfg")
data=$(sed -n 's/^data = "\(.*\)"$/\1/p' <<<"$cfg" | sed 's/\\"/"/g; s/\\\\/\\/g')
method=${url##*/}
tok=${url#https://api.telegram.org/bot}
tok=${tok%/*}
[ ! -f "$TG/down" ] || exit 7
[ "$tok" = "$TG_TOKEN" ] || { echo "HTTP 401" >&2; exit 22; }
printf '%s\t%s\n' "$method" "$data" >>"$TG/calls"
if [ -f "$TG/reply-$method" ]; then cat "$TG/reply-$method"
elif [ "$method" = getUpdates ]; then echo '{"ok":true,"result":[]}'
elif [ "$method" = sendMessage ]; then echo '{"ok":true,"result":{"message_id":100}}'
else echo '{"ok":true,"result":true}'; fi
STUB
chmod +x "$work/stub/tgcurl"

export PATH="$work/stub:$PATH" GH_LOG="$work/gh.log" FIX="$work/fix" TG="$work/tg" SENIOR_MODE_RETRY_DELAY=0 XDG_DATA_HOME="$work/xdg"
export SENIOR_MODE_TELEGRAM_CURL="$work/stub/tgcurl" SENIOR_MODE_TELEGRAM_WAIT=0 TG_TOKEN='123456:SECRETtokenValue'
: >"$GH_LOG"

repo=$work/repo
git init -q -b main "$repo"
git -C "$repo" remote add origin git@github.com:acme/app.git
mkdir -p "$repo/.claude"
echo '{"org": {"inherit": false}}' >"$repo/.claude/senior-mode.local.json"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m "chore: config"
export SERVE_DIR=$repo/.git/senior-mode/serve
mkdir -p "$SERVE_DIR"

tokenfile=$work/bot.token
printf '%s\n' "$TG_TOKEN" >"$tokenfile"
chmod 600 "$tokenfile"
config() { jq -n --arg t "$tokenfile" --arg chat "$1" --argjson users "${2:-[]}" \
  '{project: {id: "PVT_1", owner: "acme", number: 3}, notify: {telegram: {tokenFile: $t, chat: $chat, users: $users}}}' >"$repo/.claude/senior-mode.json"; }

# fn <function> <args...>: runs a function of the modules in the repository, the way the daemon has them loaded.
fn() {
  (cd "$repo" && bash -c 'LIB=$1 SELF=$1/../senior-mode
    for m in common config org state workflow models board run serve decide telegram; do . "$1/$m.sh"; done
    decide_answer() {
      echo "$*" >>"$FIX/answers"
      local n=${1#d}
      jq -c --argjson n "${n%%-*}" "map(select(.number != \$n))" "$FIX/needs-human.json" >"$FIX/nh.tmp" && mv "$FIX/nh.tmp" "$FIX/needs-human.json"
    }
    shift; RUN_SLUG=acme/app; unset RUN_TOKEN; "$@"' _ "$lib" "$@") >"$work/out" 2>"$work/err"
}
step() { fn serve_step_26_telegram; }
calls() { [ -f "$TG/calls" ] && { cut -f1 <"$TG/calls" | grep -cx "$1" || true; } || echo 0; }
call_body() { grep -P "^$1\t" "$TG/calls" | tail -n "${2:-1}" | head -n 1 | cut -f2-; }
answers() { [ -f "$FIX/answers" ] && wc -l <"$FIX/answers" | tr -d ' ' || echo 0; }
reset_tg() { rm -f "$TG"/calls "$TG"/reply-* "$TG"/down; }

# A decision d12-1 on #12 with three options, whose title is hostile; a pull request #30 waiting for the owner.
marker='<!-- senior-mode:decision {"id":"d12-1","options":[{"key":"a","label":"Keep SQLite","recommended":true},{"key":"b","label":"Move to Postgres"},{"key":"c","label":"Ask later"}]} -->'
jq -nc --arg b "@acme this needs a human (needs-human): Which store?

Options:
- a: Keep SQLite (recommended)
- b: Move to Postgres
- c: Ask later

$marker" '[{body: $b, author_association: "OWNER", created_at: "2026-11-30T08:00:00Z"}]' >"$FIX/comments-12.json"
hostile=$(printf 'Store <b>choice</b> \033[31mred\033[0m\a%.0s' 1)$(printf ' x%.0s' $(seq 1 200))
jq -nc --arg t "$hostile" '[{number: 12, title: $t}]' >"$FIX/needs-human.json"

# 1. Disabled: no chat, no token file, no call at all.
echo '{"project": {"id": "PVT_1", "owner": "acme", "number": 3}}' >"$repo/.claude/senior-mode.json"
reset_tg
step || fail "A: the step failed with Telegram off: $(cat "$work/err")"
[ ! -f "$TG/argv" ] || fail "A: curl was called with Telegram off"
fn serve_steps || fail "A: serve_steps failed"
grep -qx serve_step_26_telegram "$work/out" || fail "A: the serve loop does not run the Telegram step: $(cat "$work/out")"

# 2. A decision with three options: one sendMessage with an inline keyboard, one button per option, plain text of 300 characters at most.
config 4242
step || fail "B: the step failed: $(cat "$work/err")"
[ "$(calls sendMessage)" = 1 ] || fail "B: sendMessage called $(calls sendMessage) times"
body=$(call_body sendMessage)
[ "$(jq -r '.chat_id' <<<"$body")" = 4242 ] || fail "B: chat_id: $body"
[ "$(jq -c '[.reply_markup.inline_keyboard[][] | .callback_data]' <<<"$body")" = '["d12-1:a","d12-1:b","d12-1:c"]' ] || fail "B: callback_data: $body"
[ "$(jq -c '[.reply_markup.inline_keyboard[][] | .text]' <<<"$body")" = '["Keep SQLite (recommended)","Move to Postgres","Ask later"]' ] || fail "B: button texts: $body"
[ "$(jq '[.reply_markup.inline_keyboard[][] | .callback_data | utf8bytelength] | all(. < 64)' <<<"$body")" = true ] || fail "B: a callback_data is 64 bytes or more: $body"
text=$(jq -r '.text' <<<"$body")
[ "${#text}" -le 300 ] || fail "B: the text is ${#text} characters"
[[ $text != *'<'* && $text != *[[:cntrl:]]* ]] || fail "B: the text is not plain: $text"
[[ $text == 'Which store? (decision d12-1, #12 '* ]] || fail "B: the text lacks the question: $text"
[ "$(jq 'has("parse_mode")' <<<"$body")" = false ] || fail "B: a parse_mode makes the text markup: $body"
step || fail "B: second step failed: $(cat "$work/err")"
[ "$(calls sendMessage)" = 1 ] || fail "B: the decision was sent twice"
grep -q 'getUpdates' "$TG/calls" || fail "B: the step did not poll getUpdates"

# 3. A callback from the configured chat and user answers the decision once, with via telegram, and the message shows the choice.
upd() { # <update_id> <chat> <from> <data>
  jq -nc --argjson u "$1" --argjson c "$2" --argjson f "$3" --arg d "$4" '{update_id: $u, callback_query: {id: "cbq\($u)", from: {id: $f, first_name: "Owner"},
    message: {message_id: 100, chat: {id: $c}, text: "Decision d12-1 on #12: Which store?"}, data: $d}}'
}
reply() { jq -sc '{ok: true, result: .}' >"$TG/reply-getUpdates"; }
upd 500 4242 4242 d12-1:b | reply
step || fail "C: the step failed: $(cat "$work/err")"
[ "$(answers)" = 1 ] || fail "C: decide_answer called $(answers) times"
[ "$(cat "$FIX/answers")" = "d12-1 b telegram:4242 telegram" ] || fail "C: decide_answer arguments: $(cat "$FIX/answers")"
[ "$(calls answerCallbackQuery)" = 1 ] || fail "C: answerCallbackQuery called $(calls answerCallbackQuery) times"
[ "$(call_body answerCallbackQuery | jq -r '.callback_query_id')" = cbq500 ] || fail "C: answerCallbackQuery body: $(call_body answerCallbackQuery)"
[ "$(calls editMessageText)" = 1 ] || fail "C: editMessageText called $(calls editMessageText) times"
edit=$(call_body editMessageText)
[ "$(jq -r '[.chat_id, .message_id] | map(tostring) | join(" ")' <<<"$edit")" = "4242 100" ] || fail "C: edit target: $edit"
jq -r '.text' <<<"$edit" | grep -q 'Move to Postgres' || fail "C: the edit does not show the choice: $edit"
[ "$(jq 'has("reply_markup")' <<<"$edit")" = false ] || fail "C: the edit keeps the keyboard: $edit"
[ "$(cat "$SERVE_DIR/telegram.offset")" = 501 ] || fail "C: offset is $(cat "$SERVE_DIR/telegram.offset" 2>/dev/null), not 501"
# The same update delivered again: the decision is no longer open, nothing more happens.
step || fail "C: replay failed: $(cat "$work/err")"
[ "$(answers)" = 1 ] || fail "C: a replayed callback answered twice"
[ "$(calls editMessageText)" = 1 ] || fail "C: a replayed callback edited the message again"
grep -q 'getUpdates' "$TG/calls" && [ "$(grep -P '^getUpdates\t' "$TG/calls" | tail -n 1 | cut -f2- | jq -r '.offset')" = 501 ] || fail "C: getUpdates did not ask from the offset"

# 4. Rejections: another chat, a user outside users, an unknown key, an id that is not open, a malformed data; text messages are data.
reopen() { jq -nc --arg t "$hostile" '[{number: 12, title: $t}]' >"$FIX/needs-human.json"; }
rejected() { (cd "$repo" && "$cli" status --json 2>/dev/null) | jq -r '.telegram.rejected'; }
ago() { date -u -d "@$(($(date +%s) - $1))" +%Y-%m-%dT%H:%M:%SZ; }
board() { jq -nc '{data: {node: {items: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: []}},
    repository: {latestRelease: null, pullRequests: {nodes: []}, branches: {nodes: [{name: "main"}]}, closed: {nodes: []}, merged: {nodes: []}}}}' >"$FIX/board.json"; }
board
reopen
base=$(rejected)
config 4242 '["777"]'
case_rejected() { # <label> <update>: nothing changes, one rejection more
  local before_answers before_edits before
  before_answers=$(answers) before_edits=$(calls editMessageText) before=$(rejected)
  printf '%s\n' "$2" | reply
  step || fail "D: $1: the step failed: $(cat "$work/err")"
  [ "$(answers)" = "$before_answers" ] || fail "D: $1: the decision was answered"
  [ "$(calls editMessageText)" = "$before_edits" ] || fail "D: $1: the message was edited"
  [ "$(rejected)" = $((before + 1)) ] || fail "D: $1: rejected is $(rejected), not $((before + 1))"
}
case_rejected "another chat" "$(upd 600 9999 777 d12-1:a)"
case_rejected "a user outside users" "$(upd 601 4242 4242 d12-1:a)"
case_rejected "an unknown key" "$(upd 602 4242 777 d12-1:z)"
case_rejected "an id that is not open" "$(upd 603 4242 777 d99-1:a)"
case_rejected "a malformed data" "$(upd 604 4242 777 'd12-1:a;rm -rf')"
[ "$(cat "$SERVE_DIR/telegram.offset")" = 605 ] || fail "D: the offset did not move past the rejected updates: $(cat "$SERVE_DIR/telegram.offset")"
# An expired decision is not open either.
jq -c '. + [{body: "decision expired: d12-1\n\n<!-- senior-mode:expired {\"id\":\"d12-1\"} -->", author_association: "OWNER", created_at: "2026-11-30T09:00:00Z"}]' \
  "$FIX/comments-12.json" >"$FIX/c" && mv "$FIX/c" "$FIX/comments-12.json"
case_rejected "an expired decision" "$(upd 605 4242 777 d12-1:a)"
jq -c 'map(select(.body | contains("expired") | not))' "$FIX/comments-12.json" >"$FIX/c" && mv "$FIX/c" "$FIX/comments-12.json"
# A message that is not a callback is no order, and not a rejection.
before=$(rejected)
jq -nc '{ok: true, result: [{update_id: 700, message: {message_id: 5, chat: {id: 4242}, from: {id: 777}, text: "/decide d12-1 a"}}]}' >"$TG/reply-getUpdates"
step || fail "D: a text message failed the step: $(cat "$work/err")"
[ "$(answers)" = 1 ] && [ "$(rejected)" = "$before" ] || fail "D: a text message was taken for an answer or a rejection"
# The right user of the list gets through (a user other than the chat).
printf '%s\n' "$(upd 701 4242 777 d12-1:a)" | reply
step || fail "D: the allowed user failed: $(cat "$work/err")"
[ "$(answers)" = 2 ] && [ "$(tail -n 1 "$FIX/answers")" = "d12-1 a telegram:777 telegram" ] || fail "D: an allowed user of users was refused: $(cat "$FIX/answers")"
[ "$base" = 1 ] || fail "D: rejected was $base before the cases: the replayed callback of C counts one"

# 5. A pull request waiting for the owner: one Open url button, no callback.
rm -f "$TG/reply-getUpdates"
jq -nc '[{number: 30, title: "feat: from outside", pull_request: {url: "x"}}]' >"$FIX/needs-human.json"
reset_tg
step || fail "E: the step failed: $(cat "$work/err")"
[ "$(calls sendMessage)" = 1 ] || fail "E: sendMessage called $(calls sendMessage) times"
body=$(call_body sendMessage)
[ "$(jq -c '[.reply_markup.inline_keyboard[][] | {text, url}]' <<<"$body")" = '[{"text":"Open","url":"https://github.com/acme/app/pull/30"}]' ] || fail "E: the keyboard: $body"
[[ $body != *callback_data* ]] || fail "E: a callback button on a pull request: $body"
step || fail "E: second step failed"
[ "$(calls sendMessage)" = 1 ] || fail "E: the pull request was sent twice"

# 6. The token is read from its file (mode 0600), never an argument or a message; config validate accepts the keys.
! grep -q 'SECRETtoken\|123456' "$TG/argv" || fail "F: the token is in a curl argument: $(grep 'SECRETtoken\|123456' "$TG/argv")"
! grep -q 'SECRETtoken\|123456' "$work/out" "$work/err" "$GH_LOG" "$SERVE_DIR"/telegram.* || fail "F: the token leaked into a log or a state file"
[ "$(wc -l <"$TG/argv")" -gt 0 ] || fail "F: the curl stub was never called"
chmod 644 "$tokenfile"
reset_tg
jq -nc '[{number: 31, title: "feat: other", pull_request: {url: "x"}}]' >"$FIX/needs-human.json"
step || fail "F: a token file in mode 0644 failed the step"
[ ! -f "$TG/calls" ] || fail "F: a token file readable by others was used"
grep -q 'telegram' "$work/err" || fail "F: no message for a token file in mode 0644"
! grep -q 'SECRETtoken\|123456' "$work/err" || fail "F: the token is in the message"
chmod 600 "$tokenfile"
validate() { (cd "$repo" && "$cli" config validate) >"$work/out" 2>"$work/err"; }
config 4242 '["777","-1001"]'
validate || fail "F: tokenFile, chat and users refused: $(cat "$work/out" "$work/err")"
config 'not-a-number'
if validate; then fail "F: a chat that is not an id was accepted"; fi
grep -q 'notify.telegram.chat' "$work/out" "$work/err" || fail "F: no message on notify.telegram.chat: $(cat "$work/out" "$work/err")"
echo '{"notify": {"telegram": {"bot": "x"}}}' >"$repo/.claude/senior-mode.json"
if validate; then fail "F: an unknown key of notify.telegram was accepted"; fi

# 7. The API unreachable: status says since when, no decision is lost, nothing is written to GitHub, the step does not fail.
config 4242
rm -f "$FIX/writes" "$SERVE_DIR/telegram.sent" "$SERVE_DIR/telegram.down"
jq -nc --arg t "$hostile" '[{number: 12, title: $t}]' >"$FIX/needs-human.json"
reset_tg
touch "$TG/down"
SENIOR_MODE_NOW=$(date +%s) step || fail "G: an unreachable API failed the step: $(cat "$work/err")"
[ -f "$SERVE_DIR/telegram.down" ] || fail "G: no record of the outage"
[ ! -f "$FIX/writes" ] || fail "G: the step wrote to GitHub: $(cat "$FIX/writes")"
(cd "$repo" && "$cli" status) >"$work/out" 2>"$work/err" || fail "G: status failed: $(cat "$work/err")"
grep -q '^telegram: unreachable since ' "$work/out" || fail "G: status does not say it: $(grep -n -i telegram "$work/out")"
[ "$(cd "$repo" && "$cli" status --json 2>/dev/null | jq -r '.telegram.unreachableSince')" != null ] || fail "G: --json has no unreachableSince"
[ "$(calls sendMessage)" = 0 ] || fail "G: a message went out"
rm -f "$TG/down"
step || fail "G: the step failed after the API came back: $(cat "$work/err")"
[ "$(calls sendMessage)" = 1 ] || fail "G: the decision was lost: sendMessage called $(calls sendMessage) times"
[ ! -f "$SERVE_DIR/telegram.down" ] || fail "G: the outage record stays after a success"
(cd "$repo" && "$cli" status) >"$work/out" 2>"$work/err" || fail "G: status failed: $(cat "$work/err")"
! grep -q 'unreachable' "$work/out" || fail "G: status still says unreachable"

# 8. GitHub failing is not Telegram failing: nothing is sent, nothing is marked.
rm -f "$SERVE_DIR/telegram.sent"
reset_tg
touch "$FIX/gh-fail"
step || fail "H: a GitHub failure failed the step"
[ "$(calls sendMessage)" = 0 ] || fail "H: a message went out without the list of decisions"
rm -f "$FIX/gh-fail"

[ "$failures" -eq 0 ] || exit 1
echo "ok"
