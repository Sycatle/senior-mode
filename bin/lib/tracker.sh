# shellcheck shell=bash
# ticket: one tool-neutral view of the tracker (ADR 0035 point 6). States: todo, doing, done. Sizes: S, M, L.
#
# The tracker is named by `.senior-mode/tracker`, one line; without it, docs/backlog.md:
#   backlog <path>                      a Markdown file (the default)
#   github-project <owner> <number>     a GitHub Project (v2) through gh
#
# In a backlog file a ticket is a checkbox line, its state the box: `[ ]` todo, `[~]` doing, `[x]` done,
# then an optional size: `- [ ] M: the title`. Indented lines under it are its body. Its id is its rank
# among the tickets of the file; order is priority. In a GitHub Project the id is the issue number, the
# state comes from the Status field (Done; In progress or In review; anything else is todo).

TICKET_USAGE="usage: senior-mode ticket list [todo|doing|done|open|all] | next | add <S|M|L> <title> | move <id> <todo|doing|done>"

# tracker_kind: "backlog <path>" or "github-project <owner> <number>".
tracker_kind() {
  local root line
  root=$(repo_root)
  if [ -f "$root/.senior-mode/tracker" ]; then
    line=$(grep -m1 -v '^[[:space:]]*\(#\|$\)' "$root/.senior-mode/tracker") || die "empty .senior-mode/tracker"
    echo "$line"
  else
    echo "backlog docs/backlog.md"
  fi
}

# --- backlog file ---

# backlog_tickets <file>: id, state, size, title, one ticket per line, tab separated.
backlog_tickets() {
  [ -f "$1" ] || return 0
  awk 'match($0, /^[[:space:]]*[-*] \[[ xX~]\] /) {
      box = substr($0, RSTART + RLENGTH - 3, 1); rest = substr($0, RSTART + RLENGTH)
      state = box == " " ? "todo" : (box == "~" ? "doing" : "done")
      size = "-"
      if (match(rest, /^[SML]: /)) { size = substr(rest, 1, 1); rest = substr(rest, 4) }
      printf "%d\t%s\t%s\t%s\n", ++n, state, size, rest
    }' "$1"
}

# backlog_set <file> <id> <state>
backlog_set() {
  local file=$1 id=$2 box
  case "$3" in todo) box=" " ;; doing) box="~" ;; done) box="x" ;; *) die "$TICKET_USAGE" ;; esac
  awk -v id="$id" -v box="$box" 'match($0, /^[[:space:]]*[-*] \[[ xX~]\] /) && ++n == id {
      $0 = substr($0, 1, RSTART + RLENGTH - 4) box substr($0, RSTART + RLENGTH - 2); hit = 1 }
    { print } END { exit !hit }' "$file" >"$file.tmp" || {
    rm -f "$file.tmp"
    die "no ticket $id in $file"
  }
  mv "$file.tmp" "$file"
}

# --- GitHub Project ---

# gp_items <owner> <number>: the project's issues as id, state, size, title, plus the item id.
gp_items() {
  gh project item-list "$2" --owner "$1" --format json --limit 1000 | jq -r '.items[]
    | select(.content.number != null)
    | [ (.content.number | tostring),
        ((.status // "") | ascii_downcase | if . == "done" then "done"
          elif test("in progress|in review") then "doing" else "todo" end),
        ((.size // "-") | tostring), .content.title, .id ] | @tsv'
}

# gp_set_field <owner> <number> <item id> <field name> <option regex>: set a single-select field.
gp_set_field() {
  local fields project field option
  fields=$(gh project field-list "$2" --owner "$1" --format json)
  field=$(jq -r --arg n "$4" '.fields[] | select(.name == $n) | .id' <<<"$fields")
  [ -n "$field" ] || return 0
  option=$(jq -r --arg n "$4" --arg re "$5" '[.fields[] | select(.name == $n) | .options[]
    | select(.name | test($re; "i"))][0].id // empty' <<<"$fields")
  [ -n "$option" ] || die "no $4 option matching '$5' on project $2"
  project=$(gh project view "$2" --owner "$1" --format json | jq -r .id)
  gh project item-edit --id "$3" --project-id "$project" --field-id "$field" --single-select-option-id "$option" >/dev/null
}

gp_state_regex() {
  case "$1" in todo) echo '^(ready|todo|backlog)$' ;; doing) echo '^in progress$' ;; done) echo '^done$' ;;
    *) die "$TICKET_USAGE" ;; esac
}

# --- the command ---

ticket_run() {
  local sub=${1:-} kind path owner number tickets
  shift || true
  read -r kind path number <<<"$(tracker_kind)"
  case "$kind" in
    backlog) path=$(repo_root)/$path ;;
    github-project) owner=$path ;;
    *) die "unknown tracker '$kind' in .senior-mode/tracker" ;;
  esac
  if [ "$kind" = backlog ]; then
    tickets=$(backlog_tickets "$path")
  elif [ "$sub" = list ] || [ "$sub" = next ] || [ "$sub" = move ]; then
    tickets=$(gp_items "$owner" "$number")
  fi
  case "$sub" in
    list)
      local want=${1:-open}
      case "$want" in todo | doing | done | open | all) ;; *) die "$TICKET_USAGE" ;; esac
      [ -n "$tickets" ] || return 0
      awk -F'\t' -v w="$want" 'w == "all" || $2 == w || (w == "open" && $2 != "done") {
        printf "%s\t%s\t%s\t%s\n", $1, $2, $3, $4 }' <<<"$tickets"
      ;;
    next)
      awk -F'\t' '$2 == "todo" { printf "%s\t%s\t%s\t%s\n", $1, $2, $3, $4; found = 1; exit }
        END { exit !found }' <<<"$tickets" || { echo "no ticket to do" >&2; return 1; }
      ;;
    add)
      [ $# -eq 2 ] && [[ $1 =~ ^[SML]$ ]] && [ -n "$2" ] || die "$TICKET_USAGE"
      if [ "$kind" = backlog ]; then
        mkdir -p "$(dirname "$path")"
        printf -- '- [ ] %s: %s\n' "$1" "$2" >>"$path"
        backlog_tickets "$path" | tail -n 1 | cut -f1
      else
        local url item
        url=$(gh issue create --title "$2" --body "") || die "gh issue create failed"
        item=$(gh project item-add "$number" --owner "$owner" --url "$url" --format json | jq -r .id)
        gp_set_field "$owner" "$number" "$item" Status "$(gp_state_regex todo)"
        gp_set_field "$owner" "$number" "$item" Size "^$1$"
        echo "${url##*/}"
      fi
      ;;
    move)
      [ $# -eq 2 ] || die "$TICKET_USAGE"
      gp_state_regex "$2" >/dev/null
      if [ "$kind" = backlog ]; then
        backlog_set "$path" "$1" "$2"
      else
        local item
        item=$(awk -F'\t' -v id="$1" '$1 == id { print $5 }' <<<"$tickets")
        [ -n "$item" ] || die "no issue #$1 on project $number"
        gp_set_field "$owner" "$number" "$item" Status "$(gp_state_regex "$2")"
      fi
      ;;
    *) die "$TICKET_USAGE" ;;
  esac
}
