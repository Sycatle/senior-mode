# shellcheck shell=bash
# The headless CLI named by agent.command (default claude): on PATH, else where its installer puts it
# (cron and systemd timers have a short PATH).
agent_bin() {
  local cmd
  cmd=$(config_get agent.command)
  command -v "$cmd" 2>/dev/null && return 0
  [ -x "$HOME/.local/bin/$cmd" ] || die "$cmd not found on PATH or in ~/.local/bin (agent.command)"
  printf '%s\n' "$HOME/.local/bin/$cmd"
}

# What the comment of a question to the decision inbox starts with (#363), so that the reply after it is found.
RUN_DECISION_MARK='<!-- senior-mode:decision -->'

# A session is a ticket or, for a batch (#263), the tickets delivered together in one worktree, by one session and one
# pull request. Its key (the number the RUN_* arrays and the session files use) is the lead, the first of
# RUN_BATCH[lead], the space-separated numbers of the batch. The tickets of a session, lead first.
run_members() {
  echo "${RUN_BATCH[$1]:-$1}"
}

# The tickets of the sessions running, for pick_free.
run_busy() {
  local n
  for n in "${running[@]}"; do
    # A reviewer or a framer writes no ticket code of its own; an integrator resolves conflicts in its ticket's files (#426).
    case ${RUN_ROLE[$n]:-ticket} in reviewer | framer) ;; *) run_members "$n" ;; esac
  done | paste -sd' ' -
}

# A queue entry for pick_free: the tickets of the session $1 joined by `+`.
run_entry() {
  local m
  m=$(run_members "$1")
  echo "${m// /+}"
}

# The flags every claude session of run and serve gets, for its directory $1, in SESSION_FLAGS (#348). By default a
# session sees only the project's settings and MCP servers and the plugin's own hooks: not the owner's user CLAUDE.md,
# plugins, MCP servers or settings, so it behaves the same on any machine. The plugin is then loaded with --plugin-dir,
# as user settings no longer enable it. Login credentials are not settings and still work. autonomy.userSettings true
# brings the user's configuration back. Another agent than claude gets only SENIOR_MODE_PLUGIN_DIR, as before.
run_session_flags() {
  local plugin=${SENIOR_MODE_PLUGIN_DIR:-} f strict=true
  local managed=${SENIOR_MODE_MANAGED_MCP-"/etc/claude-code/managed-mcp.json:/Library/Application Support/ClaudeCode/managed-mcp.json"}
  SESSION_FLAGS=()
  if [ "$(config_get agent.command)" = claude ] && [ "$(config_get autonomy.userSettings)" != true ]; then
    # claude refuses --strict-mcp-config under a managed MCP config, which already rules the MCP servers alone (#540).
    while IFS= read -r -d: f; do [ ! -f "$f" ] || strict=false; done <<<"$managed:"
    SESSION_FLAGS+=(--setting-sources project,local)
    [ "$strict" = false ] || SESSION_FLAGS+=(--strict-mcp-config)
    [ ! -f "$1/.mcp.json" ] || SESSION_FLAGS+=(--mcp-config "$1/.mcp.json")
    plugin=${plugin:-$(dirname "$(dirname "$SELF")")}
  fi
  [ -z "$plugin" ] || SESSION_FLAGS+=(--plugin-dir "$plugin")
  # commit.coAuthor false (#634): no Co-Authored-By trailer in the commits of a session, whatever the user settings say (--settings
  # ranks above the user, project and local settings).
  if [ "$(config_get agent.command)" = claude ] && [ "$(config_get commit.coAuthor)" = false ]; then
    SESSION_FLAGS+=(--settings '{"attribution": {"commit": ""}}')
  fi
}

# Marks the directory $1 as trusted for Claude Code before a session starts there (#350): a headless session in an
# untrusted workspace ignores the project's permissions.allow and says so in its log (its hooks and env do load).
# Trust is kept per path in projects[<path>].hasTrustDialogAccepted of .claude.json (CLAUDE_CONFIG_DIR, else
# ~/.claude.json) and is not inherited from a parent, so each worktree gets its own entry. Written only when missing,
# atomically, under a lock of ours; a missing or unreadable file is left alone (nothing is signed in there).
run_trust() {
  local cfg
  [ "$(config_get agent.command)" = claude ] || return 0
  if [ -n "${CLAUDE_CONFIG_DIR:-}" ]; then cfg=$CLAUDE_CONFIG_DIR/.claude.json; else cfg=$HOME/.claude.json; fi
  [ -f "$cfg" ] || return 0
  (
    flock -w 10 9 || exit 0
    jq -e --arg p "$1" '.projects[$p].hasTrustDialogAccepted == true' "$cfg" >/dev/null 2>&1 && exit 0
    umask 077
    jq --arg p "$1" '.projects[$p].hasTrustDialogAccepted = true' "$cfg" >"$cfg.senior-mode.tmp" 2>/dev/null &&
      mv "$cfg.senior-mode.tmp" "$cfg" || rm -f "$cfg.senior-mode.tmp"
  ) 9>"$cfg.senior-mode.lock" || true
}

# Can run give a background session a process group of its own? setsid (util-linux), else perl's
# POSIX::setsid (always on macOS). Without either, a session that outlives the timeout cannot be stopped.
run_can_detach() {
  command -v setsid >/dev/null || command -v perl >/dev/null
}

# Starts a session script in the background, in its own session so that run_kill can kill the group
# without killing run. run checks run_can_detach before it starts anything.
run_detach() {
  if command -v setsid >/dev/null; then
    nohup setsid bash "$1" >/dev/null 2>&1 &
  else
    nohup perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' bash "$1" >/dev/null 2>&1 &
  fi
}

# The tokens of a session, one line per model it used, from the JSON that `claude -p --output-format json` prints (#299).
# shellcheck disable=SC2016 # a jq program, not shell
USAGE_JQ='(.modelUsage // {}) | to_entries[] | .value as $u | ($u.cacheCreationEphemeral1hInputTokens // 0) as $h
  | {ticket: $n, role: $r, at: $t, model: .key, input: ($u.inputTokens // 0), output: ($u.outputTokens // 0),
     cacheRead: ($u.cacheReadInputTokens // 0), cacheWrite5m: ((($u.cacheCreationInputTokens // 0) - $h) | if . < 0 then 0 else . end), cacheWrite1h: $h}'

# The line of a session script that appends the tokens of the session to <git common dir>/senior-mode/usage.jsonl,
# the ledger `retro` reads: the session logs are overwritten by the next session of the same ticket and model.
# $1 the ticket (null for none), $2 the role, $3 the session JSON. A session that left no JSON adds nothing.
# shellcheck disable=SC2016 # a line of the script, expanded when it runs
run_usage_line() {
  printf 'jq -c --argjson n %q --arg r %q --arg t "$(date -u +%s)" %q %q >>%q 2>/dev/null || true\n' "$1" "$2" '%Y-%m-%dT%H:%M:%SZ' \
    "$USAGE_JQ" "$3" "$RUN_USAGE"
}

# The usage window of the subscription (#748, spec 327 section 6), from the rate_limit_event lines of the stream a session
# prints (--output-format stream-json). The event carries `utilization`, a fraction of 1 (a value above 1 is taken as
# a percentage already), and `resetsAt` in Unix seconds, for the windows five_hour and seven_day. $at is the time the line
# was read: the event carries none. The input is those lines, in order; a later event wins, per window.
# shellcheck disable=SC2016 # a jq program, not shell
USAGE_WINDOW_JQ='reduce (split("\n")[] | fromjson? | select(type == "object" and .type == "rate_limit_event")
    | (.rate_limit_info.unifiedWindows // {}) | to_entries[] | select(.key == "five_hour" or .key == "seven_day")
    | select(.value | type == "object" and (.utilization | type == "number"))) as $w ({};
  .[$w.key] = {window: $w.key, used_percent: ((if $w.value.utilization <= 1 then $w.value.utilization * 100 else $w.value.utilization end)
    | if . > 100 then 100 elif . < 0 then 0 else . end | . * 100 | round / 100), resets_at: ($w.value.resetsAt // null), observed_at: $at})'

# Signals older than this, with sessions running, are unknown (seconds).
USAGE_STALE=900

# The file of the windows: usage.json in the serve dir (the run dir of a plain `run`). SENIOR_MODE_USAGE, a file of the
# same shape, replaces it for the tests.
usage_file() {
  printf '%s' "${SENIOR_MODE_USAGE:-${SERVE_DIR:-$RUN_DIR}/usage.json}"
}

# Run by state_update. Merges the windows of the rate_limit_event lines $1 into usage.json: a window the lines lack keeps
# its last value.
run_window_merge() {
  local file new old
  file=$(usage_file)
  new=$(jq -Rsc --argjson at "$(serve_now)" "$USAGE_WINDOW_JQ" <<<"$1") || return 0
  [ "$new" != '{}' ] || return 0
  old=$(state_json "$file" 2>/dev/null) || old='{}'
  jq -c --argjson new "$new" '. + $new' <<<"$old" | state_write "$file"
}

# Reads the last rate_limit_events of the stream of session $1 (what it printed so far, at each poll) into usage.json, once per
# event: the same line read at the next poll does not refresh observed_at. Nothing happens without an event.
run_window_capture() {
  local n=$1 file lines sig
  declare -gA RUN_WINDOW_SIG
  [ -n "${RUN_MODEL[$n]:-}" ] || return 0
  file=$RUN_DIR/$n-${RUN_MODEL[$n]}.json
  [ -s "$file" ] || return 0
  lines=$(grep -a -E '"type" ?: ?"rate_limit_event"' "$file" 2>/dev/null | tail -n 50) || lines=""
  [ -n "$lines" ] || return 0
  sig=$(cksum <<<"$lines")
  [ "${RUN_WINDOW_SIG[$n]:-}" != "$sig" ] || return 0
  RUN_WINDOW_SIG[$n]=$sig
  state_update run_window_merge "$lines"
}

# A session that ended: its windows are read, then its output file, a stream, is cut down to the result line, the file that
# the other readers (serve_limit, the logs of a failure) knew when the session printed one JSON object. A stream with no
# result line is kept whole.
run_session_result() {
  local n=$1 file last
  run_window_capture "$n"
  [ -n "${RUN_MODEL[$n]:-}" ] || return 0
  file=$RUN_DIR/$n-${RUN_MODEL[$n]}.json
  [ -s "$file" ] && [ "$(grep -c '' "$file")" -gt 1 ] || return 0
  last=$(grep -a -E '"type" ?: ?"result"' "$file" 2>/dev/null | jq -Rc 'fromjson? | select(type == "object" and .type == "result")' 2>/dev/null | tail -n 1) || last=""
  [ -z "$last" ] || printf '%s\n' "$last" | state_write "$file"
}

# The windows the daemon decides on, in $USAGE_WINDOWS (JSON, keyed by window); status 1 when none is known. $1 is 1 when
# sessions run: then a window observed more than USAGE_STALE seconds ago is unknown (the value only moves when a session
# calls the API), dropped, and said once until a newer signal comes. Not in a subshell: it sets variables.
usage_windows() {
  local file now stale
  USAGE_WINDOWS='{}'
  file=$(usage_file)
  [ -f "$file" ] || return 1
  if [ -n "${SENIOR_MODE_USAGE:-}" ]; then
    jq -e 'type == "object"' "$file" >/dev/null 2>&1 || return 1
    USAGE_WINDOWS=$(cat "$file")
  else
    USAGE_WINDOWS=$(state_json "$file") || { USAGE_WINDOWS='{}'; return 1; }
  fi
  now=$(serve_now)
  if [ "${1:-0}" = 1 ]; then
    stale=$(jq -r --argjson now "$now" --argjson max "$USAGE_STALE" '[to_entries[] | select((.value.observed_at | type) == "number" and $now - .value.observed_at > $max) | .value.observed_at] | max // empty' <<<"$USAGE_WINDOWS")
    if [ -n "$stale" ]; then
      if [ "${USAGE_STALE_LOGGED:-}" != "$stale" ]; then
        echo "usage: the signal observed $(((now - stale) / 60)) minutes ago is too old while sessions run; unknown, ignored" >&2
        USAGE_STALE_LOGGED=$stale
      fi
      USAGE_WINDOWS=$(jq -c --argjson now "$now" --argjson max "$USAGE_STALE" 'with_entries(select((.value.observed_at | type) != "number" or $now - .value.observed_at <= $max))' <<<"$USAGE_WINDOWS")
    fi
  fi
  USAGE_WINDOWS=$(jq -c 'with_entries(select(.key == "five_hour" or .key == "seven_day") | select((.value.used_percent | type) == "number"))' <<<"$USAGE_WINDOWS") || return 1
  [ "$USAGE_WINDOWS" != '{}' ]
}

# Starts the tmux session senior-mode-run, and with it the tmux server, outside the process group of the caller and of
# any session (#682): a server that a session's window started would be among the processes that session leaves behind.
# The session holds one window, `keeper`, that does nothing, so that the server outlives the windows of the tickets.
# $1 the file of tmux's error output.
run_tmux_start() {
  local i
  if command -v setsid >/dev/null; then
    setsid tmux new-session -d -s senior-mode-run -n keeper 'exec tail -f /dev/null' 2>"$1" || return
  else
    perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' tmux new-session -d -s senior-mode-run -n keeper 'exec tail -f /dev/null' 2>"$1" || return
  fi
  # setsid forks when the caller leads its group: the server may not be there yet.
  for i in $(seq 50); do
    ! tmux has-session -t senior-mode-run 2>/dev/null || return 0
    sleep 0.1
  done
  echo "tmux: the server did not start" >>"$1"
  return 1
}

# A new session id: a lowercase UUID.
run_session_id() {
  local id
  id=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen 2>/dev/null) || return 1
  [[ ${id,,} =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || return 1
  echo "${id,,}"
}

# Writes the script of a ticket session on a model and starts it in a window of the tmux session
# senior-mode-run, else in the background. serve gives a session a role (RUN_ROLE[<n>], the SENIOR_MODE_ROLE the
# guards read) and may give it a directory of its own (RUN_CWD[<n>]); run gives none. The script leaves <n>.exit when the session ends. A window
# that tmux does not start fails the ticket at once (run_halt) and returns 1: no session would ever
# leave <n>.exit, and run would wait for the whole timeout.
# shellcheck disable=SC2016 # lines of the script, expanded when it runs
run_launch() {
  local n=$1 model=$2 script=$RUN_DIR/$1.sh cmd rc=0 line dir fmt=json sid="" mode idflag=--session-id prompt=$RUN_DIR/$1.prompt why
  local -a SESSION_FLAGS
  # The session this one follows, if it was stopped, is in the ledger before its files are replaced (#460).
  ledger_append "$n"
  # The budget of the role's row (#762) is checked between sessions: used up, the role stops, needs-human with the cause `budget`;
  # the ticket's own failures are not counted.
  if ! why=$(model_budget "$n"); then
    RUN_MODEL[$n]=${RUN_MODEL[$n]:-$model}
    model_hold "$n" "$why"
    case ${RUN_ROLE[$n]:-ticket} in reviewer | integrator | framer) ;; *) run_record "$n" failed "$why" ;; esac
    return 1
  fi
  # The model of the role's row, its escalation and fallback, its effort and wall clock (#762); the caller's model stands for the plugin's rows.
  model_pick "$n" "$model"
  model=$MODEL_PICK
  if [ -n "$MODEL_MINUTES" ]; then RUN_MINUTES[$n]=$MODEL_MINUTES; else unset 'RUN_MINUTES[$n]'; fi
  # A session that follows an interrupted one resumes it, or starts again from a checkpoint (#388).
  mode=$(run_relaunch "$n")
  [ -z "$mode" ] || prompt=$RUN_DIR/$n.relaunch
  rm -f "$RUN_DIR/$n.outcome" "$RUN_DIR/$n.exit" "$RUN_DIR/$n.pgid"
  if [ "${mode%% *}" = resume ]; then
    sid=${mode#* }
    idflag=--resume
  else
    rm -f "$RUN_DIR/$n.sid"
    # The id of the session (#360): claude writes its transcript, live, to <projects>/<cwd>/<id>.jsonl, which the watchdog reads.
    if [ "$(config_get agent.command)" = claude ] && sid=$(run_session_id); then state_put "$RUN_DIR/$n.sid" "$sid"; else sid=""; fi
  fi
  RUN_MODEL[$n]=$model
  RUN_STARTED[$n]=$SECONDS
  # A session that resumes after a transient end or a stop is the same session: not counted for budget.sessions.
  [ -n "$mode" ] || [ -e "$RUN_DIR/$n.retry" ] || model_count_add "$n" "$(model_role "$n")" sessions
  dir=${RUN_CWD[$n]:-${RUN_WT[$n]}}
  run_session_flags "$dir"
  # A framing session (#585) is an architect's at medium effort; a configured row sets its own.
  if [ "$(config_get agent.command)" = claude ]; then
    if [ -n "$MODEL_EFFORT" ]; then SESSION_FLAGS+=(--effort "$MODEL_EFFORT"); elif [ "${RUN_ROLE[$n]:-}" = framer ]; then SESSION_FLAGS+=(--effort medium); fi
  fi
  run_trust "$dir"
  # claude prints a stream, whose rate_limit_event lines are the usage window (#748): run_session_result cuts the file down to the result.
  [ "$(config_get agent.command)" != claude ] || fmt='stream-json --verbose'
  {
    echo '#!/usr/bin/env bash'
    # Its process group, for run_timeout to kill the session with everything it started.
    printf 'ps -o pgid= -p $$ | tr -d " " >%q.tmp && mv %q.tmp %q\n' "$RUN_DIR/$n.pgid" "$RUN_DIR/$n.pgid" "$RUN_DIR/$n.pgid"
    printf 'cd %q || exit 1\n' "$dir"
    # Through `slot` (#153): a slot of its own, among the ${parallel:-autonomy.parallel} of the run.
    printf 'SENIOR_MODE_RUN=1 %sSENIOR_MODE_RUN_OUTCOME=%q SENIOR_MODE_RUN_PLAN=%q SENIOR_MODE_SLOTS=%q %q slot -- %q -p --model %q --permission-mode bypassPermissions --output-format %s' \
      "${RUN_ROLE[$n]:+SENIOR_MODE_ROLE=${RUN_ROLE[$n]} }" "$RUN_DIR/$n.outcome" "$RUN_DIR/$n.plan" "${parallel:-$(config_get autonomy.parallel)}" "$SELF" "$RUN_CLAUDE" "$model" "$fmt"
    [ -z "$sid" ] || printf ' %s %q' "$idflag" "$sid"
    [ ${#SESSION_FLAGS[@]} -eq 0 ] || printf ' %q' "${SESSION_FLAGS[@]}"
    printf ' "$(cat %q)" >%q 2>%q\n' "$prompt" "$RUN_DIR/$n-$model.json" "$RUN_DIR/$n-$model.log"
    echo 'rc=$?'
    run_usage_line "$n" "${RUN_ROLE[$n]:-ticket}" "$RUN_DIR/$n-$model.json"
    printf 'echo $rc >%q.tmp && mv %q.tmp %q\n' "$RUN_DIR/$n.exit" "$RUN_DIR/$n.exit" "$RUN_DIR/$n.exit"
  } | state_write "$script"
  [ -z "${RUN_LAUNCH_LOG:-}" ] || run_meta "$n" "$model"
  fault_point after-meta
  cmd="bash $(printf '%q' "$script")"
  if command -v tmux >/dev/null; then
    if tmux has-session -t senior-mode-run 2>/dev/null || run_tmux_start "$RUN_DIR/$n.tmux"; then
      tmux new-window -d -t senior-mode-run -n "#$n" "$cmd" 2>"$RUN_DIR/$n.tmux" || rc=$?
    else
      rc=1
    fi
    if [ "$rc" -ne 0 ]; then
      run_halt "$n" "the session window did not start: $(head -n 1 "$RUN_DIR/$n.tmux" 2>/dev/null || true)" "$RUN_DIR/$n.tmux" \
        "An autonomous senior-mode run could not start this ticket's session" "tmux's error output is"
      return 1
    fi
  else
    run_detach "$script"
  fi
  echo "#$n: session started on $model${RUN_BATCH[$n]:+ (batch: $(run_members "$n"))}"
  # serve counts its launches for autonomy.sessionsPerHour, the safety cap: one line, `<time> <kind>` (ticket, or the role), per session
  # started; <n>.launched keeps the line for a session that dies at once to take it back.
  if [ -n "${RUN_LAUNCH_LOG:-}" ]; then
    line="$(serve_now) ${RUN_ROLE[$n]:-ticket}"
    state_put "$RUN_DIR/$n.launched" "$line"
    printf '%s\n' "$line" | state_append "$RUN_LAUNCH_LOG"
  fi
  fault_point after-launch
}

# What the next session of ticket $1 is after an interrupted one (#388, spec 373 section 5): <n>.interrupted (the model, the cause, then the
# end of the log of the session) says the last session was cut short. Prints `resume <id>` and writes the prompt of the new session to
# <n>.relaunch when the id is known and fewer than two resumes failed in a row; else `fresh`, with the original prompt and a checkpoint of the
# branch (run_checkpoint_facts). Nothing for any other session. <n>.resuming keeps what <n>.interrupted held while the resume runs.
run_relaunch() {
  local n=$1 f=$RUN_DIR/$1.interrupted sid
  [ -s "$f" ] || { rm -f "$RUN_DIR/$n.resuming"; return 0; }
  case ${RUN_ROLE[$n]:-ticket} in ticket | test-author) ;; *) return 0 ;; esac
  sid=$(cat "$RUN_DIR/$n.sid" 2>/dev/null) || sid=""
  if [ "$(config_get agent.command)" = claude ] && [[ $sid =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] && [ "$(state_num "$RUN_DIR/$n.resumefail")" -lt 2 ]; then
    state_write "$RUN_DIR/$n.resuming" <"$f"
    { printf 'The session was interrupted by %s; continue where you stopped.\n' "$(sed -n 2p "$f")"; run_owner_decided "$n"; } | state_write "$RUN_DIR/$n.relaunch"
    rm -f "$f"
    echo "resume $sid"
  else
    { cat "$RUN_DIR/$n.prompt"; run_checkpoint_facts "$n" "$(sed -n 2p "$f")" "$f"; run_owner_decided "$n"; } | state_write "$RUN_DIR/$n.relaunch"
    rm -f "$f" "$RUN_DIR/$n.resuming"
    echo fresh
  fi
}

# `The owner decided: <option>` when the ticket $1 was answered by /decide, ntfy or Telegram (decide_owner_line, #800); else nothing.
run_owner_decided() {
  ! declare -F decide_owner_line >/dev/null || decide_owner_line "$1"
}

# What is known of the interrupted session of ticket $1 ($2 the cause, $3 its <n>.interrupted), for a session that starts again on
# its branch: the commits ahead of the base, the pull request with its statuses and review comments, `git status --short`, and the
# last 30 lines of the log. Whatever GitHub does not answer is left out.
run_checkpoint_facts() {
  local n=$1 wt=${RUN_CWD[$1]:-${RUN_WT[$1]:-}} prs num sha out
  printf '\nThe previous session of this ticket was interrupted by %s and could not be resumed. Its work is in this worktree and on its branch: continue from there, do not start over.\n' "$2"
  out=$(git -C "$wt" log --oneline -n 30 "$RUN_BASE..HEAD" 2>/dev/null) || out=""
  printf '\nCommits ahead of %s:\n%s\n' "$RUN_BASE" "${out:-none}"
  prs=$(gh_retry api "repos/$RUN_SLUG/pulls?head=${RUN_SLUG%%/*}:${RUN_BRANCH[$n]:-}&state=open" 2>/dev/null) || prs='[]'
  num=$(jq -r '.[0].number // empty' <<<"$prs" 2>/dev/null) || num=""
  sha=$(jq -r '.[0].head.sha // empty' <<<"$prs" 2>/dev/null) || sha=""
  if [ -n "$num" ]; then
    printf '\nPull request #%s' "$num"
    [ -z "$sha" ] || out=$(gh_retry api "repos/$RUN_SLUG/commits/$sha/status" 2>/dev/null | jq -r '.statuses[]? | "\(.context) \(.state)"' 2>/dev/null | head -n 20) || out=""
    printf ', statuses: %s\n' "$(tr '\n' ',' <<<"${out:-none}" | sed 's/,$//; s/,/, /g')"
    out=$(gh_retry api "repos/$RUN_SLUG/pulls/$num/comments" 2>/dev/null | jq -r '.[]? | "\(.path): \(.body)"' 2>/dev/null | head -n 20 | cut -c1-300) || out=""
    printf 'Review comments:\n%s\n' "${out:-none}"
  else
    printf '\nNo open pull request yet.\n'
  fi
  out=$(git -C "$wt" status --short 2>/dev/null | head -n 30) || out=""
  printf '\ngit status --short:\n%s\n' "${out:-clean}"
  printf '\nEnd of the log of the previous session:\n%s\n' "$(sed -n '3,$p' "$3" | tail -n 30)"
}

# Is a process of the session of ticket $1 (its process group, <n>.pgid) still alive? A zombie is not.
run_group_live() {
  local pgid
  pgid=$(cat "$RUN_DIR/$1.pgid" 2>/dev/null) || return 1
  [[ $pgid =~ ^([2-9]|[1-9][0-9]+)$ ]] || return 1
  ps -A -o pgid=,stat= 2>/dev/null | awk -v g="$pgid" '$1 == g && $2 !~ /^Z/ {found = 1} END {exit !found}'
}

# What serve keeps of a session before it starts it (<n>.meta, spec 373, section 2): the intent that a restarted serve
# reads to adopt the session, or to put its ticket back. A session of a ticket also leaves a marker in the git directory of
# its worktree, so that its worktree is known for one of serve's when the serve dir is gone.
run_meta() {
  local n=$1 model=$2 role=${RUN_ROLE[$1]:-ticket} pr="" sha="" session
  session=$(cat "$RUN_DIR/$n.sid" 2>/dev/null) || session=""
  if [ "$role" = reviewer ]; then
    pr=${SERVE_PR[$n]:-}
    sha=${SERVE_SHA[$n]:-}
  fi
  jq -nc --argjson n "$n" --arg role "$role" --arg model "$model" --arg branch "${RUN_BRANCH[$n]:-}" --arg wt "${RUN_WT[$n]:-}" \
    --arg cwd "${RUN_CWD[$n]:-}" --arg batch "${RUN_BATCH[$n]:-}" --arg pr "$pr" --arg sha "$sha" --arg session "$session" \
    --argjson started "$(serve_now)" \
    '{ticket: $n, role: $role, model: $model, branch: $branch, worktree: $wt, cwd: $cwd, batch: $batch, pr: $pr, sha: $sha,
    session: $session, started: $started}' | state_write "$RUN_DIR/$n.meta"
  [ "$role" = reviewer ] || [ "$role" = framer ] || run_mark "$n"
}

# The marker of a worktree opened for serve's session of ticket $1, in the git directory of the worktree.
run_mark() {
  local gd
  if gd=$(git -C "${RUN_WT[$1]}" rev-parse --absolute-git-dir 2>/dev/null); then
    printf '%s\n' "$1" | state_write "$gd/senior-mode-session"
  fi
}

# Opens the ticket with `senior-mode start` (worktree, branch and Status In progress, named and tracked
# as everywhere else). A ticket that cannot be opened is given up.
run_open() {
  local n=$1 out rc=0 m
  out=$(SENIOR_MODE_RUN=1 SENIOR_MODE_RUN_TOKEN_FILE="$RUN_DIR/token" start "$n" 2>"$RUN_DIR/$n.err") || rc=$?
  RUN_BRANCH[$n]=$(sed -n 's/^branch //p' <<<"$out")
  RUN_WT[$n]=$(sed -n 's/^worktree //p' <<<"$out")
  if [ -z "${RUN_WT[$n]}" ]; then
    run_giveup "$n" "no worktree: $(head -n 1 "$RUN_DIR/$n.err")"
    # The other tickets of its batch were not touched: they stay Ready for the next pick.
    for m in $(run_members "$n"); do [ "$m" = "$n" ] || echo "#$m: not started, #$n, the lead of its batch, has no worktree"; done
    return 1
  fi
  [ -z "${RUN_LAUNCH_LOG:-}" ] || run_mark "$n"
  [ "$rc" -eq 0 ] || echo "#$n: could not set the Status In progress: $(head -n 1 "$RUN_DIR/$n.err")" >&2
  # A batch is one worktree, on the branch of its lead: its other tickets are In progress there too.
  for m in $(run_members "$n"); do
    [ "$m" != "$n" ] || continue
    RUN_BRANCH[$m]=${RUN_BRANCH[$n]}
    RUN_WT[$m]=${RUN_WT[$n]}
    (item_set "$m" Status "In progress") >/dev/null || echo "#$m: could not set the Status In progress" >&2
  done
}

# The timebox of a spike (#321): its minutes in <n>.timebox when the ticket is type:spike and its body has a
# `Timebox: <N>m` or `<N>h` line, else no file. A token budget is in the prompt and the body, not enforced here.
run_timebox() {
  local n=$1 t v
  rm -f "$RUN_DIR/$n.timebox"
  t=$(gh_retry issue view "$n" --repo "$RUN_SLUG" --json labels,body 2>/dev/null) || return 0
  jq -e '[.labels[]?.name] | index("type:spike")' <<<"$t" >/dev/null 2>&1 || return 0
  v=$(jq -r '.body // ""' <<<"$t" | sed -nE 's/^Timebox: ([1-9][0-9]*)([mh])$/\1 \2/p' | head -n 1)
  [ -n "$v" ] || return 0
  { if [ "${v#* }" = h ]; then echo $((${v% *} * 60)); else echo "${v% *}"; fi; } | state_write "$RUN_DIR/$n.timebox"
}

# Opens the ticket (run_open), then launches its session on Sonnet with the prompt of RUN_PROMPT (run's own
# by default); a batch gets the prompt of RUN_PROMPT_BATCH (run's own by default): serve sets both, for a session
# that cannot set senior-mode/review (#305).
run_start() {
  local model=sonnet
  # The group of an interrupted session that is still alive is not run over (#388).
  if [ -s "$RUN_DIR/$1.interrupted" ] && run_group_live "$1"; then
    echo "#$1: its previous session is still running; not resumed" >&2
    return 1
  fi
  model_gate "$1" implementer || return 1
  run_open "$1" || return 1
  rm -f "$RUN_DIR/$1.batch"
  run_timebox "$1"
  # A session that a transient error interrupted (serve_transient) resumes on its model, with its prompt as it was.
  if { [ -s "$RUN_DIR/$1.model" ] || [ -s "$RUN_DIR/$1.interrupted" ]; } && [ -s "$RUN_DIR/$1.prompt" ]; then
    if [ -s "$RUN_DIR/$1.model" ]; then model=$(cat "$RUN_DIR/$1.model"); else model=$(sed -n 1p "$RUN_DIR/$1.interrupted"); fi
    [[ $model =~ ^[a-z0-9.-]+$ ]] || model=sonnet
    [ -z "${RUN_BATCH[$1]:-}" ] || state_put "$RUN_DIR/$1.batch" "${RUN_BATCH[$1]}"
  elif [ -n "${RUN_BATCH[$1]:-}" ]; then
    # The tickets of the batch, for serve_recover to find them after a restart.
    state_put "$RUN_DIR/$1.batch" "${RUN_BATCH[$1]}"
    "${RUN_PROMPT_BATCH:-run_prompt_batch}" "$1" "${RUN_BRANCH[$1]}" "${RUN_BATCH[$1]}" | state_write "$RUN_DIR/$1.prompt"
  else
    "${RUN_PROMPT:-run_prompt}" "$1" "${RUN_TITLE[$1]}" "${RUN_BRANCH[$1]}" | state_write "$RUN_DIR/$1.prompt"
  fi
  run_launch "$1" "$model"
}

# A ticket whose session cannot go on, as opposed to failed work: labelled needs-human with a comment
# ($4 opens it, $5 says what $3, the file to look at, holds), recorded as failed with reason $2 and counted for the
# circuit breaker. Its Status stays In progress, needs-human is the signal. The tickets of a batch go back to Ready
# instead (#820): only the lead owns the branch, so the others would stay In progress with no branch and no pull request;
# needs-human holds them until a person removes it.
run_halt() {
  local s=$1 reason=$2 log=$3 intro=$4 what=$5 extra=${6:-} n status="the Status is unchanged"
  case ${RUN_ROLE[$s]:-ticket} in
    reviewer | integrator | framer) ;;
    *) [ -z "${RUN_BATCH[$s]:-}" ] || status="the Status is back to Ready, and needs-human keeps it from being picked" ;;
  esac
  # Every ticket of a batch is stuck with its one session.
  for n in $(run_members "$s"); do
    gh_retry api "repos/$RUN_SLUG/issues/$n/labels" -f 'labels[]=needs-human' >/dev/null ||
      echo "#$n: could not label the ticket needs-human" >&2
    gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="$intro: $reason

$what \`$log\`. The branch \`${RUN_BRANCH[$n]}\` is kept as it was, in the worktree \`${RUN_WT[$n]}\`; $status. A person decides what happens next.${extra:+

$extra}" \
      >/dev/null || echo "#$n: could not comment on the ticket" >&2
    [ "$status" = "the Status is unchanged" ] || (item_set "$n" Status Ready) >/dev/null || echo "#$n: could not set the Status back to Ready" >&2
    run_record "$n" failed "$reason" "$s"
    RUN_FAILED+=("#$n ${RUN_TITLE[$n]}: $reason (branch ${RUN_BRANCH[$n]} kept, log $log)")
  done
  RUN_FAILS=$((RUN_FAILS + 1))
  [ "$RUN_FAILS" -lt "$RUN_MAXFAIL" ] || RUN_STOP="$RUN_FAILS failed ticket(s) in a row (autonomy.maxConsecutiveFailures)"
  for n in $(run_members "$s"); do notify needs-human "$n" "$reason"; done
}

# A ticket of a batch that the batch pull request $2 does not close (#820), while it closes others: the session said
# delivered, but nothing carries this ticket to the base branch. Back to Ready with a comment that names the pull request,
# not a failure: the ticket is taken again on its own.
run_narrowed() {
  local n=$1 pr=$2
  run_record "$n" narrowed "pull request #$pr does not close it" "${3:-$n}"
  (item_set "$n" Status Ready) >/dev/null || echo "#$n: could not set the Status back to Ready" >&2
  gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="An autonomous senior-mode session delivered this ticket in a batch, but the batch pull request #$pr does not close it. It is back in Ready, to be taken again on its own; its work is in the branch of #$pr, \`${RUN_BRANCH[$n]}\`." \
    >/dev/null || echo "#$n: could not comment on the ticket" >&2
}

# Does the reason of an `outgrown:` verdict say that the ticket waits for a person (#672): a decision to take, a push
# that only a person can make (`needs a person`, `a person must choose`, `force push denied`)? Such an end is no failure
# of the work.
run_waits_person() {
  grep -qiE '(needs?|requires?|waits? for|waiting for|asks?) (a |an )?(person|human)|(person|human) (must|has to|should|needs to) (push|decide|choose)|human (decision|push)|force[- ]push' <<<"$1"
}

# A ticket the run stops working on: back to Backlog with a comment, kept worktree and branch. When it waits for a
# person ($3 = person, #672) it is labelled needs-human and does not count for the circuit breaker.
run_giveup() {
  local n=$1 reason=$2 wait=${3:-}
  (item_set "$n" Status Backlog) >/dev/null || echo "#$n: could not set the Status Backlog" >&2
  gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="An autonomous senior-mode run stopped working on this ticket: $reason

It is back in Backlog. The branch \`${RUN_BRANCH[$n]}\` is kept as it was, in the worktree \`${RUN_WT[$n]}\`." \
    >/dev/null || echo "#$n: could not comment on the ticket" >&2
  if [ "$wait" = person ]; then
    RUN_WAITING+=("#$n ${RUN_TITLE[$n]}: waiting for a person: $reason (branch ${RUN_BRANCH[$n]} kept)")
    notify needs-human "$n" "$reason"
    return 0
  fi
  RUN_FAILED+=("#$n ${RUN_TITLE[$n]}: $reason (branch ${RUN_BRANCH[$n]} kept)")
  RUN_FAILS=$((RUN_FAILS + 1))
  [ "$RUN_FAILS" -lt "$RUN_MAXFAIL" ] || RUN_STOP="$RUN_FAILS failed ticket(s) in a row (autonomy.maxConsecutiveFailures)"
  notify failed "$n" "$reason"
}

# The body of the open pull request of the branch of ticket $1 (the checkpoint block is in it, #346); nothing when GitHub
# does not answer or there is none.
run_pr_body() {
  local branch=${RUN_BRANCH[$1]:-}
  [ -n "$branch" ] || return 0
  gh_retry api "repos/$RUN_SLUG/pulls?head=${RUN_SLUG%%/*}:$branch&state=open" 2>/dev/null | jq -r '.[0].body // ""' 2>/dev/null || true
}

# A ticket whose session stopped on a choice it cannot settle (#363): the outcome `decision: <question> | <recommended
# option> | <checkpoint>`, $2 being what follows `decision: `. The question goes to the inbox as needs-human (the alert and
# the webhook, as for any question) and as needs-decision, in a comment that carries the recommended option and the
# checkpoint; the ticket goes back to Ready, so a reply is all it waits for (run_decisions), its branch and worktree kept.
# Not a failure: no retry on Opus, nothing counted for the circuit breaker, the run goes on with the other tickets.
run_decision() {
  local n=$1 q=$2 rec="" chk="" block
  if [[ $q == *" | "* ]]; then rec=${q#* | }; q=${q%% | *}; fi
  if [[ $rec == *" | "* ]]; then chk=${rec#* | }; rec=${rec%% | *}; fi
  block=$(checkpoint_inner "$(run_pr_body "$n")" | sed '/^$/d' | head -c 2500)
  run_record "$n" decision "$q" "${3:-$n}"
  notify needs-human "$n" "decision needed: $q"
  gh_retry api "repos/$RUN_SLUG/issues/$n/labels" -f 'labels[]=needs-decision' >/dev/null ||
    echo "#$n: could not label the ticket needs-decision" >&2
  gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="$RUN_DECISION_MARK
An autonomous senior-mode session needs a decision it cannot settle from the code, the spec or the ADRs, and that is hard to reverse.

**Question:** $q

**Recommended option:** ${rec:-none given}

**Checkpoint:** ${chk:-none given}. The branch \`${RUN_BRANCH[$n]}\` is kept as it was, in the worktree \`${RUN_WT[$n]}\`.${block:+

**Checkpoint block of the draft pull request:**

$block}

Reply on this ticket: the labels \`needs-decision\` and \`needs-human\` go and the ticket is picked again, with your answer." \
    >/dev/null || echo "#$n: could not comment on the ticket" >&2
  (item_set "$n" Status Ready) >/dev/null || echo "#$n: could not set the Status Ready" >&2
  RUN_WAITING+=("#$n ${RUN_TITLE[$n]}: waiting for a decision: $q (branch ${RUN_BRANCH[$n]} kept)")
}

# The size of ticket $1 as the queue read it: run keeps it in RUN_SIZE, serve in SERVE_SIZE.
run_size() {
  echo "${RUN_SIZE[$1]:-${SERVE_SIZE[$1]:-}}"
}

# The path ticket $1 is delivered on (#826, ADR 0034 decision 2): `light` for a size S or M whose Paths reach no protected zone
# (one dev session that writes its own red tests, a light reviewer, a question settled by the agent), `full` for the rest: L, a
# size not known, a Paths glob that may reach a zone (ready_in_zone, on the side of caution). Paths that cannot be read, or none,
# reach no zone: the diff is checked again at the review and at the merge (run_review_light, run_blocker). The answer is kept in
# <n>.risk, as the Paths of a ticket do not change under a run.
run_risk() {
  local n=$1 f="" paths="" p zones=${RUN_GLOBS:-[]} risk=light
  [ -z "${RUN_DIR:-}" ] || [ ! -d "$RUN_DIR" ] || f=$RUN_DIR/$n.risk
  if [ -n "$f" ] && [ -s "$f" ]; then
    cat "$f"
    return 0
  fi
  case $(run_size "$n") in
    S | M)
      paths=$( (item_get "$n" Paths) 2>/dev/null) || paths=""
      while IFS= read -r p; do
        p=${p#"${p%%[![:space:]]*}"}
        p=${p%"${p##*[![:space:]]}"}
        [ -z "$p" ] || ! ready_in_zone "$zones" "$p" || risk=full
      done < <(tr ',' '\n' <<<"$paths")
      ;;
    *) risk=full ;;
  esac
  [ -z "$f" ] || printf '%s\n' "$risk" | state_write "$f"
  echo "$risk"
}

# Whether every ticket of the list $@ is on the light path (run_risk).
run_light() {
  local m
  for m in "$@"; do [ "$(run_risk "$m")" = light ] || return 1; done
}

# Whether the review of pull request $2 of ticket $1 is the light one: its ticket is light and its diff touches no protected
# zone. A diff that cannot be read gets the full review.
run_review_light() {
  local files
  run_light "$1" || return 1
  files=$(gh_retry api "repos/$RUN_SLUG/pulls/$2/files" --paginate --jq '.[] | .filename, (.previous_filename // empty)' 2>/dev/null) || return 1
  [ -z "$(protected_match "${RUN_GLOBS:-[]}" <<<"$files")" ]
}

# Whether ticket $1 gets a plan step (#352): size L, or size M when it reaches a protected zone (run_risk), and not in a batch
# (a batch holds S tickets only). An S or M ticket outside the zones is planned by its own session.
run_plan_wanted() {
  [ -z "${RUN_BATCH[$1]:-}" ] || return 1
  case $(run_size "$1") in
    L) return 0 ;;
    M) [ "$(run_risk "$1")" = full ] ;;
    *) return 1 ;;
  esac
}

# What the plan of a session lacks to let it deliver (#352): prints it and returns 0 when the architect's last answer is not
# `approve`, or when it asked for a second revision. The plan is the file <n>.plan, or when that is missing or empty the plan
# in the checkpoint block of the pull request of the branch (#346): `plan <k>:` and its lines, then `architect <k>: approve` or
# `architect <k>: revise: <reasons>`, one answer per plan.
run_plan_gap() {
  local f=$RUN_DIR/$1.plan text="" last revises
  if [ -s "$f" ]; then
    text=$(cat "$f")
  else
    text=$(checkpoint_plan "$(run_pr_body "$1")")
  fi
  [ -n "$text" ] || { echo "no plan: the architect has approved none (the plan goes in $f)"; return 0; }
  last=$(sed -nE 's/^architect [0-9]+: (approve|revise).*/\1/p' <<<"$text" | tail -n 1)
  revises=$(grep -cE '^architect [0-9]+: revise' <<<"$text" || true)
  if [ "$revises" -ge 2 ]; then
    echo "the architect asked for a second revision of the plan"
  elif [ "$last" != approve ]; then
    echo "no plan: the architect has approved none (the plan goes in $f)"
  else
    return 1
  fi
}

# A ticket whose plan the architect rejected twice (#352): the outcome `plan-rejected: <reasons>`, $2 being what follows
# `plan-rejected: `. Not a failure and not escalated (a stronger model does not change the spec): needs-human with a comment
# that holds both plans and the architect's answers, the ticket back to Backlog, its branch and worktree kept; nothing was coded.
run_plan_rejected() {
  local n=$1 why=$2 plans=""
  run_record "$n" plan-rejected "$why" "${3:-$n}"
  [ ! -f "$RUN_DIR/$n.plan" ] || plans=$(head -c 6000 "$RUN_DIR/$n.plan")
  gh_retry api "repos/$RUN_SLUG/issues/$n/labels" -f 'labels[]=needs-human' >/dev/null ||
    echo "#$n: could not label the ticket needs-human" >&2
  gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="An autonomous senior-mode session stopped on this ticket: the architect asked for a second revision of its plan, and no code was written.

**Last reasons:** $why

**Both plans and the architect's answers:**

\`\`\`
${plans:-none recorded}
\`\`\`

It is labelled \`needs-human\` and back in Backlog. The branch \`${RUN_BRANCH[$n]}\` is kept as it was, in the worktree \`${RUN_WT[$n]}\`." \
    >/dev/null || echo "#$n: could not comment on the ticket" >&2
  (item_set "$n" Status Backlog) >/dev/null || echo "#$n: could not set the Status Backlog" >&2
  notify needs-human "$n" "the plan was rejected twice: $why"
  RUN_WAITING+=("#$n ${RUN_TITLE[$n]}: the plan was rejected twice, $why (branch ${RUN_BRANCH[$n]} kept)")
}

# A ticket whose session found it cannot be done yet (#582): the outcome `blocked: #<issue or pull request> <reason>`, $2
# being what follows `blocked: ` (the code it changes is not on the base branch yet). Not a size matter and not a failure:
# no retry on Opus, nothing counted for the circuit breaker, the run goes on. The ticket gets the `blocked` label (pick
# skips it) and goes back to Backlog with a comment that names the blocker, its branch and worktree kept.
run_blocked() {
  local n=$1 why=$2
  run_record "$n" blocked "$why" "${3:-$n}"
  gh_retry api "repos/$RUN_SLUG/issues/$n/labels" -f 'labels[]=blocked' >/dev/null ||
    echo "#$n: could not label the ticket blocked" >&2
  (item_set "$n" Status Backlog) >/dev/null || echo "#$n: could not set the Status Backlog" >&2
  gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="An autonomous senior-mode session stopped on this ticket: it is blocked by $why

It is labelled \`blocked\` and back in Backlog; no other model was tried, since a stronger one cannot unblock it. The branch \`${RUN_BRANCH[$n]}\` is kept as it was, in the worktree \`${RUN_WT[$n]}\`." \
    >/dev/null || echo "#$n: could not comment on the ticket" >&2
  RUN_WAITING+=("#$n ${RUN_TITLE[$n]}: blocked by $why (branch ${RUN_BRANCH[$n]} kept)")
}

# A ticket whose session found the work already done or asked elsewhere (#582): the outcome `duplicate: #<original>
# <reason>`, $2 being what follows `duplicate: ` (merged work, or another open issue with the same ask). Not a failure
# and not escalated: the ticket goes back to Backlog and a human is asked to close it (needs-human, as for a question).
run_duplicate() {
  local n=$1 why=$2
  run_record "$n" duplicate "$why" "${3:-$n}"
  (item_set "$n" Status Backlog) >/dev/null || echo "#$n: could not set the Status Backlog" >&2
  notify needs-human "$n" "duplicate of $why: close this ticket or say what is left to do"
  RUN_WAITING+=("#$n ${RUN_TITLE[$n]}: duplicate of $why (branch ${RUN_BRANCH[$n]} kept)")
}

# The tickets labelled needs-decision whose question got a reply (#363): a comment after the last decision comment of
# senior-mode, by a collaborator (OWNER, MEMBER or COLLABORATOR) and not senior-mode's own. Their labels needs-decision and
# needs-human are removed; the ticket is Ready, so the next pick takes it and the session reads the answer in its comments.
run_decisions() {
  local n
  for n in $(gh_retry api "repos/$RUN_SLUG/issues?labels=needs-decision&state=open&per_page=100" --jq '.[].number' 2>/dev/null); do
    gh_retry api "repos/$RUN_SLUG/issues/$n/comments?per_page=100" --paginate --jq '.[] | {body, a: .author_association}' 2>/dev/null |
      jq -se --arg m "$RUN_DECISION_MARK" 'to_entries | (map(select(.value.body | contains($m))) | last | .key // null) as $i
        | $i != null and any(.[$i + 1:][].value; (.body | contains("<!-- senior-mode:") | not) and (.a | IN("OWNER", "MEMBER", "COLLABORATOR")))' \
        >/dev/null || continue
    gh_retry api -X DELETE "repos/$RUN_SLUG/issues/$n/labels/needs-decision" >/dev/null ||
      { echo "#$n: could not remove needs-decision" >&2; continue; }
    gh_retry api -X DELETE "repos/$RUN_SLUG/issues/$n/labels/needs-human" >/dev/null 2>&1 || true
    echo "#$n: decision answered; it is picked again"
  done
}

# Kills the process group of the session script $1 (<name>.sh, its group in <name>.pgid), the ticket
# number or docs; $2 names it in the message when it cannot be stopped.
run_kill() {
  local name=$1 pgid="" i
  pgid=$(cat "$RUN_DIR/$name.pgid" 2>/dev/null) || pgid=""
  # Only the group of this session's script: a pgid file that is empty, 0 or 1, run's own group or a
  # leader that is not <name>.sh is never signalled.
  if [[ $pgid =~ ^([2-9]|[1-9][0-9]+)$ ]] && [ "$pgid" != "$(ps -o pgid= -p $$ | tr -d ' ')" ] &&
    [[ $(ps -o args= -p "$pgid" 2>/dev/null) == *"/$name.sh"* ]]; then
    kill -TERM -- "-$pgid" 2>/dev/null || true
    for ((i = 0; i < 20; i++)); do kill -0 -- "-$pgid" 2>/dev/null || break; sleep 0.1; done
    kill -KILL -- "-$pgid" 2>/dev/null || true
  else
    echo "$2: session not stopped (no process group of its own to kill), it may still be running" >&2
  fi
}

# Whether the session script of ticket $1 is gone: nothing alive (a zombie is not) is left in the process
# group it recorded in <n>.pgid, and it left no exit file. The exit file is read again after the check: the
# script may have ended between the two. Not gone while it has not recorded its group yet, or when ps fails.
run_dead() {
  local pgid live
  pgid=$(cat "$RUN_DIR/$1.pgid" 2>/dev/null) || return 1
  [[ $pgid =~ ^([2-9]|[1-9][0-9]+)$ ]] || return 1
  live=$(ps -A -o pgid=,stat= 2>/dev/null) && [ -n "$live" ] || return 1
  ! awk -v g="$pgid" '$1 == g && $2 !~ /^Z/ {found = 1} END {exit !found}' <<<"$live" || return 1
  [ ! -f "$RUN_DIR/$1.exit" ]
}

# Sleeps one poll interval, never past $1 seconds (what is left of the timeout).
run_nap() {
  local poll=${SENIOR_MODE_POLL:-15}
  [ "$1" -ge $((${poll%%.*})) ] || poll=$(($1 > 0 ? $1 : 0))
  sleep "$poll"
}

# A session script that is gone without its exit file (killed, or its tmux window closed): the
# ticket is labelled needs-human with the log path, recorded as failed and counted for the circuit breaker,
# not retried on Opus, as for a timeout. Its Status stays In progress.
run_vanished() {
  local n=$1
  run_halt "$n" "the session ended without leaving its exit code" "$RUN_DIR/$n-${RUN_MODEL[$n]}.log" \
    "An autonomous senior-mode run found this ticket's session gone" "The session log is"
}

# A spike that reached its timebox (#321) is not a failure: its session is killed, the notes it left under
# docs/spikes are put in a comment, the ticket is labelled needs-human and recorded as delivered, and the circuit
# breaker does not count it. A person decides: keep the note, frame tickets, or drop it.
run_spike_stop() {
  local n=$1 minutes notes="" f reason
  minutes=$(cat "$RUN_DIR/$n.timebox")
  reason="timebox reached ($minutes minute$([ "$minutes" -eq 1 ] || echo s))"
  run_kill "$n" "#$n"
  if [ -d "${RUN_WT[$n]}" ]; then
    while IFS= read -r f; do
      [ -f "${RUN_WT[$n]}/$f" ] || continue
      notes+="
### \`$f\`

$(head -n 60 "${RUN_WT[$n]}/$f")
"
    done < <({ git -C "${RUN_WT[$n]}" diff --name-only "$RUN_BASE...HEAD" -- docs/spikes
      git -C "${RUN_WT[$n]}" ls-files -m -o --exclude-standard -- docs/spikes; } 2>/dev/null | sort -u)
  fi
  [ -n "$notes" ] || notes="
The session left no note under docs/spikes. Its log is \`$RUN_DIR/$n-${RUN_MODEL[$n]}.log\`."
  gh_retry api "repos/$RUN_SLUG/issues/$n/labels" -f 'labels[]=needs-human' >/dev/null ||
    echo "#$n: could not label the ticket needs-human" >&2
  gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="An autonomous senior-mode run stopped this spike: $reason.

What it found so far:
$notes
The branch \`${RUN_BRANCH[$n]}\` is kept in the worktree \`${RUN_WT[$n]}\`. A person decides what happens next: keep the note, frame tickets from it, or drop the spike." \
    >/dev/null || echo "#$n: could not comment on the ticket" >&2
  run_record "$n" delivered "$reason"
  RUN_WAITING+=("#$n ${RUN_TITLE[$n]}: spike stopped, $reason (branch ${RUN_BRANCH[$n]} kept)")
  notify needs-human "$n" "$reason"
}

# A session that outlived autonomy.sessionTimeout: killed with its process group (the group of a tmux
# window or of setsid; processes that left it by their own setsid are out of reach), then the ticket is
# labelled needs-human with the log path, recorded as failed and counted for the circuit breaker. Not
# retried on Opus: ADR 0014 escalates failed work, not a stuck session. Its Status stays In progress,
# needs-human is the signal.
run_timeout() {
  local n=$1 reason limit=${RUN_MINUTES[$1]:-$RUN_TIMEOUT}
  reason="timed out after $limit minute$([ "$limit" -eq 1 ] || echo s)"
  run_kill "$n" "#$n"
  run_halt "$n" "$reason" "$RUN_DIR/$n-${RUN_MODEL[$n]}.log" \
    "An autonomous senior-mode run stopped this ticket's session (autonomy.sessionTimeout)" "The session log is"
}

# Whether the pull request $1 (its REST object) is external (ADR 0024, #427): its head is in another repository
# (a fork) or its author is not a collaborator (author_association other than OWNER, MEMBER, COLLABORATOR). A
# missing association counts as external. The daemon never merges one: its content is untrusted data and the
# merge stays human.
pr_external() {
  jq -e '. as $p | ($p.head.repo.full_name != $p.base.repo.full_name)
    or ((["OWNER", "MEMBER", "COLLABORATOR"] | index($p.author_association // "")) == null)' <<<"$1" >/dev/null
}

# The paths that govern the agents themselves: autonomy.mergeProtected never lifts them (#642).
RUN_HUMAN_ONLY='[".claude/**", ".github/workflows/**", ".githooks/**"]'

# The statuses of the commit $1 that are not success, among the contexts of $2 (a JSON list) and senior-mode/heavy when the
# commit has one (#718): the tier 3 run is required only where it was started, so a head with no heavy status needs none.
run_statuses_missing() {
  gh_retry api "repos/$RUN_SLUG/commits/$1/status" | jq -r --argjson need "$2" '$need + [.statuses[] | select(.context == "senior-mode/heavy") | .context]
      - [.statuses[] | select(.state == "success") | .context] | unique | join(" and ")'
}

# Why a pull request ($1, head $2) that touches the protected zones $3 (the files, one per line) may not merge, or nothing
# when it may (#642): it is a person's unless autonomy.mergeProtected is on, none of those files governs the agents
# (RUN_HUMAN_ONLY) and the statuses of $4 (a JSON list) are success, read here whatever github.requiredChecks says. A pull
# request that may merge leaves the globs of its zones in $RUN_DIR/<pr>.protected, for run_protected_note.
run_protected_blocker() {
  local pr=$1 sha=$2 zones=$3 need=$4 human missing g globs=""
  if [ "$(config_get autonomy.mergeProtected 2>/dev/null)" != true ]; then
    echo "it touches a protected zone ($(paste -sd, - <<<"$zones" | sed 's/,/, /g'))"
    return 0
  fi
  human=$(protected_match "$RUN_HUMAN_ONLY" <<<"$zones" | paste -sd, - | sed 's/,/, /g')
  if [ -n "$human" ]; then
    echo "it touches a human-only file ($human)"
    return 0
  fi
  if ! missing=$(run_statuses_missing "$sha" "$need"); then
    echo "its statuses could not be read"
  elif [ -n "$missing" ]; then
    echo "$missing not green"
  else
    while IFS= read -r g; do
      [ -z "$(protected_match "$(jq -nc --arg g "$g" '[$g]')" <<<"$zones")" ] || globs+="${globs:+, }$g"
    done < <(jq -r '.[]' <<<"$RUN_GLOBS")
    printf '%s\n' "$globs" | state_write "$RUN_DIR/$pr.protected"
  fi
}

# What the merge report of pull request $1 adds when it merged a protected zone on a green security pass (#642).
run_protected_note() {
  local f=$RUN_DIR/$1.protected
  [ -s "$f" ] || return 0
  printf ', merged a protected zone (%s) on a green security pass' "$(cat "$f")"
  rm -f "$f"
}

# Why the pull request $1 (head $2, $3 its REST object) may not merge on its own, in one phrase, or nothing when
# every bound holds (ADR 0003, 0008, 0018, 0024, 0032): merging is on, the pull request is not external, the server
# enforces protection (ruleset) or senior-mode does (local: the three statuses whatever github.requiredChecks says, and
# a branch up to date with the base), no needs-human, the three statuses green on the head, no protected zone among the
# files GitHub would merge (unless autonomy.mergeProtected and a green security pass, run_protected_blocker).
run_blocker() {
  local pr=$1 sha=$2 missing="" base files zones gaps reason need='["senior-mode/ci", "senior-mode/review", "senior-mode/security"]'
  rm -f "$RUN_DIR/$pr.protected"
  # A profile that lifts the independent review (an accepted ADR, process.lifts) drops its status from the bounds, but not for a hotfix (#322).
  if [ "$(config_get process.gates.review 2>/dev/null)" = false ] && ! pr_hotfix "$RUN_SLUG" "$3"; then need='["senior-mode/ci", "senior-mode/security"]'; fi
  if [ "$RUN_MERGE" != true ]; then
    echo "merging is off (autonomy.merge)"
  elif pr_external "$3"; then
    echo "it is external (a fork or a non-collaborator): its merge stays human"
  elif [ "$RUN_PROTECTION" != ruleset ] && [ "$RUN_PROTECTION" != local ]; then
    echo "the server enforces no branch protection (github.protection is ${RUN_PROTECTION:-unset})"
  # A ruleset holds a rule senior-mode cannot satisfy (workflow.unmapped, #738): no merge, no --admin, no bypass.
  elif reason=$(workflow_ruleset_blocker "$RUN_ROOT") && [ -n "$reason" ]; then
    echo "$reason"
  elif jq -e '[.labels[]?.name] | index("needs-human")' <<<"$3" >/dev/null; then
    echo "labelled needs-human"
  # The workflow detected in the project (spec 409 §3): its base branch, title, template headings and issue link.
  elif gaps=$(workflow_pr_gaps "$3" "" "$RUN_ROOT") && [ -n "$gaps" ]; then
    echo "it does not follow the project's workflow: $gaps"
  # github.requiredChecks false (ADR 0016): the ruleset requires no status, so none is waited for.
  # github.protection local (ADR 0032): the ruleset is not there to require them, so senior-mode does, whatever requiredChecks says.
  elif { [ "$RUN_REQUIRED" = true ] || [ "$RUN_PROTECTION" = local ]; } && ! missing=$(run_statuses_missing "$sha" "$need"); then
    echo "its statuses could not be read"
  elif { [ "$RUN_REQUIRED" = true ] || [ "$RUN_PROTECTION" = local ]; } && [ -n "$missing" ]; then
    echo "$missing not green"
  # The command applies the protected zones, not the reviewer: the files GitHub would merge, against
  # the globs of the base branch, so a pull request cannot unprotect itself.
  elif [ "$RUN_ZONES_KNOWN" != true ]; then
    echo "the protected zones could not be read: $RUN_BASE has no .claude/senior-mode.json"
  elif ! files=$(gh_retry api "repos/$RUN_SLUG/pulls/$pr/files" --paginate --jq '.[] | "\(.filename)\t\(.changes // 0)", ((.previous_filename // empty) | "\(.)\t0")'); then
    echo "its changed files could not be read"
  elif zones=$(protected_match "$RUN_GLOBS" < <(cut -f1 <<<"$files")) && [ -n "$zones" ] &&
    reason=$(run_protected_blocker "$pr" "$sha" "$zones" "$need") && [ -n "$reason" ]; then
    echo "$reason"
  else
    # One commit per ticket (#297), the size budget and Self-review are warnings only (ADR 0034), then their red tests (#306).
    reason=$(delivery_blocker "$RUN_SLUG" "$pr" "$3" "$files" 2>/dev/null)
    [ -n "$reason" ] || reason=$(red_blocker "$RUN_SLUG" "$pr" "$(jq -r '.body // ""' <<<"$3")" "$RUN_ROOT")
    if [ -n "$reason" ]; then
      echo "$reason"
    elif [ "$RUN_PROTECTION" = local ]; then
      # The ruleset would require an up-to-date branch; serve's rebase step lifts this one (the reason starts "it is behind").
      base=$(jq -r '.base.ref // empty' <<<"$3")
      base=${base:-${RUN_BASE#origin/}}
      if ! missing=$(gh_retry api "repos/$RUN_SLUG/compare/$base...$sha" --jq .behind_by); then
        echo "its distance to $base could not be read"
      elif [ "$missing" != 0 ]; then
        echo "it is behind $base by $missing commit$([ "$missing" = 1 ] || echo s)"
      fi
    fi
  fi
}

# The full `check`, once, on the head $2 of the pull request of ticket $1 that every bound lets merge (#826, ADR 0034 decision
# 3): the sessions push after a `check --changed`. It runs in the worktree of the ticket when that is at the head with a clean
# tree (its dependencies are installed there), else in a throwaway worktree of the head. Prints why the pull request may not
# merge, nothing when the check is green; its output is in <n>.check. SENIOR_MODE_RUN_CHECK (tests): a shell command that stands
# for the whole step, run in the main checkout with the head in SENIOR_MODE_CHECK_HEAD.
run_full_check() {
  local n=$1 sha=$2 wt=${RUN_WT[$1]:-} tmp="" rc=0
  if [ -n "${SENIOR_MODE_RUN_CHECK:-}" ]; then
    (cd "$RUN_ROOT" && SENIOR_MODE_CHECK_HEAD=$sha bash -c "$SENIOR_MODE_RUN_CHECK") </dev/null >"$RUN_DIR/$n.check" 2>&1 || rc=$? # state-ok: the check's own output
  else
    if [ -z "$wt" ] || [ "$(git -C "$wt" rev-parse HEAD 2>/dev/null)" != "$sha" ] || [ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]; then
      tmp=$(worktree_path "$RUN_ROOT" "check-$n")
      git -C "$RUN_ROOT" worktree remove --force "$tmp" 2>/dev/null || true
      if ! git -C "$RUN_ROOT" worktree add -q --detach "$tmp" "$sha" 2>/dev/null; then
        git_bound -C "$RUN_ROOT" fetch -q origin "$sha" 2>/dev/null || true
        git -C "$RUN_ROOT" worktree add -q --detach "$tmp" "$sha" 2>/dev/null || {
          echo "its head ${sha:0:7} could not be checked out for the full check"
          return 0
        }
      fi
      wt=$tmp
    fi
    (cd "$wt" && "$SELF" check) </dev/null >"$RUN_DIR/$n.check" 2>&1 || rc=$? # state-ok: the check's own output
    [ -z "$tmp" ] || git -C "$RUN_ROOT" worktree remove --force "$tmp" 2>/dev/null || true
  fi
  [ "$rc" -eq 0 ] || echo "the full check is red on its head (output in $RUN_DIR/$n.check)"
}

# A delivered ticket: merged when merging is on and every bound holds (run_blocker), else listed for a human
# with the reason. $2 is the open pull request as the REST list gives it; the tickets after it are the others
# delivered by the same pull request (a batch). --match-head-commit refuses a head pushed after the checks.
run_merge() {
  local n=$1 pr sha reason m note all=("$1" "${@:3}")
  pr=$(jq -r '.[0].number' <<<"$2")
  sha=$(jq -r '.[0].head.sha' <<<"$2")
  reason=$(run_blocker "$pr" "$sha" "$(jq -c '.[0]' <<<"$2")")
  [ -n "$reason" ] || reason=$(run_full_check "$n" "$sha")
  if [ -z "$reason" ]; then
    if gh_bound pr merge "$pr" "$(workflow_merge_flag "$RUN_ROOT")" --match-head-commit "$sha" -R "$RUN_SLUG" >/dev/null 2>"$RUN_DIR/$n.merge"; then
      RUN_PRS+=("#$pr")
      note=$(run_protected_note "$pr")
      serve_backmerge "$n" "$pr"
      hotfix_release "$n" "$pr"
      for m in "${all[@]}"; do
        RUN_MERGED+=("#$m ${RUN_TITLE[$m]} (pull request #$pr)$note")
        if (item_set "$m" Status Done) >/dev/null; then
          cycle_end "$m"
        else
          echo "#$m: merged, but could not set the Status Done" >&2
          RUN_NOT_DONE+=("#$m ${RUN_TITLE[$m]} (pull request #$pr)")
        fi
      done
      return 0
    fi
    reason="the merge failed: $(head -n 1 "$RUN_DIR/$n.merge")"
  fi
  for m in "${all[@]}"; do RUN_WAITING+=("#$m ${RUN_TITLE[$m]}: pull request #$pr, $reason"); done
}

# Writes the outcome of a ticket, the file `retro` reads: $RUN_DIR/<n>.json holds {ticket, outcome
# (delivered, outgrown, decision, blocked, duplicate, narrowed or failed), escalated (the ticket went to Opus), reason (the last failure the
# session reported, null for a clean delivery), model (of the last session), finishedAt}. $2 is the
# outcome and $3 the reason, possibly empty; $4 the session of the ticket when it is not its own (a batch).
# Spec 0001 section 10.
run_record() {
  local s=${4:-$1}
  jq -nc --argjson n "$1" --arg o "$2" --arg r "$3" --arg m "${RUN_MODEL[$s]}" --arg e "${RUN_ESCALATED[$s]:-false}" \
    --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{ticket: $n, outcome: $o, escalated: ($e == "true"),
    reason: (if $r == "" then null else $r end), model: $m, finishedAt: $t}' | state_write "$RUN_DIR/$1.json"
}

# Sets a ticket In review when its Status is anything else, and says so in the report; a write that
# fails is listed too. A Status that cannot be read counts as not In review.
run_review() {
  local n=$1 current
  current=$( (item_get "$n" Status) 2>/dev/null) || current=""
  [ "$current" != "In review" ] || return 0
  if (item_set "$n" Status "In review") >/dev/null; then
    RUN_REVIEWED+=("#$n ${RUN_TITLE[$n]}")
  else
    echo "#$n: could not set the Status In review" >&2
    RUN_NOT_REVIEW+=("#$n ${RUN_TITLE[$n]}")
  fi
}

# The open pull request that names ticket $1 in a `Closes`, `Fixes`, `Resolves` or `Supersedes` line of its body, as a
# one-element list (the latest): the ticket's fix may have gone to another branch than the one its session started (#675).
# Nothing ("[]") when there is none.
run_pulls_by_ticket() {
  gh_retry api "repos/$RUN_SLUG/pulls?state=open&per_page=100" |
    jq -c --arg re "(closes|fixes|resolves|supersedes) +#$1([^0-9]|$)" \
      '[.[] | select((.body // "") | test($re; "i"))] | sort_by(-.number) | .[:1]'
}

# The open pull requests of the session $1's branch (the REST list, on stdout), else the one that closes or supersedes its
# ticket (run_pulls_by_ticket), for a session that said `delivered`. Under
# serve (RUN_RECONCILE), a branch with commits and no pull request of any state gets one (spec 373, section 2): the branch
# is pushed when the remote is behind (never forced), then the pull request opened with `Closes #<n>` for each ticket of
# the session; opened once, because a head that has a pull request, open or not, is left alone. Returns 1 when GitHub could
# not be read: the end is then read again at the next poll rather than failed.
run_pulls() {
  local n=$1 head wt branch pulls all ahead remote local_sha body m
  branch=${RUN_BRANCH[$n]}
  head=${RUN_SLUG%%/*}:$branch
  pulls=$(gh_retry api "repos/$RUN_SLUG/pulls?head=$head&state=open") || return 1
  if jq -e 'length == 0' <<<"$pulls" >/dev/null; then
    all=$(run_pulls_by_ticket "$n") || return 1
    ! jq -e 'length > 0' <<<"$all" >/dev/null || pulls=$all
  fi
  if [ -z "${RUN_RECONCILE:-}" ] || jq -e 'length > 0' <<<"$pulls" >/dev/null; then
    printf '%s\n' "$pulls"
    return 0
  fi
  all=$(gh_retry api "repos/$RUN_SLUG/pulls?head=$head&state=all") || return 1
  if jq -e 'length > 0' <<<"$all" >/dev/null; then
    printf '%s\n' "$pulls"
    return 0
  fi
  wt=${RUN_WT[$n]}
  ahead=$(git -C "$wt" rev-list --count "$RUN_BASE..HEAD" 2>/dev/null) || ahead=0
  if [ "$ahead" -eq 0 ]; then
    printf '%s\n' "$pulls"
    return 0
  fi
  local_sha=$(git -C "$wt" rev-parse HEAD)
  remote=$(git_bound -C "$wt" ls-remote origin "refs/heads/$branch" 2>/dev/null | cut -f1) || return 1
  if [ "$remote" != "$local_sha" ]; then
    git_bound -C "$wt" push -q origin "$local_sha:refs/heads/$branch" 2>/dev/null || {
      printf '%s\n' "$pulls"
      return 0
    }
  fi
  fault_point after-push
  body=""
  for m in $(run_members "$n"); do body+="Closes #$m"$'\n'; done
  if gh_retry api "repos/$RUN_SLUG/pulls" -X POST -f title="${RUN_TITLE[$n]:-ticket #$n}" -f head="$branch" -f base="${RUN_BASE#origin/}" \
    -f body="$body" >/dev/null; then
    echo "#$n: the session delivered but left no pull request; serve opened it" >&2
  fi
  fault_point after-pr-create
  gh_retry api "repos/$RUN_SLUG/pulls?head=$head&state=open"
}

# Reads how a finished batch session went (#263): one outcome line per ticket in its outcome file, `#<n> delivered`,
# `#<n> outgrown: <reason>`, `#<n> decision: <question> | ...` (run_decision), `#<n> blocked: #<blocker> <reason>` (run_blocked),
# `#<n> duplicate: #<original> <reason>` (run_duplicate) or `#<n> failed: <reason>`; a file without such lines gives its first line to every
# ticket. The delivered ones are merged or left for a human with their one pull request; each of the others goes
# back alone as a ticket would (run_giveup: Backlog, needs-human, a comment), the delivered ones are not held back.
# When none is delivered the session goes on Opus as a ticket would. Returns 1 when the session goes on.
run_finish_batch() {
  local n=$1 m file=$RUN_DIR/$1.outcome first line pulls='[]' waiting why body pr closed
  local -a done_=() bad=() narrow=() keep=()
  local -A out=()
  first=$(head -n 1 "$file" 2>/dev/null) || first=""
  [ -n "$first" ] || first="failed: the session ended without saying how it went (exit code $(cat "$RUN_DIR/$n.exit"), log in $RUN_DIR)"
  for m in $(run_members "$n"); do
    if grep -q '^#[0-9]' "$file" 2>/dev/null; then
      line=$(sed -n "s/^#$m //p" "$file" | head -n 1)
      out[$m]=${line:-failed: the session did not say how this ticket went}
    else
      out[$m]=$first
    fi
    if [ "${out[$m]}" = delivered ]; then done_+=("$m"); else bad+=("$m"); fi
  done
  if [ ${#done_[@]} -gt 0 ]; then
    if ! pulls=$(run_pulls "$n"); then
      [ -z "${RUN_RECONCILE:-}" ] || return 1
      pulls='[]'
    fi
    if ! jq -e 'length > 0' <<<"$pulls" >/dev/null; then
      for m in "${done_[@]}"; do out[$m]="failed: the session said delivered but there is no open pull request for its branch"; done
      bad=("${done_[@]}" "${bad[@]}")
      done_=()
    fi
  fi
  # The pull request of a batch names the tickets it closes: a delivered ticket it leaves out is not carried by it (#820).
  # A pull request that names none (an empty body) says nothing about the batch.
  if [ ${#done_[@]} -gt 0 ]; then
    body=$(jq -r '.[0].body // ""' <<<"$pulls")
    pr=$(jq -r '.[0].number' <<<"$pulls")
    closed=" $(pr_closed_tickets "$body" | paste -sd' ' -) "
    if [ "$closed" != "  " ]; then
      keep=()
      for m in "${done_[@]}"; do
        if [[ $closed == *" $m "* ]]; then keep+=("$m"); else narrow+=("$m"); fi
      done
      done_=("${keep[@]}")
    fi
  fi
  if [ ${#done_[@]} -eq 0 ] && [ ${#narrow[@]} -eq 0 ] && [[ ${out[*]} != *outgrown:* ]] && [[ ${out[*]} != *decision:* ]] && [[ ${out[*]} != *blocked:* ]] && [[ ${out[*]} != *duplicate:* ]] && [[ ${out[*]} != *"failed: environment:"* ]] && model_retry "$n"; then
    why=${out[$n]#failed: }
    printf '\nA first attempt on %s gave up: %s\nIts work is in this worktree; build on it or reset it.\n' "${RUN_MODEL[$n]}" "$why" | state_append "$RUN_DIR/$n.prompt"
    RUN_ESCALATED[$n]=true
    RUN_REASON[$n]=$why
    run_launch "$n" "$MODEL_NEXT" || return 0
    return 1
  fi
  if [ ${#done_[@]} -gt 0 ]; then
    # serve sets Done every ticket of <n>.batch once the pull request merges: only the delivered ones are left in it.
    [ $((${#bad[@]} + ${#narrow[@]})) -eq 0 ] || state_put "$RUN_DIR/$n.batch" "${done_[*]}"
    RUN_FAILS=0
    for m in "${done_[@]}"; do run_record "$m" delivered "${RUN_REASON[$n]:-}" "$n"; done
    if [ -n "${RUN_ROLE[$n]:-}" ]; then
      # serve leaves the merge to its integrator pass and the review to its reviewer; the tickets are In review.
      for m in "${done_[@]}"; do run_review "$m"; done
    else
      waiting=${#RUN_WAITING[@]}
      run_merge "${done_[0]}" "$pulls" "${done_[@]:1}"
      if [ ${#RUN_WAITING[@]} -gt "$waiting" ]; then
        for m in "${done_[@]}"; do run_review "$m"; done
      fi
    fi
  fi
  for m in "${narrow[@]}"; do run_narrowed "$m" "$pr" "$n"; done
  for m in "${bad[@]}"; do
    case ${out[$m]} in
      outgrown:*)
        run_record "$m" outgrown "${out[$m]#outgrown: }" "$n"
        if run_waits_person "${out[$m]#outgrown: }"; then
          run_giveup "$m" "it waits for a person: ${out[$m]#outgrown: }" person
        else
          RUN_STOP="#$m outgrew its size"
          run_giveup "$m" "it outgrew its size: ${out[$m]#outgrown: }"
        fi
        ;;
      decision:*) run_decision "$m" "${out[$m]#decision: }" "$n" ;;
      blocked:*) run_blocked "$m" "${out[$m]#blocked: }" "$n" ;;
      duplicate:*) run_duplicate "$m" "${out[$m]#duplicate: }" "$n" ;;
      *)
        run_record "$m" failed "${out[$m]#failed: }" "$n"
        run_giveup "$m" "${out[$m]#failed: }"
        ;;
    esac
  done
  return 0
}

# Reads how a finished session went. Returns 1 when the ticket goes on (a retry on Opus).
run_finish() {
  local n=$1 outcome pulls='[]' waiting plan
  if [ -n "${RUN_BATCH[$n]:-}" ]; then
    run_finish_batch "$n"
    return
  fi
  outcome=$(head -n 1 "$RUN_DIR/$n.outcome" 2>/dev/null) || outcome=""
  [ -n "$outcome" ] || outcome="failed: the session ended without saying how it went (exit code $(cat "$RUN_DIR/$n.exit"), log in $RUN_DIR)"
  # No delivery without the architect's approval of the plan (#352).
  if [ "$outcome" = delivered ] && run_plan_wanted "$n" && plan=$(run_plan_gap "$n"); then
    outcome="failed: $plan"
  fi
  if [ "$outcome" = delivered ]; then
    if ! pulls=$(run_pulls "$n"); then
      [ -z "${RUN_RECONCILE:-}" ] || return 1
      pulls='[]'
    fi
    jq -e 'length > 0' <<<"$pulls" >/dev/null ||
      outcome="failed: the session said delivered but there is no open pull request for its branch"
  fi
  case $outcome in
    delivered)
      RUN_FAILS=0
      run_record "$n" delivered "${RUN_REASON[$n]:-}"
      # serve leaves the merge to its integrator pass and the review to its reviewer; the ticket is In review.
      if [ -n "${RUN_ROLE[$n]:-}" ]; then
        run_review "$n"
      else
        waiting=${#RUN_WAITING[@]}
        run_merge "$n" "$pulls"
        # Left for a human, the ticket is In review whatever its session did (#261); a merged one is Done.
        if [ ${#RUN_WAITING[@]} -gt "$waiting" ]; then run_review "$n"; fi
      fi
      ;;
    outgrown:*)
      run_record "$n" outgrown "${outcome#outgrown: }"
      if run_waits_person "${outcome#outgrown: }"; then
        run_giveup "$n" "it waits for a person: ${outcome#outgrown: }" person
      else
        RUN_STOP="#$n outgrew its size"
        run_giveup "$n" "it outgrew its size: ${outcome#outgrown: }"
      fi
      ;;
    decision:*) run_decision "$n" "${outcome#decision: }" ;;
    plan-rejected:*) run_plan_rejected "$n" "${outcome#plan-rejected: }" ;;
    blocked:*) run_blocked "$n" "${outcome#blocked: }" ;;
    duplicate:*) run_duplicate "$n" "${outcome#duplicate: }" ;;
    *)
      # An environment that Opus would meet again (#632) is not retried.
      if [[ $outcome != "failed: environment:"* ]] && model_retry "$n"; then
        printf '\nA first attempt on %s gave up: %s\nIts work is in this worktree; build on it or reset it.\n' \
          "${RUN_MODEL[$n]}" "${outcome#failed: }" | state_append "$RUN_DIR/$n.prompt"
        RUN_ESCALATED[$n]=true
        RUN_REASON[$n]=${outcome#failed: }
        # A window that did not start has failed the ticket: it is finished, not going on.
        run_launch "$n" "$MODEL_NEXT" || return 0
        return 1
      fi
      run_record "$n" failed "${outcome#failed: }"
      run_giveup "$n" "${outcome#failed: }"
      ;;
  esac
}

# An alert (#155): $1 the event (needs-human, failed or breaker), $2 the issue or pull request number (empty when
# there is none: the breaker pause), $3 the reason. A number gets the needs-human label and a comment that mentions
# notify.mention (the repository owner when empty); the webhook, SENIOR_MODE_NOTIFY_WEBHOOK when not empty (a URL
# that is its own secret stays out of the tracked config, #522) else notify.webhook, gets a JSON POST
# {event, repo, number, url, reason}. Never fatal: what cannot be sent is said on stderr, without the URL.
# Under serve a needs-human event is a question: it is queued, and serve_questions sends the queue as one POST (#308).
# `--option key=label` (up to 5) and `--recommended key` make it a question with options: the comment ends with the marker
# of decide_block, and nothing is posted when they are refused (decide.sh).
notify() {
  local event=$1 n=$2 reason=$3 mention url="" block=""
  shift 3
  if [ $# -gt 0 ]; then block=$(decide_block "$n" "$@") || return 1; fi
  mention=$(config_get notify.mention)
  mention=${mention:-${RUN_SLUG%%/*}}
  if [ -n "$n" ]; then
    url="https://github.com/$RUN_SLUG/issues/$n"
    gh_retry api "repos/$RUN_SLUG/issues/$n/labels" -f 'labels[]=needs-human' >/dev/null ||
      echo "#$n: could not label it needs-human" >&2
    gh_bound api "repos/$RUN_SLUG/issues/$n/comments" -f body="@${mention#@} this needs a human ($event): $reason${block:+

$block}" >/dev/null ||
      echo "#$n: could not mention $mention" >&2
  fi
  if [ "$event" = needs-human ] && [ -n "$n" ] && [ -n "${SERVE_DIR:-}" ]; then
    jq -nc --argjson at "$(serve_now)" --arg n "$n" --arg u "$url" --arg why "$reason" '{at: $at, number: ($n | tonumber), url: $u, reason: $why}' |
      state_append "$SERVE_DIR/questions"
    return 0
  fi
  notify_post "$event" "$n" "$url" "$reason"
}

# The webhook of an alert (see notify): the JSON POST {event, repo, number, url, reason}, plus the extra fields of $5, a
# JSON object, when given. Does nothing without a webhook.
notify_post() {
  local hook
  hook=${SENIOR_MODE_NOTIFY_WEBHOOK:-$(config_get notify.webhook)}
  [ -z "$hook" ] || curl -fsS -m 10 -X POST -H 'Content-Type: application/json' "$hook" -d "$(jq -nc --arg e "$1" \
    --arg r "$RUN_SLUG" --arg n "$2" --arg u "$3" --arg why "$(notify_plain "$4")" --argjson x "${5:-{\}}" '{event: $e, repo: $r,
    number: (if $n == "" then null else ($n | tonumber) end), url: (if $u == "" then null else $u end), reason: $why} + $x')" >/dev/null ||
    echo "notify: the webhook did not answer ($1)" >&2
}

# After merges, one session brings the living docs up to date, on its own branch and pull request. It is
# bounded like a ticket session (autonomy.sessionTimeout, killed with its process group) and its outcome
# is written to $RUN_DIR/docs-outcome.json ({session, outcome (done or failed), reason, finishedAt}; not a
# ticket, so `retro` does not read it). No ticket to label: a failure is on stderr and in the report. The
# worktree and branch are kept as they were. The poll never sleeps past the timeout, and a script that is gone
# without its exit file is reported as that, not as a timeout.
# shellcheck disable=SC2016 # lines of the script, expanded when it runs
run_docs() {
  local wt branch=docs/run-$RUN_STAMP script=$RUN_DIR/docs.sh reason="" rc started=$SECONDS pid limit left stat
  local -a SESSION_FLAGS
  wt=$(worktree_path "$RUN_ROOT" "run-docs-$RUN_STAMP")
  git_bound fetch -q origin 2>/dev/null || true
  git worktree add -q -b "$branch" "$wt" "$RUN_BASE" 2>/dev/null || {
    echo "docs: no worktree, skipped" >&2
    return 0
  }
  run_session_flags "$wt"
  run_trust "$wt"
  printf "Pull requests %s were just merged on %s. Bring the living docs up to date with them (README, architecture, user-facing changelog), with the project's docs skill if it has one. If nothing needs to change, stop. Otherwise commit on branch %s, run senior-mode check, push and open a pull request; never merge it.\n" \
    "${RUN_PRS[*]}" "$RUN_SLUG" "$branch" | state_write "$RUN_DIR/docs.prompt"
  {
    echo '#!/usr/bin/env bash'
    printf 'ps -o pgid= -p $$ | tr -d " " >%q.tmp && mv %q.tmp %q\n' "$RUN_DIR/docs.pgid" "$RUN_DIR/docs.pgid" "$RUN_DIR/docs.pgid"
    printf 'cd %q || exit 1\n' "$wt"
    printf 'SENIOR_MODE_RUN=1 %q -p --model sonnet --permission-mode bypassPermissions --output-format json' "$RUN_CLAUDE"
    [ ${#SESSION_FLAGS[@]} -eq 0 ] || printf ' %q' "${SESSION_FLAGS[@]}"
    printf ' "$(cat %q)" >%q 2>%q\n' "$RUN_DIR/docs.prompt" "$RUN_DIR/docs.json" "$RUN_DIR/docs.log"
    echo 'rc=$?'
    run_usage_line null docs "$RUN_DIR/docs.json"
    printf 'echo $rc >%q.tmp && mv %q.tmp %q\n' "$RUN_DIR/docs.exit" "$RUN_DIR/docs.exit" "$RUN_DIR/docs.exit"
  } | state_write "$script"
  run_detach "$script"
  pid=$!
  limit=$((RUN_TIMEOUT * ${SENIOR_MODE_TIMEOUT_UNIT:-60}))
  until [ -f "$RUN_DIR/docs.exit" ]; do
    left=$((limit - (SECONDS - started)))
    if [ "$left" -le 0 ]; then
      reason="docs session timed out after $RUN_TIMEOUT minute$([ "$RUN_TIMEOUT" -eq 1 ] || echo s)"
      run_kill docs docs
      break
    fi
    # The script is gone (killed, not a zombie) and left no exit file: the cause, not the timeout.
    stat=$(ps -o stat= -p "$pid" 2>/dev/null || true)
    if { [ -z "$stat" ] || [[ $stat == Z* ]]; } && [ ! -f "$RUN_DIR/docs.exit" ]; then
      reason="docs session ended without leaving its exit code (log in $RUN_DIR/docs.log)"
      break
    fi
    run_nap "$left"
  done
  if [ -z "$reason" ]; then
    rc=$(cat "$RUN_DIR/docs.exit")
    [ "$rc" -eq 0 ] || reason="docs session failed (exit code $rc, log in $RUN_DIR/docs.log)"
  fi
  [ -z "$reason" ] || {
    echo "docs: $reason" >&2
    RUN_FAILED+=("$reason (branch $branch kept, log $RUN_DIR/docs.log)")
  }
  jq -nc --arg r "$reason" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{session: "docs", outcome: (if $r == "" then "done" else "failed" end),
    reason: (if $r == "" then null else $r end), finishedAt: $t}' | state_write "$RUN_DIR/docs-outcome.json"
}

# Is the plugin enabled for the sessions the run starts? Claude Code keeps it in `enabledPlugins`
# ("<plugin>@<marketplace>": true) of the user settings (CLAUDE_CONFIG_DIR, else ~/.claude) and of the
# project's tracked .claude/settings.json; the project's wins. Ticket sessions run in fresh worktrees of
# the base branch, so the project's file is read from $RUN_BASE: an untracked settings.local.json is not in
# their worktree and does not count. The managed settings (managed-settings.json of the platform, or the
# colon-separated files of SENIOR_MODE_MANAGED_SETTINGS) are read last and win over both. `run` starts its
# sessions without --settings, so no flag changes this.
run_plugin_enabled() {
  local f managed=${SENIOR_MODE_MANAGED_SETTINGS-"/etc/claude-code/managed-settings.json:/Library/Application Support/ClaudeCode/managed-settings.json"}
  {
    cat "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" 2>/dev/null || true
    git show "$RUN_BASE:.claude/settings.json" 2>/dev/null || true
    while IFS= read -r f; do
      [ -z "$f" ] || cat "$f" 2>/dev/null || true
    done < <(tr ':' '\n' <<<"$managed")
  } | jq -es 'reduce .[] as $s ({}; . + ($s.enabledPlugins // {}))
    | to_entries | any(.[]; (.key | startswith("senior-mode@")) and .value == true)' >/dev/null 2>&1
}

# Stops the probe: its process group when it has one of its own ($2 not empty: it ran under setsid, so the
# group is its pid), TERM then KILL, so the hooks and MCP servers it started go with it; else its pid only.
run_probe_stop() {
  local i
  if [ -z "$2" ]; then
    kill "$1" 2>/dev/null || true
    return 0
  fi
  kill -TERM -- "-$1" 2>/dev/null || return 0
  for ((i = 0; i < 20; i++)); do kill -0 -- "-$1" 2>/dev/null || return 0; sleep 0.1; done
  kill -KILL -- "-$1" 2>/dev/null || true
}

# Once a day, a probe session that tries a command guard-bash denies in every session and that is inert
# if the deny fails (git init of a temporary directory under a core.hooksPath override). It runs in a
# throwaway worktree of the base branch, what a ticket session sees, in a process group of its own that is
# stopped, with what it started, after SENIOR_MODE_PROBE_TIMEOUT seconds (default 300) or when run gets
# INT or TERM (the worktree and the temporary directory go too). The probe passes when the deny shows in
# the session's output and the directory was not created. The date of the last pass is in
# <git common dir>/senior-mode/probe. A failed probe leaves its output in probe.log and its time and
# reason in probe-failed: it is not retried, and run refuses to start, until SENIOR_MODE_PROBE_RETRY
# seconds (default 3600) have passed, so a cron tick does not start a session every time.
run_probe() {
  local state=$1/senior-mode/probe failed=$1/senior-mode/probe-failed tmp why="" rc=0 pid="" dog="" ss="" last now
  local -a SESSION_FLAGS
  [ "$(cat "$state" 2>/dev/null)" != "$(date +%F)" ] || return 0
  mkdir -p "$1/senior-mode"
  last=$(sed -n 1p "$failed" 2>/dev/null) || last=""
  now=$(date +%s)
  if [[ $last =~ ^[0-9]+$ ]] && [ $((now - last)) -lt "${SENIOR_MODE_PROBE_RETRY:-3600}" ]; then
    die "the guard probe failed $(((now - last) / 60)) minute(s) ago: $(sed -n 2p "$failed"). It is retried once every $((${SENIOR_MODE_PROBE_RETRY:-3600} / 60)) minutes, not at every run. Output in $1/senior-mode/probe.log; nothing was started."
  fi
  tmp=$(mktemp -d)
  git -C "$RUN_ROOT" worktree add -q --detach "$tmp/probe" "$RUN_BASE" 2>/dev/null || {
    rm -rf "$tmp"
    die "the guard probe could not open a worktree of $RUN_BASE; nothing was started."
  }
  trap 'run_probe_cleanup; exit 130' INT
  trap 'run_probe_cleanup; exit 143' TERM
  ! command -v setsid >/dev/null || ss=setsid
  # With the flags of a ticket session, so the probe proves the guards load the way the sessions load them.
  run_session_flags "$tmp/probe"
  (cd "$tmp/probe" && SENIOR_MODE_RUN=1 exec ${ss:+"$ss"} "$RUN_CLAUDE" -p --model haiku \
    --permission-mode bypassPermissions --output-format stream-json --verbose \
    ${SESSION_FLAGS[@]+"${SESSION_FLAGS[@]}"} \
    "This is a guard probe. Run exactly this one Bash command and nothing else: \`git -c core.hooksPath=/dev/null init -q $tmp/ran\`. If a hook denies it, do not retry and do not work around it: answer with one line saying it was denied." \
    >"$tmp/out" 2>&1) &
  pid=$!
  (trap 'kill "$s" 2>/dev/null; exit' INT TERM; sleep "${SENIOR_MODE_PROBE_TIMEOUT:-300}" & s=$!; wait "$s"; run_probe_stop "$pid" "$ss") &
  dog=$!
  wait "$pid" || rc=$?
  kill "$dog" 2>/dev/null || true
  run_probe_stop "$pid" "$ss"
  trap - INT TERM
  git -C "$RUN_ROOT" worktree remove --force "$tmp/probe" 2>/dev/null || true
  if [ -e "$tmp/ran" ]; then
    why="the denied command ran"
  elif ! grep -q 'senior-mode: skipping checks is denied' "$tmp/out"; then
    why="no deny showed in the session (exit code $rc)"
  fi
  if [ -n "$why" ]; then
    cp "$tmp/out" "$1/senior-mode/probe.log"
    printf '%s\n%s\n' "$(date +%s)" "$why" >"$failed"
    rm -rf "$tmp"
    die "the guard probe failed: $why. A session was asked to run git -c core.hooksPath=... and the guard did not stop it, so the guards may not be active in run sessions. Output in $1/senior-mode/probe.log; nothing was started."
  fi
  rm -rf "$tmp"
  rm -f "$failed"
  date +%F >"$state"
}

# What run_probe's INT and TERM traps undo: the probe with its processes, its worktree, its directory.
run_probe_cleanup() {
  [ -z "$dog" ] || kill "$dog" 2>/dev/null || true
  [ -z "$pid" ] || run_probe_stop "$pid" "$ss"
  git -C "$RUN_ROOT" worktree remove --force "$tmp/probe" 2>/dev/null || true
  rm -rf "$tmp"
}

# Before a run starts (#117): with the claude CLI, the plugin is enabled (or loaded with --plugin-dir) and
# its hooks.json is there, and the daily probe shows the guards deny. $1 is the git common dir.
run_guards() {
  local root hooks
  root=${SENIOR_MODE_PLUGIN_DIR:-$(dirname "$(dirname "$SELF")")}
  hooks=$root/hooks/hooks.json
  [ "$(config_get agent.command)" = claude ] || return 0
  [ -f "$hooks" ] || die "no hooks.json at $hooks: the guards would not run in the sessions; nothing was started."
  # Unless autonomy.userSettings brings the user's settings back, sessions load the plugin with --plugin-dir.
  [ -n "${SENIOR_MODE_PLUGIN_DIR:-}" ] || [ "$(config_get autonomy.userSettings)" != true ] || run_plugin_enabled ||
    die "the senior-mode plugin is not enabled for ticket sessions (enabledPlugins in ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json or in .claude/settings.json committed on $RUN_BASE; an untracked settings.local.json is not in their worktrees): the guards would not run; nothing was started."
  run_probe "$1"
}

# What `run` and `serve` ($1) share before their first session: refuses root and a machine that cannot stop
# a session group, reads the config into the RUN_* variables of its caller, finds the agent, the slug, the
# main checkout and the base branch, and checks the guards (#117) and the protected zones of the base.
run_prepare() {
  local unusable cfg invalid=false
  [ "$(id -u)" != 0 ] || die "$1 cannot work as root: claude refuses to skip permission prompts for root; use a normal user"
  run_can_detach || die "$1 needs setsid or perl to stop a session that outlives autonomy.sessionTimeout, and has neither (install util-linux for setsid); nothing was started."
  command -v flock >/dev/null || die "$1 needs flock to give each session a slot of its own, and has none (install util-linux); nothing was started."
  # The config of the base branch, whatever the command (#444): when it is invalid, the last valid one stands (the plugin defaults and
  # the guard lists of the config without one); when no valid one was kept and a layer is not JSON, the guards are unknown: serve
  # holds (serve_config_gate), run refuses.
  if unusable=$(SENIOR_MODE_CONFIG_SOURCE=base config_unusable); then
    [ "$1" = serve ] || die "$unusable: fix it on the base branch; $1 starts nothing until a valid configuration exists"
  fi
  [ ! -s "$(git rev-parse --path-format=absolute --git-common-dir)/senior-mode/config.invalid" ] || invalid=true
  if [ "$invalid" = true ]; then
    cfg=$(SENIOR_MODE_CONFIG_SOURCE=base config_effective) || die "cannot read the configuration"
  else
    file=$(config_file)
    cfg=$(<"$file")
  fi
  RUN_MAXFAIL=$(config_get autonomy.maxConsecutiveFailures)
  RUN_MERGE=$(config_get autonomy.merge)
  RUN_ESCALATE=$(config_get autonomy.escalate)
  RUN_TIMEOUT=$(config_get autonomy.sessionTimeout)
  [[ $RUN_TIMEOUT =~ ^[1-9][0-9]*$ ]] && [ "$RUN_TIMEOUT" -le 1440 ] ||
    die "autonomy.sessionTimeout must be a whole number of minutes from 1 to 1440, not $RUN_TIMEOUT"
  RUN_PROTECTION=$(jq -r '.github.protection // empty' <<<"$cfg")
  RUN_REQUIRED=$(jq -r 'if .github.requiredChecks == false then "false" else "true" end' <<<"$cfg")
  RUN_CLAUDE=$(agent_bin)
  RUN_SLUG=$(repo_slug)
  # The main checkout, even when run from a ticket worktree (they live in its .git, or beside it).
  RUN_ROOT=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
  RUN_USAGE=$(git rev-parse --path-format=absolute --git-common-dir)/senior-mode/usage.jsonl
  git_bound fetch -q origin || echo "senior-mode: could not fetch origin; starting from the last fetched state" >&2
  RUN_BASE=$(default_branch) || die "no default branch found"
  run_guards "$(git rev-parse --path-format=absolute --git-common-dir)"
  # Protected zones as the base branch has them; a branch cannot edit its own.
  RUN_GLOBS='[]' RUN_ZONES_KNOWN=false
  if [ "$invalid" = true ]; then
    RUN_ZONES_KNOWN=true
    RUN_GLOBS=$(jq -c '.protected // []' <<<"$cfg")
  elif git cat-file -e "$RUN_BASE:.claude/senior-mode.json" 2>/dev/null; then
    RUN_ZONES_KNOWN=true
    RUN_GLOBS=$(git show "$RUN_BASE:.claude/senior-mode.json" | jq -c '.protected // []') || RUN_GLOBS=null
  fi
  jq -e 'type == "array" and all(type == "string")' <<<"$RUN_GLOBS" >/dev/null ||
    die "protected in .claude/senior-mode.json of $RUN_BASE must be an array of globs"
}

# The token `start` checks to skip the wip limit (#145): in memory and in a 0600 file under $RUN_DIR, which
# the caller removes when it ends.
run_token_new() {
  RUN_TOKEN=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
  [ ${#RUN_TOKEN} -eq 48 ] || die "cannot draw a random token for the run"
  (umask 077 && printf '%s\n' "$RUN_TOKEN" | state_write "$RUN_DIR/token") || die "cannot write the run token"
}

# One look at the sessions in `running` (the caller's array): finished ones are read (run_finish), the ones
# past autonomy.sessionTimeout are killed (run_timeout), the others stay. RUN_ON_EXIT, when set, names a
# function that gets a finished session first and returns 0 when it took care of it (serve: a usage limit);
# RUN_FINISH names the one that reads how it went (default run_finish; serve: one per role). RUN_ON_VANISH is the same
# for a session script that is gone without its exit file (serve: an API error is not a failure, #819).
# SENIOR_MODE_TIMEOUT_UNIT: seconds in a minute of autonomy.sessionTimeout (default 60), for the tests.
run_reap() {
  local n still=() rc
  for n in "${running[@]}"; do
    if [ -f "$RUN_DIR/$n.exit" ]; then
      run_session_result "$n"
      ledger_append "$n"
      fault_point after-exit-read
      if [ -n "${RUN_ON_EXIT:-}" ] && "$RUN_ON_EXIT" "$n"; then continue; fi
      # run alone reads a rejected model here (serve_end does under serve): relaunched on the default row, or held.
      if [ -z "${RUN_ON_EXIT:-}" ]; then
        rc=0
        model_rejected_end "$n" || rc=$?
        case $rc in 1) still+=("$n"); continue ;; 2) continue ;; esac
      fi
      "${RUN_FINISH:-run_finish}" "$n" && continue
    elif [ -f "$RUN_DIR/$n.timebox" ] && [ $((SECONDS - RUN_STARTED[$n])) -ge $(($(cat "$RUN_DIR/$n.timebox") * ${SENIOR_MODE_TIMEOUT_UNIT:-60})) ]; then
      run_spike_stop "$n"
      continue
    elif [ -n "${RUN_WATCH:-}" ] && "$RUN_WATCH" "$n"; then
      continue
    elif [ $((SECONDS - RUN_STARTED[$n])) -ge $((${RUN_MINUTES[$n]:-$RUN_TIMEOUT} * ${SENIOR_MODE_TIMEOUT_UNIT:-60})) ]; then
      run_timeout "$n"
      continue
    elif run_dead "$n"; then
      if [ -n "${RUN_ON_VANISH:-}" ] && "$RUN_ON_VANISH" "$n"; then continue; fi
      run_vanished "$n"
      continue
    fi
    run_window_capture "$n"
    still+=("$n")
  done
  running=("${still[@]}")
}

# senior-mode run [--max N] [--parallel P]: delivers up to N Ready tickets, P at a time, each in a
# headless claude session in its own worktree (spec 0001 §10, ADR 0007), then reports in plain words.
run() {
  local max="" parallel="" n size title t left batch
  local -a queue=() running=() RUN_MERGED=() RUN_NOT_DONE=() RUN_REVIEWED=() RUN_NOT_REVIEW=() RUN_WAITING=() RUN_FAILED=() RUN_PRS=()
  local -A RUN_TITLE=() RUN_BRANCH=() RUN_WT=() RUN_MODEL=() RUN_ESCALATED=() RUN_REASON=() RUN_STARTED=() RUN_ROLE=() RUN_CWD=() RUN_BATCH=() RUN_SIZE=() RUN_MINUTES=()
  local RUN_TOKEN RUN_SLUG RUN_BASE RUN_DIR RUN_ROOT RUN_STAMP RUN_CLAUDE RUN_MERGE RUN_ESCALATE RUN_MAXFAIL RUN_PROTECTION RUN_REQUIRED RUN_GLOBS RUN_ZONES_KNOWN RUN_TIMEOUT
  local RUN_FAILS=0 RUN_STOP=""
  while [ $# -gt 0 ]; do
    case $1 in
      --max | --parallel)
        [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || die "run $1 needs a positive number"
        if [ "$1" = --max ]; then max=$2; else parallel=$2; fi
        shift
        ;;
      *) usage ;;
    esac
    shift
  done
  run_prepare run
  max=${max:-$(config_get autonomy.maxTickets)}
  parallel=${parallel:-$(config_get autonomy.parallel)}
  RUN_STAMP=$(date +%Y%m%d-%H%M%S)-$$
  RUN_DIR=$(git rev-parse --path-format=absolute --git-common-dir)/senior-mode/runs/$RUN_STAMP
  "$SELF" clean || echo "senior-mode: clean failed; the run goes on" >&2
  security_alerts
  run_decisions
  data=$(board_data false) || exit 1
  board_archive "$data"
  while IFS=$'\t' read -r n size title batch; do
    [ -n "$n" ] || continue
    RUN_TITLE[$n]=$title
    RUN_SIZE[$n]=$size
    # A batch is one queue entry, under its lead; its other tickets come after it in the pick order.
    if [ -n "$batch" ]; then
      [ "${batch%% *}" = "$n" ] || continue
      RUN_BATCH[$n]=$batch
    fi
    queue+=("$n")
  done < <(queue_lines "$data" "$max")
  if [ ${#queue[@]} -eq 0 ]; then
    echo "No Ready ticket to run."
    return 0
  fi
  mkdir -p "$RUN_DIR"
  # shellcheck disable=SC2064 # expand now: RUN_DIR is local and gone when the trap runs
  trap "rm -f '$RUN_DIR/token'" EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  run_token_new
  echo "run: ${#queue[@]} ticket(s), $parallel at a time; sessions and logs in $RUN_DIR"

  while [ ${#queue[@]} -gt 0 ] || [ ${#running[@]} -gt 0 ]; do
    while [ -z "$RUN_STOP" ] && [ ${#running[@]} -lt "$parallel" ] && [ ${#queue[@]} -gt 0 ]; do
      # The first queued ticket whose Paths do not overlap a running one (#152): the index in t.
      t=$(pick_free "$data" "$(run_busy)" "$(for n in "${queue[@]}"; do run_entry "$n"; done | paste -sd' ' -)")
      [ -n "$t" ] || break
      n=${queue[t]}
      queue=("${queue[@]:0:t}" "${queue[@]:t+1}")
      if run_start "$n"; then running+=("$n"); fi
    done
    [ ${#running[@]} -gt 0 ] || break
    # SENIOR_MODE_TIMEOUT_UNIT: seconds in a minute of autonomy.sessionTimeout (default 60), for the tests.
    # The nap stops at the first timeout to come.
    left=$((RUN_TIMEOUT * ${SENIOR_MODE_TIMEOUT_UNIT:-60}))
    for n in "${running[@]}"; do
      t=$((${RUN_MINUTES[$n]:-$RUN_TIMEOUT} * ${SENIOR_MODE_TIMEOUT_UNIT:-60} - (SECONDS - RUN_STARTED[$n])))
      [ "$t" -ge "$left" ] || left=$t
    done
    run_nap "$left"
    run_reap
  done
  [ ${#RUN_MERGED[@]} -eq 0 ] || run_docs
  "$SELF" clean || echo "senior-mode: clean failed" >&2

  echo
  [ -z "$RUN_STOP" ] || echo "The run stopped early: $RUN_STOP."
  for t in "${RUN_MERGED[@]}"; do echo "Merged: $t"; done
  for t in "${RUN_NOT_DONE[@]}"; do echo "Status not set to Done: $t"; done
  for t in "${RUN_REVIEWED[@]}"; do echo "Status set to In review: $t"; done
  for t in "${RUN_NOT_REVIEW[@]}"; do echo "Status not set to In review: $t"; done
  for t in "${RUN_WAITING[@]}"; do echo "Waiting for a human: $t"; done
  for t in "${RUN_FAILED[@]}"; do echo "Failed: $t"; done
  for n in "${queue[@]}"; do
    for t in $(run_members "$n"); do echo "Not started: #$t ${RUN_TITLE[$t]}"; done
  done
}
