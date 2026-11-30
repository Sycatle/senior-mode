# shellcheck shell=bash
DEFAULTS='{
  "language": "en",
  "ci": { "mode": "local" },
  "autonomy": { "maxTickets": 0, "parallel": 3, "maxConsecutiveFailures": 3, "fixRounds": 2, "merge": true, "mergeProtected": false, "quotaReserve": 20, "revert": true, "train": 3, "escalate": true, "sessionTimeout": 120, "sessionTimeoutBySize": { "S": 45, "M": 120, "L": 240 }, "schedule": "02:00", "ticketsPerHour": 0, "sessionsPerHour": 0, "minMemoryMB": 1024, "userSettings": false, "minDiskMB": 2048, "maxWorktrees": 0, "startupSeconds": 30, "startupMinutes": 3, "stallMinutes": 20 },
  "serve": { "interval": 60, "grace": 600, "breakerCooldown": 900, "breakerMax": 14400, "backoffBase": 30, "backoffMax": 900, "callTimeout": 60, "unknownBackoffMax": 60, "unknownMaxAttempts": 3, "pendingReviewHours": 12, "fallbackAfter": 3, "worker": "", "leaseTtl": 600, "include": ["*"], "exclude": [], "envFiles": [] },
  "stuck": { "tokens": { "S": 5000000, "M": 10000000, "L": 20000000 } },
  "sandbox": { "mode": "auto", "runtime": "auto", "image": "", "credentialFile": "~/.config/senior-mode/credentials.env", "memory": "4g", "cpus": "2", "pids": 512 },
  "notify": { "mention": "", "webhook": "", "digest": true, "digestAt": "", "batchMinutes": 60, "heartbeat": { "url": "", "interval": 300 }, "telegram": { "tokenFile": "", "chat": "", "users": [] } },
  "decision": { "ttl": "168h" },
  "hooks": { "timeout": 30, "maxConcurrent": 4, "maxAge": 3600, "env": [], "enable": [], "on": [] },
  "agent": { "command": "claude" },
  "commit": { "coAuthor": true },
  "release": { "summary": true, "summaryLanguage": "en" },
  "characterize": { "below": 50, "exempt": [] },
  "e2e": { "slots": 2 },
  "check": { "budget": 120 },
  "lanes": { "full": [] },
  "journeys": { "required": true },
  "limits": { "prLines": 400, "diffLines": { "S": 300, "M": 800, "L": 2000 }, "diffWeights": { "tests": 0.5, "docs": 0.25 }, "diffExclude": [] },
  "wip": 3,
  "slot": "",
  "slotDown": "",
  "slotUp": "",
  "hygiene": { "days": 14 },
  "hierarchy": { "enforce": false },
  "protected": [],
  "secrets": [],
  "audit": true,
  "security": { "minPackageAgeDays": 30, "minWeeklyDownloads": 50 },
  "board": { "template": "PVT_kwHOAZfEPs4Bs2sq", "archiveAfterDays": 14, "iterationDays": 14 },
  "envGuard": { "forbidden": [] },
  "review": { "sections": [], "crossModel": true, "otherModel": "sonnet", "followUps": "blocking" },
  "docs": { "extra": [] },
  "vision": { "maxLines": 100 },
  "knowledge": { "maxLines": 40, "staleMonths": 6, "churnCommits": 15 },
  "maintenance": { "share": 0.2, "maxOpen": 5, "debt": false },
  "survey": { "maxNotes": 30, "maxAdrs": 10, "maxRules": 15 },
  "context": { "budget": 2000 },
  "retro": { "repeat": 3, "routing": { "minSessions": 10, "rateMargin": 0.1, "costMargin": 0.2 } },
  "models": [],
  "roles": {},
  "bestOf": { "n": 1 },
  "architecture": { "rules": [] },
  "ratchet": { "patchCoverage": 80, "mutation": 60 },
  "performance": { "bundle": { "tolerance": "5kB", "budgets": {} } },
  "github": { "protection": "", "requiredChecks": true },
  "deploy": { "previews": "platform" },
  "org": { "inherit": true, "repo": ".github", "path": "senior-mode", "ref": "", "allowExec": [] }
}'
# What an organization layer may not set (#735, spec 329 section 6.1; org_policy in org.sh). The keys that run a command or
# contact a URL on the machine are ignored from the organization unless the repository lists the key in `org.allowExec`; the
# keys that name this machine are always ignored. Add a key that runs a command here.
ORG_EXEC_KEYS='["commands","checks","packages","agent.command","slot","slotUp","slotDown","notify.webhook"]'
ORG_MACHINE_KEYS='["serve.repos","serve.worker","serve.scope"]'
die() {
  echo "senior-mode: $*" >&2
  exit 1
}

config_file() {
  local root file
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repository"
  file="$root/.claude/senior-mode.json"
  [ -f "$file" ] || die "no .claude/senior-mode.json here; run /senior-mode:setup"
  jq empty "$file" 2>/dev/null || die "invalid .claude/senior-mode.json; run /senior-mode:setup to repair it"
  printf '%s\n' "$file"
}

# The slots of $1 parallel slots that serve keeps for gardening tickets (#351): ceil(maintenance.share * $1), 0 when the
# share is 0.
maintenance_reserved() {
  local share
  share=$(config_get maintenance.share)
  [[ $share =~ ^(0|1|0?\.[0-9]+|1\.0+)$ ]] || die "maintenance.share must be a number from 0 to 1, not $share"
  awk -v s="$share" -v p="$1" 'BEGIN { r = s * p - 1e-9; n = int(r); if (r > n) n++; printf "%d\n", (n < 0 ? 0 : n) }'
}

# owner/name of the origin remote, from an https or ssh URL.
repo_slug() {
  local url
  url=$(git remote get-url origin 2>/dev/null) || die "no origin remote"
  url=${url%.git}
  printf '%s\n' "${url#*github.com[:/]}"
}

# Runs the command $2... for at most $1 seconds (coreutils timeout, which signals the whole process group); without
# timeout on the machine it runs unbounded. Exit code 124 when it was cut.
net_bound() {
  local secs=$1
  shift
  if command -v timeout >/dev/null; then timeout -k 5 "$secs" "$@"; else "$@"; fi
}

# Whether the exit code $1 is that of net_bound cutting a command (124, or 137 when it needed a KILL).
net_cut() {
  [ "$1" -eq 124 ] || [ "$1" -eq 137 ]
}

# gh for the calls of the daemon (#382): cut after serve.callTimeout seconds (GH_CALL_TIMEOUT, set by serve; default 60;
# SENIOR_MODE_GH_TIMEOUT overrides it; a graphql call gets twice as much), so that a connection that died half-way cannot
# stall serve. A cut is a transient failure: "timed out" on stderr, as gh_retry reads it. Under serve (GH_DOWN_FILE) the
# first cut of a poll is kept: the other gh calls of that poll fail at once, so that the poll ends after one timeout plus
# the steps that need no GitHub (spec 373, section 2).
gh_bound() {
  local rc=0 secs=${SENIOR_MODE_GH_TIMEOUT:-${GH_CALL_TIMEOUT:-60}}
  case " $* " in *" graphql "*) secs=$((secs * 2)) ;; esac
  if [ -n "${GH_DOWN_FILE:-}" ] && [ -e "$GH_DOWN_FILE" ]; then
    echo "gh timed out earlier in this poll; not called again" >&2
    return 124
  fi
  net_bound "$secs" gh "$@" || rc=$?
  if net_cut "$rc"; then
    echo "gh timed out after ${secs}s" >&2
    [ -z "${GH_DOWN_FILE:-}" ] || state_put "$GH_DOWN_FILE" 1
  fi
  return "$rc"
}

# A point of the life of a ticket where the chaos suite kills the process (spec 373, section 7): with SENIOR_MODE_TEST=1 and
# SENIOR_MODE_FAULT=<name>[:<nth>], the <nth> (default 1) time the point <name> is passed the shell gets `kill -9`, as a power
# cut would. The count is in fault-<name> of SENIOR_MODE_FAULT_DIR (default the serve dir), so a restart does not fire it
# again. Nothing otherwise.
fault_point() {
  [ "${SENIOR_MODE_TEST:-}" = 1 ] && [ -n "${SENIOR_MODE_FAULT:-}" ] && [ "${SENIOR_MODE_FAULT%%:*}" = "$1" ] || return 0
  local nth=1 file count
  [[ $SENIOR_MODE_FAULT != *:* ]] || nth=${SENIOR_MODE_FAULT#*:}
  file=${SENIOR_MODE_FAULT_DIR:-${SERVE_DIR:-${TMPDIR:-/tmp}}}/fault-$1
  count=$(($(cat "$file" 2>/dev/null || echo 0) + 1))
  echo "$count" >"$file"
  [ "$count" -ne "$nth" ] || kill -9 $$
}

# git for the network calls of the daemon (fetch, push, ls-remote): cut after SENIOR_MODE_GIT_TIMEOUT seconds (default 120).
git_bound() {
  local rc=0 secs=${SENIOR_MODE_GIT_TIMEOUT:-120}
  net_bound "$secs" git "$@" || rc=$?
  ! net_cut "$rc" || echo "git timed out after ${secs}s" >&2
  return "$rc"
}

# Runs gh (bounded, gh_bound), retrying up to 3 times with a growing pause when GitHub fails transiently (#21) or does
# not answer in time (#382); any other error fails at once. SENIOR_MODE_RETRY_DELAY scales the pause (seconds, default 1).
gh_retry() {
  local attempt err out input=""
  err=$(mktemp)
  # `--input -` reads stdin, which the first attempt empties: kept in a file, every attempt sends the same body (else the
  # second one reaches GraphQL with no query: "A query attribute must be specified and must be a string").
  case " $* " in
    *" --input - "*) input=$(mktemp); cat >"$input" ;;
  esac
  for attempt in 1 2 3 4; do
    if if [ -n "$input" ]; then out=$(gh_bound "$@" 2>"$err" <"$input"); else out=$(gh_bound "$@" 2>"$err"); fi; then
      rm -f "$err" ${input:+"$input"}
      [ -z "$out" ] || printf '%s\n' "$out"
      return 0
    fi
    # A cut under serve is not tried again in the poll: GH_DOWN_FILE is there once gh did not answer.
    [ -z "${GH_DOWN_FILE:-}" ] || [ ! -e "$GH_DOWN_FILE" ] || break
    grep -qiE 'unknown owner type|HTTP 5[0-9][0-9]|timeout|timed out|connection reset|unexpected EOF|secondary rate limit' "$err" &&
      [ "$attempt" -lt 4 ] || break
    sleep $((attempt * ${SENIOR_MODE_RETRY_DELAY:-1}))
  done
  cat "$err" >&2
  rm -f "$err" ${input:+"$input"}
  return 1
}

# Milliseconds on a clock that only goes forward; whole seconds where the shell has no EPOCHREALTIME.
now_ms() {
  if [ -n "${EPOCHREALTIME:-}" ]; then
    local t=${EPOCHREALTIME/[.,]/}
    echo $((t / 1000))
  else
    echo $((SECONDS * 1000))
  fi
}

# The time since $1 (a now_ms value) as "1.2s".
since_ms() {
  local ms=$(($(now_ms) - $1))
  printf '%d.%ds' $((ms / 1000)) $((ms % 1000 / 100))
}

# The sha256 of $1, as sha256sum or shasum prints it.
sha256() {
  if command -v sha256sum >/dev/null; then
    printf %s "$1" | sha256sum | cut -d' ' -f1
  else
    printf %s "$1" | shasum -a 256 | cut -d' ' -f1
  fi
}

file_owner() { stat -c %u "$1" 2>/dev/null || stat -f %u "$1"; }
file_mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

# A value of the `workflow` object of .claude/senior-mode.json (the detected branch model, commit and pull request
# format, ci, spec 409): $1 a dotted key, $2 the checkout (default: this one). Strings raw, anything else as JSON;
# nothing when the key, the object or the file is absent, so a project that never ran detection reads as today.
workflow_get() {
  local root=${2:-} file
  [ -n "$root" ] || root=$(git rev-parse --show-toplevel 2>/dev/null) || return 0
  file=$root/.claude/senior-mode.json
  [ -f "$file" ] || return 0
  jq -r --argjson p "$(jq -nc --arg k "workflow.$1" '$k | split(".")')" \
    'getpath($p) // empty | if type == "string" then . else tojson end' "$file" 2>/dev/null || true
}

# The repository's own default branch: origin's HEAD, else the usual names, remote first.
repo_default_branch() {
  local ref b
  if ref=$(git symbolic-ref --short -q refs/remotes/origin/HEAD); then
    printf '%s\n' "$ref"
    return 0
  fi
  for b in origin/main origin/master main master; do
    if git rev-parse -q --verify "$b^{commit}" >/dev/null; then
      printf '%s\n' "$b"
      return 0
    fi
  done
  return 1
}

# The branch tickets start from, pull requests target and `check` compares with: the detected integration branch
# (workflow.integration) when it exists, else the repository's default branch.
default_branch() {
  local integration b
  integration=$(workflow_get integration)
  if [ -n "$integration" ]; then
    for b in "origin/$integration" "$integration"; do
      if git rev-parse -q --verify "$b^{commit}" >/dev/null; then
        printf '%s\n' "$b"
        return 0
      fi
    done
  fi
  repo_default_branch
}

# Lowercase ASCII words of a title joined by dashes, at most 40 characters cut at a word; a leading
# `type(scope): ` of a Conventional Commit title is dropped. Accents are transliterated with iconv when
# it can (under a UTF-8 locale, else it writes `?`), and any non-ASCII byte left is dropped, so a branch
# name is portable whatever the locale (#111).
slugify() {
  local full s
  full=$(LC_ALL=C.UTF-8 iconv -f UTF-8 -t ASCII//TRANSLIT <<<"$1" 2>/dev/null) || full=$1
  full=$(printf '%s' "$full" | LC_ALL=C tr -cd '\000-\177' | LC_ALL=C tr '[:upper:]' '[:lower:]' |
    LC_ALL=C sed -E 's/^[a-z]+(\([^)]*\))?!?: //; s/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')
  s=${full:0:40}
  [ ${#full} -le 40 ] || [ "${full:40:1}" = - ] || s=${s%-*}
  printf '%s\n' "${s%-}"
}

# Seconds in a duration such as 90m, 12h, 7d or 2w.
duration_seconds() {
  [[ $1 =~ ^([0-9]+)([mhdw])$ ]] || die "not a duration: $1 (use for example 12h, 7d or 2w)"
  case ${BASH_REMATCH[2]} in
    m) echo $((BASH_REMATCH[1] * 60)) ;;
    h) echo $((BASH_REMATCH[1] * 3600)) ;;
    d) echo $((BASH_REMATCH[1] * 86400)) ;;
    w) echo $((BASH_REMATCH[1] * 604800)) ;;
  esac
}

# UTC ISO 8601 time of an epoch, the format GitHub uses (GNU date, then BSD).
iso_time() {
  date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ
}

# The JSON array $1 with the value $2 appended. Both go through stdin: a Project page passed as a jq argument
# breaks past the per-argument limit of 128 KiB (#583); pass large JSON to jq with --slurpfile, never --argjson.
json_append() {
  printf '%s\n%s\n' "$1" "$2" | jq -sc '.[0] + [.[1]]'
}

# Modification time of a file, in epoch seconds (GNU stat, then BSD).
file_mtime() {
  stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"
}
