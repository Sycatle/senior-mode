#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

# The backlog file.
sandbox
mkdir docs
cat >docs/backlog.md <<'MD'
# Backlog

- [x] S: done already
- [ ] M: frame the tracker
  with a body line
- [~] the one in progress
- [ ] L: the big one
MD
expect "list shows open tickets" 0 "$SM" ticket list
contains "with id, state, size and title" "2	todo	M	frame the tracker"
contains "an unsized ticket" "3	doing	-	the one in progress"
if printf '%s' "$OUT" | grep -q "done already"; then echo "FAIL  done listed"; FAILS=$((FAILS + 1)); else echo "ok    done is not open"; fi
expect "next is the first todo" 0 "$SM" ticket next
contains "in file order" "frame the tracker"
expect "move a ticket to doing" 0 "$SM" ticket move 2 doing
OUT=$(cat docs/backlog.md)
contains "the box changes" "- [~] M: frame the tracker"
contains "the body stays" "  with a body line"
expect "move to done" 0 "$SM" ticket move 4 "done"
OUT=$(cat docs/backlog.md)
contains "the size stays" "- [x] L: the big one"
expect "an unknown id fails" 1 "$SM" ticket move 9 "done"
expect "add appends" 0 "$SM" ticket add S "write the docs"
contains "and prints the id" "5"
expect "next skips doing and done" 0 "$SM" ticket next
contains "the added one" "write the docs"
expect "a bad size fails" 1 "$SM" ticket add XL nope

sandbox
expect "no backlog: nothing listed" 0 "$SM" ticket list
expect "no backlog: no next" 1 "$SM" ticket next
expect "add creates the file" 0 "$SM" ticket add M "first"
expect "it exists" 0 test -f docs/backlog.md

# A GitHub Project, through a fake gh that logs its calls.
sandbox
mkdir -p .senior-mode fake
echo "github-project acme 7" >.senior-mode/tracker
cat >fake/gh <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$GH_LOG"
case "$1 $2" in
  "project item-list") echo '{"items":[
    {"id":"I1","status":"Done","size":"S","content":{"number":10,"title":"old"}},
    {"id":"I2","status":"In progress","content":{"number":11,"title":"current"}},
    {"id":"I3","status":"Ready","size":"M","content":{"number":12,"title":"next one"}},
    {"id":"D1","status":"Todo","content":{"title":"a draft"}}]}' ;;
  "project field-list") echo '{"fields":[
    {"id":"F1","name":"Status","options":[{"id":"o1","name":"Backlog"},{"id":"o2","name":"Ready"},{"id":"o3","name":"In progress"},{"id":"o4","name":"Done"}]},
    {"id":"F2","name":"Size","options":[{"id":"s1","name":"S"},{"id":"s2","name":"M"}]}]}' ;;
  "project view") echo '{"id":"P1"}' ;;
  "project item-add") echo '{"id":"I9"}' ;;
  "project item-edit") ;;
  "issue create") echo "https://github.com/acme/app/issues/13" ;;
esac
SH
chmod +x fake/gh
export PATH=$PWD/fake:$PATH GH_LOG=$PWD/gh.log
expect "project: list" 0 "$SM" ticket list
contains "maps In progress to doing" "11	doing	-	current"
contains "maps Ready to todo" "12	todo	M	next one"
if printf '%s' "$OUT" | grep -q "a draft"; then echo "FAIL  draft listed"; FAILS=$((FAILS + 1)); else echo "ok    drafts are not tickets"; fi
expect "project: next" 0 "$SM" ticket next
contains "is the first todo" "12	todo"
expect "project: move" 0 "$SM" ticket move 12 "done"
OUT=$(cat gh.log)
contains "edits the item's Status to Done" "project item-edit --id I3 --project-id P1 --field-id F1 --single-select-option-id o4"
expect "project: add" 0 "$SM" ticket add M "new work"
contains "prints the issue number" "13"
OUT=$(cat gh.log)
contains "sets Status to the first todo option" "--id I9 --project-id P1 --field-id F1 --single-select-option-id o1"
contains "sets the Size" "--field-id F2 --single-select-option-id s2"

done_testing
