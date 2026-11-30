#!/usr/bin/env bash
# The watchdog of serve's sessions (#384, spec 373 section 4): a session that is hung is stopped and resumed once, the
# processes a session left behind and the git locks of a dead process are removed. Definitions only.
# The minutes of autonomy.startupMinutes, autonomy.stallMinutes and autonomy.sessionTimeout are SENIOR_MODE_TIMEOUT_UNIT
# seconds long (60; the tests set 1). Time is the shell's own clock (SECONDS): the timers of a restarted serve start again.
# A session is also stopped as stuck (#360): the same error three times in its tool results, or more tokens than stuck.tokens
# gives its ticket's Size. Both are read from the transcript claude writes while it works (wd_transcript), not from the
# session's output, which `--output-format json` prints only at the end.

# The cumulative CPU time, in seconds, of the processes of the group $1 and the pids of those that are not a wrapper
# (the shell of the script, claude, slot and flock): `<cpu> <pid>...`, a child that came or went changes it.
wd_group() {
  ps -A -o pid=,pgid=,cputime=,comm=,stat= 2>/dev/null | awk -v g="$1" '
    $2 == g && $5 !~ /^Z/ {
      split($3, a, /[-:]/)
      t = (split($3, a, /[-:]/) == 4) ? a[1] * 86400 + a[2] * 3600 + a[3] * 60 + a[4] : a[1] * 3600 + a[2] * 60 + a[3]
      cpu += t
      if ($4 !~ /^(bash|sh|claude|node|slot|flock|timeout|setsid|tmux)$/) pids = pids " " $1
    }
    END { print cpu + 0 pids }'
}

# The signals of the activity of session $1, three lines: the worktree (HEAD, the state of the files, the newest
# modification), its process group, its log. `.git` and node_modules are not looked at for the modifications.
wd_signals() {
  local n=$1 wt=${RUN_CWD[$1]:-${RUN_WT[$1]:-}} pgid log
  if [ -d "$wt" ]; then
    {
      git -C "$wt" rev-parse HEAD 2>/dev/null
      git -C "$wt" status --porcelain 2>/dev/null
      find "$wt" \( -name .git -o -name node_modules \) -prune -o -type f -printf '%T@\n' 2>/dev/null | sort -n | tail -n 1
    } | cksum
  else
    echo none
  fi
  pgid=$(cat "$RUN_DIR/$n.pgid" 2>/dev/null) || pgid=0
  [[ $pgid =~ ^[0-9]+$ ]] || pgid=0
  wd_group "$pgid"
  log="$RUN_DIR/$n-${RUN_MODEL[$n]:-sonnet}.log"
  stat -c %s "$log" 2>/dev/null || echo 0
}

# RUN_WATCH of serve (see run_reap), for a session that has not ended: its activity is looked at (at most once a second),
# and one that did nothing for autonomy.startupMinutes since its launch, or wrote no output and changed no file of its
# worktree for autonomy.stallMinutes (a process that only burns CPU is stalled), or that ran longer than the timeout of
# its ticket's Size (SERVE_TIMEOUT, ADR 0034), is stopped (wd_react). Returns 0 when it stopped the session.
wd_watch() {
  local n=$1 now=$SECONDS i unit=${SENIOR_MODE_TIMEOUT_UNIT:-60} why="" quiet="" last=0 base=true limit
  local -a cur=()
  [ "${WD_TICK[$n]:-}" != "$now" ] || return 1
  WD_TICK[$n]=$now
  mapfile -t cur < <(wd_signals "$n")
  if [ "${WD_START[$n]:-}" != "${RUN_STARTED[$n]}" ]; then
    # A session that is new for the watchdog (launched, or taken over): nothing is known of it yet.
    WD_START[$n]=${RUN_STARTED[$n]}
    for i in 0 1 2; do
      WD_SIG[$n.$i]=${cur[$i]}
      WD_BASE[$n.$i]=${cur[$i]}
      WD_AT[$n.$i]=$now
    done
    return 1
  fi
  local -a name=(worktree "process group" log)
  for i in 0 1 2; do
    if [ "${WD_SIG[$n.$i]}" != "${cur[$i]}" ]; then
      WD_SIG[$n.$i]=${cur[$i]}
      WD_AT[$n.$i]=$now
    fi
    [ "${WD_SIG[$n.$i]}" = "${WD_BASE[$n.$i]}" ] || base=false
    # The process group shows life at startup, not progress: `last` is the newest change of the worktree or the log.
    [ "$i" = 1 ] && continue
    [ "${WD_AT[$n.$i]}" -le "$last" ] || last=${WD_AT[$n.$i]}
    [ $((now - ${WD_AT[$n.$i]})) -lt $((SERVE_STALL * unit)) ] || quiet+="${quiet:+, }${name[$i]}"
  done
  limit=${RUN_MINUTES[$n]:-${SERVE_TIMEOUT[${SERVE_SIZE[$n]:-M}]:-${SERVE_TIMEOUT[M]:-$RUN_TIMEOUT}}}
  if [ $((now - RUN_STARTED[$n])) -ge $((limit * unit)) ]; then
    why="timed out after $limit minute$([ "$limit" -eq 1 ] || echo s) ($([ -n "${RUN_MINUTES[$n]:-}" ] && echo "models budget.minutes" || echo "autonomy.sessionTimeout, Size ${SERVE_SIZE[$n]:-M}"))"
  elif [ "$base" = true ] && [ $((now - RUN_STARTED[$n])) -ge $((SERVE_STARTUP_MIN * unit)) ]; then
    why="hung at startup: no sign of life in $SERVE_STARTUP_MIN minute$([ "$SERVE_STARTUP_MIN" -eq 1 ] || echo s) (autonomy.startupMinutes)"
  elif [ $((now - last)) -ge $((SERVE_STALL * unit)) ]; then
    why="hung: nothing moved for $SERVE_STALL minute$([ "$SERVE_STALL" -eq 1 ] || echo s) (autonomy.stallMinutes); quiet: ${quiet:-none}"
  fi
  [ -n "$why" ] || { wd_stuck "$n" "$now" && why=$WD_WHY; }
  [ -n "$why" ] || return 1
  wd_react "$n" "$why"
}

# The transcript of the session $1: claude writes it as it goes, to <config dir>/projects/<cwd>/<session id>.jsonl, the id being
# the --session-id run_launch gave it (<n>.sid). Fails when there is none (another agent, no id, nothing written yet).
wd_transcript() {
  local sid f
  sid=$(cat "$RUN_DIR/$1.sid" 2>/dev/null) || return 1
  [[ $sid =~ ^[0-9a-f-]{36}$ ]] || return 1
  for f in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/projects/*/"$sid.jsonl"; do
    if [ -f "$f" ]; then
      echo "$f"
      return 0
    fi
  done
  return 1
}

# What the transcript says, as one JSON object. The tokens are every kind, once per message (the stream writes a message again
# at each of its blocks), as retro counts them. An error is a tool result in error, normalized: lowercase, no colors, hashes
# and numbers replaced, spaces squeezed, the first 200 characters. A line being written is not read.
# shellcheck disable=SC2016 # a jq program, not shell
WD_TRANSCRIPT_JQ='
  def text: if type == "array" then map(.text? // "") | join(" ") elif type == "string" then . else "" end;
  def norm: ascii_downcase | gsub("\u001b\\[[0-9;]*[a-z]"; "") | gsub("\\b[0-9a-f]{8,}\\b"; "H") | gsub("[0-9]+"; "N")
    | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "") | .[0:200];
  [inputs | fromjson? | select(type == "object")] as $l
  | ([$l[] | select(.type == "assistant") | .message | select(type == "object" and .id != null and .usage != null)]
      | group_by(.id) | map(.[-1].usage | (.input_tokens // 0) + (.output_tokens // 0) + (.cache_read_input_tokens // 0)
          + (.cache_creation_input_tokens // 0)) | add // 0) as $tokens
  | [$l[] | select(.type == "assistant") | .message.content? | arrays | .[] | select(.type == "tool_use")
      | {name, what: ((.input // {}) | (.command // .file_path // .path // .pattern // .url // "") | tostring | gsub("\\s+"; " ") | .[0:100])}] as $tools
  | [$l[] | select(.type == "user") | .message.content? | arrays | .[] | select(.type == "tool_result" and .is_error == true)
      | (.content | text) as $t | {key: ($t | norm), text: ($t | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "") | .[0:200])}] as $errors
  | ($errors | group_by(.key) | map({count: length, text: .[-1].text}) | max_by(.count)) as $top
  | {tokens: $tokens, calls: ($tools | length), tools: $tools[-8:],
     counts: ($tools | group_by(.name) | map("\(.[0].name) \(length)") | join(", ")),
     top: $top,
     last: ($errors | to_entries | group_by(.value.key) | map({i: .[-1].key, text: .[-1].value.text, count: length})
            | sort_by(.i) | .[-3:] | map({text, count}))}'

wd_summary() {
  jq -nRc "$WD_TRANSCRIPT_JQ" "$1" 2>/dev/null
}

# Is the session $1 stuck (#360)? Looked at when its transcript has grown, at most every 5 seconds. Sets WD_WHY and returns 0
# when the same error came three times in its tool results, or when its tokens went over stuck.tokens for its ticket's Size.
wd_stuck() {
  local n=$1 now=$2 f size sum limit tokens count text
  WD_WHY=""
  [ $((now - ${WD_TAT[$n]:--99})) -ge 5 ] || return 1
  f=$(wd_transcript "$n") || return 1
  size=$(stat -c %s "$f" 2>/dev/null) || return 1
  [ "${WD_TSIZE[$n]:-}" != "$size" ] || return 1
  WD_TSIZE[$n]=$size
  WD_TAT[$n]=$now
  sum=$(wd_summary "$f") || return 1
  count=$(jq -r '.top.count // 0' <<<"$sum")
  if [ "$count" -ge 3 ]; then
    text=$(jq -r '.top.text | gsub("[`\n]"; "") | .[0:100]' <<<"$sum")
    WD_WHY="stuck: the same error $count times in its tool results ($text)"
    return 0
  fi
  tokens=$(jq -r '.tokens' <<<"$sum")
  limit=${SERVE_STUCK[${SERVE_SIZE[$n]:-M}]:-${SERVE_STUCK[M]:-}}
  if [ -n "$limit" ] && [ "$tokens" -gt "$limit" ]; then
    WD_WHY="stuck: $tokens tokens, above stuck.tokens for Size ${SERVE_SIZE[$n]:-M} ($limit)"
    return 0
  fi
  return 1
}

# What the session $1 did before it was stopped for $2 ($3: First or Second), as Markdown for the ticket's comment, built from its transcript (and the
# end of its log), with no model call: what it tried, its last errors, and a hypothesis from the way it was stopped.
# shellcheck disable=SC2016 # Markdown and jq programs, not shell
wd_diagnosis() {
  local n=$1 why=$2 f sum="" kind=time text="" log lines
  if f=$(wd_transcript "$n"); then sum=$(wd_summary "$f") || sum=""; fi
  case $why in
    "stuck: the same error"*) kind=error ;;
    "stuck: "*) kind=tokens ;;
  esac
  printf '**%s session stopped: %s**\n\n' "${3:-Last}" "$why"
  if [ -n "$sum" ]; then
    printf -- '- What was tried: %s tool calls (%s)' "$(jq -r '.calls' <<<"$sum")" "$(jq -r '.counts | if . == "" then "none" else . end' <<<"$sum")"
    lines=$(jq -r '.tools[] | "  - `\(.name)`: `\(.what | gsub("`"; "'"'"'"))`"' <<<"$sum")
    [ -z "$lines" ] || printf ', the last ones:\n%s' "$lines"
    printf '\n- The last errors:'
    lines=$(jq -r '.last[] | "  - `\(.text | gsub("`"; "'"'"'"))` (seen \(.count) time\(if .count > 1 then "s" else "" end) in the session)"' <<<"$sum")
    if [ -n "$lines" ]; then printf '\n%s' "$lines"; else printf ' none in its tool results'; fi
    printf '\n'
    text=$(jq -r '.top.text // ""' <<<"$sum")
  else
    printf -- '- What was tried: no transcript of the session was found, so its tool calls are not known.\n'
  fi
  log=$RUN_DIR/$n-${RUN_MODEL[$n]:-sonnet}.log
  [ ! -s "$log" ] || printf -- '- The end of its log: `%s`\n' "$(tail -n 3 "$log" | tr '\n`' '  ' | cut -c1-300)"
  printf -- '- Hypothesis: %s\n' "$(wd_hypothesis "$kind" "$text" "$n")"
}

# A guess at why, from the kind of stop and the words of the most repeated error. Plain patterns, no model.
wd_hypothesis() {
  local kind=$1 text=${2,,} n=$3
  case $kind in
    tokens)
      echo "the ticket is probably larger than its Size (${SERVE_SIZE[$n]:-M}): the session spent its whole budget without delivering. Split the ticket, or raise stuck.tokens."
      ;;
    error)
      case $text in
        *"permission denied"* | *eacces* | *"not permitted"* | *denied* | *forbidden*)
          echo "a permission the session does not have (a guard, a protected path or a file mode): its own commands cannot lift it, so it kept retrying."
          ;;
        *"command not found"* | *"no such file"* | *enoent* | *"cannot find module"* | *"not found"*)
          echo "a tool, a file or a dependency is missing from the worktree, and the session kept calling it as if it were there."
          ;;
        *"timed out"* | *timeout* | *econn* | *"could not resolve"* | *network* | *unreachable*)
          echo "a service or the network does not answer, and retrying does not change that."
          ;;
        *fail* | *assert* | *expected*)
          echo "a check or a test that the changes of the session do not make pass, and its fixes do not address the cause."
          ;;
        *)
          echo "the session repeats an action whose failure it does not understand; the cause is probably outside what it can see or change."
          ;;
      esac
      ;;
    *)
      echo "nothing moved, or the session outlived its time: a command waiting for input, a service that never answers, or a ticket too large for its Size (${SERVE_SIZE[$n]:-M})."
      ;;
  esac
}

# The session $1 is stopped, its group first with TERM, then with KILL (run_kill). The first stop of a ticket's session
# is an interruption, not a failure: the ticket goes back to Ready and its session resumes, with a fresh timer, from its
# worktree and its pull request (serve_transient; `<n>.resumed` counts the stops). The second stop is the ticket's:
# needs-human with the log and a diagnosis (#360: what the sessions tried, their last errors, a hypothesis), counted for the breaker.
wd_react() {
  local n=$1 why=$2 count diagnosis first=""
  echo "#$n: the session is stopped, $why" >&2
  run_kill "$n" "#$n"
  unset "WD_START[$n]" "WD_TSIZE[$n]" "WD_TAT[$n]"
  count=$(state_update state_counter_add "$SERVE_DIR/$n.resumed") || count=2
  if [ "$count" -le 1 ]; then
    printf '\nThe previous session of this ticket was stopped (%s). Its work is in this worktree and on its branch: continue from there, and from the pull request if one exists, do not start over.\n' \
      "$why" | state_append "$RUN_DIR/$n.prompt"
    wd_diagnosis "$n" "$why" First | state_append "$SERVE_DIR/$n.diagnosis"
    serve_transient "$n" interrupted "$why"
  else
    [ ! -s "$SERVE_DIR/$n.diagnosis" ] || first="$(cat "$SERVE_DIR/$n.diagnosis")"$'\n\n'
    diagnosis="$first$(wd_diagnosis "$n" "$why" Second)"
    rm -f "$SERVE_DIR/$n.diagnosis"
    run_halt "$n" "$why" "$RUN_DIR/$n-${RUN_MODEL[$n]}.log" \
      "An autonomous senior-mode serve stopped this ticket's session a second time" "The session log is" "$diagnosis"
  fi
  return 0
}

# The processes that a session left behind (its group, after its exit file): killed when every one of them runs inside
# the session's worktree, so that a reused group number is never signalled. Run at every poll, for the sessions serve
# does not track any more. A process named tmux is never one of them: the server serves every other session's window.
wd_orphans() {
  local f n pgid wt p live others
  for f in "$SERVE_DIR"/*.exit; do
    [ -e "$f" ] || continue
    n=$(basename "$f" .exit)
    [[ $n =~ ^[0-9]+$ ]] || continue
    [[ " ${running[*]-} " != *" $n "* ]] || continue
    pgid=$(cat "$SERVE_DIR/$n.pgid" 2>/dev/null) || continue
    [[ $pgid =~ ^([2-9]|[1-9][0-9]+)$ ]] || continue
    [ "$pgid" != "$(ps -o pgid= -p $$ | tr -d ' ')" ] || continue
    wt=$(jq -r '.cwd // "" | if . == "" then empty else . end' "$SERVE_DIR/$n.meta" 2>/dev/null) ||
      wt=""
    [ -n "$wt" ] || wt=$(jq -r '.worktree // ""' "$SERVE_DIR/$n.meta" 2>/dev/null) || continue
    [ -n "$wt" ] || continue
    live=$(ps -A -o pid=,pgid=,stat=,comm= 2>/dev/null | awk -v g="$pgid" '$2 == g && $3 !~ /^Z/ && $4 !~ /^tmux/ {print $1}')
    [ -n "$live" ] || continue
    others=false
    for p in $live; do
      case $(readlink "/proc/$p/cwd" 2>/dev/null) in
        "$wt" | "$wt"/*) ;;
        *) others=true ;;
      esac
    done
    [ "$others" = false ] || continue
    echo "serve: #$n: killing $(wc -w <<<"$live") process(es) its session left behind"
    # shellcheck disable=SC2086 # pids
    kill -TERM $live 2>/dev/null || true
    sleep 0.2
    # shellcheck disable=SC2086
    kill -KILL $live 2>/dev/null || true
  done
}

# The index.lock of a git directory (the main one, the worktrees) older than 10 minutes with no git process running in
# its repository: its writer died, it is removed (spec 373 section 3, rule 6).
wd_locks() {
  local path gd p busy
  while IFS= read -r path; do
    gd=$(git -C "$path" rev-parse --absolute-git-dir 2>/dev/null) || continue
    [ -f "$gd/index.lock" ] || continue
    [ -n "$(find "$gd/index.lock" -mmin +10 2>/dev/null)" ] || continue
    busy=false
    for p in $(ps -A -o pid=,comm= 2>/dev/null | awk '$2 == "git" {print $1}'); do
      case $(readlink "/proc/$p/cwd" 2>/dev/null) in
        "$path" | "$path"/*) busy=true ;;
      esac
    done
    [ "$busy" = false ] || continue
    if rm -f "$gd/index.lock"; then echo "serve: removed the stale $gd/index.lock"; fi
  done < <(git worktree list --porcelain | sed -n 's/^worktree //p')
}
